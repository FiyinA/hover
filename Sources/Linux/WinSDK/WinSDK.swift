import CHoverWin
import Foundation

// The few names of Windows that the code shared with it uses, over X11: with them, the same files make the Apple modules on both.

public typealias WCHAR = UInt16
public typealias DWORD = UInt32
public typealias LONG = Int32
public typealias WORD = UInt16
public typealias UINT = UInt32

/// A window, by its X11 number.
public struct HWND: Hashable, Sendable {
    public let id: UInt32
    public init?(bitPattern: Int) {
        guard bitPattern != 0 else { return nil }
        id = UInt32(truncatingIfNeeded: bitPattern)
    }
}
extension Int { public init(bitPattern window: HWND) { self = Int(window.id) } }
extension UInt { public init(bitPattern window: HWND) { self = UInt(window.id) } }

public struct POINT {
    public var x: LONG = 0, y: LONG = 0
    public init() {}
    public init(x: LONG, y: LONG) { (self.x, self.y) = (x, y) }
}
public struct RECT {
    public var left: LONG = 0, top: LONG = 0, right: LONG = 0, bottom: LONG = 0
    public init() {}
}

public func GetForegroundWindow() -> HWND? { HWND(bitPattern: Int(hv_window_front())) }
public func IsWindow(_ window: HWND) -> Bool {
    var w = hv_window()
    return hv_window_get(window.id, &w)
}
public func IsIconic(_ window: HWND) -> Bool {
    var w = hv_window()
    return hv_window_get(window.id, &w) && w.minimized
}
@discardableResult public func GetWindowRect(_ window: HWND, _ out: inout RECT) -> Bool {
    var w = hv_window()
    guard hv_window_get(window.id, &w) else { return false }
    (out.left, out.top, out.right, out.bottom) = (w.x, w.y, w.x + w.width, w.y + w.height)
    return true
}
public let SWP_NOSIZE: Int32 = 1, SWP_NOMOVE: Int32 = 2, SWP_NOZORDER: Int32 = 4, SWP_NOACTIVATE: Int32 = 16
public func SetWindowPos(_ window: HWND, _ after: HWND?, _ x: Int32, _ y: Int32, _ width: Int32, _ height: Int32, _ flags: UINT) -> Bool {
    guard IsWindow(window) else { return false }
    hv_window_place(window.id, x, y, width, height, flags & UINT(SWP_NOMOVE) == 0, flags & UINT(SWP_NOSIZE) == 0)
    return true
}
public let SW_MINIMIZE: Int32 = 6, SW_RESTORE: Int32 = 9
public func ShowWindow(_ window: HWND, _ how: Int32) -> Bool {
    guard IsWindow(window) else { return false }
    if how == SW_MINIMIZE { hv_window_minimize(window.id) } else { hv_window_activate(window.id) }
    return true
}

public func Sleep(_ milliseconds: UInt32) { usleep(milliseconds * 1000) }
public func GetCurrentProcessId() -> DWORD { DWORD(bitPattern: getpid()) }

public let VK_LBUTTON: Int32 = 1, VK_RBUTTON: Int32 = 2, VK_MBUTTON: Int32 = 4, VK_BACK: Int32 = 8, VK_TAB: Int32 = 9, VK_RETURN: Int32 = 0x0D
public let VK_SHIFT: Int32 = 0x10, VK_CONTROL: Int32 = 0x11, VK_MENU: Int32 = 0x12, VK_CAPITAL: Int32 = 0x14, VK_ESCAPE: Int32 = 0x1B
public let VK_SPACE: Int32 = 0x20, VK_PRIOR: Int32 = 0x21, VK_NEXT: Int32 = 0x22, VK_END: Int32 = 0x23, VK_HOME: Int32 = 0x24, VK_LEFT: Int32 = 0x25
public let VK_UP: Int32 = 0x26, VK_RIGHT: Int32 = 0x27, VK_DOWN: Int32 = 0x28, VK_DELETE: Int32 = 0x2E, VK_LWIN: Int32 = 0x5B, VK_RWIN: Int32 = 0x5C
public let VK_ADD: Int32 = 0x6B, VK_SUBTRACT: Int32 = 0x6D, VK_F1: Int32 = 0x70, VK_LSHIFT: Int32 = 0xA0, VK_RSHIFT: Int32 = 0xA1
public let VK_LCONTROL: Int32 = 0xA2, VK_RCONTROL: Int32 = 0xA3, VK_LMENU: Int32 = 0xA4, VK_RMENU: Int32 = 0xA5

/// Negative while the key is down; odd while Caps Lock is on. Modifiers and mouse buttons only.
public func GetKeyState(_ key: Int32) -> Int16 {
    let held = hv_modifiers()
    let bit: Int32
    switch key {
    case VK_SHIFT, VK_LSHIFT, VK_RSHIFT: bit = 1
    case VK_CONTROL, VK_LCONTROL, VK_RCONTROL: bit = 2
    case VK_MENU, VK_LMENU, VK_RMENU: bit = 4
    case VK_LWIN, VK_RWIN: bit = 8
    case VK_CAPITAL: return held & 16 != 0 ? 1 : 0
    case VK_LBUTTON, VK_RBUTTON, VK_MBUTTON:
        return hv_buttons() & (key == VK_LBUTTON ? 1 : key == VK_RBUTTON ? 2 : 4) != 0 ? .min : 0
    default: return 0
    }
    return held & bit != 0 ? .min : 0
}
public func GetAsyncKeyState(_ key: Int32) -> Int16 { GetKeyState(key) }

public func _wcsdup(_ text: UnsafePointer<WCHAR>) -> UnsafeMutablePointer<WCHAR>? {
    var count = 1
    while text[count - 1] != 0 { count += 1 }
    guard let made = malloc(count * 2)?.bindMemory(to: WCHAR.self, capacity: count) else { return nil }
    made.update(from: text, count: count)
    return made
}

// Where an input method shows what it composes.
public let CFS_POINT: Int32 = 2
public struct COMPOSITIONFORM {
    public var dwStyle: DWORD = 0, ptCurrentPos = POINT()
    public init() {}
}
public func ImmGetContext(_ window: HWND) -> HWND? { window }
public func ImmReleaseContext(_ window: HWND, _ context: HWND) {}
public func ImmSetCompositionWindow(_ context: HWND, _ form: inout COMPOSITIONFORM) {
    hv_own_composition(context.id, form.ptCurrentPos.x, form.ptCurrentPos.y)
}
