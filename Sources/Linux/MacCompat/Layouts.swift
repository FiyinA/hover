import CHoverWin
import Carbon.HIToolbox
import Foundation
import WinSDK

// Keyboard layouts, under the names of the Text Input Sources and of UCKeyTranslate. A layout's "data" is its place in memory.

public final class TISInputSource: @unchecked Sendable {
    let id: String, layout: OpaquePointer
    init(_ id: String, _ layout: OpaquePointer) { (self.id, self.layout) = (id, layout) }
}

public let kTISPropertyInputSourceID = "TISPropertyInputSourceID", kTISPropertyInputSourceType = "TISPropertyInputSourceType"
public let kTISPropertyUnicodeKeyLayoutData = "TISPropertyUnicodeKeyLayoutData", kTISTypeKeyboardLayout = "TISTypeKeyboardLayout"
public let kTISNotifySelectedKeyboardInputSourceChanged = "HoverKeyboardLayoutChanged"
public func LMGetKbdType() -> UInt8 { 0 }

/// The Mac's names of the layouts the shared code or its tests ask for.
private let known: [(name: String, xkb: String)] = [
    ("US", "us"), ("French", "fr"), ("German", "de"), ("Dvorak", "us(dvorak)"), ("Russian", "ru"), ("Arabic", "ara"), ("British", "gb"), ("Spanish", "es"),
    ("Italian", "it"), ("Portuguese", "pt"), ("Belgian", "be"), ("SwissFrench", "ch(fr)"), ("Canadian-CSA", "ca(multix)"), ("Bépo", "fr(bepo)"),
    ("AZERTY-AFNOR", "fr(afnor)"), ("Polish", "pl"), ("Swedish", "se"), ("Turkish", "tr"), ("Greek", "gr"), ("Hebrew", "il"),
]

private let lock = NSLock()
/// Never freed: a source stays valid, as Apple's does.
nonisolated(unsafe) private var opened: [String: OpaquePointer] = [:]
private func source(_ id: String, _ name: String?) -> TISInputSource? {
    lock.withLock {
        if let found = opened[id] { return TISInputSource(id, found) }
        guard let made = hv_layout_open(name) else { return nil }
        opened[id] = made
        return TISInputSource(id, made)
    }
}
private func current() -> TISInputSource? {
    let name = DesktopWindow.text(hv_layout_name)
    return name.isEmpty ? nil : source("xkb." + name, nil)
}
private func us() -> TISInputSource? { source("com.apple.keylayout.US", "us") }

public func TISCopyCurrentKeyboardLayoutInputSource() -> Unmanaged<TISInputSource>? { current().map(Unmanaged.passRetained) }
public func TISCopyCurrentKeyboardInputSource() -> Unmanaged<TISInputSource>? { TISCopyCurrentKeyboardLayoutInputSource() }
/// The user's own when it has Latin letters, else the American one: programs read a shortcut on a Cyrillic layout that way.
public func TISCopyCurrentASCIICapableKeyboardLayoutInputSource() -> Unmanaged<TISInputSource>? {
    guard let mine = current() else { return nil }
    let latin = (1..<128).contains(hv_layout_letter(mine.layout, 0x1E, false, false, false))
    return .passRetained(latin ? mine : us() ?? mine)
}
public func TISCopyCurrentASCIICapableKeyboardInputSource() -> Unmanaged<TISInputSource>? { TISCopyCurrentASCIICapableKeyboardLayoutInputSource() }
@discardableResult public func TISSelectInputSource(_ source: TISInputSource) -> OSStatus { noErr }

/// Every layout this system has, by the name xkb gives it.
private let installed: [String] = {
    guard let text = try? String(contentsOfFile: "/usr/share/X11/xkb/rules/evdev.lst", encoding: .utf8) else { return [] }
    var part = "", out: [String] = []
    for line in text.split(separator: "\n") {
        if line.hasPrefix("!") { part = line.dropFirst().trimmingCharacters(in: .whitespaces); continue }
        let words = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        if part == "layout", words[0] != "custom" { out.append(words[0]) }
        if part == "variant", words.count > 1, words[1].hasSuffix(":") { out.append("\(words[1].dropLast())(\(words[0]))") }
    }
    return out
}()

public func TISCreateInputSourceList(_ filter: CFDictionary, _ all: Bool) -> Unmanaged<CFArray>? {
    guard let id = filter[kTISPropertyInputSourceID] as? String else { return .passRetained(installed.compactMap { source("xkb." + $0, $0) }) }
    return .passRetained(known.filter { id == "com.apple.keylayout." + $0.name }.compactMap { source(id, $0.xkb) })
}

nonisolated(unsafe) private var properties: [String: UnsafeMutableRawPointer] = [:]
public func TISGetInputSourceProperty(_ source: TISInputSource, _ key: CFString) -> UnsafeMutableRawPointer? {
    lock.withLock {
        let name = source.id + "/" + key
        if let found = properties[name] { return found }
        let made: UnsafeMutableRawPointer
        switch key {
        case kTISPropertyInputSourceID: made = Unmanaged<CFString>.passRetained(source.id).toOpaque()
        case kTISPropertyInputSourceType: made = Unmanaged<CFString>.passRetained(kTISTypeKeyboardLayout).toOpaque()
        case kTISPropertyUnicodeKeyLayoutData:
            made = Unmanaged<CFData>.passRetained(withUnsafeBytes(of: UInt(bitPattern: source.layout)) { Data($0) }).toOpaque()
        default: return nil
        }
        properties[name] = made
        return made
    }
}

public struct UCKeyboardLayout { let layout: UInt }
public let kUCKeyActionDown = 0, kUCKeyTranslateNoDeadKeysMask = 1, cmdKey = 0x100, shiftKey = 0x200, optionKey = 0x800, controlKey = 0x1000
public typealias OptionBits = UInt32

/// What a key gives. With ⌘ (Ctrl here), what programs take the shortcut for: its letter, or the one the American layout has there
/// when it is not a Latin one.
public func UCKeyTranslate(
    _ layout: UnsafePointer<UCKeyboardLayout>, _ code: UInt16, _ action: UInt16, _ modifiers: UInt32, _ keyboardType: UInt32, _ options: OptionBits,
    _ dead: UnsafeMutablePointer<UInt32>, _ capacity: Int, _ length: UnsafeMutablePointer<Int>, _ out: UnsafeMutablePointer<UniChar>
) -> OSStatus {
    length.pointee = 0
    guard let handle = OpaquePointer(bitPattern: layout.pointee.layout), let place = WindowsKey.places[Int(code)] else { return noErr }
    let shift = modifiers & UInt32(shiftKey >> 8) != 0, altGr = modifiers & UInt32(optionKey >> 8) != 0
    var found: UInt32
    if modifiers & UInt32(cmdKey >> 8) != 0 {
        guard !altGr else { return noErr }
        // A layout without Latin letters: programs take the key for the one the American layout has there.
        let latin = hv_layout_letter(handle, 0x1E, false, false, false) < 128
        let layout = latin ? handle : us()?.layout ?? handle
        found = hv_layout_letter(layout, Int32(place), shift, false, true)
        // The row of digits, where they need Shift: the digit, as browsers take it, whatever else is on the key.
        let other = hv_layout_letter(layout, Int32(place), true, false, true)
        if !shift, (48...57).contains(other), !(48...57).contains(found) { found = other }
    } else {
        found = hv_layout_letter(handle, Int32(place), shift, altGr, options & OptionBits(kUCKeyTranslateNoDeadKeysMask) != 0)
    }
    guard found != 0, let scalar = Unicode.Scalar(found) else { return noErr }
    let units = Array(String(Character(scalar)).utf16)
    guard units.count <= capacity else { return noErr }
    for (i, unit) in units.enumerated() { out[i] = unit }
    length.pointee = units.count
    return noErr
}

/// The capital letter a key is taken for with Ctrl held.
func shortcutLetter(_ place: Int32) -> String {
    let mine = current().map { hv_layout_letter($0.layout, place, false, false, false) } ?? 0
    let letter = (1..<128).contains(mine) ? mine : us().map { hv_layout_letter($0.layout, place, false, false, false) } ?? 0
    return Unicode.Scalar(letter).map { letter == 0 ? "" : String(Character($0)).uppercased() } ?? ""
}
