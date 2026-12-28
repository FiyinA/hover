import CHoverWin
import Carbon.HIToolbox
import Foundation
import WinSDK

/// The key behind one of the shared code's key numbers. ⌘ is Ctrl here: that is where copy, paste, save and send are.
struct WindowsKey: Equatable {
    /// Windows' number of a key that writes no letter, 0 for the others.
    let vk: WORD
    /// Its place on the keyboard, as Linux counts them.
    let scan: WORD

    init?(_ code: CGKeyCode) {
        if let (vk, _) = Self.fixed[Int(code)], let scan = Self.numbers[vk] {
            (self.vk, self.scan) = (WORD(vk), scan)
        } else if let scan = Self.places[Int(code)] {
            (vk, self.scan) = (0, scan)
        } else {
            return nil
        }
    }

    static let numbers: [Int32: WORD] = {
        var m: [Int32: WORD] = [
            VK_RETURN: 28, VK_TAB: 15, VK_SPACE: 57, VK_BACK: 14, VK_DELETE: 111, VK_ESCAPE: 1, VK_HOME: 102, VK_END: 107, VK_PRIOR: 104, VK_NEXT: 109,
            VK_LEFT: 105, VK_RIGHT: 106, VK_UP: 103, VK_DOWN: 108, VK_LSHIFT: 42, VK_LMENU: 56, VK_LCONTROL: 29, VK_LWIN: 125, VK_ADD: 78, VK_SUBTRACT: 74,
            VK_F1 + 10: 87, VK_F1 + 11: 88,
        ]
        for i in 0..<10 { m[VK_F1 + Int32(i)] = WORD(59 + i) }
        return m
    }()

    /// Windows' number of the key at a place, 0 for one that writes a letter.
    static func number(at place: WORD) -> WORD { byPlace[place] ?? 0 }
    private static let byPlace: [WORD: WORD] = Dictionary(numbers.map { ($1, WORD($0)) }, uniquingKeysWith: { a, _ in a })

    static let fixed: [Int: (Int32, Bool)] = {
        var m: [Int: (Int32, Bool)] = [
            kVK_Return: (VK_RETURN, false), kVK_Tab: (VK_TAB, false), kVK_Space: (VK_SPACE, false), kVK_Delete: (VK_BACK, false),
            kVK_ForwardDelete: (VK_DELETE, true), kVK_Escape: (VK_ESCAPE, false), kVK_Home: (VK_HOME, true), kVK_End: (VK_END, true),
            kVK_PageUp: (VK_PRIOR, true), kVK_PageDown: (VK_NEXT, true), kVK_LeftArrow: (VK_LEFT, true), kVK_RightArrow: (VK_RIGHT, true),
            kVK_UpArrow: (VK_UP, true), kVK_DownArrow: (VK_DOWN, true), kVK_Shift: (VK_LSHIFT, false), kVK_Option: (VK_LMENU, false),
            kVK_Command: (VK_LCONTROL, false), kVK_Control: (VK_LWIN, true),
            kVK_ANSI_KeypadPlus: (VK_ADD, false), kVK_ANSI_KeypadMinus: (VK_SUBTRACT, false),
        ]
        let f = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        for (i, code) in f.enumerated() { m[code] = (VK_F1 + Int32(i), false) }
        return m
    }()

    /// The character keys, by their place: Linux and Windows give them the same numbers.
    static let places: [Int: WORD] = [
        kVK_ANSI_Grave: 0x29, kVK_ANSI_1: 0x02, kVK_ANSI_2: 0x03, kVK_ANSI_3: 0x04, kVK_ANSI_4: 0x05, kVK_ANSI_5: 0x06, kVK_ANSI_6: 0x07,
        kVK_ANSI_7: 0x08, kVK_ANSI_8: 0x09, kVK_ANSI_9: 0x0A, kVK_ANSI_0: 0x0B, kVK_ANSI_Minus: 0x0C, kVK_ANSI_Equal: 0x0D,
        kVK_ANSI_Q: 0x10, kVK_ANSI_W: 0x11, kVK_ANSI_E: 0x12, kVK_ANSI_R: 0x13, kVK_ANSI_T: 0x14, kVK_ANSI_Y: 0x15, kVK_ANSI_U: 0x16,
        kVK_ANSI_I: 0x17, kVK_ANSI_O: 0x18, kVK_ANSI_P: 0x19, kVK_ANSI_LeftBracket: 0x1A, kVK_ANSI_RightBracket: 0x1B,
        kVK_ANSI_A: 0x1E, kVK_ANSI_S: 0x1F, kVK_ANSI_D: 0x20, kVK_ANSI_F: 0x21, kVK_ANSI_G: 0x22, kVK_ANSI_H: 0x23, kVK_ANSI_J: 0x24,
        kVK_ANSI_K: 0x25, kVK_ANSI_L: 0x26, kVK_ANSI_Semicolon: 0x27, kVK_ANSI_Quote: 0x28, kVK_ANSI_Backslash: 0x2B,
        kVK_ANSI_Z: 0x2C, kVK_ANSI_X: 0x2D, kVK_ANSI_C: 0x2E, kVK_ANSI_V: 0x2F, kVK_ANSI_B: 0x30, kVK_ANSI_N: 0x31, kVK_ANSI_M: 0x32,
        kVK_ANSI_Comma: 0x33, kVK_ANSI_Period: 0x34, kVK_ANSI_Slash: 0x35, 0x0A: 0x56,
    ]
}
