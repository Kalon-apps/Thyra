import Foundation

/// Small edits to the user's config file that keep everything else (comments, order, spacing) as written.
public enum ConfigWriter {
    /// Sets `key = "value"` in `[table]`, or removes the key when `value` is nil.
    /// A missing table is appended at the end of the file.
    public static func set(_ text: String, table: String, key: String, value: String?) -> String {
        set(text, table: table, key: key, literal: value.map(quote))
    }

    /// Sets `key = literal`, where the literal is TOML as written (e.g. `true`, `16`, `["a", "b"]`), in
    /// `[table]` (nil for the top of the file, before any table), or removes the key when `literal` is nil.
    /// A value spread over several lines (a long array) is replaced whole.
    public static func set(_ text: String, table: String?, key: String, literal: String?) -> String {
        // Removing or changing a renamed command must also clear its old spelling.
        var text = text
        if let table, Config.commandTables.contains(where: { $0 + "." + $1 == table }),
           let old = Config.wordCommands.first(where: { $0.value == key })?.key {
            text = set(text, table: table, key: old, literal: nil)
        }
        var lines = text.components(separatedBy: "\n")
        let line = literal.map { "\(tomlKey(key)) = \($0)" }
        let start: Int
        if let table {
            let header = "[\(table)]"
            // Read as TOML, so that a comment, inner spaces or a Windows line end don't hide the header.
            let wanted = try? TOMLParser.parse(header)
            guard let h = lines.firstIndex(where: {
                let l = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                return l == header || l.hasPrefix("[") && wanted != nil && (try? TOMLParser.parse(l)) == wanted
            }) else {
                guard let line else { return text }
                var out = text
                if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
                return out + "\n\(header)\n\(line)\n"
            }
            start = h + 1
        } else {
            start = 0
        }
        var end = start
        while end < lines.count, !lines[end].trimmingCharacters(in: .whitespaces).hasPrefix("[") || isValueLine(lines, end, start) { end += 1 }
        // The section's entries, each with the lines it spans.
        var entries: [(key: String, lines: Range<Int>)] = []
        var i = start
        while i < end {
            if let (k, next) = entry(lines, at: i, before: end) { entries.append((k, i..<next)); i = next } else { i += 1 }
        }
        if let found = entries.first(where: { $0.key == key }) {
            if let line { lines.replaceSubrange(found.lines, with: [line]) } else { lines.removeSubrange(found.lines) }
        } else if let line {
            // After the section's last key, so comments introducing the next table stay with it.
            let at = entries.last.map { $0.lines.upperBound } ?? start
            if table == nil && entries.isEmpty {
                // At the top: after the opening comments, before the first table.
                let firstTable = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("[") } ?? lines.count
                lines.insert(contentsOf: [line, ""], at: firstTable)
            } else {
                lines.insert(line, at: at)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Whether line `i` is the continuation of a value that started above (e.g. an array element
    /// starting with "["), rather than a table header.
    private static func isValueLine(_ lines: [String], _ i: Int, _ start: Int) -> Bool {
        var j = i - 1
        while j >= start {
            if let (_, next) = entry(lines, at: j, before: lines.count) { return next > i }
            if lines[j].trimmingCharacters(in: .whitespaces).hasPrefix("[") { return false }
            j -= 1
        }
        return false
    }

    /// The key set by the entry starting at line `i` and the line after it, joining lines while the
    /// value is unfinished; nil for comments, blanks and headers.
    static func entry(_ lines: [String], at i: Int, before end: Int) -> (String, Int)? {
        let first = lines[i].trimmingCharacters(in: .whitespaces)
        guard !first.isEmpty, !first.hasPrefix("#"), !first.hasPrefix("["), first.contains("=") else { return nil }
        var text = lines[i]
        var j = i + 1
        while true {
            if let k = keyOf(text) { return (k, j) }
            guard j < min(end, i + 200) else { return nil }
            text += "\n" + lines[j]
            j += 1
        }
    }

    /// The key a `key = value` line sets, or nil for comments, blanks and anything else.
    static func keyOf(_ line: String) -> String? {
        guard let parsed = try? TOMLParser.parse(line), parsed.count == 1, let (k, v) = parsed.first,
              v.table == nil else { return nil }
        return k
    }

    static func tomlKey(_ key: String) -> String {
        key.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil ? key : quote(key)
    }

    public static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
