import Foundation

public struct Modifiers: OptionSet, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = Modifiers(rawValue: 1 << 0)
    public static let option = Modifiers(rawValue: 1 << 1)
    public static let control = Modifiers(rawValue: 1 << 2)
    public static let shift = Modifiers(rawValue: 1 << 3)
}

/// A key plus modifiers, written in the config as e.g. "alt+space" or "ctrl+n".
public struct KeyCombo: Hashable, CustomStringConvertible {
    public let keyCode: UInt16
    public let modifiers: Modifiers
    /// As written in the config; nil for a combo made from a key press, which is described on demand
    /// so that handling a key allocates nothing.
    private let text: String?

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.text = nil
    }

    public init(parsing string: String) throws {
        let parts = string.lowercased().split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let keyName = parts.last, let code = KeyCombo.keyCodes[keyName] else {
            throw ConfigError("unknown key in '\(string)'")
        }
        var mods: Modifiers = []
        for m in parts.dropLast() {
            switch m {
            case "cmd", "command", "super": mods.insert(.command)
            case "alt", "opt", "option": mods.insert(.option)
            case "ctrl", "control": mods.insert(.control)
            case "shift": mods.insert(.shift)
            default: throw ConfigError("unknown modifier '\(m)' in '\(string)'")
            }
        }
        keyCode = code
        modifiers = mods
        text = string
    }

    public var description: String { text ?? "keycode \(keyCode)" }

    public static func == (a: KeyCombo, b: KeyCombo) -> Bool { a.keyCode == b.keyCode && a.modifiers == b.modifiers }
    public func hash(into h: inout Hasher) { h.combine(keyCode); h.combine(modifiers) }

    /// The combo as written in the config, e.g. "ctrl+alt+k"; nil for keys the config can't name.
    public var configString: String? {
        guard let key = Self.names[keyCode] else { return nil }
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("ctrl") }
        if modifiers.contains(.option) { parts.append("alt") }
        if modifiers.contains(.shift) { parts.append("shift") }
        if modifiers.contains(.command) { parts.append("cmd") }
        return (parts + [key]).joined(separator: "+")
    }

    /// One symbol per key cap, in macOS order: ["⌃", "⌥", "⇧", "⌘", "K"].
    public var symbols: [String] {
        var caps: [String] = []
        if modifiers.contains(.control) { caps.append("⌃") }
        if modifiers.contains(.option) { caps.append("⌥") }
        if modifiers.contains(.shift) { caps.append("⇧") }
        if modifiers.contains(.command) { caps.append("⌘") }
        if caps.count == 4 { caps = ["Hyper"] }
        let name = Self.names[keyCode] ?? "?"
        return caps + [Self.keySymbols[name] ?? name.uppercased()]
    }

    /// Function keys work as hotkeys without a modifier; other keys need one.
    public var isFunctionKey: Bool { (Self.names[keyCode] ?? "").range(of: #"^f\d+$"#, options: .regularExpression) != nil }

    /// Canonical config name for each key code.
    static let names: [UInt16: String] = {
        var m: [UInt16: String] = [:]
        for (name, code) in keyCodes.sorted(by: { $0.key < $1.key }) where m[code] == nil { m[code] = name }
        for name in ["return", "escape", "delete"] { m[keyCodes[name]!] = name }
        return m
    }()

    static let keySymbols: [String: String] = [
        "return": "↩", "escape": "⎋", "delete": "⌫", "forwarddelete": "⌦", "tab": "⇥", "space": "Space",
        "left": "←", "right": "→", "up": "↑", "down": "↓", "home": "↖", "end": "↘", "pageup": "⇞", "pagedown": "⇟",
    ]

    /// macOS virtual key codes (ANSI layout).
    public static let keyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "grave": 50,
        "backspace": 51, "delete": 51, "escape": 53, "esc": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]
}
