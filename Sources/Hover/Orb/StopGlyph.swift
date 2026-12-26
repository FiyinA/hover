import AppKit
import DiveKit

/// Stops the task: a white square on a disc, at the end of the orb's first line while a task runs.
final class StopGlyph: HotView {
    static let side: CGFloat = 28
    var pixels = false { didSet { if pixels != oldValue { needsDisplay = true } } }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        describe(Phrases.shown("Stop the task"))
        toolTip = Phrases.shown("Stop the task")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let plate = NSColor(white: 1, alpha: pressed ? 0.34 : hot ? 0.26 : 0.14), ink = H.paper.withAlphaComponent(hot ? 1 : 0.85)
        plate.setFill()
        if pixels, let c = NSGraphicsContext.current?.cgContext {
            c.setShouldAntialias(false)
            c.translateBy(x: bounds.midX, y: bounds.midY)
            Pixels.disc(radius: Self.side / 2, cell: 2, in: c)
            ink.setFill()
            return c.fill(CGRect(x: -4, y: -4, width: 8, height: 8))
        }
        NSBezierPath(ovalIn: bounds).fill()
        ink.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 9.5, dy: 9.5), xRadius: 2, yRadius: 2).fill()
    }
}
