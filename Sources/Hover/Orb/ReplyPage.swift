import AppKit
import DiveKit

/// An answer as it is written, with its cross. After a typed request it can go on as a conversation: its glyph opens a field
/// under it, what is sent from there joins the page, and the next answer is written below.
final class ReplyPage: DropPage {
    private static let left: CGFloat = 16, top: CGFloat = 12, gap: CGFloat = 10
    /// Around the field, as around the one of the orb. Between the cross, the glyph and the edge.
    private static let pad: CGFloat = 8, edge: CGFloat = 9

    /// What the user said, if it is shown, and the answer to it.
    private struct Exchange {
        var said: SaidWords?
        let answer = AnswerPage()
        var text = ""
        /// Fainter once the conversation has gone on.
        let ink = Spring(1, 0.5, 1)
    }
    private var exchanges = [Exchange()]
    private var last: Int { exchanges.count - 1 }
    private var answer: AnswerPage { exchanges[last].answer }

    let field = RequestField("Reply to Hover")
    /// The user can go on from here with the keyboard.
    var replies = false { didSet { if replies != oldValue { dirty = true } } }
    /// The last word is on screen.
    var onWritten: (() -> Void)?
    /// What a press does, for those who cannot click it.
    var action: (() -> Void)? { didSet { setAccessibilityRole(action == nil ? .group : .button) } }

    private let cross = CloseCross(), glyph = ReplyGlyph()
    private let hint = Spring(0, 0.3, 1)
    private var complete = false, width: CGFloat = 0, dirty = false, told = false
    /// The field is open.
    private(set) var typing = false
    /// Something was sent from here.
    var isTalk: Bool { exchanges.count > 1 }

    init(onClose: @escaping () -> Void, onReply: @escaping () -> Void) {
        super.init(frame: .zero)
        for view in [answer, cross, glyph] as [NSView] { addSubview(view) }
        cross.action = onClose
        glyph.action = onReply
        glyph.alphaValue = 0
        field.placeholder = "Reply to Hover"
        field.layer?.backgroundColor = SaidWords.paper
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: the conversation

    func write(_ text: String, complete: Bool) { exchanges[last].text = text; self.complete = complete; dirty = true }

    /// Starts on the words it answers.
    func begin(with words: String) {
        let said = SaidWords(words, from: nil)
        exchanges[0].said = said
        addSubview(said, positioned: .below, relativeTo: cross)
        dirty = true
    }

    func openField() { typing = true; hurry() }
    func closeField() { typing = false }

    /// The field closes around the words in it: they take their place on the page, and the next answer is awaited below.
    func send(_ words: String) {
        exchanges[last].ink.to = 0.6
        exchanges.append(Exchange(said: SaidWords(words, from: convert(field.bounds, from: field))))
        answer.waits = true
        for view in [exchanges[last].said, answer] as [NSView?] { view.map { addSubview($0, positioned: .below, relativeTo: cross) } }
        typing = false; told = false
        write("", complete: false)
    }

    // MARK: layout

    private var right: CGFloat { replies ? 2 * Self.edge + 2 * CloseCross.side + 4 : 38 }

    override func fit(width: CGFloat, room: CGFloat) -> NSSize {
        let words = width - Self.left - right
        for (i, exchange) in exchanges.enumerated() where width != self.width || dirty && i == last {
            // The first word waits for the drop to be out of the orb.
            exchange.answer.write(exchange.text, complete: i < last || complete, width: words, after: isTalk ? 0 : 0.28)
        }
        if dirty { setAccessibilityLabel(answer.plain) }
        dirty = false; self.width = width

        let said = exchanges.map { $0.said?.fit(width: words) ?? .zero }
        // A conversation keeps its width: the field comes and goes.
        let whole = isTalk || typing ? width : max(64, max(answer.written.width, said[last].width) + Self.left + right)
        // Words that come first are level with the cross.
        var y = exchanges[0].said == nil ? Self.top : Self.top - RequestField.top
        for (i, exchange) in exchanges.enumerated() {
            if let bubble = exchange.said {
                bubble.place = NSRect(origin: NSPoint(x: whole - right - said[i].width, y: y), size: said[i])
                y += said[i].height + Self.gap
            }
            exchange.answer.setFrameOrigin(NSPoint(x: Self.left, y: y))
            y += (i == last ? answer.written.height : exchange.answer.fullHeight) + Self.gap
        }
        cross.setFrameOrigin(NSPoint(x: whole - Self.edge - CloseCross.side, y: cross.frame.minY))
        glyph.setFrameOrigin(NSPoint(x: cross.frame.minX - 4 - CloseCross.side, y: glyph.frame.minY))
        return NSSize(width: whole, height: y - Self.gap + Self.top)
    }
    /// A few lines of an answer, more of a conversation: what it is about stays in sight.
    override var folded: CGFloat? { (isTalk ? 12 : 8) * AnswerPage.line + 2 * Self.top }
    override var showsEnd: Bool { true }
    override var keepsEnd: Bool { isTalk }
    /// Words that come from the field are over the edge until there is room for them.
    override var veil: CGFloat { exchanges[last].said.map { ramp($0.slide.x, 0.8, 1) } ?? 1 }
    override var isDone: Bool { !dirty && answer.isWritten }
    /// The buttons stay on the first line shown, at the right edge of the drop.
    override func scrolled(to y: CGFloat) {
        for button in [cross, glyph] as [NSView] { button.setFrameOrigin(NSPoint(x: button.frame.minX, y: y + Self.top)) }
    }
    override func hurry() { if complete, !dirty { answer.finish() } }

    // MARK: the field

    override var foot: NSView? { field }
    override var footHeight: CGFloat { typing ? RequestField.height + field.extra(width: width - 2 * Self.pad) + Self.pad : 0 }
    override func arrangeFoot(_ place: NSRect) {
        field.frame = NSRect(x: Self.pad, y: place.minY, width: max(0, place.width - 2 * Self.pad), height: max(0, place.height - Self.pad))
        field.isHidden = field.frame.height < 2
        if !field.isHidden { field.arrange(typing: typing) }
    }
    override func footTarget(_ p: NSPoint) -> NSView? {
        guard field.frame.insetBy(dx: -4, dy: -4).contains(p) else { return nil }
        return field.target(NSPoint(x: p.x - field.frame.minX, y: p.y - field.frame.minY), typing: typing)
    }

    // MARK: motion

    override func tick(_ dt: CGFloat) -> Bool {
        var moves = false
        for exchange in exchanges {
            if exchange.answer.tick(dt) { moves = true }
            if Motion.step([exchange.ink] + (exchange.said.map { [$0.slide] } ?? []), dt) { moves = true }
            exchange.answer.alphaValue = exchange.ink.x.clamped(0, 1)
            exchange.said?.arrange()
        }
        hint.to = replies && isDone && !typing ? 1 : 0
        if Motion.step([hint], dt) { moves = true }
        glyph.alphaValue = hint.x.clamped(0, 1)
        if field.tick(dt, typing: typing, open: typing) { moves = true }
        if isDone, !told {
            told = true
            // Not from inside a frame: it may open the field.
            DispatchQueue.main.async { [weak self] in self?.onWritten?() }
        }
        return moves
    }
    override func blink(_ dt: CGFloat) {
        guard typing else { return }
        _ = field.tick(dt, typing: true, open: true)
        field.arrange(typing: true)
    }
    override func target(_ p: NSPoint) -> NSView? {
        if cross.frame.insetBy(dx: -2, dy: -4).contains(p) { return cross }
        return hint.x > 0.5 && glyph.frame.insetBy(dx: -4, dy: -4).contains(p) ? glyph : nil
    }
    override func accessibilityPerformPress() -> Bool { action?(); return action != nil }
}

/// The user's words in the conversation. Sent, they start as the field they were typed in, which closes around them.
private final class SaidWords: NSView {
    static let paper = NSColor(white: 1, alpha: 0.1).cgColor
    private let words: NSAttributedString
    private let from: NSRect?
    let slide: Spring
    /// Where they go, on the page.
    var place = NSRect.zero
    private var inner: CGFloat = 0

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(_ text: String, from: NSRect?) {
        words = NSAttributedString(string: text, attributes: RequestField.ink)
        self.from = from
        slide = Spring(from == nil ? 1 : 0, 0.46, 0.84)
        slide.to = 1
        super.init(frame: from ?? .zero)
        wantsLayer = true
        layer?.backgroundColor = Self.paper
        layer?.cornerRadius = RequestField.height / 2; layer?.cornerCurve = .continuous; layer?.masksToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layerContentsPlacement = .topLeft
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
    }
    required init?(coder: NSCoder) { fatalError() }

    func fit(width: CGFloat) -> NSSize {
        let most = width - 2 * RequestField.left
        let box = words.boundingRect(with: NSSize(width: most, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
        if inner != ceil(box.width) { inner = ceil(box.width); needsDisplay = true }
        let lines = max(1, (box.height / RequestField.line).rounded())
        return NSSize(width: inner + 2 * RequestField.left, height: lines * RequestField.line + 2 * RequestField.top)
    }

    func arrange() {
        let k = slide.x, a = from ?? place
        let now = NSRect(
            x: mix(a.minX, place.minX, k), y: mix(a.minY, place.minY, k), width: max(RequestField.height, mix(a.width, place.width, k)),
            height: max(RequestField.height, mix(a.height, place.height, k)))
        guard frame != now else { return }
        if frame.size != now.size { needsDisplay = true }
        frame = now
    }

    override func draw(_ dirtyRect: NSRect) {
        // One point more: a width that was rounded must not wrap the last word.
        words.draw(
            with: NSRect(x: RequestField.left, y: RequestField.top, width: inner + 1, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
    }
}

/// Goes on from an answer: a small speech bubble beside the cross, as quiet as it.
final class ReplyGlyph: HotView {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: CloseCross.side, height: CloseCross.side))
        describe(Phrases.shown("Reply to Hover"))
        toolTip = Phrases.shown("Reply to Hover") + "  ⌃⌘H"
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        if hot {
            H.paper.withAlphaComponent(0.18).setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
        let middle = NSPoint(x: 10.2, y: 9.7), path = NSBezierPath()
        path.appendArc(withCenter: middle, radius: 4.3, startAngle: 168, endAngle: 102 + 360)
        path.line(to: NSPoint(x: middle.x - 4.3, y: middle.y + 4.3))
        path.close()
        path.lineWidth = 1.4; path.lineJoinStyle = .round
        H.paper.withAlphaComponent(hot ? 1 : 0.5).setStroke()
        path.stroke()
    }
}
