import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// One screenshot plus the mapping from the model's 0–1000 grid to Quartz points.
public struct Frame: Sendable {
    public let jpeg: Data
    public let pixelSize: CGSize
    /// The captured display in Quartz global points (top-left origin).
    public let bounds: CGRect
    public let displayID: CGDirectDisplayID

    public init(jpeg: Data, pixelSize: CGSize, bounds: CGRect, displayID: CGDirectDisplayID) {
        self.jpeg = jpeg; self.pixelSize = pixelSize; self.bounds = bounds; self.displayID = displayID
    }

    /// In place of a picture, for an app worked without a window.
    static func card(_ app: String, display: CGDirectDisplayID) -> Frame? {
        let size = NSSize(width: 1000, height: 600)
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1000, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.93, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        ("\(app) has no window on screen." as NSString).draw(
            at: NSPoint(x: 60, y: 290), withAttributes: [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black])
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        return Frame(jpeg: jpeg, pixelSize: size, bounds: CGRect(origin: .zero, size: size), displayID: display)
    }

    public func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(
            x: bounds.minX + min(bounds.width - 1, bounds.width * x / 1000),
            y: bounds.minY + min(bounds.height - 1, bounds.height * y / 1000))
    }

    public func grid(_ p: CGPoint) -> (x: Int, y: Int)? {
        guard bounds.contains(p) else { return nil }
        return (
            Int(((p.x - bounds.minX) / bounds.width * 1000).rounded()),
            Int(((p.y - bounds.minY) / bounds.height * 1000).rounded())
        )
    }
}

public enum ScreenError: Error, LocalizedError {
    case permission, noDisplay, capture(String)
    public var errorDescription: String? {
        switch self {
        case .permission:
            return
                "Screen Recording is off for Hover. Turn it on in System Settings › Privacy & Security › Screen & System Audio Recording, then reopen Hover."
        case .noDisplay: return "The display is no longer available."
        case .capture(let m): return "Screen capture failed: \(m)"
        }
    }
}

public enum ScreenCapture {
    /// Active displays in Quartz global points, main display first.
    public static func displays() -> [(id: CGDirectDisplayID, frame: CGRect)] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).map { ($0, CGDisplayBounds($0)) }
            .sorted { ($0.id == CGMainDisplayID() ? 0 : 1, $0.frame.minX) < ($1.id == CGMainDisplayID() ? 0 : 1, $1.frame.minX) }
    }

    public static func displayUnderPointer() -> CGDirectDisplayID {
        let p = CGEvent(source: nil)?.location ?? .zero
        var id = CGMainDisplayID(), count: UInt32 = 0
        CGGetDisplaysWithPoint(p, 1, &id, &count)
        return count > 0 ? id : CGMainDisplayID()
    }

    /// Captures the display without what is hidden from Holo (`ScreenCover`) and Hover's own windows (HUD, cursor, panel).
    public static func capture(display id: CGDirectDisplayID, maxWidth: Int = 1440, includeOwnWindows: Bool = false, pointer: Bool = true) async throws -> Frame
    {
        guard CGPreflightScreenCaptureAccess() else { throw ScreenError.permission }
        for _ in 0..<3 {
            let (frame, cover) = try await shoot(display: id, maxWidth: maxWidth, includeOwnWindows: includeOwnWindows, pointer: pointer)
            // A browser can reach a hidden page while the picture is taken.
            if cover.protects(HiddenWindows.look()) { return frame }
        }
        throw ScreenError.capture("a hidden window keeps changing")
    }

    private static func shoot(display id: CGDirectDisplayID, maxWidth: Int, includeOwnWindows: Bool, pointer: Bool) async throws -> (Frame, ScreenCover) {
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) } catch {
            throw ScreenError.capture(error.localizedDescription)
        }
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw ScreenError.noDisplay }
        let cover = ScreenCover(display, of: content, hiding: HiddenWindows.look(), own: !includeOwnWindows)
        let config = SCStreamConfiguration()
        let scale = min(1, Double(maxWidth) / Double(display.width))
        config.width = Int(Double(display.width) * scale)
        config.height = Int(Double(display.height) * scale)
        config.showsCursor = pointer
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let image: CGImage
        do { image = try await SCScreenshotManager.captureImage(contentFilter: cover.filter, configuration: config) } catch {
            throw ScreenError.capture(error.localizedDescription)
        }
        guard let jpeg = encodeJPEG(image) else { throw ScreenError.capture("JPEG encoding failed") }
        let frame = Frame(
            jpeg: jpeg, pixelSize: CGSize(width: image.width, height: image.height),
            bounds: CGDisplayBounds(id), displayID: id)
        return (frame, cover)
    }

    public static func encodeJPEG(_ image: CGImage, quality: Double = 0.72) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
