import Foundation

/// A global shortcut written as text, as in the settings: "ctrl+alt+cmd+l", "cmd+shift+space",
/// "f13". Parsed here (testable, no Carbon) into the virtual key code and the Carbon modifier
/// mask that RegisterEventHotKey takes, plus the symbols for the menu ("⌃⌥⌘L").
public struct HotkeySpec: Equatable {
    public let keyCode: UInt32
    /// Carbon's masks: cmdKey 0x100, shiftKey 0x200, optionKey 0x800, controlKey 0x1000.
    public let modifiers: UInt32
    public let display: String

    public static let defaultText = "ctrl+alt+cmd+l"

    static let modifierMasks: [String: (UInt32, String)] = [
        "ctrl": (0x1000, "⌃"), "control": (0x1000, "⌃"),
        "alt": (0x800, "⌥"), "opt": (0x800, "⌥"), "option": (0x800, "⌥"),
        "shift": (0x200, "⇧"),
        "cmd": (0x100, "⌘"), "command": (0x100, "⌘"),
    ]

    /// Virtual key codes of the ANSI layout (kVK_*), by name.
    static let keys: [String: UInt32] = {
        var k: [String: UInt32] = [
            "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
            "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
            "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18,
            "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20,
            "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29,
            "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "`": 0x32,
            "space": 0x31, "return": 0x24, "enter": 0x24, "tab": 0x30, "escape": 0x35, "esc": 0x35,
            "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
        ]
        let f: [UInt32] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F,
                           0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]
        for (i, code) in f.enumerated() { k["f\(i + 1)"] = code }
        return k
    }()

    /// nil for text that is not a shortcut: an unknown name, no key, two keys, or a plain key
    /// without a modifier (only F-keys may stand alone: a bare letter would eat typing).
    public static func parse(_ text: String) -> HotkeySpec? {
        let parts = text.lowercased().replacingOccurrences(of: " ", with: "")
            .split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, !parts.contains("") else { return nil }
        var mask: UInt32 = 0
        var symbols: [UInt32: String] = [:]
        var key: (String, UInt32)?
        for p in parts {
            if let (m, s) = modifierMasks[p] {
                mask |= m
                symbols[m] = s
            } else if let code = keys[p] {
                guard key == nil else { return nil }
                key = (p, code)
            } else {
                return nil
            }
        }
        guard let (name, code) = key else { return nil }
        let isFunctionKey = name.count > 1 && name.hasPrefix("f") && Int(name.dropFirst()) != nil
        if mask == 0 && !isFunctionKey { return nil }
        // Apple's order: ⌃ ⌥ ⇧ ⌘.
        let ordered = [0x1000, 0x800, 0x200, 0x100].compactMap { symbols[UInt32($0)] }.joined()
        let keyLabel = name.count == 1 ? name.uppercased() : name.prefix(1).uppercased() + name.dropFirst()
        return HotkeySpec(keyCode: code, modifiers: mask, display: ordered + keyLabel)
    }
}
