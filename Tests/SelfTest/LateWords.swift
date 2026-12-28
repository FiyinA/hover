import Foundation
@testable import DiveKit

/// Waits for what happens on its own, two seconds at most.
@MainActor func soon(_ what: String, line: Int = #line, _ done: () -> Bool) async {
    for _ in 0..<400 where !done() { try? await Task.sleep(nanoseconds: 5_000_000) }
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
