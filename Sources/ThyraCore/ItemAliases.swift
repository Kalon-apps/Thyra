import Foundation

/// Other names for apps and commands, from [aliases.apps] and [aliases.commands]: the root search
/// matches an item by them, and puts the item first when exactly one of them is typed.
public enum ItemAliases {
    /// Aliases typed in the launcher: separated by commas, each trimmed, with empty ones and repeats
    /// (ignoring case) left out.
    public static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// The TOML for a list of aliases: a string for one, an array for more; nil for none.
    public static func literal(_ aliases: [String]) -> String? {
        switch aliases.count {
        case 0: nil
        case 1: ConfigWriter.quote(aliases[0])
        default: "[" + aliases.map(ConfigWriter.quote).joined(separator: ", ") + "]"
        }
    }

    /// The text the search matches for an item: its name, then its aliases.
    public static func searchName(_ name: String, _ aliases: [String]) -> String {
        aliases.isEmpty ? name : name + " " + aliases.joined(separator: " ")
    }

    /// The aliases without the ones in `taken`, ignoring case.
    public static func removing(_ taken: [String], from aliases: [String]) -> [String] {
        let t = Set(taken.map { $0.lowercased() })
        return aliases.filter { !t.contains($0.lowercased()) }
    }
}
