import AppKit
import ThyraCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var config = Config.standard {
        didSet {
            appHotkeyIndex = [String: KeyCombo](config.appHotkeys.map { ($0.key.lowercased(), $0.value) },
                                        uniquingKeysWith: { first, _ in first })
            catalogStore = nil
            reminders.combos = reminderCombos
            applyExtensions()
            // Here, so that they count from the start too.
            AgentRows.typedLast = config.search.agentsLast
            AgentRows.folderLimit = config.search.agentFolder
            Fuzzy.anyWordOrder = config.search.anyWordOrder
        }
    }
    /// [hotkeys.apps] keyed by lowercased app name, so each result row looks its hotkey up directly.
    var appHotkeyIndex: [String: KeyCombo] = [:]
    /// The app index is rebuilt only when this is set: by FSEvents under the search paths, a changed
    /// shortcut import file, or the index getting old. Opening the launcher otherwise does no scanning.
    var appsDirty = true
    var lastScan = Date.distantPast
    var appWatcher: DirectoryWatcher?
    /// Modification dates of the shortcut import files as of the last scan.
    var importStamps: [Date?] = []
    /// Usage stats and clipboard history are written here, off the main thread, in order.
    static let ioQueue = DispatchQueue(label: "thyra.io", qos: .utility)
    var configURL: URL?
    var configModified: Date?
    /// Why config.toml can't be used, for the root search; nil once it loads.
    var configProblem: String?
    /// Whether it was read at least once. Until then `config` is only the standard one, and nothing of it is applied.
    var configLoaded = false
    /// Where config.toml is; it is written first if there is none.
    var findConfig: () throws -> URL = { try ConfigLocation.ensureExists() }
    var openInEditor: (URL) -> Void = { AppDelegate.openInEditor($0) }
    var setLoginItem: (Bool) -> Void = { LoginItem.sync(enabled: $0) }
    /// Watches the config's directory while live_reload is on.
    var configWatcher: DirectoryWatcher?
    var luaScripts: [String: ScriptCommand] = [:] {
        didSet { cachedCommands = nil }
    }
    var luaLoad: Task<Void, Never>?

    var hotKey: HotKey?
    var panel: LauncherPanel!
    var apps: [AppEntry] = [] {
        // A command may show the icon of an app that came or went.
        didSet { catalogStore = nil; cachedCommands = nil }
    }
    /// Reminder shortcuts per app path, imported from window manager configs plus [apps.shortcuts].
    var appShortcuts: [String: SuggestedShortcut] = [:] {
        didSet {
            catalogStore = nil
            reminders.combos = reminderCombos
        }
    }
    private let reminders = ReminderWatcher()
    let colorPicker = ColorPicker()
    var colorHotKey: HotKey?
    var usage = UsageStats()
    var links = StoredFile.load(SavedLinks.storeURL, or: SavedLinks()) { try SavedLinks.load(from: $0) }
    /// search.link_favicons: the icons of the saved links' sites.
    let linkIcons = LinkIcons()
    /// Global hotkeys set for individual apps and commands ([hotkeys.apps], [hotkeys.commands]).
    var itemHotKeys: [HotKey] = []

    /// What waits for later ends with the process: a copied password is cleared now, and what is still
    /// being saved gets written.
    func applicationWillTerminate(_ notification: Notification) {
        SecretClipboard.clearOwned()
        Self.ioQueue.sync {}
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = RunningApps.shared // start tracking running apps before the first open
        reloadConfig()
        usage = StoredFile.load(UsageStats.storeURL, or: UsageStats()) { try UsageStats.load(from: $0) }
        usage.prune()
        panel = LauncherPanel(config: config)
        linkIcons.onChange = { [unowned self] in if panel.isVisible, panel.mode.name == "apps" { panel.updateResults() } }
        if config.search.linkFavicons { linkIcons.fetchMissing(links.entries) }
        panel.onSetHotkey = { [unowned self] in setHotkey($1, for: $0) }
        panel.onRemoveHotkey = { [unowned self] in setHotkey(nil, for: $0) }
        panel.onLauncherHotkey = { [unowned self] combo in
            guard let id = config.launcherHotkeys.first(where: { $0.value == combo })?.key,
                  let command = commands.first(where: { $0.id == id }) else { return false }
            recordLaunch("command:" + id)
            if !runWithTyped(command) {
                if !command.keepsOpen { panel.dismiss() }
                command.run()
            }
            return true
        }
        panel.onToggleAgents = { [unowned self] in
            AgentRows.hidden.toggle()
            if panel.mode.name == AgentRows.rootMode { panel.updateResults() }
            return AgentRows.hidden ? "Agents hidden" : "Agents shown"
        }
        panel.hotkeyFor = { [unowned self] in hotkey(for: $0) }
        panel.onRecording = { [unowned self] recording in
            // Pause every global hotkey while recording so the keys reach the recorder.
            if recording { unregisterHotKeys() } else { registerHotKey() }
        }
        reminders.onHit = { [weak self] in
            guard let self, Self.closesForAnotherApp(recording: panel.isRecordingHotkey, dragging: panel.dragging,
                                                     closeOnFocusLoss: config.closeOnFocusLoss, staysOpen: panel.mode.staysOpen) else { return }
            panel.dismiss(restoreFocus: false) // the shortcut's owner is moving focus
        }
        panel.onVisibilityChange = { [weak self] visible in
            guard let self else { return }
            if visible { reminders.start() } else {
                reminders.stop()
                activeExtensions.forEach { $0.panelDidClose() }
                // Once the close has settled, get the apps list drawn for the next opening.
                DispatchQueue.main.async { [weak self] in self?.prewarm() }
            }
        }
        panel.onIdleCleanup = { [weak self] in
            guard let self else { return }
            self.catalogStore?.rows.made.removeAll(keepingCapacity: false)
            self.clipboard.monitor.trimThumbnails(keeping: 16, preferNewest: true)
            self.clipboard.monitor.removeDraggedPictures()
        }
        // Talking to the login item service can take a while; it need not hold up the first open.
        if !measuring { DispatchQueue.main.async { [unowned self] in syncLoginItem() } }
        colorPicker.apply(config.colorPicker)
        if !measuring { registerHotKey() }
        watchConfig()
        CacheCleanup.runInBackground()
        reloadLua()
        rescan()
        if CommandLine.arguments.contains("--show") { panel.present(startMode) }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            snapshot(to: CommandLine.arguments[i + 1])
        }
        if CommandLine.arguments.contains("--bench") { bench() }
        if measuring { useForMeasuring() }
    }
    /// A copy beside the one in use: it takes no shortcuts, does not start at login and shows nothing.
    let measuring = CommandLine.arguments.contains("--measure")

    /// True during `prewarm`: the search it runs is for a hidden panel.
    var warming = false
    // MARK: Extensions

    /// Every extension Thyra has; each is used only while its [extensions.<id>] table enables it.
    lazy var allExtensions: [LauncherExtension] = [
        thyra,
        clipboard, symbols, CalculatorExtension(host: extensionHost), NaturalCalcExtension(host: extensionHost), BrewExtension(host: extensionHost),
        ScreenshotExtension(accent: { [unowned self] in NSColor(config.appearance.accent) }, dismissLauncher: { [unowned self] in
            guard panel.isVisible else { return nil }
            let previous = panel.previousApp
            panel.dismiss(restoreFocus: false)
            return previous
        }),
        dictionary,
        KeePassXCExtension(host: extensionHost), SpotifyExtension(),
        pdf, FilesExtension(host: extensionHost, actions: { [unowned self] in taildrop.actions(for: $0) }) { [unowned self] in pdf.open($0) },
        RexExtension(host: extensionHost), taildrop,
        AirDropExtension(host: extensionHost), HerdrExtension(host: extensionHost),
        SystemSettingsExtension(host: extensionHost), MenuBarExtension(host: extensionHost), WiFiExtension(host: extensionHost),
        BluetoothExtension(host: extensionHost),
        SemanticExtension(host: extensionHost), AskExtension(host: extensionHost), DownloadsExtension(host: extensionHost),
        SteamExtension(host: extensionHost), uninstaller,
        CleanerExtension(host: extensionHost, emptyTrash: { LuaAction.run("macos:empty_trash") },
                         read: { [unowned self] in try String(contentsOf: configURL ?? findConfig(), encoding: .utf8) }),
    ]

    /// Whether apps get the Uninstall action: [extensions.uninstall] is on.
    var uninstallOn: Bool { activeExtensions.contains { $0 === uninstaller } }
    /// Kept by name for the Uninstall action of an app's row, and for --uninstall.
    lazy var uninstaller = UninstallExtension(host: extensionHost)
    /// Kept by name for --usage.
    lazy var thyra: ThyraExtension = {
        let r = ThyraExtension(host: extensionHost) { [unowned self] in reloadNow() }
        r.findConfig = { [unowned self] in try findConfig() }
        r.configProblem = { [unowned self] in configProblem }
        r.extensionCommands = { [unowned self] id in
            allExtensions.first { type(of: $0).id == id }?.qualifiedCommands.map(\.id) ?? []
        }
        return r
    }()
    /// Kept by name for --bench and --clipboard.
    lazy var clipboard = ClipboardExtension(host: extensionHost)
    lazy var symbols = SymbolsExtension(host: extensionHost)
    /// Kept by name for --dictionary and --synonyms.
    lazy var dictionary = DictionaryExtension(host: extensionHost) { [unowned self] in panel.isVisible }
    /// Kept by name: the files extension opens PDFs through it.
    private lazy var pdf = PDFExtension(host: extensionHost) { [unowned self] in taildrop.actions(for: $0) }
    /// Kept by name: file and PDF rows get its Send to Phone action.
    private lazy var taildrop = TaildropExtension(host: extensionHost, status: { [unowned self] message, working in
        // The result of a transfer that outlasts the launcher comes as a notification.
        if !panel.isVisible, !working, !message.isEmpty {
            Task { try? await ScriptCommands.notify("Send to Phone", output: message) }
        }
        panel.showStatus(message, sticky: working)
        // Closes the actions menu, if the action was run from it.
        panel.refresh()
    }, savePhone: { [unowned self] name in
        editConfig { $0 = ConfigWriter.set($0, table: "extensions." + TaildropExtension.id, key: "phone", literal: ConfigWriter.quote(name)) }
    })
    lazy var processMonitor = ProcessMonitor(host: extensionHost) { [unowned self] in config.macosRefresh }
    lazy var scriptCommands = ScriptCommands(host: extensionHost, current: { [unowned self] id in
        config.disabledCommands.contains(ScriptCommand.commandID(id)) ? nil : (config.scripts[id] ?? luaScripts[id])
    }, dismiss: { [unowned self] in
        if panel.isVisible { panel.dismiss() }
    }, paste: { [unowned self] in
        guard !panel.isVisible else { return "Output copied. Close the launcher to paste it" }
        guard AXIsProcessTrusted() else { return "Output copied. Allow Accessibility access to paste" }
        pasteIntoFrontApp()
        return nil
    })
    /// Whether a paste that was asked for a while ago would still reach the app it was asked for.
    nonisolated static func mayPaste(panelOpen: Bool, target: pid_t?, front: pid_t?) -> Bool {
        !panelOpen && target != nil && target == front
    }

    nonisolated static func closesForAnotherApp(recording: Bool, dragging: Bool = false, closeOnFocusLoss: Bool, staysOpen: Bool) -> Bool {
        !recording && !dragging && closeOnFocusLoss && !staysOpen
    }

    lazy var extensionHost: ExtensionHost = {
        ExtensionHost(
            present: { [unowned self] mode, query in toggle(mode, named: mode.name, query: query) },
            show: { [unowned self] mode, query in panel.present(mode, query: query) },
            showing: { [unowned self] in panel.isVisible && panel.isKeyWindow ? panel.mode.name : nil },
            root: { [unowned self] query in
                if reloadConfig() { applyConfig() }
                panel.present(appsMode, query: query, selectQuery: query.isEmpty)
            },
            setQuery: { [unowned self] in panel.setQuery($0) },
            refresh: { [unowned self] name in if panel.mode.name == name { panel.updateResults() } },
            paste: { [unowned self] in pasteIntoFrontApp() },
            pasteLater: { [unowned self] in
                // The launcher has just closed, and may still be handing the focus back.
                let target = (panel.handedTo ?? NSWorkspace.shared.frontmostApplication)?.processIdentifier
                return { [unowned self] in
                    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                    if Self.mayPaste(panelOpen: panel.isVisible, target: target, front: front) { pasteIntoFrontApp() }
                }
            },
            symbol: { [unowned self] id, fallback in config.commandSymbols[id] ?? fallback },
            iconPoints: { [unowned self] in LauncherPanel.iconPoints(config) },
            warming: { [unowned self] in warming },
            catalog: { [unowned self] in let c = catalog(at: Date()); return (c.keys, c.names, c.descriptions) },
            uses: { [unowned self] in usage.count($0) },
            prefix: { [unowned self] in config.prefixes.prefix(of: $0) },
            commandPrefix: { [unowned self] in config.prefix(ofCommand: $0) },
            scopes: { [unowned self] in
                let scopes = catalog(at: Date()).scopes
                return config.prefixes.all.map { ($0, scopes[$0] ?? "") }.sorted { $0.1 < $1.1 }
            },
            catalogRows: { [unowned self] keys, limit in catalogRows(keys, limit: limit) },
            appearance: { [unowned self] in config.appearance })
    }()
    var activeExtensions: [LauncherExtension] = [] {
        didSet { cachedCommands = nil }
    }

    var cachedCommands: [Command]?
    var catalogStore: Catalog?
    /// The hits of the root search under way, and the ones an extension added to it through
    /// ExtensionHost.catalogRows; neither gets a second row.
    var rootFound: [Int] = []
    var rootExtra: Set<Int> = []
    /// The prefix it is behind; empty for the normal list.
    var rootPrefix = ""
    var badgePaths: [String: String?] = [:]
}

extension AppDelegate {
    /// Validate before replacing the config. Return an error for the footer on failure.
    func editConfig(_ edit: (inout String) -> Void) -> String? {
        guard let url = configURL, var text = try? String(contentsOf: url, encoding: .utf8) else {
            return "Couldn't read the config"
        }
        edit(&text)
        do {
            _ = try Config.parse(text)
            try StoredFile.write(text, to: url)
        } catch {
            return "Couldn't save: \(error)"
        }
        reloadNow()
        return nil
    }
}
