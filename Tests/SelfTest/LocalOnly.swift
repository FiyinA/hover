import Foundation
@testable import DiveKit

/// A model on a laptop takes longer than H's servers to judge a click, to check a result and to read the request. Hover waits for it, as it does
/// for a decision: without a verdict it would ask about every click, and end every task that has a condition.
@MainActor private func slowServerChecks(waits: Bool) async {
    defer {
        SimulatedServer.slowCall = nil
        _ = SimulatedServer.asked()
    }
    let client = HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self])
    let pool = ModelPool(["my-model"], limit: 10), late = 0.4, limit = 0.1, place = waits ? "one's own server" : "H"
    SimulatedServer.slowCall = (late, "assess", #"{"evidence":"The box is ticked.","verdict":"supported"}"#)
    let condition = OutcomeVerifier.Check(kind: .condition, request: "Tick it if it is empty", claim: "click", current: Data([1]))
    let verdict = try? await condition.evaluate(client: client, model: "my-model", timeout: limit).verdict
    check(verdict == (waits ? .supported : .unavailable), "a slow check on \(place): \(String(describing: verdict))")
    SimulatedServer.slowCall = (late, "verdict", #"{"effect":"none"}"#)
    let effect = try? await RiskJudge.judge(client: client, model: "my-model", request: "Open it", action: "click", crop: Data([1]), timeout: limit).effect
    check(effect == (waits ? ActionGate.Effect.none : nil), "a slow judge on \(place): \(String(describing: effect))")
    SimulatedServer.slowCall = (late, "reading", #"{"traits":["answer"]}"#)
    let reading = try? await RequestReading.read("What time is it?", client: client, pool: pool, timeout: limit)
    check(reading == (waits ? RequestReading(traits: [.answer]) : nil), "a slow reading on \(place): \(String(describing: reading))")
    // A stopped task: H's servers may finish the call, the user's own machine has better to do.
    SimulatedServer.slowCall = (late, "answer", "{}")
    SimulatedServer.dropped = 0
    var options = HoloClient.Options()
    (options.model, options.letFinish) = ("my-model", true)
    let stopped = Task { for try await _ in client.stream(messages: [.user("Hello")], tools: [], options: options) {} }
    try? await Task.sleep(nanoseconds: 100_000_000)
    stopped.cancel()
    try? await Task.sleep(nanoseconds: 100_000_000)
    check(SimulatedServer.dropped == (waits ? 1 : 0), "a call of a stopped task on \(place): dropped \(SimulatedServer.dropped)")
}

/// The user's own server: Hover never calls H, and with a server on this Mac nothing Hover sends leaves it.
@MainActor func localOnlyChecks() async {
    for (typed, expected) in [
        ("localhost:1234", "http://localhost:1234/v1"), ("http://0.0.0.0:8000/v1/", "http://127.0.0.1:8000/v1"),
        (" http://127.0.0.1:8080/v1/chat/completions ", "http://127.0.0.1:8080/v1"), ("https://gpu.example.com/llm/v1", "https://gpu.example.com/llm/v1"),
        ("", nil), ("my server", nil), ("ftp://localhost/v1", nil), ("http://me:secret@localhost/v1", nil), ("https://api.hcompany.ai/v1", nil),
        ("api.eu.hcompany.ai", nil),
    ] as [(String, String?)] {
        let url = OwnServer.address(typed)?.absoluteString
        check(url == expected, "“\(typed)” is \(url ?? "no address")")
    }
    for (address, here) in [
        ("http://127.0.0.1:8000/v1", true), ("http://127.8.9.1/v1", true), ("http://localhost:1/v1", true),
        ("http://LOCALHOST/v1", true), ("http://[::1]:8000/v1", true),
        ("http://127.0.0.1.example.com/v1", false), ("http://localhost.example.com/v1", false), ("http://192.168.1.20/v1", false),
        ("http://mac.local/v1", false), ("http://128.0.0.1/v1", false), ("http://[fe80::1]/v1", false),
    ] { check(LocalOnly.isLoopback(URL(string: address)!) == here, "\(address) \(here ? "is" : "is not") this Mac") }
    everyConnectionAsks()
    await firstConnectionChecks()

    guard !HoloClient.isSelfHosted else { return }
    await slowServerChecks(waits: false)
    await refusedRequestChecks(own: false)
    check(!LocalOnly.on && LocalOnly.allows(URL(string: HoloClient.defaultBaseURL)), "with H, everything works as before")
    let saved = (Preferences.model, Preferences.speechEngine)
    URLProtocol.registerClass(SimulatedServer.self)  // for the calls of the shared session
    defer {
        URLProtocol.unregisterClass(SimulatedServer.self)
        SimulatedServer.status = nil
        OwnServer.leave()
        Preferences.model = saved.0
        Preferences.speechEngine = saved.1
        check(!HoloClient.isSelfHosted && !LocalOnly.on, "back to H")
    }
    let client = HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self])
    func said(_ model: String) async -> String {
        do {
            let pool = ModelPool.standard(primary: model, fallback: "holo4-27b")
            for try await event in HedgedCall.stream(client: client, pool: pool, messages: [.user("Hello")], tools: [], options: .init()) {
                if case .fellBack = event { check(false, "never falls back to H") }
            }
            return "answered"
        } catch { return Agent.describe(error) }
    }
    for (server, host) in [("http://127.0.0.1:8000/v1", "127.0.0.1"), ("https://gpu.example.com/v1", "gpu.example.com")] {
        // A model of H's by name, too: it is the user's server that has it.
        for model in ["my-model", HoloModels.main] {
            check(OwnServer.use(URL(string: server)!, key: "", model: model) && Preferences.model == model, "the server and its model are kept")
            for (status, expected) in [
                (nil, "does not answer"), (500, "has a problem: simulated"), (503, "Wait a moment"), (404, "answered 404: simulated"),
                (401, "refused the key"), (200, "answered"),
            ] as [(Int?, String)] {
                SimulatedServer.status = status
                _ = SimulatedServer.asked()
                // Twice: a server that failed is asked again, not replaced.
                let first = await said(model), second = await said(model)
                let asked = SimulatedServer.asked()
                check(first.contains(expected) && first == second, "\(host), \(status ?? 0): “\(first)”")
                check(asked == [host, host], "\(host), \(status ?? 0): only the user's server is asked: \(asked)")
                check(status == 200 || status == 404 || Phrases.inFrench(first) != first, "said in French too: \(first)")
            }
            SimulatedServer.status = 200
            await HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self]).warmUp()
            _ = try? await Decide.yes("Ready?", client: client)
            _ = await HServer.choose(key: "hk-test")
            let around = Set(SimulatedServer.asked())
            check(around == [host], "nor is H for the warm-up, a judgment or its choice of server: \(around)")
        }
    }

    OwnServer.use(URL(string: "http://127.0.0.1:8000/v1")!, key: "", model: "my-model")
    await slowServerChecks(waits: true)
    await refusedRequestChecks(own: true)
    await effortChecks(client)
    await turnChecks(client)
    check(LocalOnly.on && !LocalOnly.allows(URL(string: "https://api.elevenlabs.io")) && !LocalOnly.allows(nil), "a server on this Mac closes the rest")
    _ = SimulatedServer.asked()
    for item in Vault.items { if case .unreachable = await Vault.check(item.id, value: "k") {} else { check(false, "\(item.title) is not asked") } }
    await client.ramp(HoloClient.hEndpoint)
    check(SimulatedServer.asked().isEmpty, "no key is checked, nothing warms up")
    for engine in ["elevenlabs", "gradium", nil] as [String?] {
        Preferences.speechEngine = engine
        check(CloudSpeech.engine == "local" && CloudSpeech.session() == nil && !CloudSpeech.available, "\(engine ?? "default") voice: on this Mac")
    }
    check(ScribeSession(auth: .key("k")).isDead && GradiumSession(key: "k").isDead, "a cloud voice does not even connect")
    UserDefaults.standard.register(defaults: ["whisperURL": "https://gpu.example.com/v1"])
    Preferences.speechEngine = "whisper-gpu"
    check(WhisperGPU.remote == nil, "nor a Whisper that runs elsewhere")
    UserDefaults.standard.register(defaults: ["whisperURL": "http://127.0.0.1:18004/v1"])
    check(WhisperGPU.remote != nil, "a Whisper on this Mac stays")
    let voice = (Preferences.voiceURL, Preferences.voiceModel)
    defer { (Preferences.voiceURL, Preferences.voiceModel) = voice }
    (Preferences.speechEngine, Preferences.voiceURL, Preferences.voiceModel) = ("other", "https://stt.example.com/v1", "w")
    check(VoiceServer.current == nil && VoiceServer.connected("other") != nil && !FinalWords.remote, "nor a speech server that runs elsewhere")
    Preferences.voiceURL = "http://127.0.0.1:9000/v1"
    check(VoiceServer.current != nil && CloudSpeech.engine == "other" && FinalWords.knows("ja"), "a speech server on this Mac stays")
    Preferences.speechEngine = "mistral"
    check(CloudSpeech.engine == "local", "Mistral is off")
    for (what, call) in [
        ("an address", { _ = try await WebFetch.get("https://example.com") }), ("the sign-in", { try await HSignIn.connect {} }),
    ] as [(String, () async throws -> Void)] {
        do { try await call(); check(false, "\(what) is refused") } catch { check(error is LocalOnly.Refused, "\(what) is refused: \(error)") }
    }
    #if os(Windows)
        do { _ = try await Release.fetch(Release.feed, most: 1, asked: false); check(false, "an update is refused") } catch {
            check(error is LocalOnly.Refused, "an update is refused: \(error)")
        }
    #endif
    check(SimulatedServer.asked().isEmpty, "nothing was asked")
}

/// What the user reads when they connect their server, from what it answered.
private func firstConnectionChecks() async {
    func connect(_ answer: Result<(Int, String), URLError>, key: String = "") async -> OwnServer.Answer {
        await OwnServer.models(at: URL(string: "https://gpu.local/v1")!, key: key) { request in
            let (status, body) = try answer.get()
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }
    for (code, expected) in [
        (.cannotConnectToHost, "No server answers at this address. Is it running?"), (.appTransportSecurityRequiresSecureConnection, OwnServer.blockedHTTP),
        (.serverCertificateUntrusted, OwnServer.untrusted), (.serverCertificateHasBadDate, OwnServer.untrusted), (.secureConnectionFailed, OwnServer.notSecure),
    ] as [(URLError.Code, String)] {
        let answer = await connect(.failure(URLError(code)))
        check(answer == .failed(expected), "error \(code.rawValue): \(answer)")
    }
    for (key, expected) in [("", "The server asks for a key."), ("k", "The server refused the key.")] {
        let answer = await connect(.success((401, "")), key: key)
        check(answer == .failed(expected), "refused with the key “\(key)”: \(answer)")
    }
    for (models, expected) in [
        (["text-embedding-nomic-embed-text-v1.5", "qwen3-vl-30b"], "qwen3-vl-30b"), (["qwen3-vl-30b", "Hcompany/Holo4-27B"], "Hcompany/Holo4-27B"),
        (["nomic-embed-text:latest"], "nomic-embed-text:latest"), ([], nil),
    ] as [([String], String?)] {
        let first = OwnServer.preferred(among: models)
        check(first == expected, "of \(models), Hover starts with \(first ?? "none")")
    }
    check(
        [OwnServer.blockedHTTP, OwnServer.untrusted, OwnServer.notSecure].allSatisfy { Phrases.inFrench($0) != $0 },
        "why nothing was sent is said in French too")
}

/// The user's own server refuses a request that is too long for it: asked once more with less, then said. H's servers have room.
@MainActor private func refusedRequestChecks(own: Bool) async {
    let long = "request (33012 tokens) exceeds the available context size (32768 tokens), try increasing it"
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
    for refusals in 0...2 {
        let agent = Agent()
        _ = agent.connect("offline")
        /// How many observations each call held, and whether earlier requests were cut to a line each.
        var asked: [(screens: Int, cut: Bool)] = []
        func ask(_ request: String, refusals: Int, _ answer: String) async -> Agent.Outcome {
            asked = []
            return await agent.workLoop(request, gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { history in
                asked.append((history.filter { $0.parts != nil }.count, history.contains { $0.text?.hasPrefix(HistoryRecord.requestsHeader) == true }))
                let refused = asked.count <= refusals
                return AsyncThrowingStream { stream in
                    if !refused { stream.yield(.toolCall(.init(id: "a", name: "answer", arguments: #"{"content": "\#(answer)"}"#))) }
                    stream.finish(throwing: refused ? HoloClient.HoloError.http(400, long) : nil)
                }
            }
        }
        for i in 1...2 { _ = await ask("Which page is \(i)?", refusals: 0, "Page \(i).") }
        let outcome = await ask("Which folder is this?", refusals: refusals, "Invoices.")
        let expected = own && refusals > 0 ? [3, 1] : [3], place = own ? "one's own server" : "H"
        check(asked.map(\.screens) == expected && asked.map(\.cut) == expected.map { $0 == 1 }, "refused \(refusals) times by \(place): \(asked)")
        switch outcome {
        case .answered("Invoices."): check(refusals < expected.count, "answered after \(refusals)")
        case .failed(let said): check(refusals >= expected.count && said.contains("33012 tokens"), "its own words: \(said)")
        default: check(false, "\(outcome)")
        }
    }
}

/// A server whose template wants the user and the assistant in turns (Mistral) gets them so, from the request after the one it refused.
private func turnChecks(_ client: HoloClient) async {
    SimulatedServer.strictTurns = true
    defer { (SimulatedServer.strictTurns, SimulatedServer.turns) = (false, []); _ = SimulatedServer.asked() }
    var task: [Message] = [.system("You are Hover."), .user("The user says: open the CV"), Agent.observation(Data([1]), context: "a")]
    var sent: [String] = []
    for step in 1...2 {
        do { for try await _ in client.stream(messages: task, tools: [], options: ThinkingDecision.routine.options(model: "ministral")) {} } catch {
            check(false, "step \(step) is answered: \(error)")
        }
        sent = SimulatedServer.turns
        let call = HoloClient.ToolCall(id: "\(step)", name: "click", arguments: "{}")
        Agent.appendRound(to: &task, content: "", calls: [call], outputs: ["OK"])
        task.append(Agent.observation(Data([2]), context: "b"))
    }
    check(sent == ["refused suu", "su", "suatau"], "what the server was sent: \(sent)")
    let turns = HoloClient.inTurns(task.map(\.json)), first = turns[1]["content"] as? [[String: Any]] ?? []
    check(first.first?["text"] as? String == "The user says: open the CV" && first.count == 4, "the request and its first screen are one message: \(first)")
    check((HoloClient.inTurns(turns) as NSArray).isEqual(to: turns), "a history already in turns stays as it is")
    let next = HoloClient.inTurns((task + [.assistant("Done."), .user("The user says: and now?"), .user("Look.")]).map(\.json))
    check((Array(next.prefix(turns.count)) as NSArray).isEqual(to: turns), "a longer history begins like the shorter one, so the server keeps what it read")
    check(next.count == turns.count + 2, "two messages in a row become one: \(next.count - turns.count)")
}

/// The user's own server is told how long to think, or not to. One that refuses the level is asked again without it, once.
private func effortChecks(_ client: HoloClient) async {
    defer { (SimulatedServer.effortRefusal, SimulatedServer.efforts) = (nil, []); _ = SimulatedServer.asked() }
    for (model, level, words, expected) in [
        ("gemma", "medium", "reasoning_effort \"medium\" is not supported by the chat template, supported levels: high", ["none", "medium", "-", "none", "-"]),
        (
            "old-vllm", "none", "[{'loc': ('body', 'reasoning_effort'), 'msg': \"Input should be 'low', 'medium' or 'high'\"}]",
            ["none", "-", "medium", "-", "medium"]
        ),
        ("ollama-plain", "medium", "\"ollama-plain\" does not support thinking", ["none", "medium", "-", "none", "-"]),
        ("no-Thinking", "medium", "model no-Thinking is not loaded", ["none", "medium", "none", "medium"]),
    ] {
        (SimulatedServer.effortRefusal, SimulatedServer.efforts) = ((level, words), [])
        for thinking in [false, true, false, true] {
            let options = (thinking ? ThinkingDecision.forced : .routine).options(model: model)
            do { for try await _ in client.stream(messages: [.user("Hello")], tools: [], options: options) {} } catch {
                check(model == "no-Thinking" && thinking, "\(model) answers without the level: \(error)")
            }
        }
        check(SimulatedServer.efforts == expected, "\(model) was sent \(SimulatedServer.efforts)")
    }
}

/// Any file that can open a connection asks `LocalOnly`, or is listed here with why it need not.
private func everyConnectionAsks() {
    let exempt = [
        "ParakeetDownload.swift": "a download the user starts",
        "Decide.swift": "refuses any server but H's",
        "HServer.swift": "refuses while Hover is not on H",
        "SignInCallback.swift": "listens on this Mac, for the sign-in",
        "Permissions.swift": "runs tccutil", "UninstallHover.swift": "runs tccutil", "SetupModel.swift": "opens Hover again",
        "ToolSandbox.swift": "a sandbox without network", "AppScript.swift": "drives an app of the user's",
    ]
    let root = URL(fileURLWithPath: #filePath).absoluteURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var found = 0
    for folder in ["Sources/DiveKit", "Sources/Hover"] {
        for case let file as URL in FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)!
        where file.pathExtension == "swift" {
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                text.range(of: #"URLSession\b|\bNW[A-Z]\w+\(|\bProcess\(\)|SPUStandardUpdaterController\(|\bCFStream|\bsocket\("#, options: .regularExpression)
                    != nil
            else { continue }
            found += 1
            check(text.contains("LocalOnly.") || exempt[file.lastPathComponent] != nil, "\(file.lastPathComponent) goes online without asking LocalOnly")
        }
    }
    check(found > 10, "the sources were read: \(found)")
}
