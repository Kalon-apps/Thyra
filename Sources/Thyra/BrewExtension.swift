import AppKit
import ThyraCore

/// brew:install and brew:uninstall open the launcher on "brew install " / "brew uninstall "; typing a
/// name shows an entry that runs it in place and shows its progress. Started jobs stay listed at the
/// top of the empty search until the launcher closes. brew:upgrade upgrades every outdated formula
/// and cask at once and shows its progress the same way. Enter on a started job shows everything brew
/// printed for it, newest line first, and follows along while it runs.
@MainActor
final class BrewExtension: LauncherExtension {
    static let id = "brew"
    private let host: ExtensionHost
    private let brew = BrewInstaller()

    private var catalogs: [Brew.Action: Brew.Catalog] = [:]
    private var loading = Set<Brew.Action>()

    init(host: ExtensionHost) {
        self.host = host
        brew.onChange = { [weak self] in
            self?.catalogs[.uninstall] = nil
            host.refresh("apps")
            host.refresh(Self.logModeName)
        }
    }

    var commands: [Command] {
        [Command(id: "install", keepsOpen: true) { [unowned self] in host.root(typed("install ")) },
         Command(id: "uninstall", keepsOpen: true) { [unowned self] in host.root(typed("uninstall ")) },
         Command(id: "upgrade", keepsOpen: true) { [unowned self] in
             brew.run(.upgrade, [])
             host.root(host.alone(Self.id))
         }]
    }

    /// What to type in the root search for a brew command. Behind a prefix the word brew is not needed.
    private func typed(_ words: String) -> String {
        let prefix = host.prefix(Self.id)
        return prefix.isEmpty ? "brew " + words : Prefixes.typed(prefix, words)
    }

    /// The jobs since the launcher opened, and what to type.
    func everything() -> [PanelItem] {
        brew.recent.map { item($0.action, $0.args) } + [.hint("Type install or uninstall and a name, or upgrade")]
    }

    func lead(for query: String) -> [PanelItem] {
        let bare = !host.prefix(Self.id).isEmpty && !query.lowercased().hasPrefix("brew ")
        let query = bare ? "brew " + query : query
        if let (action, args) = Brew.command(fromQuery: query) {
            return action == .upgrade ? [item(action, args)] : suggestions(action, args)
        }
        // The Lua command parser requires a package. Start loading while the user is typing.
        if query.first?.lowercased() == "b" {
            let words = query.lowercased().split(whereSeparator: \.isWhitespace)
            if words.count == 2, words[0] == "brew" {
                if words[1] == "install" { return suggestions(.install, []) }
                if ["uninstall", "rm", "remove"].contains(words[1]) { return suggestions(.uninstall, []) }
            }
        }
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return brew.recent.map { item($0.action, $0.args) }
    }

    func panelDidClose() {
        brew.clearFinished()
        catalogs.removeAll()
    }

    private func suggestions(_ action: Brew.Action, _ args: [String]) -> [PanelItem] {
        if catalogs[action] == nil, loading.insert(action).inserted {
            Task {
                catalogs[action] = await Task.detached(priority: .userInitiated) {
                    Self.loadCatalog(action)
                }.value
                loading.remove(action)
                host.refresh("apps")
            }
        }
        var matches = catalogs[action]?.matches(args) ?? []
        // Preserve literal commands for custom taps, flags and multiple packages.
        if !args.isEmpty, !matches.contains(args), !matches.contains(where: { [$0[1]] == args }) {
            matches.append(args)
        }
        return matches.map { match in
            // A partial name must never remove an app on the first Return.
            if action == .uninstall, match != args, [match.last ?? ""] != args {
                let name = match.joined(separator: " ")
                return PanelItem(title: "Uninstall " + name, symbol: "shippingbox",
                                 kind: ItemKind(label: "Review"), keepsOpen: true) { [unowned self] in
                    host.setQuery(typed("uninstall " + name))
                }
            }
            return item(action, match)
        }
    }

    private nonisolated static func loadCatalog(_ action: Brew.Action) -> Brew.Catalog {
        func names(_ command: String, _ flag: String) -> String {
            guard let path = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: {
                FileManager.default.isExecutableFile(atPath: $0)
            }) else { return "" }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = action == .install ? [command] : ["list", "-1", flag]
            process.standardError = FileHandle.nullDevice
            let pipe = Pipe()
            process.standardOutput = pipe
            do { try process.run() } catch { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : ""
        }
        return Brew.Catalog(formulae: names("formulae", "--formula"), casks: names("casks", "--cask"))
    }

    private static let logModeName = "brew-log"

    private func item(_ action: Brew.Action, _ args: [String]) -> PanelItem {
        let name = args.isEmpty ? "everything" : args.joined(separator: " ")
        let run = { [unowned self] in
            brew.run(action, args)
            host.setQuery(host.alone(Self.id))
        }
        let showLog = { [unowned self] in host.present(logMode(action, args), "") }
        switch brew.state(for: action, args) {
        case nil:
            return PanelItem(title: "\(action.verb) \(name)",
                             symbol: host.symbol(Self.qualified(action.rawValue), "shippingbox"),
                             kind: ItemKind(label: "Homebrew"), keepsOpen: true, action: run)
        case .running(let status):
            return PanelItem(title: "\(action.ongoing) \(name)", kind: ItemKind(label: status, standalone: true),
                             keepsOpen: true, busy: true, action: showLog)
        case .done(let status):
            return PanelItem(title: "\(action.past) \(name)", symbol: "checkmark.circle",
                             kind: ItemKind(label: status, standalone: true), keepsOpen: true, action: showLog)
        case .failed(let status):
            return PanelItem(title: "Couldn't \(action.rawValue) \(name)", symbol: "xmark.octagon",
                             kind: ItemKind(label: status, standalone: true), keepsOpen: true, action: showLog)
        }
    }

    /// Everything brew printed for one job, newest first under a row for the job itself (Enter on it runs
    /// a finished job again); typing filters the lines and Enter on a line copies it.
    private func logMode(_ action: Brew.Action, _ args: [String]) -> PanelMode {
        PanelMode(name: Self.logModeName, placeholder: "log of brew \(BrewInstaller.key(action, args))", search: { [unowned self] q in
            let needle = q.trimmingCharacters(in: .whitespaces)
            let lines = brew.log(for: action, args).reversed().filter { needle.isEmpty || $0.localizedCaseInsensitiveContains(needle) }
            var job = item(action, args)
            if case .running = brew.state(for: action, args) {} else {
                job = PanelItem(title: job.title, symbol: job.symbol, kind: ItemKind(label: "Run again"),
                                keepsOpen: true) { [unowned self] in brew.run(action, args) }
            }
            let symbols = (try? LuaPlugin.call("brew:install", "symbols", lines, as: [String].self)) ?? []
            return PanelResults([job] + lines.enumerated().map { i, line in
                PanelItem(title: line, symbol: symbols.indices.contains(i) ? symbols[i] : "text.alignleft", keepsOpen: true) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(line, forType: .string)
                }
            })
        }, onClose: host.backToRoot)
    }
}
