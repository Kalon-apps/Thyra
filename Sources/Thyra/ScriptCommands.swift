import AppKit
import ThyraCore
import UserNotifications

/// Presents configured scripts through the same command catalog as built-in commands.
@MainActor
final class ScriptCommands {
    private let host: ExtensionHost
    private let current: (String) -> ScriptCommand?
    private let dismiss: () -> Void
    private let paste: () -> String?

    private final class Run {
        let mode = "script-output-" + UUID().uuidString
        var lines: [String]?
    }

    init(host: ExtensionHost, current: @escaping (String) -> ScriptCommand?, dismiss: @escaping () -> Void,
         paste: @escaping () -> String?) {
        self.host = host
        self.current = current
        self.dismiss = dismiss
        self.paste = paste
    }

    func command(_ id: String, _ script: ScriptCommand) -> Command {
        var command = Command(id: ScriptCommand.commandID(id), customTitle: script.name,
                              keepsOpen: script.argument != nil || !script.choices.isEmpty || script.confirm || script.output == .show || script.isList,
                              defaultSymbol: script.symbol ?? "terminal") { [unowned self] in
            if !script.choices.isEmpty { choose(id, script) }
            else if script.argument != nil && !script.isList { ask(id, script) }
            else { prepare(id, script, query: "") }
        }
        command.iconPath = script.app.flatMap(Self.place(ofApp:))
        if script.argument != nil || script.isList || !script.choices.isEmpty {
            command.withText = { [unowned self] query in prepare(id, script, query: query) }
        }
        return command
    }

    /// Where an app is, by its path or its bundle identifier; nil when it is not on this Mac. Asked when the
    /// list of commands is made, never while somebody types.
    static func place(ofApp app: String) -> String? {
        guard app.hasPrefix("/") || app.hasPrefix("~") else {
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: app)?.path
        }
        let path = (app as NSString).standardizingPath
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    private func symbol(_ id: String, _ script: ScriptCommand) -> String {
        host.symbol(ScriptCommand.commandID(id), script.symbol ?? "terminal")
    }

    /// All that its argument can be, to choose from by typing a few letters. Nothing runs before one is chosen.
    private func choose(_ id: String, _ script: ScriptCommand) {
        guard isCurrent(id, script) else { return }
        let symbol = symbol(id, script)
        host.show(PanelMode(name: "script-choices", placeholder: script.argument ?? script.name, search: { [unowned self] text in
            let shown = AppDelegate.isBlank(text) ? script.choices : Fuzzy.rank(text, script.choices, limit: .max, name: { $0 })
            guard !shown.isEmpty else { return PanelResults([.hint("No matches")]) }
            return PanelResults(count: shown.count) { [unowned self] i in
                PanelItem(title: shown[i], symbol: symbol, keepsOpen: true) { [unowned self] in
                    prepare(id, script, query: shown[i])
                }
            }
        }, onClose: host.backToRoot), "")
    }

    private func ask(_ id: String, _ script: ScriptCommand, query: String = "") {
        guard let argument = script.argument, isCurrent(id, script) else { return }
        PanelPrompt(host: host).ask(script.name, "", [.text(argument, query)],
                                    button: script.confirm ? "Next" : "Run", symbol: symbol(id, script)) { [unowned self] values in
            prepare(id, script, query: values[0])
        }
    }

    private func prepare(_ id: String, _ script: ScriptCommand, query: String) {
        guard isCurrent(id, script) else { return }
        if script.confirm {
            PanelPrompt(host: host).confirm("Run \(script.name)?", button: "Run", symbol: symbol(id, script),
                                            cancel: { [unowned self] in
                if !script.choices.isEmpty { choose(id, script) }
                else if script.argument != nil && !script.isList { ask(id, script, query: query) }
                else { host.root("") }
            }) { [unowned self] in
                if isCurrent(id, script) { run(id, script, query: query) }
            }
        } else {
            run(id, script, query: query)
        }
    }

    /// A config save can replace a script while its prompt is open.
    private func isCurrent(_ id: String, _ script: ScriptCommand) -> Bool {
        guard current(id) == script else {
            fail(script, "The script changed or is off. Search for it again")
            return false
        }
        return true
    }

    private func run(_ id: String, _ script: ScriptCommand, query: String) {
        if script.isList { showItems(id, script, query: query); return }
        let result = script.output == .show ? Run() : nil
        if let result { showOutput(result, title: script.name, symbol: symbol(id, script)) }
        else { dismiss() }

        Task {
            switch await ScriptRunner.run(script, query: query) {
            case .failure(let problem):
                if let result, host.showing() != result.mode {
                    // Its view was closed or left, so it does not come back for this.
                    result.lines = [problem.message] + ScriptRunner.outputLines(problem.stderr)
                    host.refresh(result.mode)
                } else {
                    fail(script, problem.message, stderr: problem.stderr)
                }
            case .success(let output):
                switch script.output {
                case .silent, .items, .search: break
                case .copy: Self.copy(output)
                case .paste:
                    Self.copy(output)
                    if let problem = paste() { fail(script, problem) }
                case .show:
                    guard let result else { return }
                    result.lines = ScriptRunner.outputLines(output)
                    host.refresh(result.mode)
                case .notify:
                    do { try await Self.notify(script.name, output: output) }
                    catch { fail(script, "Could not send the notification", stderr: error.localizedDescription) }
                }
            }
        }
    }

    /// Static lists filter in memory. Live searches serialize work and keep only the newest query.
    private final class Search {
        let mode = "script-items-" + UUID().uuidString
        var query: String?
        var task: Task<Void, Never>?
        var rows: [ScriptItem]?
        var error: String?
        /// Called once the first answer is there, whatever it is.
        var answered: () -> Void = {}
    }

    /// So long a list may take to be there at once, instead of a line that says it is coming.
    var patience = 0.15

    private func showItems(_ id: String, _ script: ScriptCommand, query: String) {
        let state = Search()
        let live = script.output == .search
        let icon = symbol(id, script)
        let mode = PanelMode(name: state.mode, placeholder: script.argument ?? script.name, search: { [unowned self] text in
            let input = live ? text.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if state.query != input {
                state.query = input
                state.error = nil
                state.rows = nil
                if state.task == nil { loadItems(state, id, script) }
            }
            if live && input.isEmpty { return .empty }
            if let error = state.error {
                return PanelResults([PanelItem(title: error, symbol: "exclamationmark.triangle", keepsOpen: true) {}])
            }
            guard var rows = state.rows else {
                return PanelResults([PanelItem(title: "Running \(script.name)…", keepsOpen: true, busy: true) {}])
            }
            if !live && !text.isEmpty {
                rows = Fuzzy.rank(text, rows, limit: .max, name: { $0.title + " " + ($0.url?.absoluteString ?? "") })
            }
            if rows.isEmpty {
                return PanelResults([PanelItem(title: "No matches", keepsOpen: true) {}])
            }
            return PanelResults(count: rows.count) { i in
                let row = rows[i]
                let actions = row.actions ?? []
                let primary = actions.first
                let url = primary?.url ?? (primary == nil ? row.url : nil)
                let launch = primary?.title ?? (url == nil ? "Copy" : "Open")
                let label = row.label ?? url.map { SavedLinks.name($0.absoluteString) } ?? launch
                let extra = actions.dropFirst().map { action in
                    PanelAction(title: action.title, shortcut: nil) { [unowned self] in perform(action, of: script) }
                }
                return PanelItem(title: row.title, symbol: row.symbol ?? icon, kind: ItemKind(label: label, standalone: true),
                                 restoresFocus: url == nil, detail: {
                    PanelDetail(id: row.title + (row.detail ?? ""), preview: .text(row.detail ?? row.title), wrapsWords: true)
                }, launchTitle: launch, extraActions: extra) { [unowned self] in
                    if let primary { perform(primary, of: script) }
                    else if let url { NSWorkspace.shared.open(url) }
                    else { Self.copy(row.title) }
                }
            }
        }, onClose: host.backToRoot, showsDetail: live, staysOpen: live, onLeave: {
            state.task?.cancel()
        })
        guard !live else { return host.show(mode, query) }
        let before = host.showing()
        var isOpen = false
        let open = { [unowned self] in
            guard !isOpen else { return }
            isOpen = true
            // Somebody who went on to something else meanwhile stays there.
            if host.showing() == before { host.show(mode, query) } else { state.task?.cancel() }
        }
        state.answered = open
        state.query = ""
        loadItems(state, id, script)
        DispatchQueue.main.asyncAfter(deadline: .now() + patience, execute: open)
    }

    private func perform(_ action: ScriptItem.Action, of script: ScriptCommand) {
        if let url = action.url { NSWorkspace.shared.open(url) }
        else if let text = action.copy { Self.copy(text) }
        else if let argv = action.run {
            do { try ScriptRunner.start(argv) }
            catch { fail(script, "Could not start \(argv[0])", stderr: error.localizedDescription) }
        }
    }

    private func loadItems(_ state: Search, _ id: String, _ script: ScriptCommand) {
        state.task = Task { [weak self] in
            defer { state.task = nil }
            while let input = state.query, !Task.isCancelled {
                if script.output == .search {
                    if input.isEmpty { state.rows = nil; return }
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard input == state.query else { continue }
                }
                guard !Task.isCancelled, let self, isCurrent(id, script) else { return }
                let result = await ScriptRunner.run(script, query: input)
                guard !Task.isCancelled else { return }
                guard input == state.query else { continue }
                switch result {
                case .failure(let failure):
                    state.error = ScriptRunner.outputLines(failure.stderr).first ?? failure.message
                case .success(let text):
                    do { state.rows = try ScriptItem.decode(text) }
                    catch { state.error = "Invalid results from \(script.name): \(error)" }
                }
                state.answered()
                state.answered = {}
                host.refresh(state.mode)
                return
            }
        }
    }

    private func showOutput(_ run: Run, title: String, symbol: String) {
        host.show(PanelMode(name: run.mode, placeholder: "filter output", search: { query in
            guard let lines = run.lines else {
                return PanelResults([PanelItem(title: "Running \(title)…", keepsOpen: true, busy: true) {}])
            }
            if lines.isEmpty {
                return PanelResults([PanelItem(title: "No output from \(title)", symbol: symbol, keepsOpen: true) {}])
            }
            let shown = query.isEmpty ? lines : lines.filter { $0.localizedCaseInsensitiveContains(query) }
            return PanelResults(count: shown.count) { i in Self.copyRow(shown[i], symbol: symbol) }
        }, onClose: host.backToRoot), "")
    }

    private func fail(_ script: ScriptCommand, _ message: String, stderr: String = "") {
        let lines = ScriptRunner.outputLines(stderr)
        let heading = PanelItem(title: "\(script.name) · \(message)",
                                symbol: "xmark.octagon", keepsOpen: true) {}
        let rows = [heading] + lines.map { Self.copyRow($0, symbol: "exclamationmark.circle") }
        host.show(PanelMode(name: "script-error", placeholder: "script failed", search: { _ in
            PanelResults(rows)
        }, onClose: host.backToRoot), "")
    }

    private static func copyRow(_ line: String, symbol: String) -> PanelItem {
        PanelItem(title: line.isEmpty ? "Empty line" : line, symbol: symbol,
                  kind: ItemKind(label: "Copy", standalone: true), keepsOpen: true) { copy(line) }
    }

    private static func copy(_ text: String) {
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        clipboard.setString(text, forType: .string)
    }

    static func notify(_ title: String, output: String) async throws {
        guard Bundle.main.bundlePath.hasSuffix(".app"), Bundle.main.bundleIdentifier != nil else {
            throw ConfigError("Notifications need the installed Thyra app")
        }
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .provisional]) else {
            throw ConfigError("Allow Thyra notifications in System Settings")
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = output.isEmpty ? "Script finished" : output
        try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
