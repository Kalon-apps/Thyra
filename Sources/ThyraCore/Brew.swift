import Foundation

/// Reading `brew install` / `brew uninstall` / `brew upgrade` searches and output, for the brew entry in the launcher.
public enum Brew {
    public enum Action: String, Sendable, Decodable {
        case install, uninstall, upgrade

        /// Words for the entry: "Install", "Installing", "Installed"; "Upgrade", "Upgrading", "Upgraded".
        public var verb: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        private var stem: String { verb.hasSuffix("e") ? String(verb.dropLast()) : verb }
        public var ongoing: String { stem + "ing" }
        public var past: String { stem + "ed" }
    }

    /// The action and the words after it in a search, e.g. (.install, ["--cask", "firefox"]); nil when
    /// the query isn't a brew install/uninstall or names nothing yet. "remove" and "rm" mean uninstall.
    /// "brew upgrade" needs no name: on its own it upgrades everything.
    public static func command(fromQuery query: String) -> (action: Action, args: [String])? {
        // Nearly every search is not a brew command: tell from its first letter, before splitting it up.
        if let first = query.utf8.first(where: { $0 > 0x20 }), first < 0x80, first | 0x20 != UInt8(ascii: "b") { return nil }
        struct Command: Decodable {
            let action: Action
            let args: [String]
        }
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count >= 2, words[0].lowercased() == "brew" else { return nil }
        guard let result = try? LuaPlugin.call("brew:install", "command", words, as: Command?.self) else { return nil }
        return (result.action, result.args)
    }

    public static func arguments(_ action: Action, _ args: [String]) -> [String]? {
        guard let result = try? LuaPlugin.call("brew:" + action.rawValue, "arguments", args, as: [String].self),
              result.first == action.rawValue, result.dropFirst().elementsEqual(args),
              action == .upgrade || !args.isEmpty else { return nil }
        return result
    }

    public static func completion(_ action: Action, _ args: [String], last: String?) -> String {
        let input: [String: Any] = ["args": args, "last": last ?? ""]
        return (try? LuaPlugin.call("brew:" + action.rawValue, "completion", input, as: String.self)) ?? action.past
    }

    public struct Progress: Decodable {
        public let latest: String?
        public let reason: String?
        let error: Bool
    }

    public static func progress(_ lines: [String]) -> Progress? {
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        return try? LuaPlugin.call("brew:install", "progress", trimmed, as: Progress.self)
    }

    public static func status(forLine raw: String) -> String? { progress([raw])?.latest }
    public static func isError(_ line: String) -> Bool { progress([line])?.error ?? false }
}

extension Brew {
    public struct Catalog: Sendable {
        private let packages: [[String]]
        private let index: SearchIndex

        public init(formulae: String, casks: String) {
            func entries(_ text: String, _ flag: String) -> [[String]] {
                text.split(whereSeparator: \.isNewline).compactMap { name in
                    guard !name.hasPrefix("-"), !name.contains(where: \.isWhitespace) else { return nil }
                    return [flag, String(name)]
                }
            }
            packages = (entries(formulae, "--formula") + entries(casks, "--cask")).sorted { $0[1] < $1[1] }
            index = SearchIndex(names: packages.map { $0[1] })
        }

        public func matches(_ args: [String]) -> [[String]] {
            let flag = args.first.flatMap { ["--formula", "--cask"].contains($0) ? $0 : nil }
            let words = args.dropFirst(flag == nil ? 0 : 1)
            guard !words.contains(where: { $0.hasPrefix("-") }) else { return [] }
            let ids = words.isEmpty ? Array(packages.indices) : index.rank(words.joined(separator: " "))
            return ids.lazy.map { packages[$0] }.filter { flag == nil || $0[0] == flag }.prefix(12).map { $0 }
        }
    }
}
