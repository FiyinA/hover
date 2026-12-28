import Foundation
@testable import DiveKit

/// Waits for what happens on its own, ten seconds at most.
@MainActor func soon(_ what: String, line: Int = #line, _ done: () -> Bool) async {
    for _ in 0..<2000 where !done() { try? await Task.sleep(nanoseconds: 5_000_000) }
    check(done(), "in time: \(what)", line: line)
}

/// An agent whose tasks are a self-test's: no screen, no microphone, no model.
@MainActor func quietAgent() -> Agent {
    let agent = Agent()
    agent.withoutPointer = { _ in nil }
    agent.settings.asides = false  // the word rules sort what is said during a task
    agent.settings.voiceReplies = false
    agent.settings.hybridControls = false
    agent.settings.judgeRisky = false
    agent.settings.taskEvidence = false  // it asks which app is in front
    return agent
}

/// The user's words, typed or in a voice session.
@MainActor func say(_ words: String, to agent: Agent, spoken: Bool) async {
    if spoken, !agent.voiceActive {
        agent.startVoice()
        await soon("the voice session is open") { agent.voiceActive }
    }
    agent.steer(words)
}

// MARK: words said as a task ends, or beside it
@MainActor func lateWordsChecks() async {
    for spoken in [false, true] {
        let how = spoken ? "spoken" : "typed"
        for outcome in [Agent.Outcome.answered("Is it the first one?"), .failed("Paul’s mail is not there.")] {
            let agent = quietAgent()
            var asked: [String] = []
            agent.standIn = { [unowned agent] request, _ in
                asked.append(request)
                guard asked.count == 1 else { return .answered("It is the second one.") }
                agent.steer("no, the second one")
                check(asked.count == 1, "the task under way goes on")
                return outcome
            }
            await say("Which mail did Paul send?", to: agent, spoken: spoken)
            await soon("late words are followed, \(how)") { asked.count == 2 && !agent.busy }
            check(asked.last == "no, the second one", "they are a request of their own, \(how): \(asked)")
            await say("Which mail did Emma send?", to: agent, spoken: spoken)
            await soon("the next request, \(how)") { asked.count == 3 && !agent.busy }
            check(asked.last == "Which mail did Emma send?", "and are not said again: \(asked)")
            agent.stop(nil)
        }
        // A stop forgets them.
        let agent = quietAgent()
        var asked: [String] = []
        agent.standIn = { [unowned agent] request, _ in
            asked.append(request)
            agent.steer("no, the second one")
            agent.stop("Stopped")
            return .answered("It is the first one.")
        }
        await say("Which mail did Paul send?", to: agent, spoken: spoken)
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(asked.count == 1 && !agent.running, "after a stop, nothing follows, \(how): \(asked)")
    }
    await openingVoiceChecks()
    guard !HoloClient.isSelfHosted else { return }
    await lateVerdictChecks()
    await lateAsideChecks()
}

/// ⌃H twice quickly: the second press takes the first one back.
@MainActor private func openingVoiceChecks() async {
    let agent = quietAgent()
    agent.standIn = { _, _ in .aborted }
    check(!agent.voiceOpening, "nothing is opening at first")
    agent.startVoice()
    check(agent.voiceOpening && !agent.voiceActive, "the voice is opening: a second press can take it back")
    agent.stop(nil)
    check(!agent.voiceOpening, "taken back")
    try? await Task.sleep(nanoseconds: 50_000_000)
    check(!agent.voiceActive && !agent.running, "and it does not open after all")
    agent.startVoice()
    await soon("the voice session is open") { agent.voiceActive }
    check(!agent.voiceOpening, "once open, it is no longer opening")
    agent.stop(nil)
    check(!agent.voiceActive && !agent.voiceOpening, "closed")
    agent.start("Which mail did Paul send?")
    check(!agent.voiceOpening, "a typed task opens no microphone")
    agent.stop(nil)
    try? await Task.sleep(nanoseconds: 50_000_000)
    check(!agent.running, "a task stopped before it began does not begin")
}

/// Holo says what the words are once the task is over.
@MainActor private func lateVerdictChecks() async {
    defer { SimulatedServer.tokens = nil; _ = SimulatedServer.asked() }
    let front = "Which mail did Paul send?", behind = "In the background, find the mail Paul sent"
    for (first, letter, words, follows) in [
        (front, "B", "no, the second one", true), (behind, "B", "no, the second one", false), (behind, "C", "how far are you?", false),
        (behind, "D", "Open Mail", true),
    ] {
        SimulatedServer.tokens = [Decide.model: [letter: 0.98, "A": 0.02]]
        let agent = quietAgent()
        agent.settings.asides = true
        _ = agent.connect("hk-test", protocols: [SimulatedServer.self])
        var asked: [String] = []
        agent.standIn = { [unowned agent] request, _ in
            asked.append(request)
            if asked.count == 1 { agent.steer(words) }
            return .failed("It is not there.")
        }
        agent.start(first)
        if follows { await soon("“\(words)” after “\(first)”") { asked.count == 2 } }
        try? await Task.sleep(nanoseconds: 200_000_000)
        check(asked == (follows ? [first, words] : [first]), "words about a background task never start one in front: \(asked)")
        agent.stop(nil)
    }
}

/// Says that the words are a question, then answers it once told to.
private final class AsideServer: URLProtocol {
    nonisolated(unsafe) static var answers = false
    nonisolated(unsafe) static var asked = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private var stopped = false
    override func stopLoading() { stopped = true }
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { body.append(contentsOf: buffer[..<n]) }
        }
        let said = String(decoding: body, as: UTF8.self)
        guard said.contains("Camille") else { return send("{}") }  // what warms the connection up
        if said.contains("top_logprobs") {
            return send(#"{"choices":[{"logprobs":{"content":[{"top_logprobs":[{"token":"C","logprob":-0.01}]}]}}]}"#)
        }
        Self.asked = true
        // From the thread it is loaded on, the only one a protocol may answer from.
        let thursday = "data: " + #"{"choices":[{"delta":{"content":"Thursday at 3 pm."},"finish_reason":"stop"}]}"# + "\n\ndata: [DONE]\n\n"
        #if os(Windows)
            // Calls are loaded on a queue there: no timer fires, and any thread may answer.
            DispatchQueue.global().async { [weak self] in
                while let self, !self.stopped {
                    if Self.answers { return self.send(thursday) }
                    Thread.sleep(forTimeInterval: 0.005)
                }
            }
        #else
            let late = Timer(timeInterval: 0.005, repeats: true) { [weak self] timer in
                guard let self, !self.stopped else { return timer.invalidate() }
                guard Self.answers else { return }
                timer.invalidate()
                send(thursday)
            }
            RunLoop.current.add(late, forMode: .common)
        #endif
    }
    private func send(_ text: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// A question asked beside a typed task, answered after the task.
@MainActor private func lateAsideChecks() async {
    for forgotten in [false, true] {
        AsideServer.answers = false; AsideServer.asked = false
        let agent = quietAgent()
        agent.settings.asides = true
        _ = agent.connect("hk-test", protocols: [AsideServer.self])
        var before: [Message]?, answer: String?
        agent.onAside = { if case .answer(_, let text) = $0 { answer = text } }
        agent.standIn = { [unowned agent] request, messages in
            if request != "Open the budget" { before = messages; return .answered("Moved.") }
            agent.steer("When is the meeting with Camille?")
            await soon("the question is asked beside the task") { AsideServer.asked }
            return .answered("")
        }
        agent.start("Open the budget")
        await soon("the task ends") { AsideServer.asked && !agent.running }
        if forgotten { agent.start("Forget everything") }
        AsideServer.answers = true
        if forgotten { try? await Task.sleep(nanoseconds: 300_000_000) } else { await soon("the answer") { answer != nil } }
        check((answer == nil) == forgotten, "an answer for a forgotten conversation is not shown")
        agent.start("Move it to Friday")
        await soon("the next request") { before != nil }
        let told = String(describing: before ?? [])
        check(
            told.contains("When is the meeting with Camille?") == !forgotten && told.contains("Thursday at 3 pm.") == !forgotten,
            forgotten ? "nor kept" : "what was answered beside a task is known to the next request")
        agent.stop(nil)
    }
}
