import AppKit
import ThyraCore

/// Thyra's own commands: thyra:restart quits Thyra and opens it again;
/// thyra:settings and thyra:keybinds list the settings, and the shortcuts (the launcher hotkey,
/// [keybinds] and [hotkeys.*]), to search, each one's documentation beside the list; thyra:extensions
/// lists the extensions, each one's commands beside the list; Enter (or keybinds.toggle, space) turns one on or off. Enter flips a
/// true/false one; a setting with fixed choices lists them, a list of text shows its entries to add to
/// and remove, and any other takes a typed value, checked as you type. Changes are written into the
/// config file, which keeps its comments and layout, and only when Thyra would still load it.
/// thyra:usage lists every command with how many times it was run, by the launcher or a hotkey, the
/// most used first; Enter puts the command in the root search. thyra:about says what Thyra is based on.
@MainActor
final class ThyraExtension: LauncherExtension {
    static let id = "thyra"
    private let host: ExtensionHost
    private let reload: () -> Void
    /// The list an edit returns to, and what was typed in it.
    private var list = List.settings
    private var listQuery = ""
    /// Whether thyra:settings and thyra:keybinds are listed.
    private var showSettings = true, showKeybinds = true, showExtensions = true
    /// An extension's commands by id, with their scope, e.g. "thyra:settings"; set by the app delegate.
    var extensionCommands: (String) -> [String] = { _ in [] }
    /// What is wrong with config.toml; set by the app delegate, like `findConfig`, which says where it is.
    var configProblem: () -> String? = { nil }
    var findConfig: () throws -> URL = { try ConfigLocation.ensureExists() }

    private enum List: String {
        case settings, keybinds, extensions

        func contains(_ s: Setting) -> Bool {
            if self == .extensions { return s.table.count == 2 && s.table[0] == "extensions" && s.key == "enabled" }
            let shortcut = s.path == "hotkey" || s.table.first == "keybinds" || s.table.first == "hotkeys"
            return self == .keybinds ? shortcut : !shortcut
        }
    }

    init(host: ExtensionHost, reload: @escaping () -> Void) {
        self.host = host
        self.reload = reload
    }

    func apply(_ s: ExtensionSettings) throws {
        showSettings = try s.bool("settings")
        showKeybinds = try s.bool("keybinds")
        showExtensions = try s.bool("extensions")
    }

    var commands: [Command] {
        var all = [Command(id: "restart") { Self.restartApp() },
         Command(id: "accessibility", customTitle: "Thyra Accessibility", stateTitle: {
             AXIsProcessTrusted() ? "Thyra Accessibility · Allowed" : "Thyra Accessibility · Access needed"
         }, defaultSymbol: "accessibility") {
             // Asking puts Thyra into the list of System Settings, where it only needs to be switched on.
             if !AXIsProcessTrusted() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
             if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                 NSWorkspace.shared.open(url)
             }
         },
         Command(id: "usage", keepsOpen: true) { [unowned self] in host.present(usageMode, "") },
         Command(id: "settings", keepsOpen: true) { [unowned self] in host.present(listMode(.settings), "") },
         Command(id: "keybinds", keepsOpen: true) { [unowned self] in host.present(listMode(.keybinds), "") },
         Command(id: "prefixes", customTitle: "Prefixes", keepsOpen: true) { [unowned self] in host.present(prefixesMode, "") },
         Command(id: "extensions", keepsOpen: true) { [unowned self] in host.present(listMode(.extensions), "") }]
        all.append(Command(id: "about", customTitle: "About Thyra", keepsOpen: true, defaultSymbol: "thyra") { [unowned self] in host.present(aboutMode, "") })
        all.removeAll { ($0.id == "settings" && !showSettings) || ($0.id == "keybinds" && !showKeybinds)
            || ($0.id == "extensions" && !showExtensions) }
        return all
    }

    /// Every prefix and what it finds; Enter types it into the root search.
    var prefixesMode: PanelMode {
        PanelMode(name: "prefixes", placeholder: "search prefixes", search: { [unowned self] q in
            let all = host.scopes()
            guard !all.isEmpty else { return PanelResults([.hint("No prefixes yet. Give a kind of row one under [prefix] in the settings")]) }
            let shown = q.trimmingCharacters(in: .whitespaces).isEmpty ? all : all.filter { $0.prefix == q.lowercased() } + Fuzzy.rank(q, all, limit: .max, name: { $0.finds })
            return PanelResults(shown.map { one in
                PanelItem(title: one.finds, symbol: "text.magnifyingglass", shortcut: [one.prefix], keepsOpen: true) { [unowned self] in
                    host.root(Prefixes.typed(one.prefix, ""))
                }
            })
        }, onClose: host.backToRoot)
    }

    /// The picture, the version, and whose work Thyra is based on. Enter opens the source of Thyra.
    var aboutMode: PanelMode {
        PanelMode(name: "about", placeholder: "about Thyra", search: { _ in
            func open(_ link: String) { _ = NSWorkspace.shared.open(URL(string: link)!) }
            return PanelResults([PanelItem(
                title: "About Thyra", symbol: "thyra", restoresFocus: false,
                detail: {
                    PanelDetail(id: "about", preview: .page { frame, a, font in
                        AboutView(frame: frame, appearance: a, font: font, info: Bundle.main.infoDictionary ?? [:], resources: Bundle.main.resourceURL)
                    })
                },
                launchTitle: "Open the Source of Thyra", extraActions: [PanelAction(title: "Open raymarch", shortcut: nil) { open(Origin.link) }]
            ) { open(Origin.source) }])
        }, onClose: host.backToRoot, showsDetail: true, detailOnly: true)
    }

    /// Every command and how many times it was run, the most used first.
    var usageMode: PanelMode {
        PanelMode(name: "thyra-usage", placeholder: "command usage", search: { [unowned self] q in
            let all = host.catalog()
            var rows: [(id: String, name: String, uses: Int)] = []
            for (key, name) in zip(all.keys, all.names) where key.hasPrefix("command:") {
                rows.append((String(key.dropFirst("command:".count)), name, host.uses(key)))
            }
            rows.sort { a, b in a.uses != b.uses ? a.uses > b.uses : a.name < b.name }
            if !q.trimmingCharacters(in: .whitespaces).isEmpty { rows = Fuzzy.rank(q, rows, limit: .max, name: { $0.name }) }
            let shown = rows
            return PanelResults(count: shown.count) { [unowned self] i in
                let r = shown[i]
                let label = r.uses == 0 ? "Not used" : r.uses == 1 ? "1 use" : "\(r.uses) uses"
                return PanelItem(title: r.name, symbol: host.symbol(r.id, "command"),
                                 kind: ItemKind(label: label, standalone: true), keepsOpen: true) { [unowned self] in host.root(command: r.id, r.name) }
            }
        }, onClose: host.backToRoot)
    }

    /// Quits, then opens Thyra again once this process has exited.
    private static func restartApp() {
        let bundle = Bundle.main.bundlePath
        let target = bundle.hasSuffix(".app") ? bundle : Bundle.main.executablePath ?? bundle
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; open \"$2\"", "sh",
                       String(ProcessInfo.processInfo.processIdentifier), target]
        do { try p.run() } catch { NSLog("thyra: restart: \(error)"); return }
        NSApp.terminate(nil)
    }

    /// The user's config as it is in the file.
    private var written: String { (try? String(contentsOf: findConfig(), encoding: .utf8)) ?? "" }

    /// Every setting; a file with a mistake gives the defaults, and `configProblem` says so.
    private func settings() -> [Setting] {
        do { return try SettingsCatalog.list(user: written) } catch {
            NSLog("thyra: settings: \(error)")
            return (try? SettingsCatalog.list(user: "")) ?? []
        }
    }

    /// The settings, as the command opens them.
    var settingsMode: PanelMode { listMode(.settings) }

    private func listMode(_ which: List) -> PanelMode {
        PanelMode(name: which.rawValue, placeholder: "search \(which.rawValue)", search: { [unowned self] q in
            list = which
            listQuery = q
            let all = settings().filter(which.contains)
            let name: (Setting) -> String = { which == .extensions ? $0.table[1] : $0.path }
            let shown = q.trimmingCharacters(in: .whitespaces).isEmpty ? all : Fuzzy.rank(q, all, limit: .max, name: name)
            // While the file has a mistake no change counts, and a list of its settings may be of the defaults.
            let problem = AppDelegate.isBlank(q) ? configProblem().map(message) : nil
            return PanelResults(count: shown.count + (problem == nil ? 0 : 1)) { [unowned self] i in
                if let problem, i == 0 { return problem }
                let s = shown[problem == nil ? i : i - 1]
                return which == .extensions ? row(s, title: name(s), detail: extensionDetail) : row(s)
            }
        }, onClose: host.backToRoot, showsDetail: true, toggles: which == .extensions)
    }

    /// A setting in the list: Enter flips a true/false one and opens the editor for any other.
    private func row(_ s: Setting, title: String? = nil, detail: ((Setting) -> PanelDetail)? = nil) -> PanelItem {
        PanelItem(title: title ?? s.path, symbol: symbol(s), image: swatch(s),
                  kind: ItemKind(label: SettingsCatalog.display(s.value), standalone: true), keepsOpen: true,
                  detail: { [unowned self] in (detail ?? self.detail)(s) }) { [unowned self] in
            if let on = s.value.bool {
                if let error = write(s, literal: on ? "false" : "true") { NSLog("thyra: \(error)") }
            } else {
                edit(s)
            }
        }
    }

    private func symbol(_ s: Setting) -> String {
        if let on = s.value.bool { return on ? "checkmark.square" : "square" }
        if s.choices != nil { return "list.bullet.circle" }
        if s.value.array != nil { return "list.bullet" }
        if s.value.int != nil || s.value.double != nil { return "number" }
        return "textformat"
    }

    /// A color setting's color, drawn as a rounded square; nil for others or an empty color.
    private func swatch(_ s: Setting, _ text: String? = nil) -> NSImage? {
        guard s.isColor, let hex = text ?? s.value.string, let c = try? RGBA(hex: hex) else { return nil }
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4)
            NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a).setFill()
            path.fill()
            NSColor.gray.withAlphaComponent(0.6).setStroke()
            path.stroke()
            return true
        }
    }

    /// An extension in thyra:extensions: the commands it adds, one a line.
    private func extensionDetail(_ s: Setting) -> PanelDetail {
        let id = s.table[1], commands = extensionCommands(id)
        return PanelDetail(id: "extension \(id)", preview: .text(commands.isEmpty ? "No commands." : commands.joined(separator: "\n")))
    }

    /// What the setting is for, beside the list: its documentation, then its value, default and type.
    private func detail(_ s: Setting) -> PanelDetail {
        var info: [(label: String, value: String, iconPath: String?)] = [
            ("Value", SettingsCatalog.display(s.value), nil),
            ("Default", s.defaultValue.map(SettingsCatalog.display) ?? "none", nil),
            ("Type", s.typeName, nil),
        ]
        if let c = s.choices { info.append(("Choices", c.joined(separator: ", "), nil)) }
        info.append(("Changed", s.isSet && s.value != s.defaultValue ? "yes" : "no", nil))
        let doc = s.doc.isEmpty ? "No description." : s.doc
        return PanelDetail(id: "\(s.path)=\(SettingsCatalog.literal(s.value))", preview: .text(doc), information: info)
    }

    /// Opens the editor that fits the value: a list of choices, a list's entries, or a typed value.
    private func edit(_ s: Setting, error: String? = nil) {
        if s.choices != nil { host.present(choiceMode(s, error: error), "") }
        else if s.items != nil { host.present(itemsMode(s, error: error), "") }
        else { host.present(valueMode(s, error: error), SettingsCatalog.editText(s.value)) }
    }

    /// Pick one of the allowed values; the current one is ticked.
    private func choiceMode(_ s: Setting, error: String?) -> PanelMode {
        editor(s, placeholder: "choose \(s.path)", error: error) { [unowned self] q in
            let options = s.choices ?? []
            let query = q.trimmingCharacters(in: .whitespaces).lowercased()
            let shown = query.isEmpty ? options : options.filter { $0.lowercased().contains(query) }
            if shown.isEmpty { return [message("No choice matches \u{201C}\(q)\u{201D}: pick \(options.joined(separator: ", "))")] }
            return shown.map { c in
                let current = s.value.string == c
                return PanelItem(title: c, symbol: current ? "checkmark.circle.fill" : "circle",
                                 kind: current ? ItemKind(label: "Current", standalone: true) : nil, keepsOpen: true,
                                 detail: { [unowned self] in detail(s) }) { [unowned self] in
                    current ? back() : commit(s, literal: SettingsCatalog.literal(.string(c)))
                }
            }
        }
    }

    /// A list of text, an entry a row: type to add one, Enter on an entry removes it. Typing a whole
    /// TOML list, starting with "[", replaces it instead.
    private func itemsMode(_ s: Setting, error: String?) -> PanelMode {
        editor(s, placeholder: "type to add to \(s.path); Enter on an entry removes it", error: error) { [unowned self] q in
            let items = s.items ?? []
            let typed = q.trimmingCharacters(in: .whitespaces)
            var rows: [PanelItem] = []
            if typed.hasPrefix("[") {
                if let v = SettingsCatalog.parse(typed, like: s.value) {
                    rows.append(setRow(s, v, title: "Replace with \(SettingsCatalog.display(v))"))
                } else {
                    rows.append(message("Not a list yet: \(typed)"))
                }
                return rows
            }
            if !typed.isEmpty && !items.contains(typed) {
                rows.append(setRow(s, .array((items + [typed]).map(TOMLValue.string)), title: "Add \u{201C}\(typed)\u{201D}",
                                   symbol: "plus.circle", label: "Add"))
            }
            let shown = typed.isEmpty ? items : items.filter { $0.localizedCaseInsensitiveContains(typed) }
            for item in shown {
                var rest = items
                rest.remove(at: rest.firstIndex(of: item)!)
                rows.append(setRow(s, .array(rest.map(TOMLValue.string)), title: item, symbol: "minus.circle", label: "Remove",
                                   stay: true))
            }
            if items.isEmpty && typed.isEmpty { rows.append(message("Empty: type an entry to add it")) }
            return rows
        }
    }

    /// Type a value; the first row says what Enter will do, or why it can't yet.
    private func valueMode(_ s: Setting, error: String?) -> PanelMode {
        editor(s, placeholder: "\(s.typeName) for \(s.path)", error: error) { [unowned self] q in
            guard let value = SettingsCatalog.parse(q, like: s.value) else {
                return [message(q.trimmingCharacters(in: .whitespaces).isEmpty ? "Type a \(s.typeName)" : "Not a \(s.typeName): \(q)")]
            }
            if value == s.value {
                return [PanelItem(title: "Keep \(SettingsCatalog.display(value))", symbol: "checkmark",
                                  image: swatch(s, value.string), kind: ItemKind(label: "Current", standalone: true),
                                  keepsOpen: true, detail: { [unowned self] in detail(s) }) { [unowned self] in back() }]
            }
            return [setRow(s, value, title: "Set to \(SettingsCatalog.display(value))")]
        }
    }

    /// An editing view: `rows` for what is typed, then a row resetting a changed setting to its default.
    /// A failed write's message comes first until something is typed.
    private func editor(_ s: Setting, placeholder: String, error: String?, rows: @escaping (String) -> [PanelItem]) -> PanelMode {
        var error = error
        return PanelMode(name: "settings-edit", placeholder: placeholder, search: { [unowned self] q in
            var out = rows(q)
            if let e = error { out.insert(message(e), at: 0) }
            if !q.isEmpty { error = nil }
            if s.isSet, s.value != s.defaultValue || s.defaultValue == nil {
                let title = s.defaultValue.map { "Reset to default: \(SettingsCatalog.display($0))" } ?? "Remove from your config"
                out.append(PanelItem(title: title, symbol: "arrow.uturn.backward", keepsOpen: true,
                                     detail: { [unowned self] in detail(s) }) { [unowned self] in commit(s, literal: nil) })
            }
            return PanelResults(out)
        }, onClose: { [unowned self] in back() }, showsDetail: true)
    }

    /// A row that sets the value, checked first: a value Thyra wouldn't load shows why instead.
    /// `stay` keeps the editor open after, for changing several entries of a list.
    private func setRow(_ s: Setting, _ value: TOMLValue, title: String, symbol: String = "checkmark",
                        label: String = "Set", stay: Bool = false) -> PanelItem {
        let literal = SettingsCatalog.literal(value)
        do { _ = try SettingsCatalog.apply(written, s, literal: literal) } catch {
            return message("\(title): \(error)")
        }
        return PanelItem(title: title, symbol: symbol, image: swatch(s, value.string),
                         kind: ItemKind(label: label, standalone: true), keepsOpen: true,
                         detail: { [unowned self] in detail(s) }) { [unowned self] in
            commit(s, literal: literal, stay: stay || s.items != nil)
        }
    }

    /// A row that only tells something; Enter does nothing.
    private func message(_ text: String) -> PanelItem {
        PanelItem(title: text, symbol: "exclamationmark.circle", keepsOpen: true) {}
    }

    /// Writes the change, then goes back to the list, or with `stay` reopens the editor on the new value.
    private func commit(_ s: Setting, literal: String?, stay: Bool = false) {
        if let error = write(s, literal: literal) { return edit(s, error: error) }
        guard stay, literal != nil, let fresh = settings().first(where: { $0.path == s.path }) else { return back() }
        edit(fresh)
    }

    private func back() { host.present(listMode(list), listQuery) }

    /// Writes the setting (nil removes it from the user's config), if the result still loads. Returns why not.
    private func write(_ s: Setting, literal: String?) -> String? {
        do {
            let url = try findConfig()
            let text = try SettingsCatalog.apply(try String(contentsOf: url, encoding: .utf8), s, literal: literal)
            try StoredFile.write(text, to: url)
        } catch {
            return "Couldn't set \(s.path): \(error)"
        }
        reload()
        return nil
    }
}
