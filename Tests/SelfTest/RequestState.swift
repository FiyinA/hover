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
