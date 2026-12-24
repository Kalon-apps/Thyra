import AppKit
import ThyraCore

extension AppDelegate {
    // MARK: Modes

    /// `--clipboard` makes `--show` and `--snapshot` open clipboard history instead of apps.
    var startMode: PanelMode {
        // For looking at the views that ask a question in the launcher, at thyra:usage and at thyra:about.
        if CommandLine.arguments.contains("--usage") { return thyra.usageMode }
        if CommandLine.arguments.contains("--about") { return thyra.aboutMode }
        if let i = CommandLine.arguments.firstIndex(of: "--uninstall") {
            let next = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : ""
            if next.hasSuffix(".app") { return uninstaller.reviewMode(forAppAt: next) }
            if uninstallOn { return uninstaller.appMode }
        }
        // Preview word lookups with --query.
        if CommandLine.arguments.contains("--synonyms") { return dictionary.synonymMode }
        if CommandLine.arguments.contains("--dictionary") { return dictionary.searchMode }
        if CommandLine.arguments.contains("--symbols"), activeExtensions.contains(where: { $0 === symbols }) { return symbols.mode(.emoji) }
        if CommandLine.arguments.contains("--unicode"), activeExtensions.contains(where: { $0 === symbols }) { return symbols.mode(.unicode) }
        return CommandLine.arguments.contains("--clipboard") ? clipboard.mode : appsMode
    }

    // MARK: Commands

    var commands: [Command] {
        // Registration and dispatch both look up commands by ID. Build their closures
        // once per extension configuration / Lua reload, including buried hotkey targets.
        if let cachedCommands { return cachedCommands }
        let list = [
            Command(id: "pick_color", customTitle: "Pick Color") { [unowned self] in colorPicker.pick() },
            Command(id: "color_history", customTitle: "Color History") { [unowned self] in
                toggle(colorMode, named: "colors")
            },
            LuaAction.command("macos:sleep"),
            LuaAction.command("macos:restart"),
            LuaAction.command("macos:shut_down"),
            LuaAction.command("macos:empty_trash"),
            Command(id: "macos:caffeinate", keepsOpen: true,
                    stateSymbol: { Caffeinate.isOn ? Caffeinate.active?.symbol : nil },
                    stateTitle: { Caffeinate.isOn ? Caffeinate.active?.title : nil }) { [unowned self] in
                LuaAction.run("macos:caffeinate")
                if panel.isVisible { panel.updateResults() }
            },
            Command(id: "thyra:dredge", keepsOpen: true, defaultSymbol: "tray.and.arrow.up") { [unowned self] in
                extensionHost.present(dredgeMode, "")
            },
            Command(id: "macos:procs", keepsOpen: true) { [unowned self] in
                processMonitor.open(.procs)
            },
            Command(id: "macos:ports", keepsOpen: true) { [unowned self] in
                processMonitor.open(.ports)
            },
        ]
        let builtins = (list + activeExtensions.flatMap { $0.qualifiedCommands }).map { command in
            guard let script = luaScripts[command.id] else { return command }
            return scriptCommands.command(command.id, script)
        }
        let scripts = (Array(config.scripts) + luaScripts.filter { $0.key.hasPrefix("lua:") }).sorted { $0.key < $1.key }.map { scriptCommands.command($0.key, $0.value) }
        let groups = config.linkGroups.sorted { $0.key < $1.key }.map { id, group in
            Command(id: LinkGroup.commandID(id), keepsOpen: true, defaultSymbol: "link") { [unowned self] in
                showLinkGroup(id, group)
            }
        }
        let enabled = (builtins + scripts + groups).filter { !config.disabledCommands.contains($0.id) }
        cachedCommands = enabled
        return enabled
    }

    /// Lists a link group's links; typing filters them by title or address, Enter opens one.
    func showLinkGroup(_ id: String, _ group: LinkGroup) {
        let links = group.links
        extensionHost.show(PanelMode(name: "link-group-" + id, placeholder: "\(LinkGroup.commandID(id)) links", search: { q in
            var shown = links
            if !q.trimmingCharacters(in: .whitespaces).isEmpty {
                shown = Fuzzy.rank(q, links, limit: .max, name: { "\($0.title) \(SavedLinks.name($0.url.absoluteString))" })
            }
            if shown.isEmpty {
                return PanelResults([PanelItem(title: links.isEmpty ? "No links in this group" : "No link matches",
                                               symbol: "link", keepsOpen: true) {}])
            }
            return PanelResults(count: shown.count) { i in
                let link = shown[i]
                return PanelItem(title: link.title, symbol: "link",
                                 kind: ItemKind(label: SavedLinks.name(link.url.absoluteString), standalone: true),
                                 restoresFocus: false) {
                    NSWorkspace.shared.open(link.url)
                }
            }
        }, onClose: extensionHost.backToRoot), "")
    }

    /// Adds a command to commands.disabled in the config file, then reloads. Returns a message for the footer.
    func disableCommand(_ id: String) -> String {
        if let error = editConfig({ text in
            let ids = config.disabledCommands.union([id]).sorted()
            text = ConfigWriter.set(text, table: "commands", key: "disabled",
                                       literal: "[" + ids.map(ConfigWriter.quote).joined(separator: ", ") + "]")
        }) { return error }
        return "Disabled \(id)"
    }
}
