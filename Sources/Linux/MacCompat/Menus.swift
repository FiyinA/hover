import CHoverWin
import Foundation

/// A menu, drawn by Hover: X11 has none of its own.
@MainActor public final class NSMenu {
    public var items: [NSMenuItem]
    public init(_ items: [NSMenuItem] = []) { self.items = items }

    /// At the pointer. Comes back once it is closed, what was chosen being done after that.
    public func popUp() {
        guard !items.isEmpty, MenuPanel.root == nil else { return }
        let panel = MenuPanel(items, at: NSEvent.mouseLocation, under: nil)
        MenuPanel.root = panel
        panel.makeKeyAndOrderFront(nil)
        // The button that opened it may still be down.
        var released = false
        MainLoop.run {
            guard MenuPanel.root != nil else { return false }
            let down = hv_buttons() != 0
            if !down { released = true }
            if down, released, !panel.holds(NSEvent.mouseLocation) { MenuPanel.end() }
            return MenuPanel.root != nil
        }
        guard let line = MenuPanel.chosen else { return }
        MenuPanel.chosen = nil
        DispatchQueue.main.async { line.run?() }
    }
}
@MainActor public final class NSMenuItem {
    public let title: String, keys: String
    public var isEnabled = true, isOn = false, submenu: NSMenu?
    /// It goes on and off, or it is one of several of which one is on.
    public var isSwitch = false, isChoice = false
    public let run: (() -> Void)?, isSeparator: Bool
    /// Something that goes on and off.
    public convenience init(_ title: String, on: Bool, run: @escaping () -> Void) {
        self.init(title, run: run)
        (isOn, isSwitch) = (on, true)
    }
    /// Lines of its own.
    public convenience init(_ title: String, menu: NSMenu) {
        self.init(title)
        submenu = menu
    }
    /// `keys`: its shortcut, as it is shown.
    public init(_ title: String, keys: String = "", run: (() -> Void)? = nil) { (self.title, self.keys, self.run, isSeparator) = (title, keys, run, false) }
    private init() { (title, keys, run, isSeparator) = ("", "", nil, true) }
    public static func separator() -> NSMenuItem { NSMenuItem() }
    var works: Bool { !isSeparator && isEnabled && (run != nil || submenu != nil) }
}

@MainActor private final class MenuPanel: NSPanel {
    static var root: MenuPanel?, chosen: NSMenuItem?
    static func end() {
        let gone = root
        root = nil
        gone?.shut()
    }
    private let lines: MenuLines
    private var inner: MenuPanel?, innerLine: Int?
    private weak var outer: MenuPanel?

    init(_ items: [NSMenuItem], at p: CGPoint, under outer: MenuPanel?) {
        lines = MenuLines(items)
        self.outer = outer
        let size = lines.fitting, room = (NSScreen.screens.first { $0.frame.contains(p) } ?? .main)?.visibleFrame ?? .zero
        var x = p.x, y = p.y - size.height
        if x + size.width > room.maxX { x = outer.map { $0.frame.minX - size.width } ?? p.x - size.width }
        if y < room.minY { y = min(room.maxY - size.height, room.minY) }
        super.init(
            contentRect: CGRect(x: max(room.minX, x), y: max(room.minY, y), width: size.width, height: size.height), styleMask: [.borderless],
            backing: .buffered,
            defer: false)
        level = .screenSaver
        contentView = lines
        makeFirstResponder(lines)
        lines.panel = self
    }
    override var followsPointer: Bool { true }
    override var canBecomeKey: Bool { outer == nil }
    func holds(_ p: CGPoint) -> Bool { frame.contains(p) || inner?.holds(p) == true }
    private func shut() {
        inner?.shut()
        inner = nil
        close()
    }
    func show(_ line: Int?) {
        guard line != innerLine else { return }
        inner?.shut()
        (inner, innerLine) = (nil, line)
        guard let line, let menu = lines.items[line].submenu else { return }
        let r = lines.place(line)
        let made = MenuPanel(menu.items, at: CGPoint(x: frame.maxX - 4, y: frame.maxY - r.minY + MenuLines.edge), under: self)
        inner = made
        made.orderFrontRegardless()
    }
    func choose(_ line: Int) {
        guard lines.items[line].works else { return }
        if lines.items[line].submenu != nil { return show(line) }
        Self.chosen = lines.items[line]
        Self.end()
    }
}

private final class MenuLines: NSView {
    static let edge: CGFloat = 6
    let items: [NSMenuItem]
    weak var panel: MenuPanel?
    private var over: Int? { didSet { if over != oldValue { needsDisplay = true } } }
    private let font = NSFont.systemFont(ofSize: 13)
    init(_ items: [NSMenuItem]) {
        self.items = items
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private func words(_ s: String, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
    }
    private func width(_ s: String) -> CGFloat { s.isEmpty ? 0 : TextLayout.of(words(s, .white))?.size.width ?? 0 }
    var fitting: CGSize {
        let titles = items.map { width($0.title) }.max() ?? 0, keys = items.map { $0.submenu != nil ? 12 : width($0.keys) }.max() ?? 0
        let high = items.reduce(0) { $0 + height($1) }
        return CGSize(width: max(160, 30 + titles + (keys > 0 ? 28 + keys : 0) + 18).rounded(.up), height: high + 2 * Self.edge)
    }
    private func height(_ item: NSMenuItem) -> CGFloat { item.isSeparator ? 9 : 28 }
    func place(_ line: Int) -> CGRect {
        CGRect(x: Self.edge, y: Self.edge + items[..<line].reduce(0) { $0 + height($1) }, width: bounds.width - 2 * Self.edge, height: height(items[line]))
    }
    private func line(_ event: NSEvent) -> Int? {
        let p = convert(event.locationInWindow, from: nil)
        return items.indices.first { place($0).contains(p) }
    }

    override func draw(_ dirtyRect: CGRect) {
        guard let canvas = NSGraphicsContext.current?.context.canvas else { return }
        let dark = NSApplication.isDark
        func gray(_ light: CGFloat, _ night: CGFloat, _ alpha: CGFloat = 1) -> CGColor { CGColor(gray: dark ? night : light, alpha: alpha) }
        canvas.now.fill = gray(0.99, 0.15)
        let r = bounds.insetBy(dx: 0.5, dy: 0.5), box = CGPath(roundedRect: r, cornerWidth: 9, cornerHeight: 9, transform: nil)
        canvas.fill(box)
        (canvas.now.stroke, canvas.now.width) = (gray(0, 1, 0.14), 1)
        canvas.stroke(box)
        for (i, item) in items.enumerated() {
            let r = place(i)
            if item.isSeparator {
                canvas.now.fill = gray(0, 1, 0.1)
                canvas.fill(CGPath(rect: CGRect(x: r.minX + 6, y: r.midY, width: r.width - 12, height: 1), transform: nil))
                continue
            }
            if over == i, item.works {
                canvas.now.fill = gray(0, 1, 0.08)
                canvas.fill(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
            }
            let ink = NSColor(white: dark ? 1 : 0, alpha: item.works ? 0.92 : 0.4), quiet = NSColor(white: dark ? 1 : 0, alpha: 0.5)
            func put(_ s: String, _ color: NSColor, _ x: (CGFloat) -> CGFloat) {
                guard !s.isEmpty, let text = TextLayout.of(words(s, color)) else { return }
                canvas.text(text, at: CGPoint(x: x(text.size.width), y: r.midY - text.size.height / 2))
            }
            if item.isOn { put("✓", ink, { _ in r.minX + 7 }) }
            put(item.title, ink) { _ in r.minX + 24 }
            put(item.submenu != nil ? "›" : item.keys, quiet) { r.maxX - 10 - $0 }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let now = line(event)
        guard now != over else { return }
        over = now
        if let now { panel?.show(items[now].submenu == nil ? nil : now) }
    }
    override func mouseExited() { over = nil }
    override func mouseUp(with event: NSEvent) { if let line = line(event) { panel?.choose(line) } }
    override func keyDown(with event: NSEvent) {
        let able = items.indices.filter { items[$0].works }
        switch event.keyCode {
        case 53: MenuPanel.end()
        case 36, 49, 124: if let over { panel?.choose(over) }
        case 125: over = able.first { $0 > over ?? -1 } ?? able.first
        case 126: over = able.last { $0 < over ?? items.count } ?? able.last
        default: break
        }
    }
}
