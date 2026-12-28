import Foundation

/// The requests of a task on the user's own server, where reading the prompt is most of the wait.
///
/// What such a server has read serves again only as far as the next request starts the same. The history gets lighter two steps back at
/// every step (`Agent.observing`), so all that follows is read again. A model that cannot go back inside what it has read (Holo 4 in
/// llama.cpp: its state is recurrent) even reads the whole task again. So a request here is the one before, as it was sent, with
/// what came after it. When that makes too many screenshots, it is the history as it stands, once. Holo sees no less for it: the
/// screenshots in between stay whole.
struct SteadyPrompt {
    /// The most H's servers take, where the call goes if a model's own server is down. 0: always the history as it stands.
    var pictures = 5
    private var history: [Message] = []
    private var sent: [Message] = []

    private var offered: [[String: Any]] = []

    /// The tools to send for `now`, those of the app in front. A model reads its tools before everything else: one that leaves
    /// with its app stays (called there, it says which app to open), and a new one comes last.
    mutating func tools(_ now: [[String: Any]]) -> [[String: Any]] {
        func name(_ tool: [String: Any]) -> String? { (tool["function"] as? [String: Any])?["name"] as? String }
        var new = now
        offered = offered.map { old in
            guard let i = new.firstIndex(where: { name($0) == name(old) }) else { return old }
            return new.remove(at: i)
        }
        offered += new
        return offered
    }

    /// What to send for `messages`, the history as it stands with its new observation.
    mutating func next(_ messages: [Message]) -> [Message] {
        sent = following(messages, asides: 0)
        history = messages
        return sent
    }

    /// The last request held more than the history as it stood.
    var extends: Bool { pictures > 0 && sent != history }

    /// The same for a question asked beside the task: the next step still follows the last one.
    func aside(_ messages: [Message]) -> [Message] { following(messages, asides: 1) }

    private func following(_ messages: [Message], asides: Int) -> [Message] {
        guard pictures > 0, let last = history.indices.last, messages.count > last, zip(history[..<last], messages).allSatisfy(Self.same)
        else { return messages }
        let out: [Message]
        if messages.count == history.count {
            out = sent.dropLast() + messages.suffix(1)  // the same step, asked again
        } else if Self.same(history[last], messages[last]) {
            out = sent + messages[(last + 1)...]
        } else {
            return messages
        }
        return out.reduce(0) { $0 + $1.pictures } <= pictures + asides ? out : messages
    }

    /// An observation that got lighter is still the same one. Anything else that changed was changed for a reason.
    private static func same(_ a: Message, _ b: Message) -> Bool {
        a.parts != nil && b.parts != nil ? a.screen === b.screen : a == b
    }
}
