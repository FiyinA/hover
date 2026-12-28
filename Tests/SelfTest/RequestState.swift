import AppKit
@testable import DiveKit

// MARK: what one request leaves to the next. A voice session makes many, and `Executor.reset` runs once, when it opens.
@MainActor func requestStateChecks() async {
    let size = AXElement(
        ref: AXUIElementCreateSystemWide(), role: "AXPopUpButton", subrole: "", name: "Size", frame: .zero, pid: 1, enabled: true, actions: [])
    /// The end of a request: Hover typed in a page, pasted a secret, clicked and read a list, and the user pressed a key.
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
}
