import AppKit
import ThyraCore

/// Search installed apps or use the Uninstall action on an app. Review defaults to keeping user data.
/// Move the app first so Homebrew need not copy it back into the Caskroom. Never zap unlisted files.
@MainActor
final class UninstallExtension: LauncherExtension {
    static let id = "uninstall"
    private static let reviewName = "uninstall-review"
    private let host: ExtensionHost
    private var usesBrew = true
    private var casks = AppUninstall.Casks()

    init(host: ExtensionHost) { self.host = host }

    func apply(_ s: ExtensionSettings) throws { usesBrew = try s.bool("brew") }

    var commands: [Command] {
        [Command(id: "applications", customTitle: "Uninstall Applications", keepsOpen: true,
                 defaultSymbol: "trash") { [unowned self] in host.present(appMode, "") }]
    }

    var appMode: PanelMode {
        let choices = apps.filter {
            Self.offers($0.path) && FileManager.default.fileExists(atPath: $0.path)
                && AppUninstall.refusal(appPath: $0.path, bundleID: ShortcutImport.bundleIdentifier(at: $0.path)) == nil
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return PanelMode(name: Self.id, placeholder: "Search applications to uninstall", search: { [unowned self] text in
            let q = text.trimmingCharacters(in: .whitespaces)
            let matches = q.isEmpty ? choices : Fuzzy.rank(q, choices, limit: .max, name: \.name)
            return PanelResults(count: matches.count) { [unowned self] index in
                let app = matches[index]
                return PanelItem(title: app.name, iconPath: app.path,
                                 kind: ItemKind(label: (app.path as NSString).abbreviatingWithTildeInPath, standalone: true),
                                 keepsOpen: true) { [unowned self] in review(path: app.path, name: app.name) }
            }
        }, onClose: host.backToRoot)
    }

    // MARK: The app

    private struct App {
        let path: String
        let name: String
    }

    /// The other apps, whose files must stay.
    private var apps: [App] {
        let all = host.catalog()
        var out: [App] = []
        for (key, name) in zip(all.keys, all.names) where key.hasPrefix("app:") { out.append(App(path: String(key.dropFirst(4)), name: name)) }
        return out
    }

    /// Whether an app's row gets the Uninstall action: not an app of macOS, and not Thyra itself.
    static func offers(_ path: String) -> Bool { !path.hasPrefix("/System/") && path != Bundle.main.bundlePath }

    /// The Uninstall action of an app's row: shows what goes. Nothing is removed before Enter there.
    func review(path: String, name: String) {
        casks = usesBrew ? AppUninstall.casks() : AppUninstall.Casks()
        review(App(path: path, name: name))
    }

    // MARK: One app

    private struct Target {
        let app: App
        let bundleID: String?
        let cask: String?
        var leftovers: [URL]
        /// The bundle ids of the other installed apps.
        let others: Set<String>
    }

    private enum Phase {
        case review
        case working(String)
        case done([Row])
    }

    private struct Row {
        var title: String
        var symbol: String
        var label = ""
        var path: String? = nil
    }

    private var target: Target?
    private var phase = Phase.review
    private var keep: Set<URL> = []
    private var sizes: [URL: Int64] = [:]

    private func review(_ app: App) {
        if case .working = phase { return host.show(reviewMode, "") }
        prepare(app)
        host.show(reviewMode, "")
    }

    /// The view of one app, for --snapshot --uninstall PATH.
    func reviewMode(forAppAt path: String) -> PanelMode {
        if casks.byApp.isEmpty, usesBrew { casks = AppUninstall.casks() }
        prepare(App(path: path, name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension))
        return reviewMode
    }

    /// Finds what the app left, and starts to measure it.
    private func prepare(_ app: App) {
        let id = ShortcutImport.bundleIdentifier(at: app.path)
        if let why = AppUninstall.refusal(appPath: app.path, bundleID: id) {
            target = nil
            phase = .done([Row(title: "\(app.name) can't be uninstalled: \(why)", symbol: "xmark.octagon")])
            return
        }
        let others = Set(apps.filter { $0.path != app.path }.compactMap { ShortcutImport.bundleIdentifier(at: $0.path) })
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let left = id.map { AppUninstall.leftovers(bundleID: $0, name: app.name, library: library, others: others) }
            ?? AppUninstall.leftovers(bundleID: "", name: app.name, library: library)
        let t = Target(app: app, bundleID: id, cask: casks.token(appPath: app.path, bundleID: id), leftovers: left, others: others)
        target = t
        phase = .review
        keep = Set(left)
        sizes = [:]
        let urls = [URL(fileURLWithPath: app.path)] + left
        Task {
            for url in urls {
                let n = await Task.detached(priority: .utility) { Self.size(of: url) }.value
                guard target?.app.path == app.path else { return }
                sizes[url] = n
                host.refresh(Self.reviewName)
            }
        }
    }

    private static func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    /// --snapshot --uninstall PATH --run uninstalls that app and draws the result.
    func runForSnapshot() -> PanelMode {
        perform()
        return reviewMode
    }

    private var reviewMode: PanelMode {
        PanelMode(name: Self.reviewName, placeholder: "uninstall \(target?.app.name ?? "")", search: { [unowned self] _ in
            switch phase {
            case .working(let status):
                return PanelResults([PanelItem(title: "Uninstalling \(target?.app.name ?? "")",
                                               kind: ItemKind(label: status, standalone: true), keepsOpen: true, busy: true) {}])
            case .done(let rows):
                return PanelResults(rows.map { r in
                    PanelItem(title: r.title, symbol: r.symbol, kind: r.label.isEmpty ? nil : ItemKind(label: r.label, standalone: true),
                              keepsOpen: true) {
                        if let path = r.path { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                    }
                })
            case .review:
                guard let t = target else { return .empty }
                let appURL = URL(fileURLWithPath: t.app.path)
                let going = [appURL] + t.leftovers.filter { !keep.contains($0) }
                let known = going.compactMap { sizes[$0] }
                let total = known.count == going.count ? Self.text(known.reduce(0, +)) : "…"
                let how = t.cask.map { "Trash + brew uninstall " + $0 } ?? "to the Trash"
                var rows = [PanelItem(title: "Uninstall \(t.app.name)", symbol: "xmark.bin",
                                      kind: ItemKind(label: "\(going.count) \(going.count == 1 ? "item" : "items"), \(total): \(how)", standalone: true), keepsOpen: true) { [unowned self] in perform() },
                            PanelItem(title: (t.app.path as NSString).abbreviatingWithTildeInPath, iconPath: t.app.path,
                                      kind: ItemKind(label: sizes[appURL].map(Self.text) ?? "…", standalone: true), keepsOpen: true) {}]
                if !t.leftovers.isEmpty {
                    let allKept = keep.count == t.leftovers.count
                    rows.append(PanelItem(title: allKept ? "Move all related files to Trash" : "Keep all related files",
                                          symbol: allKept ? "trash" : "arrow.uturn.backward",
                                          kind: ItemKind(label: "\(keep.count) of \(t.leftovers.count) kept", standalone: true),
                                          keepsOpen: true) { [unowned self] in
                        keep = allKept ? [] : Set(t.leftovers)
                        host.refresh(Self.reviewName)
                    })
                }
                for url in t.leftovers {
                    let kept = keep.contains(url)
                    let size = sizes[url].map(Self.text) ?? "…"
                    rows.append(PanelItem(title: (url.path as NSString).abbreviatingWithTildeInPath, iconPath: kept ? nil : url.path, symbol: "minus.circle",
                                          kind: ItemKind(label: kept ? "Keep · ↩ to trash" : "\(size) · Trash · ↩ to keep", standalone: true),
                                          keepsOpen: true) { [unowned self] in
                        if kept { keep.remove(url) } else { keep.insert(url) }
                        host.refresh(Self.reviewName)
                    })
                }
                if t.leftovers.isEmpty {
                    rows.append(PanelItem(title: "No related files found in ~/Library", symbol: "info.circle", keepsOpen: true) {})
                }
                return PanelResults(rows)
            }
        }, onClose: host.backToRoot)
    }

    // MARK: Removing

    private func say(_ status: String) {
        phase = .working(status)
        host.refresh(Self.reviewName)
    }

    private func perform() {
        guard let t = target, case .review = phase else { return }
        let kept = keep, usesBrew = usesBrew
        let appURL = URL(fileURLWithPath: t.app.path)
        say("Quitting it…")
        Task {
            await Self.quit(path: t.app.path, bundleID: t.bundleID, others: t.others)
            var rows: [Row] = []
            say("Moving the app to the Trash…")
            let appItems = [appURL].filter { FileManager.default.fileExists(atPath: $0.path) }
            var failed = await Task.detached(priority: .userInitiated) { Self.trash(appItems) }.value
            if let cask = t.cask, usesBrew, failed.isEmpty, !appItems.isEmpty {
                say("brew uninstall \(cask)…")
                let args = AppUninstall.brewArguments(cask: cask, zap: false)
                let problem = await Task.detached(priority: .userInitiated) { Self.brew(args) }.value
                if let problem {
                    rows.append(Row(title: "Homebrew did not remove \(cask): \(problem)", symbol: "exclamationmark.triangle", label: "brew still lists it"))
                } else {
                    rows.append(Row(title: "Homebrew removed the cask \(cask)", symbol: "shippingbox"))
                }
            }
            say("Moving files to the Trash…")
            let rest = appItems.isEmpty || !failed.isEmpty ? [] : t.leftovers.filter { !kept.contains($0) && FileManager.default.fileExists(atPath: $0.path) }
            failed += await Task.detached(priority: .userInitiated) { Self.trash(rest) }.value
            // brew can remove what Thyra could not.
            failed = failed.filter { FileManager.default.fileExists(atPath: $0.url.path) }
            let moved = appItems.count + rest.count - failed.count
            let gone = !FileManager.default.fileExists(atPath: t.app.path)
            var first = Row(title: gone ? "Uninstalled \(t.app.name)" : "\(t.app.name) is still there", symbol: gone ? "checkmark.circle" : "xmark.octagon")
            if moved > 0 { first.label = "\(moved) \(moved == 1 ? "item" : "items") in the Trash" }
            rows.insert(first, at: 0)
            for f in failed {
                rows.append(Row(title: "Not removed: \((f.url.path as NSString).abbreviatingWithTildeInPath)", symbol: "exclamationmark.triangle",
                                label: f.reason, path: f.url.path))
            }
            for url in t.leftovers where kept.contains(url) {
                rows.append(Row(title: "Stays: \((url.path as NSString).abbreviatingWithTildeInPath)", symbol: "minus.circle", path: url.path))
            }
            guard target?.app.path == t.app.path else { return }
            phase = .done(rows)
            host.refresh(Self.reviewName)
        }
    }

    /// Asks the app to quit, and ends it after 3 seconds if it is still running.
    private static func quit(path: String, bundleID: String?, others: Set<String>) async {
        func running() -> [NSRunningApplication] {
            NSWorkspace.shared.runningApplications.filter {
                AppUninstall.isRunning(path: $0.bundleURL?.path, bundleID: $0.bundleIdentifier, of: path, id: bundleID, others: others)
            }
        }
        guard !running().isEmpty else { return }
        running().forEach { $0.terminate() }
        for _ in 0..<30 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if running().isEmpty { return }
        }
        running().forEach { $0.forceTerminate() }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    /// Runs brew with no questions; nil when it succeeded, else why it did not. A brew that is not done
    /// after 'limit' seconds is stopped. Its output goes to a file: a pipe stays open for as long as a
    /// process that brew started has it, and reading it to the end would wait for that process.
    private nonisolated static func brew(_ args: [String], limit: TimeInterval = 120) -> String? {
        guard let path = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return "Homebrew was not found"
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["NONINTERACTIVE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_COLOR"] = "1"
        env["HOMEBREW_NO_AUTOREMOVE"] = "1"
        // With no terminal, sudo can't ask: a cask that needs an administrator fails, and the Trash takes over.
        env["SUDO_ASKPASS"] = "/usr/bin/false"
        p.environment = env
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-brew-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: log.path, contents: nil), let out = try? FileHandle(forWritingTo: log) else {
            return "no file for brew's output"
        }
        defer { try? out.close(); try? FileManager.default.removeItem(at: log) }
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return error.localizedDescription }
        if done.wait(timeout: .now() + limit) == .timedOut {
            p.terminate()
            if done.wait(timeout: .now() + 3) == .timedOut { kill(p.processIdentifier, SIGKILL) }
            return "brew was not done after \(Int(limit)) seconds"
        }
        guard p.terminationStatus != 0 else { return nil }
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n").map(String.init)
        return lines.last(where: Brew.isError).flatMap(Brew.status(forLine:)) ?? "brew exited with status \(p.terminationStatus)"
    }

    /// Moves each item to the Trash. One that this app may not move (an app of another owner, a protected
    /// container) goes to Finder, which can ask for an administrator. Returns the ones that stayed.
    private nonisolated static func trash(_ items: [URL]) -> [(url: URL, reason: String)] {
        var failed: [(URL, String)] = []
        for url in items {
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                let quoted = url.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-e", "tell application \"Finder\" to delete (POSIX file \"\(quoted)\" as alias)"]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                let ran = (try? p.run()) != nil
                if ran { p.waitUntilExit() }
                if !ran || p.terminationStatus != 0 || FileManager.default.fileExists(atPath: url.path) {
                    failed.append((url, (error as NSError).localizedFailureReason ?? error.localizedDescription))
                }
            }
        }
        return failed
    }

    /// The space a file or a folder takes on disk.
    private nonisolated static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        func one(_ u: URL) -> Int64 {
            let v = try? u.resourceValues(forKeys: keys)
            return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        var total = one(url)
        if let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) {
            for case let u as URL in walk { total += one(u) }
        }
        return total
    }
}
