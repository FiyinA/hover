import Foundation

public final class NSScreen: @unchecked Sendable {
    let id: CGDirectDisplayID
    /// In pixels, from the top.
    public let pixels: CGRect
    public let frame: CGRect, visibleFrame: CGRect, backingScaleFactor: CGFloat
    public var deviceDescription: [NSDeviceDescriptionKey: Any] { [NSDeviceDescriptionKey("NSScreenNumber"): id] }

    private init(_ m: Monitor, scale: CGFloat, base: CGFloat) {
        (id, pixels) = (m.id, m.frame)
        func points(_ r: CGRect) -> CGRect {
            let x = m.frame.minX + (r.minX - m.frame.minX) / scale, y = m.frame.minY + (r.minY - m.frame.minY) / scale
            return CGRect(x: x, y: base - y - r.height / scale, width: r.width / scale, height: r.height / scale)
        }
        (frame, visibleFrame, backingScaleFactor) = (points(m.frame), points(m.work), scale)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [NSScreen] = []
    /// The main one first.
    public static var screens: [NSScreen] {
        lock.withLock {
            if known.isEmpty {
                known = arranged(monitors().map { ($0, $0.scale) })
            }
            return known
        }
    }
    private static func arranged(_ all: [(Monitor, CGFloat)]) -> [NSScreen] {
        let all = all.sorted { $0.0.main && !$1.0.main }, base = all.first.map { $0.0.frame.minY + $0.0.frame.height / $0.1 } ?? 0
        return all.map { NSScreen($0.0, scale: $0.1, base: base) }
    }
    /// Displays that are not there, for the checks: the main one first, each by its pixels and its scale.
    public static func pretend(_ all: [(pixels: CGRect, scale: CGFloat)]) {
        let made = arranged(
            all.enumerated().map { i, one in
                (Monitor(pretended: CGDirectDisplayID(i + 1), one.pixels, main: i == 0), one.scale)
            })
        lock.withLock { known = made }
    }
    /// The displays changed.
    public static func forget() { lock.withLock { known = [] } }
    public static var main: NSScreen? { screens.first }

    /// Where a pixel of the desktop is.
    public static func point(_ pixel: CGPoint) -> CGPoint {
        let all = screens
        func away(_ s: NSScreen) -> CGFloat {
            let r = s.pixels
            return max(r.minX - pixel.x, pixel.x - r.maxX + 1, 0) + max(r.minY - pixel.y, pixel.y - r.maxY + 1, 0)
        }
        guard let s = all.min(by: { away($0) < away($1) }) else { return pixel }
        return CGPoint(x: s.frame.minX + (pixel.x - s.pixels.minX) / s.backingScaleFactor, y: s.frame.maxY - (pixel.y - s.pixels.minY) / s.backingScaleFactor)
    }
    /// The one a rectangle is on.
    static func holding(_ r: CGRect) -> NSScreen? {
        func shared(_ s: NSScreen) -> CGFloat {
            let common = s.frame.intersection(r)
            return common.isNull ? 0 : common.width * common.height
        }
        return screens.max { shared($0) < shared($1) }
    }
    /// A rectangle in pixels of the desktop, from the top.
    public func pixels(_ r: CGRect) -> CGRect {
        let k = backingScaleFactor
        return CGRect(x: pixels.minX + (r.minX - frame.minX) * k, y: pixels.minY + (frame.maxY - r.maxY) * k, width: r.width * k, height: r.height * k).integral
    }
}
public struct NSDeviceDescriptionKey: Hashable, Sendable {
    let name: String
    public init(_ name: String) { self.name = name }
}
