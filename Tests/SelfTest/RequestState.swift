import AppKit
@testable import DiveKit

// MARK: what one request leaves to the next. A voice session makes many, and `Executor.reset` runs once, when it opens.
@MainActor func requestStateChecks() async {
    let size = AXElement(
        ref: AXUIElementCreateSystemWide(), role: "AXPopUpButton", subrole: "", name: "Size", frame: .zero, pid: 1, enabled: true, actions: [])
    /// The end of a request: Hover typed in a page, pasted a secret, clicked, read a list and took notes, and the user pressed a key.
    func afterOne() -> Agent {
        let agent = Agent()
        agent.settings.addressedCheck = false
        agent.settings.accessibility = false
        agent.settings.turnSettle = 0
        let executor = agent.executor
        executor.focus = (100, 300)
        executor.backgroundList = (size, ["S", "M"])
        executor.lastUnread = "Dear Emma"
        executor.confirmedPaste = (4, 1)
        executor.userInterrupted = true
        agent.found = "- Hotel A: 120 €"
        return agent
    }
    /// Two seconds at most.
    func until(_ done: () -> Bool) async { for _ in 0..<400 where !done() { try? await Task.sleep(nanoseconds: 5_000_000) } }
    func isClean(_ e: Executor) -> Bool {
        e.focus == nil && e.backgroundList == nil && e.lastUnread == nil && e.confirmedPaste == nil && !e.userInterrupted
    }

    do {
        let agent = afterOne()
        agent.backgroundApp = BackgroundTarget(pid: -5, name: "Notes", bundleID: "com.apple.Notes")  // it has quit: the request ends there
        var ended = false
        agent.onPhase = { if case .failed = $0 { ended = true } }
        agent.turn("Write Dear Emma in the note", gen: 0)
        await until { ended }
        check(ended && isClean(agent.executor), "a request starts from nothing that the one before it did")
        check(agent.found == nil, "and when it fails, it does not give the notes of the one before it")
    }
    do {
        let agent = afterOne()
        var ran: [String] = [], clean = true
        agent.executor.standIn = { [unowned agent] in
            ran.append($0)
            clean = clean && isClean(agent.executor)
        }
        agent.turn("left left", gen: 0)
        await until { ran.count == 2 }
        check(ran == ["press left", "press left"] && clean, "nor is an instant command stopped by a key pressed before it: \(ran)")
    }
    do {
        let agent = afterOne()
        agent.busy = true
        var kept = false
        agent.executor.standIn = { [unowned agent] _ in kept = agent.executor.userInterrupted }
        agent.turn("left", gen: 0)
        await until { kept }
        check(kept, "during a task, the instant command leaves the task its interruption")
    }

    // A busy model: each request has its own retries.
    do {
        let agent = Agent()
        _ = agent.connect("offline")
        agent.settings.thinking = "off"
        agent.settings.taskEvidence = false  // it asks which app is in front
        let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), displayID: 0)
        var shown: [Agent.Phase] = []
        agent.onPhase = { shown.append($0) }
        /// Asks for something while Holo is busy for `refusals` calls.
        func ask(refusals: Int) async -> (outcome: Agent.Outcome, calls: Int) {
            var calls = 0
            shown = []
            let outcome = await agent.workLoop("Open the green folder", gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { _ in
                calls += 1
                let refused = calls <= refusals
                return AsyncThrowingStream { stream in
                    if !refused { stream.yield(.toolCall(.init(id: "1", name: "answer", arguments: #"{"content": "It is open."}"#))) }
                    stream.finish(throwing: refused ? HoloClient.HoloError.rateLimited(retryAfter: 0, "test") : nil)
                }
            }
            return (outcome, calls)
        }
        let first = await ask(refusals: .max)
        guard case .failed = first.outcome else { return check(false, "a request gives up when Holo stays busy: \(first)") }
        let next = await ask(refusals: 1)
        if case .answered("It is open.") = next.outcome {} else { check(false, "the request after it waits for Holo too: \(next)") }
        check(shown.first == .thinking, "and shows that Hover is at work: \(shown)")
    }

    await failedCommandChecks()
    await takenWordsChecks()
}

/// An instant command that does not go through: the user is told, and Hover listens again.
@MainActor private func failedCommandChecks() async {
    let why = "page down is not on the user's keyboard layout. Use a menu or a button."
    func agent() -> (Agent, () -> (phases: [Agent.Phase], beside: [String], asked: String?)) {
        let agent = Agent()
        agent.settings.addressedCheck = false; agent.settings.accessibility = false; agent.settings.judgeRisky = false
        agent.voiceActive = true
        agent.executor.refusal = { _ in why }
        var phases: [Agent.Phase] = [], beside: [String] = [], asked: String?
        agent.onPhase = { [unowned agent] in
            phases.append($0)
            if case .failed = $0 { asked = agent.askedRequest }
        }
        agent.onAside = { if case .answer(let question, let answer) = $0 { beside.append(question + ": " + answer) } }
        return (agent, { (phases, beside, asked) })
    }
    func until(_ done: () -> Bool) async { for _ in 0..<400 where !done() { try? await Task.sleep(nanoseconds: 5_000_000) } }

    let (spoken, heard) = agent()
    spoken.turn("page down", gen: 0)
    await until { heard().phases.last == .listening }
    check(heard().phases.suffix(2) == [.failed(why), .listening], "a spoken command says why it failed: \(heard().phases)")
    check(heard().asked == "page down" && spoken.askedRequest == nil, "as the end of that request: \(heard())")

    let (working, told) = agent()
    working.busy = true
    working.turn("page down", gen: 0)
    await until { !told().beside.isEmpty }
    check(told().beside == ["page down: " + why], "during a task it is said beside it: \(told().beside)")
    check(told().phases == [.caption("Page down"), .acting("press pagedown")], "and the task goes on: \(told().phases)")

    let (gone, seen) = agent()
    let notes = BackgroundTarget(pid: -5, name: "Notes", bundleID: "com.apple.Notes")
    gone.backgroundApp = notes
    gone.turn("page down", gen: 0)
    await until { seen().phases.last == .listening }
    check(seen().phases.suffix(2) == [.failed(notes.whyUnavailable), .listening], "so is an app that has quit: \(seen().phases)")

    // A yes, but the screen changed meanwhile. The user's own no needs no report.
    let screen = Frame(jpeg: Data(), pixelSize: .zero, bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), displayID: 0)
    for yes in [true, false] {
        let (asking, phases) = agent()
        var window = "Slack"
        asking.settings.voiceReplies = false
        asking.pictures = { screen }
        asking.windowInFront = { window }
        asking.guardrail.focus = { _ in .init(kind: .chat, label: "Message Camille") }
        asking.asks.standIn = { _ in
            window = "Notes"; return yes
        }
        asking.turn("enter", gen: 0)
        await until { phases().phases.last == .listening }
        let failed = phases().phases.contains(.failed(Agent.movedAfterYes))
        check(phases().phases.last == .listening && failed == yes && asking.askedRequest == nil, "answer \(yes): \(phases().phases)")
    }

    let typed = Agent()
    _ = typed.connect("offline")
    typed.executor.refusal = { _ in why }
    let outcome = await typed.workLoop("page down", gen: 0, start: 0, gate: nil)
    if case .failed(why) = outcome {} else { check(false, "a typed command says the same, without the line that was run: \(outcome)") }
}

/// `onTurnTaken` takes the answer, or the question, off the screen: for words that are for Hover, not for talk in the room.
@MainActor private func takenWordsChecks() async {
    guard !HoloClient.isSelfHosted else { return }
    defer { SimulatedServer.tokens = nil; _ = SimulatedServer.asked() }
    let agent = Agent()
    _ = agent.connect("hk-test", protocols: [SimulatedServer.self])
    agent.settings.accessibility = false; agent.settings.asides = true; agent.settings.voiceReplies = false
    agent.settings.addressedCheck = true; agent.settings.wakeWord = false; agent.settings.turnSettle = 0
    agent.voiceActive = true
    agent.backgroundApp = BackgroundTarget(pid: -5, name: "Notes", bundleID: "com.apple.Notes")  // it has quit: a request ends there
    var events: [String] = []
    agent.onTurnTaken = { events.append("taken") }
    agent.onAside = { if case .leftAlone = $0 { events.append("left") } }
    agent.onPhase = {
        switch $0 {
        case .thinking: events.append("thinking")
        case .failed: events.append("failed")
        default: break
        }
    }
    /// Says it, and waits for `end`.
    func say(_ words: String, _ p: [String: Double], until end: String?) async -> [String] {
        events = []
        SimulatedServer.tokens = [Decide.model: p]
        agent.turn(words, gen: 0)
        for _ in 0..<(end == nil ? 10 : 400) where !events.contains(end ?? "") { try? await Task.sleep(nanoseconds: 5_000_000) }
        return events
    }

    var said = await say("put it on the table", ["Yes": 0.05, "No": 0.95], until: "left")
    check(said == ["left"], "talk in the room leaves the answer on screen: \(said)")
    said = await say("shall we eat outside", ["Yes": 0.25, "No": 0.75], until: "left")
    check(said == ["left"], "in doubt, Hover asks: \(said)")
    said = await say("no", [:], until: "taken")
    check(said == ["taken"], "a no to that question takes it away: \(said)")
    said = await say("write it in the note", ["Yes": 0.95, "No": 0.05], until: "failed")
    check(said == ["taken", "thinking", "failed"], "a request takes it away: \(said)")

    agent.busy = true
    said = await say("put it on the table", ["A": 0.98, "B": 0.02], until: "left")
    check(said == ["left"], "during a task too: \(said)")
    said = await say("no, the second one", ["B": 0.98, "A": 0.02], until: "thinking")
    check(said == ["taken", "thinking"], "and a correction: \(said)")
    agent.busy = false

    said = await say("stop", [:], until: "taken")
    check(said == ["taken"], "so does stop: \(said)")

    agent.settings.wakeWord = true
    said = await say("put it on the table", [:], until: nil)
    check(said.isEmpty, "with the wake word, only what begins with it: \(said)")
    agent.executor.standIn = { _ in }
    said = await say("Holo, page down", [:], until: "taken")
    check(said == ["taken"], "a command is for Hover: \(said)")
}
