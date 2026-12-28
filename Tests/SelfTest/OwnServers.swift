import Foundation
@testable import DiveKit

/// Streams `replies`, one for each call, and notes which key came to which server.
private final class StreamingServer: URLProtocol {
    nonisolated(unsafe) static var replies: [String] = []
    nonisolated(unsafe) private static var seen: [String] = []
    private static let lock = NSLock()
    /// "host key" of each request since the last call.
    static func asked() -> [String] {
        lock.withLock {
            defer { seen = [] }
            return seen
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
        let reply = Self.lock.withLock {
            Self.seen.append("\(request.url!.host!) \(key)")
            // The warm-up only lists the models.
            return request.httpMethod == "POST" && !Self.replies.isEmpty ? Self.replies.removeFirst() : #"{"data":[{"id":"my-model"}]}"#
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func stream(_ chunks: String...) -> String { chunks.map { "data: \($0)\n\n" }.joined() + "data: [DONE]\n\n" }
private let thought = #"{"choices":[{"delta":{"reasoning":"Let me see."}}]}"#
private func called(_ name: String, _ content: String, more: String = "") -> String {
    #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","function":{"name":"\#(name)","arguments":"{\"content\":\"\#(content)\"}"}}]}}]\#(more)}"#
}

// MARK: one's own server: its key, and the errors it sends inside its answer
@MainActor func ownServerChecks() async {
    keyChecks()
    guard !HoloClient.isSelfHosted, Credentials.value(OwnServer.keyName) == nil, Credentials.value("HOLO_BASE_URL") == nil else { return }
    let model = Preferences.model
    defer {
        OwnServer.leave()
        Preferences.model = model
        StreamingServer.replies = []
    }
    await streamErrorChecks(own: false)
    let onH = spokenHistory()
    OwnServer.use(URL(string: "http://127.0.0.1:8000/v1")!, key: "", model: "my-model")
    let here = spokenHistory()
    check(onH.kept == onH.before && here.kept < 35 && here.mark == here.kept, "a spoken request keeps what one's own server takes: \(here), on H \(onH)")
    await refusalChecks()
    await streamErrorChecks(own: true)
    await slowReadingChecks()
    await sentKeyChecks()
}

/// Which key a server gets, from what the Vault, the environment and `.env.holo` hold.
private func keyChecks() {
    let a = "http://127.0.0.1:8000/v1", b = "https://gpu.example.com/v1"
    func place(_ key: String?, _ address: String? = nil) -> [String: String] {
        var values: [String: String] = [:]
        values["HOLO_BASE_KEY"] = key
        values["HOLO_BASE_URL"] = address
        return values
    }
    for (what, server, chosen, vault, places, expected) in [
        ("baseURL, and a key alone in the file", a, a, nil, [place("file")], "file"),
        ("a file with its address", a, nil, nil, [place("file", a)], "file"),
        ("the same address, written another way", a, "http://localhost:8000/v1/", nil, [place("file", "http://LOCALHOST:8000")], "file"),
        ("a file for another server", a, a, nil, [place("file", b)], nil),
        ("the same host on another port", a, a, nil, [place("file", "http://127.0.0.1:9000/v1")], nil),
        ("the same host without encryption", b, b, nil, [place("file", "http://gpu.example.com/v1")], nil),
        ("the key of the Vault first", a, a, "vault", [place("file")], "vault"),
        ("the Vault’s key is for its address only", b, a, "vault", [place(nil)], nil),
        ("an old key of the Vault, with the address of the file", b, nil, "vault", [place("file", b)], "file"),
        ("a key in the environment, its address in the file", b, nil, nil, [place("shell"), place(nil, b)], "shell"),
        ("the same, on another server", a, a, nil, [place("shell"), place(nil, b)], nil),
        ("another address in the environment", a, nil, nil, [place(nil, a), place("file", b)], nil),
        ("each file has its own", b, b, nil, [place("shell", a), place("file", b)], "file"),
        ("an empty key", a, a, nil, [place(""), place("file")], "file"),
        ("a file that means H", a, a, nil, [place("file", "https://api.hcompany.ai/v1")], nil),
        ("no key", a, a, nil, [[:]], nil),
    ] as [(String, String, String?, String?, [[String: String]], String?)] {
        let key = OwnServer.key(for: URL(string: server)!, chosen: chosen, inVault: vault, places: places)
        check(key == expected, "\(what): \(key ?? "no key")")
    }
}

/// The same, as the server sees it: a decision, the warm-up, and the list of models in the Settings.
@MainActor private func sentKeyChecks() async {
    defer { unsetenv(OwnServer.keyName); unsetenv("HOLO_BASE_URL") }
    let client = HoloClient(apiKey: "hk-test", protocols: [StreamingServer.self])
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StreamingServer.self]
    let session = URLSession(configuration: config)
    for (address, key) in [(nil, "server-key"), ("http://127.0.0.1:8000/v1", "server-key"), ("https://gpu.example.com/v1", nil)] as [(String?, String?)] {
        setenv(OwnServer.keyName, "server-key", 1)
        if let address { setenv("HOLO_BASE_URL", address, 1) } else { unsetenv("HOLO_BASE_URL") }
        // `defaults write io.holodive.agent baseURL …`
        Preferences.baseURL = "http://127.0.0.1:8000/v1"
        HoloClient.reloadServer()
        _ = StreamingServer.asked()
        StreamingServer.replies = [stream(called("answer", "Hello"))]
        do { for try await _ in client.stream(messages: [.user("Hello")], tools: [], options: .init()) {} } catch { check(false, "it answers: \(error)") }
        await client.warmUp(connections: 1)
        let sent = StreamingServer.asked()
        check(
            sent == Array(repeating: "127.0.0.1 \(key ?? "none")", count: 2),
            "a key \(address.map { "for \($0)" } ?? "without an address"), Hover on 127.0.0.1: \(sent)")
        let server = OwnServer.current!
        let listed = await OwnServer.models(at: server, key: OwnServer.key(for: server) ?? "") { try await session.data(for: $0) }
        let shown = StreamingServer.asked()
        check(listed == .models(["my-model"]) && shown == ["127.0.0.1 \(key ?? "")"], "and the Settings ask with the same: \(shown)")
    }
}

/// An error a server sends once its answer has begun counts like the same error as an answer.
@MainActor private func streamErrorChecks(own: Bool) async {
    let client = HoloClient(apiKey: "hk-test", protocols: [StreamingServer.self]), place = own ? "one's own server" : "H"
    /// The calls handed out, then how the response ended.
    func result(_ reply: String) async -> String {
        StreamingServer.replies = [reply]
        var calls: [String] = []
        do {
            for try await event in client.stream(messages: [.user("Hello")], tools: [], options: .init()) {
                if case .toolCall(let call) = event { calls.append(call.name) }
            }
        } catch HoloClient.HoloError.rateLimited(_, let message) {
            calls.append("limit: \(message)")
        } catch HoloClient.HoloError.http(let code, let message) {
            calls.append("\(code): \(message)")
        } catch { calls.append("\(error)") }
        return calls.joined(separator: ", ")
    }
    func error(_ json: String) -> String { #"{"error":\#(json)}"# }
    for (reply, expected) in [
        (stream(thought, error(#"{"code":429,"message":"Slow down"}"#)), "limit: Slow down"),
        (stream(error(#"{"code":"429","message":"Slow down"}"#)), "limit: Slow down"),
        (stream(error(#"{"type":"rate_limit_error","message":"Slow down"}"#)), "limit: Slow down"),
        (stream(thought, error(#"{"code":500,"message":"Internal server error"}"#)), own ? "500: Internal server error" : ""),
        (stream(thought, error(#"{"code":500,"message":"Context size has been exceeded."}"#)), own ? "400: Context size has been exceeded." : ""),
        (stream(error(#"{"code":404,"message":"No such model"}"#)), own ? "404: No such model" : ""),
        (stream(error(#""The prompt is too long""#)), own ? "400: The prompt is too long" : ""),
        // The call is done, or was: the task goes on with it.
        (stream(called("answer", "Hello"), error(#"{"code":500,"message":"Internal server error"}"#)), "answer"),
        (stream(called("answer", "Hello"), error(#"{"code":429,"message":"Slow down"}"#)), "answer"),
    ] {
        let got = await result(reply)
        check(got == expected, "\(place), \(reply.prefix(160)): “\(got)”")
    }
    for nothing in ["{}", #""""#, "false", "null", "[]", #"{"code":null,"message":""}"#] {
        let got = await result(stream(called("answer", "Hello", more: #","error":\#(nothing)"#)))
        check(got == "answer", "\(place): an empty error is none: \(nothing) → “\(got)”")
    }

    // A whole request. Hover asks again: on H the same, on one's own server with less history. Refused again, that one says what is wrong.
    let agent = Agent()
    _ = agent.connect("hk-test", protocols: [StreamingServer.self])
    agent.settings.thinking = "task"
    agent.settings.hedge = false
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
    let refused = stream(thought, error(#"{"code":500,"message":"Context size has been exceeded."}"#))
    for times in own ? [1, 2] : [1] {
        StreamingServer.replies = Array(repeating: refused, count: times) + [stream(called("answer", "Page 7."))]
        agent.messages = conversation(10)
        let outcome = await agent.workLoop("Which folder is 7?", gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: []))
        switch outcome {
        case .answered("Page 7."): check(times == 1, "\(place) answers when it is asked again")
        case .failed(let why): check(times == 2 && why.contains("Context size has been exceeded."), "\(place) says what is wrong: \(why)")
        default: check(false, "\(place), \(times) errors then an answer: \(outcome)")
        }
    }
}

/// A system prompt and `count` requests with their answers.
private func conversation(_ count: Int) -> [Message] {
    [.system("s")] + (0..<count).flatMap { [.user("The user says: which folder is \($0)?"), .assistant("Page \($0).")] }
}

/// The history once the user has spoken after 25 requests.
@MainActor private func spokenHistory() -> (before: Int, kept: Int, mark: Int) {
    var history = conversation(25)
    let before = history.count, gate = Agent.gate(for: "And Friday?", after: &history)
    return (before, history.count, gate.mark)
}

/// One's own server refuses a request. A shorter history is for a request that is too long, and never costs the conversation otherwise.
@MainActor private func refusalChecks() async {
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0), earlier = conversation(10)
    func agent(_ messages: [Message]) -> Agent {
        let agent = Agent()
        _ = agent.connect("hk-test", protocols: [StreamingServer.self])
        agent.settings.thinking = "task"
        agent.messages = messages
        return agent
    }
    func ask(_ agent: Agent, _ replies: [String], gate: Gate? = nil) async -> (outcome: Agent.Outcome, asked: Int) {
        StreamingServer.replies = replies
        _ = StreamingServer.asked()
        let outcome = await agent.workLoop("And Friday?", gen: 0, start: 0, gate: gate, initialFrame: frame, reading: .init(traits: []))
        return (outcome, StreamingServer.asked().count)
    }
    let long = stream(#"{"error":{"code":400,"message":"The prompt is too long"}}"#), answer = stream(called("answer", "Page 7."))
    let unknown = stream(#"{"error":{"code":400,"message":"No model my-model here"}}"#)

    // Another reason: the conversation is whole again, and the user reads that reason.
    let lost = agent(earlier), other = await ask(lost, [unknown, unknown, answer])
    if case .failed(let why) = other.outcome, why.contains("No model my-model here") {} else { check(false, "the reason is said: \(other)") }
    check(other.asked == 2 && Array(lost.messages.prefix(earlier.count)) == earlier, "the conversation is still there: \(lost.messages.count) messages")
    // Nothing to leave out: it is not asked twice.
    let new = await ask(agent(conversation(0)), [unknown, answer])
    if case .failed = new.outcome, new.asked == 1 {} else { check(false, "a first request has no history to shorten: \(new)") }
    // Too long: the shorter one is taken, and stays.
    let shortened = agent(earlier), taken = await ask(shortened, [long, answer])
    if case .answered("Page 7.") = taken.outcome {} else { check(false, "a shorter history is taken: \(taken)") }
    check(shortened.messages.count < 8 && shortened.messages[1].text?.contains("which folder is 9") == true, "and kept: \(shortened.messages.count)")

    // In the middle of a task, first without the extra screenshots, then with its last step only.
    let busy = agent([.system("s")])
    busy.executor.standIn = { _ in }
    busy.pictures = { frame }
    func press(_ key: String) -> String {
        stream(
            #"{"choices":[{"delta":{"content":"\#(String(repeating: "\(key) ", count: 7_500))"}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"\#(key)","function":{"name":"hotkey","arguments":"{\"keys\":[\"\#(key)\"]}"}}]}}]}"#)
    }
    let going = await ask(busy, [press("a"), press("b"), long, long, answer]), calls = busy.messages.flatMap(\.toolCalls).map(\.arguments)
    if case .answered("Page 7.") = going.outcome {} else { check(false, "a long task goes on: \(going.outcome)") }
    check(going.asked == 5 && calls.count == 2 && calls[0].contains(#""b""#), "with its last step: \(going.asked) requests, \(calls)")

    // Refused while the user may still go on. They do: none of their first words stay.
    for takenBack in [true, false] {
        let agent = agent(earlier), gate = Gate(text: "And Friday?", mark: earlier.count)
        agent.gate = gate
        let task = Task { await ask(agent, [long, answer], gate: gate) }
        for _ in 0..<400 where agent.messages.count == earlier.count { try? await Task.sleep(nanoseconds: 5_000_000) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        if takenBack {
            agent.abortSpeculation()
            check(agent.messages == earlier, "words taken back leave the history as it was: \(agent.messages.count) messages for \(earlier.count)")
        } else {
            agent.gate = nil
            gate.resolve(true)
        }
        let spoken = await task.value
        switch spoken.outcome {
        case .aborted: check(takenBack, "not a request after all")
        case .answered("Page 7."): check(!takenBack && agent.messages.count < 8, "asked again once their turn is over: \(agent.messages.count)")
        default: check(false, "spoken, taken back \(takenBack): \(spoken)")
        }
    }
}

/// One's own server also takes its time for the questions asked beside a step: the user is told that it is still working.
@MainActor private func slowReadingChecks() async {
    defer { SimulatedServer.slowCall = nil; _ = SimulatedServer.asked() }
    SimulatedServer.slowCall = (0.4, "reading", #"{"traits":[]}"#)
    let agent = Agent()
    _ = agent.connect("hk-test", protocols: [SimulatedServer.self])
    agent.slowAfter = 0.1
    var told: [String] = []
    agent.onPhase = { if case .delayed(let text) = $0 { told.append(text) } }
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
    let outcome = await agent.workLoop("Which folder is 7?", gen: 0, start: 0, gate: nil, initialFrame: frame) { _ in
        AsyncThrowingStream {
            $0.yield(.toolCall(.init(id: "a", name: "answer", arguments: #"{"content":"Page 7."}"#)))
            $0.finish()
        }
    }
    if case .answered("Page 7.") = outcome {} else { check(false, "the answer waits for the reading: \(outcome)") }
    check(told == [Agent.slowOwnModel], "a long reading of the request says that the server is working: \(told)")
}
