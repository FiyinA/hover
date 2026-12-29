import CHoverWin
import Foundation
import WinSDK

// Displays and windows, in pixels of the whole desktop with a top-left origin, as X11 counts them.

struct Monitor {
    let id: CGDirectDisplayID, frame: CGRect, work: CGRect, main: Bool
    init(_ s: hv_screen) {
        id = s.id
        frame = CGRect(x: Int(s.x), y: Int(s.y), width: Int(s.width), height: Int(s.height))
        work = CGRect(x: Int(s.work_x), y: Int(s.work_y), width: Int(s.work_width), height: Int(s.work_height))
        main = s.main
    }
    init(pretended id: CGDirectDisplayID, _ frame: CGRect, main: Bool) { (self.id, self.frame, work, self.main) = (id, frame, frame, main) }
    /// One for the whole desktop: X11 has no other.
    var scale: CGFloat { max(1, CGFloat(hv_scale())) }
}
func monitors() -> [Monitor] {
    var all = [hv_screen](repeating: hv_screen(), count: 16)
    let count = Int(hv_screens(&all, 16))
    return all.prefix(count).map(Monitor.init)
}

extension RECT {
    var cgRect: CGRect { CGRect(x: Int(left), y: Int(top), width: Int(right - left), height: Int(bottom - top)) }
}

/// Windows as a person sees them.
public enum DesktopWindow {
    public static func id(_ hwnd: HWND) -> CGWindowID { hwnd.id }
    public static func handle(_ id: CGWindowID) -> HWND? { HWND(bitPattern: Int(id)) }

    /// What a list of windows told of each, for those who go through that list right after: one question for all, and one moment.
    private static let kept = OSAllocatedUnfairLock(initialState: (at: 0.0, all: [UInt32: hv_window]()))
    static func info(_ hwnd: HWND) -> hv_window? {
        let now = ProcessInfo.processInfo.systemUptime
        if let found = kept.withLock({ now - $0.at < 0.005 ? $0.all[hwnd.id] : nil }) { return found }
        var w = hv_window()
        return hv_window_get(hwnd.id, &w) ? w : nil
    }
    private static func list(_ minimized: Bool) -> [HWND] {
        var room = [hv_window](repeating: hv_window(), count: 512)
        let count = Int(hv_windows(&room, 512, minimized)), found = room.prefix(count)
        kept.withLock { $0 = (ProcessInfo.processInfo.systemUptime, Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })) }
        return found.compactMap { handle($0.id) }
    }
    /// Front to back.
    public static func onScreen() -> [HWND] { list(false) }
    /// The minimized ones too.
    static func all() -> [HWND] { list(true) }

    static func text(_ ask: (UnsafeMutablePointer<CChar>?, Int32) -> Int32) -> String {
        var room = [CChar](repeating: 0, count: 4096)
        let n = ask(&room, Int32(room.count))
        return n > 0 ? String(decoding: room.prefix(min(Int(n), room.count)).map(UInt8.init(bitPattern:)), as: UTF8.self) : ""
    }
    static func className(_ hwnd: HWND) -> String { text { hv_window_class(hwnd.id, $0, $1) } }
    static func title(_ hwnd: HWND) -> String { text { hv_window_title(hwnd.id, $0, $1) } }
    public static func frame(_ hwnd: HWND) -> CGRect {
        info(hwnd).map { CGRect(x: Int($0.x), y: Int($0.y), width: Int($0.width), height: Int($0.height)) } ?? .zero
    }
    public static func owner(_ hwnd: HWND) -> pid_t { info(hwnd)?.pid ?? 0 }
    static func isDesktop(_ hwnd: HWND) -> Bool { info(hwnd)?.desktop ?? false }
    public static func isDialog(_ id: CGWindowID) -> Bool { handle(id).flatMap(info)?.dialog ?? false }
    /// 0 for an ordinary window, more for what floats above them: a menu, a tooltip, a panel.
    static func layer(_ hwnd: HWND) -> Int { Int(info(hwnd)?.layer ?? 0) }
    /// Whether nothing shows through it in a picture of the desktop. Only what is sure counts.
    public static func isOpaque(_ hwnd: HWND) -> Bool { !hv_own_is(hwnd.id) && info(hwnd)?.solid ?? false }
    static func alpha(_ hwnd: HWND) -> Double {
        // Those that take the mouse are all but clear: they count as what Hover shows there.
        hv_own_is(hwnd.id) ? 1 : info(hwnd)?.alpha ?? 1
    }
}

/// One of this program's own windows, for the shared code that asks which ones let clicks through.
public struct OwnWindow {
    public let windowNumber: Int
    public let ignoresMouseEvents: Bool
    init(_ hwnd: HWND) { (windowNumber, ignoresMouseEvents) = (Int(hwnd.id), DesktopWindow.info(hwnd)?.through ?? false) }
}
