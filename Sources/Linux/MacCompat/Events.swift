import CHoverWin
import Foundation
import WinSDK

// Synthetic input, through the X server's test extension. The shared code presses the modifiers as keys of their own.

public final class CGEvent {
    public var type: CGEventType
    public var timestamp: CGEventTimestamp = 0
    public var flags: CGEventFlags = []
    public var location: CGPoint
    private var fields: [CGEventField: Int64] = [:]
    private enum What {
        case none
        case key(CGKeyCode, down: Bool)
        case button(Int32, down: Bool)
        case move
        /// 120 a notch: up, and to the right.
        case wheel(up: Double, right: Double)
    }
    private let what: What
    var key: CGKeyCode { if case .key(let code, _) = what { return code } else { return 0 } }
    private var text: [UniChar] = []

    private init(_ type: CGEventType, _ what: What, at location: CGPoint) { (self.type, self.what, self.location) = (type, what, location) }

    static var pointer: CGPoint {
        var x: Int32 = 0, y: Int32 = 0
        hv_pointer(&x, &y)
        return CGPoint(x: Int(x), y: Int(y))
    }

    /// Where the pointer is.
    public convenience init?(source: CGEventSource?) { self.init(.null, .none, at: Self.pointer) }

    public convenience init?(keyboardEventSource source: CGEventSource?, virtualKey: CGKeyCode, keyDown: Bool) {
        self.init(keyDown ? .keyDown : .keyUp, .key(virtualKey, down: keyDown), at: Self.pointer)
    }

    public convenience init?(mouseEventSource source: CGEventSource?, mouseType: CGEventType, mouseCursorPosition p: CGPoint, mouseButton: CGMouseButton) {
        let what: What
        // A press goes where the pointer is, as from a hand. The move comes first and on its own.
        switch mouseType {
        case .leftMouseDown: what = .button(1, down: true)
        case .leftMouseUp: what = .button(1, down: false)
        case .rightMouseDown: what = .button(3, down: true)
        case .rightMouseUp: what = .button(3, down: false)
        case .otherMouseDown: what = .button(2, down: true)
        case .otherMouseUp: what = .button(2, down: false)
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: what = .move
        default: return nil
        }
        self.init(mouseType, what, at: p)
    }

    public convenience init?(
        scrollWheelEvent2Source source: CGEventSource?, units: CGScrollEventUnit, wheelCount: UInt32, wheel1: Int32, wheel2: Int32, wheel3: Int32
    ) {
        // A notch scrolls three lines, about 100 pixels.
        let unit: Double = units == .line ? 120.0 / 3 : 120.0 / 100
        self.init(.scrollWheel, .wheel(up: Double(wheel1) * unit, right: Double(-wheel2) * unit), at: Self.pointer)
        fields[.scrollWheelEventIsContinuous] = units == .pixel ? 1 : 0
        fields[.scrollWheelEventPointDeltaAxis1] = Int64(wheel1)
        fields[.scrollWheelEventPointDeltaAxis2] = Int64(wheel2)
    }

    public func setIntegerValueField(_ field: CGEventField, value: Int64) { fields[field] = value }
    public func getIntegerValueField(_ field: CGEventField) -> Int64 { fields[field] ?? 0 }
    public func keyboardSetUnicodeString(stringLength: Int, unicodeString: UnsafePointer<UniChar>?) {
        text = unicodeString.map { Array(UnsafeBufferPointer(start: $0, count: stringLength)) } ?? []
    }

    /// The last events that could not be sent: the screen is locked, or there is no desktop.
    nonisolated(unsafe) public private(set) static var refused = 0
    /// X11 scrolls by whole notches: what is left of one waits for the next event.
    private static let left = OSAllocatedUnfairLock(initialState: (up: 0.0, right: 0.0))

    public func post(tap: CGEventTapLocation) {
        let tag = getIntegerValueField(.eventSourceUserData)
        var sent = true
        switch what {
        case .none: return
        case .move: sent = hv_send_move(Int32(location.x.rounded(.down)), Int32(location.y.rounded(.down)), tag)
        case .button(let button, let down): sent = hv_send_button(button, down, tag)
        case .wheel(let up, let right):
            func whole(_ rest: inout Double, _ more: Double) -> Int32 {
                if rest * more < 0 { rest = 0 }
                rest += more / 120
                let n = rest.rounded(.towardZero)
                rest -= n
                return Int32(n)
            }
            let (y, x) = Self.left.withLock { (whole(&$0.up, up), whole(&$0.right, right)) }
            sent = x == 0 && y == 0 || hv_send_wheel(-y, x, tag)
        case .key(let code, let down):
            if !text.isEmpty {
                guard down else { return }
                for scalar in String(decoding: text, as: UTF16.self).unicodeScalars where sent { sent = Self.type(scalar, tag) }
            } else if let k = WindowsKey(code) {
                sent = hv_send_key(Int32(k.scan), down, tag)
            }
        }
        Self.refused = sent ? 0 : Self.refused + 1
    }
    private static func type(_ scalar: Unicode.Scalar, _ tag: Int64) -> Bool {
        guard let stroke = WindowsKey.stroke(scalar) else { return hv_send_letter(scalar.value, tag) }
        var ok = true
        for held in stroke.held { ok = hv_send_key(held, true, tag) && ok }
        ok = hv_send_key(stroke.code, true, tag) && ok
        ok = hv_send_key(stroke.code, false, tag) && ok
        for held in stroke.held.reversed() { ok = hv_send_key(held, false, tag) && ok }
        return ok
    }

    /// False: X11 programs refuse what is sent to them alone, or take it for what it is, a forgery.
    @discardableResult public func postToPid(_ pid: pid_t) -> Bool { false }

    /// A key of the layout in use writes it. Anything else has to be given the time to be read.
    public static func isTyped(_ letter: UInt16) -> Bool { Unicode.Scalar(letter).map { WindowsKey.stroke($0) != nil } ?? false }
}

extension WindowsKey {
    struct Stroke { let code: Int32, held: [Int32] }
    /// The keys that write a letter on the layout in use, as a hand would press them.
    static func stroke(_ letter: Unicode.Scalar) -> Stroke? {
        if letter == "\n" || letter == "\r" { return Stroke(code: 28, held: []) }
        if letter == "\t" { return Stroke(code: 15, held: []) }
        guard letter.value >= 32, let layout = hv_layout_open(nil) else { return nil }
        defer { hv_layout_close(layout) }
        // With Caps Lock, Shift gives the small letters.
        let flips = GetKeyState(VK_CAPITAL) & 1 != 0 && letter.properties.lowercaseMapping != letter.properties.uppercaseMapping
        for (shift, altGr) in [(false, false), (true, false), (false, true), (true, true)] {
            for code in [57] + places.values.sorted() + [86] where hv_layout_letter(layout, Int32(code), shift, altGr, false) == letter.value {
                return Stroke(code: Int32(code), held: (shift != flips ? [42] : []) + (altGr ? [100] : []))
            }
        }
        return nil
    }
}
