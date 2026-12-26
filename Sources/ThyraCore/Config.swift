import Foundation

public struct ConfigError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public struct RGBA: Equatable {
    public var r, g, b, a: Double

    /// Parses "#RRGGBB" or "#RRGGBBAA".
    public init(hex: String) throws {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else {
            throw ConfigError("invalid color '\(hex)', expected #RRGGBB or #RRGGBBAA")
        }
        let full = s.count == 6 ? (v << 8) | 0xFF : v
        r = Double((full >> 24) & 0xFF) / 255
        g = Double((full >> 16) & 0xFF) / 255
        b = Double((full >> 8) & 0xFF) / 255
        a = Double(full & 0xFF) / 255
    }
}

public struct Config {

    public var hotkey: KeyCombo
    /// Register the installed app as a login item; ignored when not running from an .app bundle.
    public var launchAtLogin: Bool
    /// Apply changes to the config file as soon as it is saved, also while the launcher is open.
    public var liveReload: Bool
    /// Close the launcher when another window or app takes focus; false keeps it open until closed.
    public var closeOnFocusLoss: Bool
    public var show: Show
    public var prefixes: Prefixes
    public var search: Search
    public var appearance: Appearance
    public var keybinds: Keybinds
    public var colorPicker: ColorPicker
    public var macosRefresh: Double
    /// Symbols for built-in commands, keyed by command id; commands without one show "?".
    public var commandSymbols: [String: String]
    /// Ids of commands that are off: not listed, and their hotkeys do nothing.
    public var disabledCommands: Set<String>
    /// [buried]: apps (by name) and commands (by id) left out of the root search; thyra:dredge lists them.
    public var buriedApps: [String]
    public var buriedCommands: [String]
    /// Commands defined under [scripts.<id>], keyed by id without the "script:" prefix.
    public var scripts: [String: ScriptCommand]
    /// Link lists defined under [link_groups.<id>], keyed by id; each is the command "<id>:search".
    public var linkGroups: [String: LinkGroup]
    /// Global hotkeys set for apps, keyed by app name as written.
    public var appHotkeys: [String: KeyCombo]
    /// Global hotkeys set for commands, keyed by command id.
    public var commandHotkeys: [String: KeyCombo]
    /// Hotkeys for commands that work only while the launcher is open, keyed by command id.
    public var launcherHotkeys: [String: KeyCombo]
    /// Shortcuts that open apps elsewhere (e.g. AeroSpace), shown beside them; keyed by lowercased app name.
    public var appShortcuts: [String: String]
    /// [aliases.apps]: other names that find an app, keyed by app name as written.
    public var appAliases: [String: [String]]
    /// [aliases.commands]: other names that find a command, keyed by command id.
    public var commandAliases: [String: [String]]
    /// Window manager configs whose app shortcuts are imported for display.
    public var shortcutImports: [String]
    /// [extensions.<id>] tables by id; each extension reads its own.
    public var extensions: [String: ExtensionSettings]

    public static var standard: Config { try! parse("") }

    /// Parses user TOML layered over the defaults.
    /// The defaults never change, so they are parsed once rather than on every load.
    private static let parsedDefaults = Result { try TOMLParser.parse(defaultTOML) }

    public static func parse(_ text: String) throws -> Config {
        let defaults = try parsedDefaults.get()
        var user: [String: TOMLValue]
        do { user = try TOMLParser.parse(text) } catch let e as TOMLError { throw ConfigError(e.description) }
        // Rename old command references before merging so custom symbols override the defaults.
        for (section, key) in commandTables {
            guard var table = user[section]?.table, var entries = table[key]?.table else { continue }
            for (old, new) in wordCommands {
                if let value = entries.removeValue(forKey: old), entries[new] == nil { entries[new] = value }
            }
            table[key] = .table(entries)
            user[section] = .table(table)
        }
        return try Config(TOMLValue.merge(defaults, user))
    }

    static let wordCommands = ["dictionary:search": "words:dictionary"]
    static let commandTables = [("commands", "symbols"), ("hotkeys", "commands"), ("hotkeys", "launcher"), ("aliases", "commands")]

    public static func load(from url: URL) throws -> Config {
        try parse(try String(contentsOf: url, encoding: .utf8))
    }

    init(_ t: [String: TOMLValue]) throws {
        let root = TOMLValue.table(t)
        func get<T>(_ section: String?, _ key: String, _ f: (TOMLValue) -> T?) throws -> T {
            let node = section.map { root[$0]?[key] } ?? root[key]
            let name = section.map { "\($0).\(key)" } ?? key
            guard let node else { throw ConfigError("missing '\(name)'") }
            guard let v = f(node) else { throw ConfigError("'\(name)' has the wrong type") }
            return v
        }
        func strings(_ s: String, _ k: String) throws -> [String] {
            try get(s, k) { v -> [String]? in
                guard let a = v.array else { return nil }
                let strs = a.compactMap(\.string)
                return strs.count == a.count ? strs : nil
            }
        }
        func stringTable(_ section: String, _ key: String) throws -> [String: String] {
            try get(section, key) { v -> [String: String]? in
                guard let t = v.table else { return nil }
                let strs = t.compactMapValues(\.string)
                return strs.count == t.count ? strs : nil
            }
        }
        func commandIDs(_ section: String, _ key: String) throws -> [String] {
            try strings(section, key).map { Self.wordCommands[$0] ?? $0 }
        }
        func combos(_ k: String) throws -> [KeyCombo] { try strings("keybinds", k).map(KeyCombo.init(parsing:)) }
        func color(_ k: String) throws -> RGBA { try RGBA(hex: try get("appearance", k, \.string)) }
        func num(_ k: String) throws -> Double { try get("appearance", k, \.double) }

        hotkey = try KeyCombo(parsing: try get(nil, "hotkey", \.string))
        launchAtLogin = try get(nil, "launch_at_login", \.bool)
        liveReload = try get(nil, "live_reload", \.bool)
        closeOnFocusLoss = try get(nil, "close_on_focus_loss", \.bool)
        macosRefresh = try get("macos", "refresh", \.double)
        guard (0.5...3600).contains(macosRefresh) else {
            throw ConfigError("macos.refresh must be between 0.5 and 3600 seconds")
        }
        /// A size the panel can be built with: a row height of 0 would end Thyra at every start.
        func size(_ k: String, _ range: ClosedRange<Int>) throws -> Double {
            let value = try num(k)
            guard (Double(range.lowerBound)...Double(range.upperBound)).contains(value) else {
                throw ConfigError("appearance.\(k) must be between \(range.lowerBound) and \(range.upperBound)")
            }
            return value
        }
        let accent = try color("accent")
        let symbols = try get("appearance", "symbols", \.string)
        show = Show(
            apps: try get("show", "apps", \.bool),
            macCommands: try get("show", "mac_commands", \.bool),
            launcherCommands: try get("show", "launcher_commands", \.bool),
            ownCommands: try get("show", "own_commands", \.bool),
            links: try get("show", "links", \.bool),
            webAddresses: try get("show", "web_addresses", \.bool),
            fallbacks: try get("show", "fallbacks", \.bool),
            labels: try get("show", "labels", \.bool),
            hide: try strings("show", "hide")
        )
        prefixes = try Prefixes(kinds: Swift.Dictionary(uniqueKeysWithValues: Prefixes.kinds.map { ($0.name, try get("prefix", $0.name, \.string)) }),
                                commands: stringTable("prefix", "commands"))
        search = Search(
            paths: try strings("search", "paths"),
            maxDepth: try get("search", "max_depth", \.int),
            expanded: try get("search", "expanded", \.bool),
            rankByUsage: try get("search", "rank_by_usage", \.bool),
            agentsLast: try get("search", "agents_last", \.bool),
            agentFolder: try get("search", "agent_folder", \.int),
            keepQuery: try get("search", "keep_query", \.bool),
            linkAliases: try get("search", "link_aliases", \.bool),
            linkFavicons: try get("search", "link_favicons", \.bool),
            anyWordOrder: try get("search", "any_word_order", \.bool),
            fallbacks: try commandIDs("search", "fallbacks")
        )
        appearance = Appearance(
            width: try size("width", 100...10000),
            height: try size("height", 100...10000),
            topOffset: try num("top_offset"),
            rowHeight: try size("row_height", 8...400),
            padding: try num("padding"),
            font: try get("appearance", "font", \.string),
            fontSize: try size("font_size", 4...200),
            background: try color("background"),
            foreground: try color("foreground"),
            dimmed: try color("dimmed"),
            accent: accent,
            symbols: symbols.isEmpty ? accent : try RGBA(hex: symbols),
            working: try color("working"),
            blockedAgent: try color("blocked_agent"),
            selection: try color("selection"),
            border: try color("border"),
            borderWidth: try num("border_width"),
            cornerRadius: try num("corner_radius"),
            glass: try get("appearance", "glass", \.bool),
            showIcons: try get("appearance", "show_icons", \.bool),
            footer: try get("appearance", "footer", \.bool),
            terminalFit: try get("appearance", "terminal_fit", \.bool),
            actionsMenu: try { () throws -> String in
                let side = try get("appearance", "actions_menu", \.string)
                guard side == "left" || side == "right" else {
                    throw ConfigError("appearance.actions_menu must be left or right, not '\(side)'")
                }
                return side
            }(),
            actionsSearch: try get("appearance", "actions_search", \.bool),
            placeholder: try get("appearance", "placeholder", \.string)
        )
        keybinds = Keybinds(
            next: try combos("next"),
            previous: try combos("previous"),
            launch: try combos("launch"),
            close: try combos("close"),
            clear: try combos("clear"),
            back: try combos("back"),
            actions: try combos("actions"),
            setHotkey: try combos("set_hotkey"),
            quit: try combos("quit"),
            forceQuit: try combos("force_quit"),
            restart: try combos("restart"),
            zoomIn: try combos("zoom_in"),
            zoomOut: try combos("zoom_out"),
            zoomReset: try combos("zoom_reset"),
            scrollUp: try combos("scroll_up"),
            scrollDown: try combos("scroll_down"),
            toggleAgents: try combos("toggle_agents"),
            openInApp: try combos("open_in_app"),
            toggle: try combos("toggle"),
            closeAgent: try combos("close_agent"),
            saveLink: try combos("save_link"),
            setAlias: try combos("set_alias"),
            copy: try combos("copy"),
            uninstall: try combos("uninstall"),
            disableCommand: try combos("disable_command"),
            bury: try combos("bury")
        )
        func hotkeys(_ key: String) throws -> [String: KeyCombo] {
            try stringTable("hotkeys", key).filter { !$0.value.isEmpty }.mapValues(KeyCombo.init(parsing:))
        }
        let colorHotkey = try get("color_picker", "hotkey", \.string)
        let formatName = try get("color_picker", "format", \.string)
        guard let format = ColorFormat(rawValue: formatName.lowercased()) else {
            throw ConfigError("color_picker.format must be hex, rgb or hsl, not '\(formatName)'")
        }
        colorPicker = ColorPicker(
            hotkey: colorHotkey.isEmpty ? nil : try KeyCombo(parsing: colorHotkey),
            format: format,
            maxItems: max(1, try get("color_picker", "max_items", \.int)),
            placeholder: try get("color_picker", "placeholder", \.string)
        )
        commandSymbols = try stringTable("commands", "symbols")
        disabledCommands = Set(try commandIDs("commands", "disabled"))
        buriedApps = try strings("buried", "apps")
        buriedCommands = try commandIDs("buried", "commands")
        scripts = try ScriptCommand.parse(root["scripts"])
        linkGroups = try LinkGroup.parse(root["link_groups"])
        appHotkeys = try hotkeys("apps")
        commandHotkeys = try hotkeys("commands")
        launcherHotkeys = try hotkeys("launcher")
        shortcutImports = try strings("apps", "import")
        var exts: [String: ExtensionSettings] = [:]
        for (id, value) in root["extensions"]?.table ?? [:] {
            guard let table = value.table else { throw ConfigError("'extensions.\(id)' must be a table") }
            exts[id] = ExtensionSettings(id: id, table: table)
        }
        extensions = exts
        func aliasTable(_ key: String) throws -> [String: [String]] {
            try get("aliases", key) { v -> [String: [String]]? in
                guard let t = v.table else { return nil }
                var out: [String: [String]] = [:]
                for (k, x) in t {
                    let list: [String]
                    if let s = x.string { list = [s] } else if let a = x.array, a.allSatisfy({ $0.string != nil }) {
                        list = a.compactMap(\.string)
                    } else { return nil }
                    let clean = list.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    if !clean.isEmpty { out[k] = clean }
                }
                return out
            }
        }
        appAliases = try aliasTable("apps")
        commandAliases = try aliasTable("commands")
        appShortcuts = Swift.Dictionary(try stringTable("apps", "shortcuts").map { ($0.key.lowercased(), $0.value) },
                                        uniquingKeysWith: { a, _ in a })
    }
}

public enum ConfigLocation {
    public static var url: URL {
        let env = ProcessInfo.processInfo.environment
        let base = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return base.appendingPathComponent("thyra/config.toml")
    }

    /// Writes the default config if none exists yet.
    @discardableResult
    public static func ensureExists() throws -> URL {
        let url = self.url
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Config.defaultTOML.write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }
}
