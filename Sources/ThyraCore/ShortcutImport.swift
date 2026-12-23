import Foundation

/// An app a shortcut opens, as named in a window manager config.
public enum AppTarget: Hashable {
    case bundleID(String)
    case name(String)
}

/// A shortcut found in someone's window manager config. Thyra never registers these;
/// it only shows them next to the app as a reminder.
public struct ImportedShortcut: Equatable {
    public let target: AppTarget
    /// Key caps in display order, e.g. ["⌥", "A"] or ["Hyper", "F"].
    public let keys: [String]
    /// The program whose config it came from.
    public var source: ShortcutSource
    public init(target: AppTarget, keys: [String], source: ShortcutSource = .manual) {
        self.target = target
        self.keys = keys
        self.source = source
    }
}

/// Where a suggested shortcut is defined.
public enum ShortcutSource: Equatable, Sendable {
    case aerospace, skhd
    /// [apps.shortcuts] in Thyra's own config.
    case manual

    /// The bundle ID of the app whose icon marks shortcuts from this source; nil for none.
    public var appBundleID: String? {
        switch self {
        case .aerospace: "bobko.aerospace"
        case .skhd, .manual: nil
        }
    }
}

/// A shortcut shown beside an app as a reminder, and where it comes from.
public struct SuggestedShortcut: Equatable, Sendable {
    public let keys: [String]
    public let source: ShortcutSource
}

public enum ShortcutImport {
    /// Reads CFBundleIdentifier from an app bundle's Info.plist without creating an NSBundle,
    /// which CoreFoundation caches along with the full parsed Info.plist for the life of the process.
    public static func bundleIdentifier(at appPath: String) -> String? {
        let plistPath = appPath + "/Contents/Info.plist"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)) else { return nil }
        if data.count > 40, data[0] == 0x3C, let id = xmlTopLevelString(forKey: "CFBundleIdentifier", in: data) {
            return id
        }
        return autoreleasepool {
            guard let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                return nil
            }
            return dict["CFBundleIdentifier"] as? String
        }
    }

    /// Scans an XML plist for a top-level `<key>name</key><string>value</string>` without building
    /// an NSDictionary for the whole file. Returns nil on entities, unexpected structure, or missing key
    /// so the caller falls back to PropertyListSerialization.
    private static func xmlTopLevelString(forKey key: String, in data: Data) -> String? {
        let openDict = Array("<dict>".utf8)
        let closeDict = Array("</dict>".utf8)
        let targetKey = Array("<key>\(key)</key>".utf8)
        let openString = Array("<string>".utf8)
        let closeString = Array("</string>".utf8)
        return data.withUnsafeBytes { raw -> String? in
            let n = raw.count
            let base = raw.bindMemory(to: UInt8.self).baseAddress!
            @inline(__always)
            func matches(_ pat: [UInt8], at idx: Int) -> Bool {
                guard idx + pat.count <= n else { return false }
                return memcmp(base + idx, pat, pat.count) == 0
            }
            var depth = 0
            var i = 0
            while i < n {
                if base[i] != 0x3C { i += 1; continue } // '<'
                if matches(openDict, at: i) {
                    depth += 1
                    i += openDict.count
                    continue
                }
                if matches(closeDict, at: i) {
                    depth -= 1
                    i += closeDict.count
                    continue
                }
                if depth == 1, matches(targetKey, at: i) {
                    var j = i + targetKey.count
                    while j < n, base[j] == 0x20 || base[j] == 0x09 || base[j] == 0x0A || base[j] == 0x0D { j += 1 }
                    guard matches(openString, at: j) else { return nil }
                    let valStart = j + openString.count
                    var k = valStart
                    while k < n, base[k] != 0x3C {
                        if base[k] == 0x26 { return nil } // '&' XML entity: use full parser
                        k += 1
                    }
                    guard matches(closeString, at: k) else { return nil }
                    return String(decoding: UnsafeBufferPointer(start: base + valStart, count: k - valStart), as: UTF8.self)
                }
                i += 1
            }
            return nil
        }
    }

    /// Reads every existing file, choosing the parser from its name (aerospace or skhd).
    public static func load(paths: [String]) -> [ImportedShortcut] {
        paths.flatMap { p -> [ImportedShortcut] in
            let path = (p as NSString).expandingTildeInPath
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
            let name = (path as NSString).lastPathComponent.lowercased()
            if name.contains("aerospace") { return aerospace(text) }
            if name.contains("skhd") { return skhd(text) }
            NSLog("thyra: don't know how to import shortcuts from \(path)")
            return []
        }
    }

    /// Shortcuts per app path. Manual entries (keyed by lowercased app name) win over imported ones.
    public static func resolve(_ imported: [ImportedShortcut], manual: [String: String], apps: [AppEntry],
                               bundleID: (String) -> String?) -> [String: [String]] {
        suggestions(imported, manual: manual, apps: apps, bundleID: bundleID).mapValues(\.keys)
    }

    /// As `resolve`, keeping where each shortcut is defined.
    public static func suggestions(_ imported: [ImportedShortcut], manual: [String: String], apps: [AppEntry],
                                   bundleID: (String) -> String?) -> [String: SuggestedShortcut] {
        var byBundle: [String: SuggestedShortcut] = [:], byName: [String: SuggestedShortcut] = [:]
        for s in imported {
            let found = SuggestedShortcut(keys: s.keys, source: s.source)
            switch s.target {
            case .bundleID(let id): if byBundle[id.lowercased()] == nil { byBundle[id.lowercased()] = found }
            case .name(let n): if byName[n.lowercased()] == nil { byName[n.lowercased()] = found }
            }
        }
        var out: [String: SuggestedShortcut] = [:]
        for app in apps {
            let name = app.name.lowercased()
            if let text = manual[name] { out[app.path] = SuggestedShortcut(keys: keys(fromText: text), source: .manual); continue }
            // Reading a bundle's Info.plist is the slow part, so skip it when nothing is keyed by bundle ID.
            if let keys = byName[name] ?? (byBundle.isEmpty ? nil : bundleID(app.path).flatMap({ byBundle[$0.lowercased()] })) {
                out[app.path] = keys
            }
        }
        return out
    }

    /// Splits a hand-written shortcut like "⌥ W" or "hyper F" into key caps.
    public static func keys(fromText text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).flatMap { token -> [String] in
            let t = String(token)
            if t.allSatisfy({ modifierOrder.contains(String($0)) }) { return t.map(String.init) }
            return [t.lowercased() == "hyper" ? "Hyper" : t]
        }
    }

    // MARK: AeroSpace

    /// Bindings in [mode.main.binding]; other modes are sub-modes whose keys only work after a prefix.
    public static func aerospace(_ text: String) -> [ImportedShortcut] {
        var section = "", out: [ImportedShortcut] = []
        var lines = text.components(separatedBy: .newlines)[...]
        while let raw = lines.popFirst() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[[") { section = ""; continue }
            if line.hasPrefix("[") { section = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")); continue }
            guard section == "mode.main.binding", let eq = line.firstIndex(of: "=") else { continue }
            let binding = line[..<eq].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            var value = String(line[line.index(after: eq)...])
            // Multi-line arrays continue until the closing bracket.
            if value.trimmingCharacters(in: .whitespaces).hasPrefix("[") {
                while !value.contains("]"), let next = lines.popFirst() { value += " " + next }
            }
            let parts = binding.split(separator: "-").map(String.init)
            guard let key = parts.last else { continue }
            let caps = keys(modifiers: parts.dropLast(), key: key)
            for command in quotedStrings(value) {
                for target in targets(in: command) { out.append(ImportedShortcut(target: target, keys: caps, source: .aerospace)) }
            }
        }
        return out
    }

    // MARK: skhd

    /// Lines like `alt - a : open -a Safari` or `cmd + shift - f : open -b com.figma.Desktop`.
    public static func skhd(_ text: String) -> [ImportedShortcut] {
        text.components(separatedBy: .newlines).flatMap { raw -> [ImportedShortcut] in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let colon = line.firstIndex(of: ":") else { return [] }
            let combo = line[..<colon], command = String(line[line.index(after: colon)...])
            guard let dash = combo.lastIndex(of: "-") else { return [] }
            let mods = combo[..<dash].split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            let key = combo[combo.index(after: dash)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !key.contains(" ") else { return [] }
            let caps = keys(modifiers: mods, key: key)
            return targets(in: command).map { ImportedShortcut(target: $0, keys: caps, source: .skhd) }
        }
    }

    // MARK: Matching key presses

    /// The key combo behind displayed caps such as ["⌥", "A"] or ["Hyper", "F"]; nil if a key is unknown.
    public static func combo(forKeys caps: [String]) -> KeyCombo? {
        guard let key = caps.last else { return nil }
        var mods: Modifiers = []
        for cap in caps.dropLast() {
            switch cap {
            case "⌃": mods.insert(.control)
            case "⌥": mods.insert(.option)
            case "⇧": mods.insert(.shift)
            case "⌘": mods.insert(.command)
            case "Hyper", "hyper": mods.formUnion([.control, .option, .shift, .command])
            default: return nil
            }
        }
        let names: [String: String] = [
            "↩": "return", "Esc": "escape", "⌫": "backspace", "Space": "space", "Tab": "tab", "`": "grave",
            "←": "left", "→": "right", "↑": "up", "↓": "down",
        ]
        guard let code = KeyCombo.keyCodes[names[key] ?? key.lowercased()] else { return nil }
        return KeyCombo(keyCode: code, modifiers: mods)
    }

    // MARK: Shared

    static let modifierOrder = ["⌃", "⌥", "⇧", "⌘"]

    static func keys<S: Sequence>(modifiers: S, key: String) -> [String] where S.Element == String {
        var mods = Set<String>()
        for m in modifiers {
            switch m.lowercased() {
            case "ctrl", "control", "lctrl", "rctrl": mods.insert("⌃")
            case "alt", "opt", "option", "lalt", "ralt": mods.insert("⌥")
            case "shift", "lshift", "rshift": mods.insert("⇧")
            case "cmd", "command", "lcmd", "rcmd": mods.insert("⌘")
            case "hyper": mods.formUnion(modifierOrder)
            case "meh": mods.formUnion(["⌃", "⌥", "⇧"])
            default: break
            }
        }
        let caps = mods.count == 4 ? ["Hyper"] : modifierOrder.filter(mods.contains)
        return caps + [keyName(key)]
    }

    static func keyName(_ key: String) -> String {
        let names: [String: String] = [
            "slash": "/", "comma": ",", "period": ".", "semicolon": ";", "backtick": "`", "equal": "=",
            "minus": "-", "quote": "'", "backslash": "\\", "leftsquarebracket": "[", "rightsquarebracket": "]",
            "space": "Space", "tab": "Tab", "enter": "↩", "return": "↩", "esc": "Esc", "escape": "Esc",
            "backspace": "⌫", "delete": "⌫", "left": "←", "right": "→", "up": "↑", "down": "↓",
        ]
        if let n = names[key.lowercased()] { return n }
        return key.count == 1 ? key.uppercased() : key.prefix(1).uppercased() + key.dropFirst()
    }

    /// Apps a shell command opens: `open -a Name`, `open -b id`, or any bundle-id-looking argument
    /// (which covers helper scripts such as `aerospace-home.sh WORKSPACE com.apple.mail`).
    static func targets(in command: String) -> [AppTarget] {
        let tokens = shellTokens(command)
        var out: [AppTarget] = []
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            if t == "-a", i + 1 < tokens.count {
                let name = ((tokens[i + 1] as NSString).lastPathComponent as NSString).deletingPathExtension
                out.append(.name(name)); i += 2; continue
            }
            if t == "-b", i + 1 < tokens.count { out.append(.bundleID(tokens[i + 1])); i += 2; continue }
            if isBundleID(t) { out.append(.bundleID(t)) }
            i += 1
        }
        var seen = Set<AppTarget>()
        return out.filter { seen.insert($0).inserted }
    }

    static func isBundleID(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, !s.contains("/"), !s.contains("$") else { return false }
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(ok.contains) }
            && parts[0].first?.isLetter == true
            && !["sh", "py", "rb", "js", "toml", "json", "txt"].contains(parts.last!.lowercased())
    }

    /// Words of a command line. A quoted word is kept whole (`-a "Google Chrome"`) and is followed by
    /// its own words, so commands nested in `bash -c "…"` are seen too.
    static func shellTokens(_ s: String) -> [String] {
        var tokens: [String] = [], current = "", quote: Character?
        func flush(quoted: Bool = false) {
            guard !current.isEmpty else { return }
            tokens.append(current)
            if quoted && current.contains(where: \.isWhitespace) { tokens += shellTokens(current) }
            current = ""
        }
        for c in s {
            if let q = quote {
                if c == q { quote = nil; flush(quoted: true) } else if c != "\\" { current.append(c) }
            } else if c == "'" || c == "\"" { flush(); quote = c }
            else if c.isWhitespace { flush() }
            else if c != "\\" { current.append(c) }
        }
        flush(quoted: quote != nil)
        return tokens
    }

    /// The strings inside single or double quotes in a TOML value.
    static func quotedStrings(_ value: String) -> [String] {
        var out: [String] = [], current = "", quote: Character?, escaped = false
        for c in value {
            if let q = quote {
                if escaped { current.append(c); escaped = false }
                else if c == "\\" && q == "\"" { escaped = true }
                else if c == q { out.append(current); current = ""; quote = nil }
                else { current.append(c) }
            } else if c == "'" || c == "\"" { quote = c }
        }
        return out
    }
}
