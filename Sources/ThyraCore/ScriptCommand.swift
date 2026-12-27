import Foundation

public struct ScriptCommand: Equatable, Sendable {
    public static let prefix = "script:"
    /// What a command may say about itself; anything else is refused. The app's Info.plist lists the same
    /// words, so a program that writes commands can see what this version takes.
    public static let keys = ["name", "description", "run", "symbol", "app", "words", "argument", "output", "cwd", "timeout", "confirm",
                              "choices", "search_choices"]

    /// An override uses its original catalog key for hotkeys, usage and aliases.
    public static func commandID(_ key: String) -> String {
        LuaPlugin.ids.contains(key) ? key : prefix + key
    }

    public enum Output: String, CaseIterable, Sendable {
        case silent, copy, paste, show, notify, items, search
    }

    public let name: String
    public var description: String? = nil
    public var semanticDescription: String {
        if let description { return "\(name): \(description)" }
        return CommandDescriptions.script(name: name)
    }
    public let run: String
    public let symbol: String?
    public let argument: String?
    public let output: Output
    public let cwd: String?
    public let timeout: TimeInterval
    public let confirm: Bool
    /// The app whose icon it shows instead of its symbol: a path or a bundle identifier.
    public var app: String? = nil
    /// Words that find it although nobody sees them.
    public var words: String? = nil
    /// What its argument can be. They are shown as a list to choose from, without running anything.
    public var choices: [String] = []
    /// The root search finds the choices too, once something is typed.
    public var searchChoices = false
    public var isList: Bool { output == .items || output == .search }
    var lua: LuaCommands.Module? = nil

    /// Quotes the expansion as one shell word. The query itself stays out of the shell source.
    var shellCommand: String { run.replacingOccurrences(of: "{query}", with: "\"${THYRA_QUERY}\"") }

    static func parse(_ value: TOMLValue?) throws -> [String: ScriptCommand] {
        guard let value else { return [:] }
        guard let scripts = value.table else { throw ConfigError("'scripts' must be a table") }
        var commands: [String: ScriptCommand] = [:]
        for id in scripts.keys.sorted() {
            let path = "scripts.\(id)"
            guard !id.isEmpty, id.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
            }) else {
                throw ConfigError("'\(path)' has an invalid id. Use letters, digits, '_' or '-'")
            }
            guard let table = scripts[id]?.table else { throw ConfigError("'\(path)' must be a table") }

            if let unknown = table.keys.sorted().first(where: { !keys.contains($0) }) {
                throw ConfigError("unknown script setting '\(path).\(unknown)'")
            }

            func read<T>(_ key: String, as field: KeyPath<TOMLValue, T?>, expected: String) throws -> T? {
                guard let value = table[key] else { return nil }
                guard let result = value[keyPath: field] else {
                    throw ConfigError("'\(path).\(key)' must be \(expected)")
                }
                return result
            }

            func string(_ key: String) throws -> String? {
                guard let value = try read(key, as: \.string, expected: "a string") else { return nil }
                guard !value.contains("\0"), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ConfigError("'\(path).\(key)' must be a non-empty string without null characters")
                }
                return value
            }

            guard let run = try string("run") else { throw ConfigError("missing '\(path).run'") }
            let outputName = try string("output") ?? "silent"
            guard let output = Output(rawValue: outputName) else {
                let choices = Output.allCases.map(\.rawValue).joined(separator: ", ")
                throw ConfigError("'\(path).output' must be one of \(choices)")
            }
            let timeout = try read("timeout", as: \.double, expected: "a number of seconds") ?? 30
            guard timeout.isFinite, timeout > 0 else {
                throw ConfigError("'\(path).timeout' must be a finite number greater than zero")
            }

            let choices = try (read("choices", as: \.array, expected: "a list of texts") ?? []).map { choice in
                guard let text = choice.string, !text.contains("\0"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ConfigError("'\(path).choices' must be a list of non-empty texts")
                }
                return text
            }
            guard choices.isEmpty || (output != .items && output != .search) else {
                throw ConfigError("'\(path)' has choices, so its output can't be \(output.rawValue)")
            }

            commands[id] = try ScriptCommand(name: string("name") ?? id, description: string("description"),
                                             run: run, symbol: string("symbol"),
                                             argument: string("argument"), output: output, cwd: string("cwd"),
                                             timeout: timeout, confirm: read("confirm", as: \.bool, expected: "a boolean") ?? false,
                                             app: string("app"), words: string("words"), choices: choices,
                                             searchChoices: read("search_choices", as: \.bool, expected: "a boolean") ?? false)
        }
        return commands
    }
}

/// A structured result opens a web link, runs a program or copies its title.
public struct ScriptItem: Decodable, Sendable {
    public let title: String
    public let label: String?
    public let detail: String?
    public let url: URL?

    public let symbol: String?
    public let actions: [Action]?

    public struct Action: Decodable, Sendable {
        public let title: String
        public let url: URL?
        public let copy: String?
        /// A program by its full path, and its arguments, each as it is: no shell reads them.
        public let run: [String]?
        /// What an action may say. The app's Info.plist lists the same words, as for `ScriptCommand.keys`.
        public static let keys = ["title", "url", "copy", "run"]
    }

    public static func decode(_ text: String) throws -> [ScriptItem] {
        let items = try JSONDecoder().decode([ScriptItem].self, from: Data(text.utf8))
        for item in items {
            guard !item.title.isEmpty else { throw ConfigError("Missing item title") }
            for action in item.actions ?? [] {
                guard !action.title.isEmpty, [action.url != nil, action.copy != nil, action.run != nil].filter({ $0 }).count == 1 else {
                    throw ConfigError("Expected an action title and one URL, copy or run value")
                }
                if let run = action.run, run.first?.hasPrefix("/") != true || run.contains(where: { $0.contains("\0") }) {
                    throw ConfigError("Expected the full path of a program for \(action.title)")
                }
            }
            for url in [item.url].compactMap({ $0 }) + (item.actions ?? []).compactMap(\.url) {
                guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
                      url.host?.isEmpty == false else { throw ConfigError("Invalid web address for \(item.title)") }
            }
        }
        return items
    }
}
