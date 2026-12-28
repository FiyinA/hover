import Foundation
@testable import DiveKit

/// Stands in for every server: notes the request, then answers `status`, or fails like a lost connection. Nothing leaves this Mac.
final class SimulatedServer: URLProtocol {
    nonisolated(unsafe) static var status: Int?
    /// Another answer from H's European server: a status, or 0 for a lost connection.
    nonisolated(unsafe) static var europe: Int?
    nonisolated(unsafe) private static var hosts: [String] = []
    /// The probability of each first token, by model; any other model needs credits (402).
    nonisolated(unsafe) static var tokens: [String: [String: Double]]?
    /// A streamed tool call, sent only after some seconds.
    nonisolated(unsafe) static var slowCall: (seconds: Double, name: String, arguments: String)?
    private static let lock = NSLock()
    /// An answer with nothing in it, but whole.
    private static let end = Data("data: [DONE]\n\n".utf8)
    /// What this server says to a reasoning effort it does not know, and the efforts it was sent ("-": none given).
    nonisolated(unsafe) static var effortRefusal: (level: String, words: String)?
    nonisolated(unsafe) static var efforts: [String] = []
    /// Refuses, as the template of Mistral does, the user or the assistant twice in a row. What it was sent, by role.
    nonisolated(unsafe) static var strictTurns = false
    nonisolated(unsafe) static var turns: [String] = []
    private static func model(_ request: URLRequest) -> String { field("model", of: request) as? String ?? "" }
    private static func field(_ name: String, of request: URLRequest) -> Any? {
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        return ((try? JSONSerialization.jsonObject(with: stream)) as? [String: Any])?[name]
    }
    /// The servers asked since the last call.
    static func asked() -> [String] {
        lock.withLock {
            defer { hosts = [] }
            return hosts
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private var stopped = false, answered = false
    /// Calls that were dropped before their answer.
    nonisolated(unsafe) static var dropped = 0
    override func stopLoading() {
        stopped = true
        if !answered { Self.dropped += 1 }
    }
    override func startLoading() {
        Self.lock.withLock { Self.hosts.append(request.url!.host!) }
        if let tokens = Self.tokens {
            let p = tokens[Self.model(request)]
            let tops = (p ?? [:]).map { #"{"token":"\#($0.key)","logprob":\#(log($0.value))}"# }.joined(separator: ",")
            let response = HTTPURLResponse(url: request.url!, statusCode: p == nil ? 402 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"choices":[{"logprobs":{"content":[{"top_logprobs":[\#(tops)]}]}}]}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if let call = Self.slowCall {
            let function: [String: Any] = ["name": call.name, "arguments": call.arguments]
            let chunk = ["choices": [["delta": ["tool_calls": [["index": 0, "id": "1", "function": function]]], "finish_reason": "tool_calls"]]]
            let line = String(decoding: try! JSONSerialization.data(withJSONObject: chunk), as: UTF8.self)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            // Answered later, without holding the thread every other simulated call is loaded on.
            let answer = { [weak self] in
                guard let self, !self.stopped else { return }
                self.answered = true
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data("data: \(line)\n\ndata: [DONE]\n\n".utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            #if os(Windows)
                DispatchQueue.global().asyncAfter(deadline: .now() + call.seconds) { answer() }  // calls are loaded on a queue there: no timer fires
            #else
                RunLoop.current.add(Timer(timeInterval: call.seconds, repeats: false) { _ in answer() }, forMode: .common)
            #endif
            return
        }
        if Self.strictTurns {
            let messages = Self.field("messages", of: request) as? [[String: Any]] ?? []
            let speakers = messages.compactMap { $0["tool_calls"] == nil ? $0["role"] as? String : nil }.filter { ["user", "assistant"].contains($0) }
            let refused = speakers.enumerated().contains { $1 != ($0 % 2 == 0 ? "user" : "assistant") }
            Self.lock.withLock { Self.turns.append((refused ? "refused " : "") + messages.map { String(($0["role"] as? String ?? "").prefix(1)) }.joined()) }
            let words = "Jinja Exception: After the optional system message, conversation roles must alternate user and assistant roles"
            let response = HTTPURLResponse(url: request.url!, statusCode: refused ? 500 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: refused ? try! JSONSerialization.data(withJSONObject: ["error": ["message": words]]) : Self.end)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if let refusal = Self.effortRefusal {
            let effort = Self.field("reasoning_effort", of: request) as? String ?? "-", refused = effort == refusal.level
            Self.lock.withLock { Self.efforts.append(effort) }
            let response = HTTPURLResponse(url: request.url!, statusCode: refused ? 400 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: refused ? try! JSONSerialization.data(withJSONObject: ["error": ["message": refusal.words]]) : Self.end)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let special = request.url!.host! == "api.eu.hcompany.ai" ? Self.europe : nil
        guard let status = special ?? Self.status, status != 0 else { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: status == 200 ? Self.end : Data(#"{"error":{"message":"simulated"}}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// A yes to the total of an order counts only once a model says that it is for Hover, or when it names Hover.
@MainActor private func spokenYesChecks(_ client: HoloClient) async {
    defer { SimulatedServer.tokens = nil; _ = SimulatedServer.asked() }
    let spare = "holo4-35b-a3b"
    for (words, models, expected, calls) in [
        ("Yes", [HoloModels.main: 0.9], true, 1), ("Yes", [HoloModels.main: 0.45], false, 1), ("Yes", [spare: 0.9], true, 3), ("Yes", [spare: 0.1], false, 3),
        ("Yes", [:], false, 3), ("Hover, yes", [:], true, 0), ("Oui Hover", [:], true, 0),
    ] as [(String, [String: Double], Bool, Int)] {
        SimulatedServer.tokens = models.mapValues { ["Yes": $0, "No": 1 - $0] }
        _ = SimulatedServer.asked()
        let pool = ModelPool(HoloModels.hosted, limit: 10)
        let meant = await UserAsk.isMeant(words, question: "Place the order?", app: nil, threshold: 0.2, client: client, pool: pool).yes
        let asked = SimulatedServer.asked().count
        check(meant == expected && asked == calls, "“\(words)” with \(models): \(meant), \(asked) calls")
    }
    // Words that are no plain yes or no: Holo reads them, and only a clear yes is one.
    for (p, expected) in [(["A": 0.95, "C": 0.05], true), (["A": 0.8, "C": 0.2], nil), (["B": 0.7, "C": 0.3], false), (["C": 0.9, "A": 0.1], nil)]
        as [([String: Double], Bool?)]
    {
        for model in [HoloModels.main, spare] {
            SimulatedServer.tokens = [model: p]
            let pool = ModelPool(HoloModels.hosted, limit: 10)
            let answer = await UserAsk.understood("that one is fine by me", question: "Send this email?", client: client, pool: pool)
            check(answer == expected, "\(p) from \(model): \(String(describing: answer))")
        }
    }
    SimulatedServer.tokens = [:]
    let nobody = await UserAsk.understood("fine by me", question: "Send?", client: client, pool: ModelPool(HoloModels.hosted, limit: 10))
    check(nobody == nil, "no model answers: no yes")
}

/// Everything goes to the H server that took the key, whatever earlier versions saved. When Europe fails, the US answers; when the US fails, Hover says so.
@MainActor func serverChecks() async {
    let european = "https://api.eu.hcompany.ai/v1", local = "http://127.0.0.1:8000/v1"
    check(
        [european, european + "/", "https://API.EU.hcompany.ai/v1", "https://api.hcompany.ai/v1", "", nil].allSatisfy {
            HoloClient.server($0).absoluteString == HoloClient.defaultBaseURL
        }
            && HoloModels.url(european) == nil, "a saved server of H is ignored: the key decides")
    await serverChoiceChecks()
    check(HoloClient.server(local + "/").absoluteString == local, "a self-hosted server still counts")

    guard !HoloClient.isSelfHosted else { return }
    // What earlier versions saved, for this process only.
    UserDefaults.standard.register(defaults: ["region": "eu", "acceptedRegion": "eu"])
    let client = HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self])
    for (status, said) in [
        (nil, "Can’t reach H’s server. Check your connection and try again."), (503, "H’s server is unavailable right now. Try again in a moment."),
        (403, "This H account doesn’t have access to H Models."), (401, "The H API key was refused."),
    ] as [(Int?, String)] {
        SimulatedServer.status = status
        var message = ""
        do {
            let pool = ModelPool(HoloModels.hosted, limit: 10)
            for try await _ in HedgedCall.stream(client: client, pool: pool, messages: [.user("Hello")], tools: [], options: .init(), hedge: false) {}
        } catch { message = Agent.describe(error) }
        let asked = SimulatedServer.asked()
        check(message == said, "say what happened: \(message)")
        check(asked == HoloModels.hosted.map { _ in "api.hcompany.ai" }, "every model is tried, on the US server only: \(asked)")
        _ = try? await Decide.yes("Ready?", client: client)
        await HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self]).warmUp()
        let others = SimulatedServer.asked()
        check(others.count == 4 && Set(others) == ["api.hcompany.ai"], "so are a yes or no question and the warm-up: \(others)")
    }

    await spokenYesChecks(client)

    // An account that Europe accepted: Europe first, then the US until Europe has had time to recover.
    let saved = Preferences.server
    defer { Preferences.server = saved; SimulatedServer.europe = nil; HServer.leaveEurope(for: 0) }
    Preferences.server = HServer.europe.rawValue
    HServer.leaveEurope(for: 0)
    let european27B = HoloModels.profile(HoloModels.hosted[0])
    check(HServer.current == .europe && !HoloClient.isSelfHosted && !european27B.selfHosted, "H's European server is not a self-hosted one")
    func ask() async -> [String] {
        do { for try await _ in client.stream(messages: [.user("Hello")], tools: [], options: .init()) {} } catch {}
        return SimulatedServer.asked()
    }
    for problem in [0, 503, 401, 403, 404] {
        HServer.leaveEurope(for: 0)
        SimulatedServer.status = 200
        SimulatedServer.europe = problem
        let first = await ask(), second = await ask()
        check(first == ["api.eu.hcompany.ai", "api.hcompany.ai"], "Europe fails (\(problem)): the US answers the same request: \(first)")
        check(second == ["api.hcompany.ai"], "then the US alone, without asking Europe again: \(second)")
        check(!european27B.selfHosted, "a profile made before the change is still H's")
    }
    HServer.leaveEurope(for: 0)
    SimulatedServer.europe = 200
    let back = await ask()
    check(back == ["api.eu.hcompany.ai"], "Europe again once it had time to recover: \(back)")
    SimulatedServer.europe = 429
    let limited = await ask()
    check(limited == ["api.eu.hcompany.ai"] && HServer.current == .europe, "a rate limit is not an outage: \(limited)")
    check(
        HServer.tooSlow(pieces: 11, seconds: 3) && !HServer.tooSlow(pieces: 300, seconds: 3) && !HServer.tooSlow(pieces: 1, seconds: 0.5),
        "a server too slow to work with")
}

/// Europe answers once for a key; no answer decides nothing.
private func serverChoiceChecks() async {
    for (status, expected) in [
        (200, .europe), (401, .us), (403, .us), (404, .us), (429, nil), (503, nil), (nil, nil),
    ] as [(Int?, HServer?)] {
        var asked: [String] = []
        let found = await HServer.probe(key: "hk-test") { request in
            asked.append(request.url!.host!)
            check(request.value(forHTTPHeaderField: "Authorization") == "Bearer hk-test", "the key goes in a header")
            guard let status else { throw URLError(.timedOut) }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        check(found == expected && asked == ["api.eu.hcompany.ai"], "Europe answered \(status ?? 0): \(String(describing: found))")
    }
    let saved = Preferences.server
    Preferences.server = nil
    check(HServer.current == .us, "the US until Europe has accepted the key")
    Preferences.server = saved
}
