import AppKit
import ThyraCore

extension AppDelegate {
    // MARK: Item hotkeys

    /// The hotkey set for an app (matched by name, ignoring case) or a command.
    func hotkey(for target: HotkeyTarget) -> KeyCombo? {
        switch target {
        case .app(let name): appHotkeyIndex[name.lowercased()]
        case .command(let id): config.commandHotkeys[id]
        }
    }

    /// Writes a hotkey for an item into the config file (nil removes it), then reloads.
    /// Any other item using the same keys loses them. Returns a message for the footer.
    func setHotkey(_ combo: KeyCombo?, for target: HotkeyTarget) -> String {
        let label = label(target)
        if let combo {
            let reserved = [config.hotkey] + [config.colorPicker.hotkey].compactMap { $0 }
            if reserved.contains(combo) { return "\(combo.symbols.joined()) is already a Thyra shortcut" }
        }
        if let error = editConfig({ text in text = Self.settingHotkey(combo, for: target, in: text, config: config) }) { return error }
        return combo.map { "\(label): \($0.symbols.joined(separator: " "))" } ?? "Removed hotkey for \(label)"
    }

    /// The config's text with these keys for this item and for no other.
    static func settingHotkey(_ combo: KeyCombo?, for target: HotkeyTarget, in old: String, config: Config) -> String {
        var text = old
        // Taking away a hotkey the defaults set writes "" over it, so the default doesn't come back.
        func without(_ id: String) -> String? { Config.standard.commandHotkeys[id] == nil ? nil : "" }
        func write(_ table: String, _ key: String, _ value: String?) {
            text = ConfigWriter.set(text, table: table, key: key, value: value)
        }
        if let combo {
            for (name, c) in config.appHotkeys where c == combo && target != .app(name) { write("hotkeys.apps", name, nil) }
            for (id, c) in config.commandHotkeys where c == combo && target != .command(id) { write("hotkeys.commands", id, without(id)) }
        }
        switch target {
        case .app(let name):
            // Reuse the key as already written, so "safari" and "Safari" don't both end up in the file.
            let key = config.appHotkeys.keys.first { $0.lowercased() == name.lowercased() } ?? name
            write("hotkeys.apps", key, combo?.configString)
        case .command(let id):
            write("hotkeys.commands", id, combo?.configString ?? without(id))
        }
        return text
    }

    /// A command's hotkey with text typed in the root search: the command takes that text, if it can.
    func runWithTyped(_ command: Command) -> Bool {
        guard panel.isVisible, panel.mode.name == AgentRows.rootMode, let withText = command.withText else { return false }
        let typed = panel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return false }
        withText(typed)
        return true
    }

    func unregisterHotKeys() {
        hotKey = nil
        colorHotKey = nil
        itemHotKeys = []
    }

    private func registerItemHotKeys() {
        itemHotKeys = []
        for (name, combo) in config.appHotkeys {
            let hk = HotKey(combo: combo) { [weak self] in
                guard let self else { return }
                if panel.isVisible { panel.dismiss(restoreFocus: false) }
                if let app = apps.first(where: { $0.name.lowercased() == name.lowercased() }) {
                    recordLaunch("app:" + app.path)
                    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path),
                                                       configuration: NSWorkspace.OpenConfiguration())
                } else {
                    NSLog("thyra: no app named \(name) for hotkey \(combo)")
                }
            }
            if let hk { itemHotKeys.append(hk) } else { NSLog("thyra: could not register hotkey \(combo) for \(name)") }
        }
        for (id, combo) in config.commandHotkeys {
            let release = commands.first(where: { $0.id == id })?.release
            let hk = HotKey(combo: combo, release: release) { [weak self] in
                guard let self, let command = commands.first(where: { $0.id == id }) else { return }
                recordLaunch("command:" + id)
                if runWithTyped(command) { return }
                if panel.isVisible && !command.keepsOpen { panel.dismiss() }
                command.run()
            }
            if let hk { itemHotKeys.append(hk) } else { NSLog("thyra: could not register hotkey \(combo) for \(id)") }
        }
    }

    func registerHotKey() {
        registerItemHotKeys()
        hotKey = nil
        hotKey = HotKey(combo: config.hotkey) { [weak self] in
            guard let self else { return }
            // The main shortcut always closes an open panel, whatever it is showing.
            // With close_on_focus_loss off, an open panel without focus gets it back first.
            if panel.lostFocus { panel.refocus() }
            else if panel.isVisible { panel.dismiss() } else { toggle(appsMode, named: "apps", query: rootQuery) }
        }
        if hotKey == nil { NSLog("thyra: could not register hotkey \(config.hotkey)") }
        colorHotKey = nil
        if let combo = config.colorPicker.hotkey {
            colorHotKey = HotKey(combo: combo) { [weak self] in
                guard let self else { return }
                if panel.isVisible { panel.dismiss() }
                colorPicker.pick()
            }
            if colorHotKey == nil { NSLog("thyra: could not register hotkey \(combo)") }
        }
    }

    /// Reminder shortcuts that should close the panel: ones with a modifier (so typing a query never
    /// matches) that aren't Thyra's own hotkeys.
    var reminderCombos: Set<KeyCombo> {
        let own: Set<KeyCombo> = [config.hotkey, config.colorPicker.hotkey].compactMap { $0 }.reduce(into: []) { $0.insert($1) }
        return Set(appShortcuts.values.compactMap { ShortcutImport.combo(forKeys: $0.keys) })
            .filter { !$0.modifiers.isEmpty && !own.contains($0) }
    }

    /// Rescans only when something the index depends on may have changed.
    func rescanIfNeeded() {
        if appsDirty || Date().timeIntervalSince(lastScan) > 600 || currentImportStamps() != importStamps { rescan() }
    }

    private func currentImportStamps() -> [Date?] {
        config.shortcutImports.map {
            try? FileManager.default.attributesOfItem(atPath: ($0 as NSString).expandingTildeInPath)[.modificationDate] as? Date
        }
    }

    /// Watches the search paths, so adding, removing or moving an app marks the index for a rescan.
    private func watchSearchPaths() {
        let paths = config.search.paths.map { ($0 as NSString).expandingTildeInPath }
            .filter { FileManager.default.fileExists(atPath: $0) }
        guard appWatcher?.paths != paths else { return }
        appWatcher = DirectoryWatcher(paths: paths) { [weak self] in
            MainActor.assumeIsolated { self?.appsDirty = true }
        }
    }

    func rescan() {
        appsDirty = false
        lastScan = Date()
        importStamps = currentImportStamps()
        watchSearchPaths()
        let search = config.search, previous = apps
        let imports = config.shortcutImports, manual = config.appShortcuts
        Task.detached(priority: .userInitiated) {
            let found = AppIndex.scan(paths: search.paths, maxDepth: search.maxDepth)
            let indexed: [String: String] = found == previous ? [:] : Swift.Dictionary(
                found.map { ($0.path, RunningApps.resolve($0.path)) }, uniquingKeysWith: { first, _ in first })
            let shortcuts = ShortcutImport.suggestions(ShortcutImport.load(paths: imports), manual: manual, apps: found) {
                ShortcutImport.bundleIdentifier(at: $0)
            }
            await MainActor.run {
                if shortcuts != self.appShortcuts {
                    self.appShortcuts = shortcuts
                    if found == self.apps { self.showApps() }
                }
                // Also when the apps are the same: one may have been updated, with another icon.
                if self.config.appearance.showIcons { self.loadIcons(found) }
                guard found != self.apps else { return }
                RunningApps.shared.remember(indexed)
                self.apps = found
                self.showApps()
            }
        }
    }

    private func showApps() {
        if panel.isVisible { if panel.mode.name == "apps" { panel.listChanged() } } else { prewarm() }
    }

    /// Draws the icons of apps that are new or were updated. With none it only compares their dates.
    private func loadIcons(_ apps: [AppEntry]) {
        let paths = apps.map(\.path), points = LauncherPanel.iconPoints(panel.config), scale = panel.backingScaleFactor, space = panel.pixelSpace
        Task.detached(priority: .utility) {
            guard IconCache.shared.preload(paths, points: points, scale: scale, space: space) else { return }
            await MainActor.run { if self.panel.isVisible { self.panel.refresh() } else { self.prewarm() } }
        }
    }
}
