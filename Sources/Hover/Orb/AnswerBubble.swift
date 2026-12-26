import AppKit
import DiveKit

/// The answer to the current question, in a drop under the orb. It is written word by word and folds back once there was time
/// to read it; the orb keeps it in its list. The pointer unfolds it, its cross closes it. After a typed request the user can go on
/// under it: the drop then stays, with what was said before.
@MainActor final class AnswerBubble {
    /// The user closed it.
    var onClose: (() -> Void)?
    /// The last word of a final reply is on screen.
    var onWritten: (() -> Void)?
    /// The last request came from the keyboard, not from the voice.
    private var typed = true

    private let orb: StatusOrb
    private var shown: (drop: Drop, page: ReplyPage)?
    private var text = ""
    private var final = false
    /// The reply being written when the user closed it: the rest of it stays closed.
    private var closed: String?
    /// What a click on it does. A bubble that offers something gives way to any other.
    private var action: (() -> Void)?
    /// It answers a question asked beside a running task: the task's own progress leaves it up.
    private(set) var aside = false
    /// It waits for the user, not for its time.
    private var stays = false
    /// The words sent from it, until their answer is there. They come back above it if the bubble had to go meanwhile.
    private var asked: String?

    var isPreviewing: Bool { shown != nil && !final && !text.isEmpty }
    var isFree: Bool { shown == nil || action != nil }
    /// It shows what the user sent from it, and its answer is still to come.
    var awaits: Bool { shown != nil && asked != nil && !aside }
    /// The conversation went on in it.
    var isTalk: Bool { shown?.page.isTalk == true }

    init(under orb: StatusOrb) { self.orb = orb }

    /// The parser supplies cumulative prefixes, so a partial escape can be skipped, and finishing never starts the same
    /// sentence a second time. `stays`: a question, until the user answers.
    func update(_ answer: String, final: Bool, aside: Bool = false, stays: Bool = false, action: (() -> Void)? = nil) {
        let reply = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { if awaits, !final { page?.write("", complete: false) } else { dismiss() }; return }
        if let closed {
            let same = reply.utf8.starts(with: closed.utf8)
            self.closed = same && !final ? closed : nil
            if same { return }
        }
        if awaits, aside { stepAside() } else if !awaits, self.final || self.aside != aside || !reply.utf8.starts(with: text.utf8) { leave() }
        text = reply
        self.final = final
        self.aside = aside
        self.stays = stays
        self.action = action
        let (drop, page) = shown ?? open()
        page.replies = typed && !aside && action == nil
        page.write(reply, complete: final)
        page.action = action == nil ? nil : { [weak self] in self?.press() }
        if final, !aside { asked = nil }
        drop.life = final && !stays && !page.typing ? min(30, 4.5 + CGFloat(reply.count) / 20) : nil
        drop.refresh()
    }

    private var page: ReplyPage? { shown?.page }

    private func open() -> (drop: Drop, page: ReplyPage) {
        let page = ReplyPage(
            onClose: { [weak self] in
                self?.close()
                self?.onClose?()
            }, onReply: { [weak self] in self?.openField(takingKeyboard: true) })
        page.onWritten = { [weak self, weak page] in
            guard let self, self.shown?.page === page, !self.aside else { return }
            self.onWritten?()
        }
        if let asked, !aside { page.begin(with: asked) }
        let drop = orb.hang(page)
        drop.onClick = { [weak self] in self?.press() }
        drop.onEnd = { [weak self] in self?.close() }
        page.field.onSubmit = { [weak self] in self?.send($0) }
        page.field.onCancel = { [weak self] in self?.closeField() }
        page.field.onChange = { [weak drop] in drop?.refresh() }
        page.field.onClick = { [weak self] _ in self?.openField(takingKeyboard: true) }
        page.field.onDrag = { [weak orb] in orb?.drag(by: $0, ended: $1) }
        page.field.onMenu = { [weak orb] in orb?.onMenu?() }
        shown = (drop, page)
        return (drop, page)
    }

    private func press() {
        guard let action else { return }
        dismiss()
        action()
    }

    private func close() {
        // Before the first word, it only gets out of the way: the answer still comes.
        let rest = final || text.isEmpty ? nil : text
        dismiss()
        closed = rest
    }

    func dismiss() {
        asked = nil
        leave()
    }

    private func leave() {
        closed = nil
        if shown?.page.typing == true { orb.takeBack() }
        shown?.drop.close()
        shown = nil
        text = ""
        final = false
        aside = false
        stays = false
        action = nil
    }

    // MARK: the conversation

    /// Opens the field under the answer. False when the user cannot go on from it.
    @discardableResult func openField(takingKeyboard: Bool) -> Bool {
        guard let (drop, page) = shown, final, page.replies else { return false }
        page.openField()
        drop.life = nil
        orb.lend(page.field, takingKeyboard: takingKeyboard) { [weak self, weak page] in
            guard let self, let page, self.shown?.page === page else { return }
            // Words not sent yet stay where they are, unless the orb's own field opened.
            if page.field.isEmpty || self.orb.typing { self.closeField() }
        }
        drop.refresh()
        return true
    }

    func closeField() {
        guard let (drop, page) = shown, page.typing else { return }
        page.closeField()
        orb.takeBack()
        // It was read already.
        drop.life = stays ? nil : 4.5
        drop.refresh()
    }

    /// ⌃⌘H: opens the field, or gives the keyboard back. False: no answer here to go on from.
    func toggleField() -> Bool {
        guard !orb.typing, let page else { return false }
        guard page.typing, orb.hasKeys else { return openField(takingKeyboard: true) }
        closeField()
        return true
    }

    private func send(_ words: String) {
        guard let (drop, page) = shown else { return }
        page.send(words)
        drop.life = nil
        drop.takeFoot()
        text = ""; final = false; stays = false
        asked = words
        orb.submit(words)
    }

    // MARK: the task

    /// A request typed here or in the orb's field.
    func wasTyped() {
        typed = true
        if !awaits { asked = nil }
    }
    /// The user spoke: what follows is said, not typed.
    func wasSpoken() {
        dismiss()
        typed = false
    }

    /// The task moved on: its own answer goes, one given beside it stays for its reading time. What was sent from here stays with
    /// its conversation, until Hover's hand needs the screen.
    func taskMoved(acts: Bool = false) {
        guard shown != nil, !aside else { return }
        guard awaits else { return dismiss() }
        if acts { return stepAside() }
        guard !text.isEmpty else { return }
        text = ""
        page?.write("", complete: false)
    }

    /// It goes, and comes back with the answer.
    func stepAside() { if awaits { leave() } else { dismiss() } }

    /// The task is over without an answer.
    func taskEnded() { if aside { asked = nil } else { dismiss() } }
}
