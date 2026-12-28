import Foundation
import WinSDK

public typealias CGDirectDisplayID = UInt32
public typealias CGWindowID = UInt32
public enum CGError: Int32, Sendable { case success = 0, failure = 1000, illegalArgument = 1001 }

public func CGMainDisplayID() -> CGDirectDisplayID { monitors().first(where: \.main)?.id ?? 1 }
public func CGDisplayBounds(_ id: CGDirectDisplayID) -> CGRect { monitors().first { $0.id == id }?.frame ?? .zero }

@discardableResult public func CGGetActiveDisplayList(
    _ max: UInt32, _ ids: UnsafeMutablePointer<CGDirectDisplayID>?, _ count: UnsafeMutablePointer<UInt32>?
) -> CGError {
    let all = monitors().prefix(Int(max))
    for (i, m) in all.enumerated() { ids?[i] = m.id }
    count?.pointee = UInt32(all.count)
    return .success
}

@discardableResult public func CGGetDisplaysWithPoint(
    _ point: CGPoint, _ max: UInt32, _ ids: UnsafeMutablePointer<CGDirectDisplayID>?, _ count: UnsafeMutablePointer<UInt32>?
) -> CGError {
    let here = monitors().filter { $0.frame.contains(point) }.prefix(Int(max))
    for (i, m) in here.enumerated() { ids?[i] = m.id }
    count?.pointee = UInt32(here.count)
    return .success
}

// MARK: windows

public let kCGNullWindowID: CGWindowID = 0
public enum CGWindowLevelKey { case popUpMenuWindow, normalWindow }
public func CGWindowLevelForKey(_ key: CGWindowLevelKey) -> Int32 { key == .popUpMenuWindow ? 101 : 0 }

public let kCGWindowOwnerPID = "kCGWindowOwnerPID", kCGWindowNumber = "kCGWindowNumber", kCGWindowLayer = "kCGWindowLayer"
public let kCGWindowBounds = "kCGWindowBounds", kCGWindowAlpha = "kCGWindowAlpha", kCGWindowOwnerName = "kCGWindowOwnerName"
public let kCGWindowName = "kCGWindowName"

public struct CGWindowListOption: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let optionOnScreenOnly = Self(rawValue: 1), excludeDesktopElements = Self(rawValue: 16), optionIncludingWindow = Self(rawValue: 8)
    public static let optionAll: Self = []
}

public func CGWindowListCopyWindowInfo(_ options: CGWindowListOption, _ relative: CGWindowID) -> CFArray? {
    let windows =
        options.contains(.optionIncludingWindow) ? [DesktopWindow.handle(relative)].compactMap { $0 }.filter { IsWindow($0) } : DesktopWindow.onScreen()
    var names: [pid_t: String] = [:]
    return windows.compactMap { hwnd -> [String: Any]? in
        if options.contains(.excludeDesktopElements), DesktopWindow.isDesktop(hwnd) { return nil }
        let r = DesktopWindow.frame(hwnd), pid = DesktopWindow.owner(hwnd)
        guard r.width > 0, r.height > 0 else { return nil }
        let name = names[pid] ?? RunningPrograms.name(pid)
        names[pid] = name
        let bounds: [String: CGFloat] = ["X": r.minX, "Y": r.minY, "Width": r.width, "Height": r.height]
        return [
            kCGWindowOwnerPID: NSNumber(value: pid), kCGWindowNumber: NSNumber(value: DesktopWindow.id(hwnd)),
            kCGWindowLayer: NSNumber(value: DesktopWindow.layer(hwnd)), kCGWindowAlpha: NSNumber(value: DesktopWindow.alpha(hwnd)),
            kCGWindowBounds: bounds, kCGWindowOwnerName: name, kCGWindowName: DesktopWindow.title(hwnd),
        ]
    }
}
