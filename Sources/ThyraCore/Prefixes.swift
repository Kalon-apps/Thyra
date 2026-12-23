import Foundation

/// [prefix]: kinds of rows that the root search lists only after a prefix, so that the normal list stays
/// short. ";wall" looks among the commands whose prefix is ";", and "wall" among everything without one.
public struct Prefixes: Equatable {
    /// The kinds of rows by their names in the config, and what a person calls them. The names are those of
    /// [show], and for the rows of an extension the extension's.
    public static let kinds: [(name: String, title: String)] = [
        ("apps", "Apps"), ("mac_commands", "Commands of this Mac"), ("launcher_commands", "Launcher commands"),
        ("own_commands", "Your commands"), ("links", "Saved links"), ("web_addresses", "Web addresses"),
        ("fallbacks", "Fallback commands"), ("files", "Files"), ("system_settings", "System settings"),
        ("calculator", "Sums"), ("natural_calc", "Dates, units and money"), ("brew", "Homebrew"), ("steam", "Games"),
        ("rex", "Agents in Rex"), ("herdr", "Agents in Herdr"), ("semantic", "Apps by what they do"),
    ]

    /// The prefix of each kind, and of each beginning of command ids. In small letters; empty for none.
    private let kinds: [String: String]
    private let commands: [String: String]
    /// Every prefix there is, the longest first.
    public let all: [String]

    public init(kinds: [String: String] = [:], commands: [String: String] = [:]) throws {
        self.kinds = kinds.mapValues { $0.lowercased() }
        self.commands = commands.filter { !$0.key.isEmpty }.mapValues { $0.lowercased() }
        all = Set(Array(self.kinds.values) + Array(self.commands.values)).filter { !$0.isEmpty }
            .sorted { ($1.count, $0) < ($0.count, $1) }
        for prefix in all {
            guard let problem = Self.problem(prefix) else { continue }
            let owner = names(behind: prefix) { _ in nil }.first ?? ""
            throw ConfigError("\"\(prefix)\" can't be the prefix of \(owner): \(problem)")
        }
    }

    /// The prefix of a kind of row; empty for none.
    public func prefix(of kind: String) -> String { kinds[kind] ?? "" }

    /// The prefix of a command: what the longest beginning of its id says, or else its kind's.
    public func prefix(ofCommand id: String, kind: String) -> String {
        let group = commands.keys.filter(id.hasPrefix).max { $0.count < $1.count }
        return group.flatMap { commands[$0] } ?? prefix(of: kind)
    }

    /// The prefix that begins the typed text, and the text after it. Without one, the text as it is.
    public func split(_ typed: String) -> (prefix: String, text: String) {
        for prefix in all {
            if let text = Self.text(of: typed, after: prefix) { return (prefix, text) }
        }
        return ("", typed)
    }

    private static func text(of typed: String, after prefix: String) -> String? {
        var rest = typed.drop(while: \.isWhitespace)
        for letter in prefix {
            guard let next = rest.popFirst(), next == letter || next.lowercased() == String(letter) else { return nil }
        }
        // "b" does not begin "brave", only "b rave".
        if let last = prefix.last, last.isLetter || last.isNumber, rest.first?.isWhitespace != true { return nil }
        return String(rest.drop(while: \.isWhitespace))
    }

    /// What to type to find `text` behind a prefix.
    public static func typed(_ prefix: String, _ text: String) -> String {
        prefix.isEmpty ? text : prefix + " " + text
    }

    /// What a prefix finds, in words: "Saved links", "Work commands". `title` gives the name of a command,
    /// for one that has a prefix of its own.
    public func names(behind prefix: String, title: (String) -> String?) -> [String] {
        guard !prefix.isEmpty else { return [] }
        return Self.kinds.filter { kinds[$0.name] == prefix }.map(\.title)
            + commands.filter { $0.value == prefix }.keys.sorted().map { title($0) ?? Self.name(ofGroup: $0) }
    }

    /// "script:lua:work-" is "Work commands".
    private static func name(ofGroup beginning: String) -> String {
        let words = beginning.replacingOccurrences(of: "^script:(lua:)?", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        return words.isEmpty ? "Your commands" : words.prefix(1).uppercased() + words.dropFirst() + " commands"
    }

    /// Why a prefix can't work, or nil.
    private static func problem(_ prefix: String) -> String? {
        if prefix.first?.isWhitespace == true || prefix.last?.isWhitespace == true { return "it begins or ends with a space" }
        // Typing "-5 + 3" or "2 * 3" would look for "5 + 3" and "* 3" behind it.
        if let first = prefix.first, "0123456789.(-".contains(first), prefix.allSatisfy("0123456789._()+-*x/%^ ".contains) {
            return "a sum can begin like that"
        }
        return nil
    }
}
