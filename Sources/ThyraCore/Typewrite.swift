/// clipboard:typewrite: the clipboard as key presses, for fields that refuse a paste.
public enum Typewrite {
    public enum Stroke: Equatable, Sendable {
        /// Typed as text, whatever the keyboard layout.
        case text(String)
        /// A key by its virtual key code: Return (36) or Tab (48).
        case key(UInt16)
    }

    /// One stroke per character. A line break is Return and a tab is Tab. Line breaks at the end
    /// are left out, so a copied line does not submit the form it is typed into.
    public static func strokes(_ text: String) -> [Stroke] {
        // Preserve Swift's extended grapheme boundaries, including CRLF and joined emoji.
        let characters = text.map { String($0) }
        guard let codes = try? LuaPlugin.call("clipboard:typewrite", "strokes", characters, as: [UInt16].self),
              codes.count <= characters.count, codes.allSatisfy({ $0 == 0 || $0 == 36 || $0 == 48 }) else { return [] }
        return zip(characters, codes).map { text, code in code == 0 ? .text(text) : .key(code) }
    }
}
