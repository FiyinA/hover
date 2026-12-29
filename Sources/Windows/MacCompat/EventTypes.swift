import Foundation

public typealias CGKeyCode = UInt16
public enum CGMouseButton: UInt32, Sendable { case left = 0, right, center }
public enum CGEventTapLocation: Sendable { case cghidEventTap, cgSessionEventTap }
public enum CGScrollEventUnit: Sendable { case pixel, line }
public enum CGEventSourceStateID: Sendable { case privateState, hidSystemState, combinedSessionState }

public final class CGEventSource: @unchecked Sendable {
    public init?(stateID: CGEventSourceStateID) {}
    public var keyboardType: UInt32 { 0 }
}

public enum CGEventType: UInt32, Sendable {
    case null = 0, leftMouseDown = 1, leftMouseUp, rightMouseDown, rightMouseUp, mouseMoved, leftMouseDragged, rightMouseDragged
    case keyDown = 10, keyUp, flagsChanged
    case scrollWheel = 22, otherMouseDown = 25, otherMouseUp, otherMouseDragged
    case gesture = 29, magnify, swipe, rotate = 18, smartMagnify = 32
    case tapDisabledByTimeout = 0xFFFF_FFFE, tapDisabledByUserInput = 0xFFFF_FFFF
}

public struct CGEventFlags: OptionSet, Hashable, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }
    public static let maskShift = Self(rawValue: 0x20000), maskControl = Self(rawValue: 0x40000), maskAlternate = Self(rawValue: 0x80000)
    public static let maskCommand = Self(rawValue: 0x100000), maskNumericPad = Self(rawValue: 0x200000), maskSecondaryFn = Self(rawValue: 0x800000)
}

public struct CGEventField: Hashable, Sendable {
    public let rawValue: UInt32
    public init?(rawValue: UInt32) { self.rawValue = rawValue }
    private init(_ value: UInt32) { rawValue = value }
    public static let mouseEventClickState = Self(1), mouseEventDeltaX = Self(4), mouseEventDeltaY = Self(5), eventSourceUserData = Self(42)
    public static let scrollWheelEventPointDeltaAxis1 = Self(96), scrollWheelEventPointDeltaAxis2 = Self(97)
    public static let scrollWheelEventIsContinuous = Self(88), scrollWheelEventScrollPhase = Self(99), scrollWheelEventMomentumPhase = Self(123)
}

/// Nanoseconds since the PC started.
public typealias CGEventTimestamp = UInt64
