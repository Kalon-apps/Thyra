import AppKit
import ThyraCore

/// Clean Up Storage (cleaner:storage). A list of the kinds of things that take space, the largest first; Enter on
/// one lists what is in it, where Enter takes single things out or in. The first row there asks one question with the
/// exact size, and only its answer removes anything. Escape goes one step back, and stops whatever is under way.
/// What may go is decided in ThyraCore's `Cleaner`; this only shows it. Nothing is kept after the launcher closes.
@MainActor
final class CleanerExtension: LauncherExtension {
    static let id = "cleaner"
    /// How long a question waits before it takes an answer.
    static var pause: TimeInterval = 0.5
    private let host: ExtensionHost
    private let emptyTrash: () -> Void
    private let world: @MainActor () -> Cleaner.World
    /// The text of the settings file as it is now.
    private let read: (() throws -> String)?
    private var settings = Cleaner.Settings()
    /// What is wrong with the settings. Nothing can be removed as long as there is something.
    private var problem: String?
    private var session: Session?

    init(host: ExtensionHost, emptyTrash: @escaping () -> Void, read: (() throws -> String)? = nil, world: (@MainActor () -> Cleaner.World)? = nil) {
        self.host = host
        self.emptyTrash = emptyTrash
        self.read = read
        self.world = world ?? { Self.thisMac(host) }
    }

    /// Wrong settings don't switch it off, because then nobody would learn why it is gone.
    func apply(_ s: ExtensionSettings) throws {
        do { settings = try Cleaner.Settings(s); problem = nil } catch { problem = "\(error)" }
    }

    /// Looks at the file itself: the launcher keeps its old settings while something in the file is wrong, and those could
    /// lack a folder that was meant to be left alone.
    private func readSettings() -> Bool {
        guard let read else { return problem == nil }
        do { settings = try Cleaner.settings(in: read()); problem = nil } catch { problem = "\(error)" }
        return problem == nil
    }

    var commands: [Command] {
        [Command(id: "storage", customTitle: "Clean Up Storage", keepsOpen: true, defaultSymbol: "internaldrive") { [unowned self] in open() }]
    }

    func disable() { panelDidClose() }

    /// A removal that is under way stops, and its result waits for the next opening. All else is forgotten.
    func panelDidClose() {
        session?.stop.ask()
        if case .removing = session?.phase { return }
        session = nil
    }

    var isIdle: Bool { session == nil }
    var isDone: Bool { if case .done = session?.phase { true } else { false } }

    // MARK: What is known

    /// Everything of one opening of the list.
    private final class Session {
        enum Phase { case looking, removing(Int, of: Int, title: String, freed: Int64), done([Cleaner.Outcome]), failed(String), asked }
        let world: Cleaner.World
        let stop = CleanerStop()
        var phase = Phase.looking
        var items: [Cleaner.Item] = []
        var chosen: Set<String> = []
        var pending: Set<Cleaner.Kind>
        var hidden: [String] = []
        var refreshing = false
        var freeBefore: Int64 = 0
        /// Whether less may come back than is counted.
        var atMost = false

        init(_ world: Cleaner.World, _ kinds: Set<Cleaner.Kind>) { self.world = world; pending = kinds }

        func items(_ kind: Cleaner.Kind) -> [Cleaner.Item] {
            items.filter { $0.kind == kind }.sorted { ($0.held == nil ? 1 : 0, $0.size.bytes, $1.id) > ($1.held == nil ? 1 : 0, $1.size.bytes, $0.id) }
        }
        func going(_ kind: Cleaner.Kind) -> [Cleaner.Item] { items(kind).filter { chosen.contains($0.id) && $0.held == nil } }
    }

    private static func thisMac(_ host: ExtensionHost) -> Cleaner.World {
        var world = Cleaner.World(home: NSHomeDirectory(), log: UsageStats.storeURL.deletingLastPathComponent().appendingPathComponent("cleaner.log"))
        world.running = {
            let read: @Sendable () -> [Cleaner.App] = {
                NSWorkspace.shared.runningApplications.compactMap { app in app.bundleIdentifier.map { Cleaner.App(id: $0, name: app.localizedName ?? $0) } }
            }
            return Thread.isMainThread ? read() : DispatchQueue.main.sync(execute: read)
        }
        world.knows = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        return world
    }

    private func open() {
        if case .removing = session?.phase { return host.present(workMode, "") }
        if case .done = session?.phase { return host.present(workMode, "") }
        if case .failed = session?.phase { return host.present(workMode, "") }
        guard readSettings() else { return host.present(problemMode, "") }
        look()
        host.present(listMode, "")
    }

    /// Looks for everything again, in the background, the quick kinds beside the slow one.
    private func look() {
        session?.stop.ask()
        let new = Session(world(), settings.kinds)
        session = new
        let settings = settings, stop = new.stop, all = host.catalog()
        let apps = zip(all.keys, all.names).compactMap { key, name in key.hasPrefix("app:") ? (path: String(key.dropFirst(4)), name: name) : nil }
        for kinds in [Cleaner.Kind.allCases.filter { $0 != .developer }, [.developer]] {
            Task.detached(priority: .utility) { [weak new, weak self, start = new.world] in
                var world = start
                if !apps.isEmpty { world.installed = apps.compactMap { app in ShortcutImport.bundleIdentifier(at: app.path).map { Cleaner.App(id: $0, name: app.name) } } }
                for kind in kinds where settings.kinds.contains(kind) && !stop.isAsked {
                    let hidden = Cleaner.scan(kind, world, settings, stop: stop) { item in
                        DispatchQueue.main.async { MainActor.assumeIsolated {
                            guard let new, let self, self.session === new else { return }
                            new.items.append(item)
                            if item.chosen { new.chosen.insert(item.id) }
                            self.refreshSoon(new)
                        } }
                    }
                    DispatchQueue.main.async { MainActor.assumeIsolated {
                        guard let new, let self, self.session === new else { return }
                        new.pending.remove(kind)
                        new.hidden += hidden
                        self.refreshSoon(new)
                    } }
                }
            }
        }
    }

    /// Things can arrive by the hundred, so the list is drawn ten times a second at most.
    private func refreshSoon(_ s: Session) {
        guard !s.refreshing else { return }
        s.refreshing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak s] in
            guard let self, let s, self.session === s else { return }
            s.refreshing = false
            host.refresh(Self.listName)
            host.refresh(Self.kindName)
        }
    }

    // MARK: Words

    private static let listName = "cleaner", kindName = "cleaner-kind", questionName = "cleaner-question", workName = "cleaner-work", logName = "cleaner-log"

    private static func words(_ kind: Cleaner.Kind) -> (title: String, about: String, symbol: String) {
        switch kind {
        case .apps: ("App caches", "Apps make them again", "square.stack.3d.up")
        case .developer: ("Developer caches", "Downloaded or built again", "hammer")
        case .logs: ("Logs", "Old notes of apps, to the Trash", "doc.text")
        case .builds: ("Old builds", "The next build makes them again", "shippingbox")
        case .downloads: ("Old downloads", "You choose, to the Trash", "arrow.down.circle")
        case .trash: ("Trash", "Gone for good when emptied", "trash")
        case .leftovers: ("Left by old apps", "Only shown", "questionmark.folder")
        case .backups: ("iPhone backups", "Only shown", "iphone")
        }
    }

    private static func things(_ n: Int) -> String { "\(n) \(n == 1 ? "thing" : "things")" }
    private static func total(_ items: [Cleaner.Item]) -> Int64 { items.reduce(0) { $0 + $1.size.bytes } }
    private static func size(_ items: [Cleaner.Item]) -> String { Cleaner.size(total(items), atMost: items.contains(where: \.size.shares)) }

    private static func row(_ title: String, _ symbol: String, _ label: String = "", action: @escaping () -> Void = {}) -> PanelItem {
        PanelItem(title: title, symbol: symbol, kind: label.isEmpty ? nil : ItemKind(label: label, standalone: true), keepsOpen: true, action: action)
    }

    /// Rows whose order can change keep their selection by their ids.
    private static func results(_ rows: [(id: String, item: PanelItem)]) -> PanelResults {
        let results = PanelResults(count: rows.count, selectionIDs: rows.map(\.id)) { rows[$0].item }
        results.startsOnTop = true
        return results
    }

    private static func matching(_ query: String, _ rows: [(id: String, item: PanelItem)]) -> [(id: String, item: PanelItem)] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? rows : rows.filter { $0.item.title.localizedCaseInsensitiveContains(q) || $0.item.kind?.label.localizedCaseInsensitiveContains(q) == true }
    }

    private func showInFinder(_ item: Cleaner.Item, _ world: Cleaner.World) -> (title: String, run: () -> Void)? {
        guard !item.parts.isEmpty else { return nil }
        let url = URL(fileURLWithPath: world.path(item.parts))
        return ("Show in Finder", { NSWorkspace.shared.activateFileViewerSelecting([url]) })
    }

    private var problemMode: PanelMode {
        let words = problem ?? ""
        return PanelMode(name: Self.questionName, placeholder: "clean up storage", search: { _ in
            PanelResults([Self.row("Nothing can be removed", "xmark.octagon", "config.toml needs a change first"), Self.row(words, "info.circle")])
        }, onClose: { [weak self] in self?.host.backToRoot() }, allowsLaunchRepeat: false)
    }

    // MARK: The list

    private var listMode: PanelMode {
        PanelMode(name: Self.listName, placeholder: "clean up storage", search: { [weak self] query in
            guard let self, let s = session else { return .empty }
            var rows: [(id: String, item: PanelItem)] = []
            // The Trash comes after all others, so that it is never the first row, which is highlighted.
            for (kind, items) in Swift.Dictionary(grouping: s.items.filter { $0.kind != .trash }, by: \.kind).sorted(by: { (Self.total($0.value), $1.key.rawValue) > (Self.total($1.value), $0.key.rawValue) }) {
                let words = Self.words(kind)
                let held = items.filter { $0.held != nil }, free = items.filter { $0.held == nil }
                let size = (free.isEmpty ? [] : [Self.size(free)]) + (held.isEmpty ? [] : [Self.size(held) + " in use"])
                rows.append((kind.rawValue, Self.row(words.title, words.symbol, "\(words.about) · \(size.joined(separator: ", "))" + (s.pending.contains(kind) ? "…" : "")) { [weak self] in
                    guard let self else { return }
                    host.show(kindMode(kind), "")
                }))
            }
            let bin = s.items(.trash)
            var trash: [(id: String, item: PanelItem)] = []
            if !bin.isEmpty || s.hidden.contains("Trash") {
                let words = Self.words(.trash), size = bin.isEmpty ? "size not known" : Self.size(bin)
                trash = [("trash", Self.row(words.title, words.symbol, "\(words.about) · \(size)") { [weak self] in self?.askToEmpty() })]
            }
            let isEmpty = rows.isEmpty
            rows = Self.matching(query, rows)
            if !s.pending.isEmpty {
                rows.append(("looking", PanelItem(title: isEmpty ? "Looking for what can go…" : "Still measuring…", keepsOpen: true, busy: true) {}))
            } else if isEmpty, query.isEmpty {
                rows.append(("none", Self.row(trash.isEmpty && s.hidden.isEmpty ? "Nothing to clean up" : "Nothing else to clean up", "checkmark.circle")))
            }
            rows += Self.matching(query, trash)
            guard query.isEmpty else { return Self.results(rows) }
            let hidden = s.hidden.filter { $0 != "Trash" }.sorted()
            if !hidden.isEmpty {
                rows.append(("hidden", Self.row("Not allowed to look: " + hidden.joined(separator: ", "), "lock", "Needs Full Disk Access") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                }))
            }
            if FileManager.default.fileExists(atPath: s.world.log.path) { rows.append(("log", logRow(back: self.listMode))) }
            return Self.results(rows)
        }, onClose: { [weak self] in
            self?.session?.stop.ask()
            self?.session = nil
            self?.host.backToRoot()
        }, allowsLaunchRepeat: false)
    }

    private func backToList() { host.show(listMode, "") }

    // MARK: One kind

    private func kindMode(_ kind: Cleaner.Kind) -> PanelMode {
        PanelMode(name: Self.kindName, placeholder: Self.words(kind).title.lowercased(), search: { [weak self] query in
            guard let self, let s = session else { return .empty }
            var rows = s.items(kind).map { item in (id: item.id, item: self.row(item, s)) }
            if query.trimmingCharacters(in: .whitespaces).isEmpty { rows.insert(("first", firstRow(kind, s)), at: 0) }
            return Self.results(Self.matching(query, rows))
        }, onClose: { [weak self] in self?.backToList() }, allowsLaunchRepeat: false)
    }

    private func firstRow(_ kind: Cleaner.Kind, _ s: Session) -> PanelItem {
        switch kind {
        case .leftovers: return Self.row("Nothing is removed here", "info.circle", "No app with these names was found")
        case .backups: return Self.row("Nothing is removed here", "info.circle", "In Finder: your iPhone, Manage Backups")
        default: break
        }
        let going = s.going(kind)
        guard !going.isEmpty else { return Self.row("Nothing chosen yet", "circle.dashed", "Return on a line chooses it") }
        let trash = going.allSatisfy { $0.way == .trash } ? "to the Trash · " : ""
        return Self.row("Remove " + Self.things(going.count), "xmark.bin", trash + "asks first · " + Self.size(going)) { [weak self] in
            guard let self else { return }
            host.show(questionMode(going) { [weak self] in
                guard let self else { return }
                host.show(kindMode(kind), "")
            }, "")
        }
    }

    private func row(_ item: Cleaner.Item, _ s: Session) -> PanelItem {
        let size = Self.size([item]), chosen = s.chosen.contains(item.id)
        var parts = [item.held ?? item.note]
        // Where everything goes to the Trash, the first row says so.
        if item.kind == .apps || item.kind == .developer, item.way == .trash, item.held == nil { parts.append("to the Trash") }
        let label = (parts + [size]).filter { !$0.isEmpty }.joined(separator: " · ")
        let symbol = item.way == .shown ? "folder" : item.held != nil ? "pause.circle" : chosen ? "checkmark.circle" : "circle"
        var made = Self.row(item.title, symbol, label) { [weak self] in
            guard let self, item.way != .shown, item.held == nil else { return }
            if chosen { s.chosen.remove(item.id) } else { s.chosen.insert(item.id) }
            host.refresh(Self.kindName)
        }
        if item.way != .shown, item.held == nil { made.launchTitle = chosen ? "Leave It" : "Choose It" }
        made.openInApp = showInFinder(item, s.world)
        if item.way != .shown {
            let ids = Set(s.items(item.kind).filter { $0.held == nil }.map(\.id))
            made.extraActions = [PanelAction(title: "Choose All", shortcut: nil) { [weak self] in s.chosen.formUnion(ids); self?.host.refresh(Self.kindName) },
                                 PanelAction(title: "Choose Nothing", shortcut: nil) { [weak self] in s.chosen.subtract(ids); self?.host.refresh(Self.kindName) }]
        }
        return made
    }

    // MARK: The question

    /// The answer to a question that was only just shown is a double click or a hurried key, and does nothing.
    private static func unhurried(_ action: @escaping () -> Void) -> () -> Void {
        let shown = ProcessInfo.processInfo.systemUptime
        return { if ProcessInfo.processInfo.systemUptime - shown >= pause { action() } }
    }

    /// Someone who types "no" and Return means no, so a question takes no answer while there is text.
    private static func answers(_ query: String, _ rows: [PanelItem]) -> PanelResults {
        PanelResults(query.isEmpty ? rows : [row("Nothing is removed while text is typed", "info.circle", "Escape goes back")])
    }

    private func questionMode(_ items: [Cleaner.Item], back: @escaping () -> Void) -> PanelMode {
        let trash = items.filter { $0.way == .trash }
        let own = items.filter { if case .tool = $0.way { true } else { false } }
        let gone = items.filter { $0.way == .delete }
        func line(_ some: [Cleaner.Item], _ one: String, _ many: String, _ symbol: String, _ note: String) -> [PanelItem] {
            some.isEmpty ? [] : [Self.row("\(some.count) \(some.count == 1 ? one : many)", symbol, note + " · " + Self.size(some))]
        }
        let title = "Remove \(Self.things(items.count)), \(Self.size(items))?"
        var rows = [Self.row(title, "questionmark.circle", "Return removes · Escape goes back", action: Self.unhurried { [weak self] in self?.remove(items) })]
        rows += line(gone, "is deleted for good", "are deleted for good", "xmark.bin", "made again when needed")
        rows += line(own, "is cleared by its own tool, for good", "are cleared by their own tools, for good", "hammer", "made again")
        rows += line(trash, "goes to the Trash", "go to the Trash", "trash", "the log says where from")
        if own.contains(where: { $0.way == .tool(CleanerTools.versions) }) {
            rows.append(Self.row("Homebrew keeps only the newest version of each program", "info.circle", "and clears its old downloads"))
        }
        return PanelMode(name: Self.questionName, placeholder: "remove?", search: { Self.answers($0, rows) }, onClose: back, allowsLaunchRepeat: false)
    }

    private func askToEmpty() {
        guard let s = session else { return }
        let bin = s.items(.trash), size = bin.isEmpty ? "" : ", " + Self.size(bin)
        let empty = Self.unhurried { [weak self] in
            guard let self else { return }
            do { try Cleaner.note("asked Finder to empty the Trash", s.world) } catch { return failed(error) }
            emptyTrash()
            s.phase = .asked
            host.show(workMode, "")
        }
        host.show(PanelMode(name: Self.questionName, placeholder: "empty?", search: {
            Self.answers($0, [Self.row("Empty the Trash\(size)?", "questionmark.circle", "Return empties it · Escape goes back", action: empty), Self.row("Everything in it is deleted for good", "info.circle")])
        }, onClose: { [weak self] in
            guard let self else { return }
            if case .done = s.phase { host.show(workMode, "") } else { backToList() }
        }, allowsLaunchRepeat: false), "")
    }

    // MARK: Removing

    private func remove(_ items: [Cleaner.Item]) {
        guard let old = session, !items.isEmpty else { return }
        if case .removing = old.phase { return }
        guard readSettings() else {
            old.stop.ask()
            session = nil
            return host.show(problemMode, "")
        }
        // The search ends here, and its results with it: they are out of date after this.
        old.stop.ask()
        let s = Session(old.world, [])
        s.freeBefore = Self.free(s.world)
        s.atMost = items.contains(where: \.size.shares)
        s.phase = .removing(0, of: items.count, title: items[0].title, freed: 0)
        session = s
        host.show(workMode, "")
        let settings = settings, stop = s.stop, world = s.world
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try Cleaner.clean(items, world, settings, stop: stop) { n, freed in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self, self.session === s, case .removing = s.phase else { return }
                    s.phase = .removing(n, of: items.count, title: items[n].title, freed: freed)
                    self.host.refresh(Self.workName)
                } }
            } }
            await MainActor.run {
                guard let self, self.session === s else { return }
                switch result {
                case .success(let outcomes): s.phase = .done(outcomes)
                case .failure(let error): s.phase = .failed(error.localizedDescription)
                }
                self.host.refresh(Self.workName)
            }
        }
    }

    private static func nothingRemoved(_ why: String) -> [PanelItem] {
        [row("Nothing was removed", "xmark.octagon", "the log can't be written"), row(why, "info.circle")]
    }

    private func failed(_ error: any Error) {
        session?.phase = .looking
        host.show(PanelMode(name: Self.questionName, placeholder: "not removed", search: { _ in
            PanelResults(Self.nothingRemoved(error.localizedDescription))
        }, onClose: { [weak self] in self?.look(); self?.backToList() }, allowsLaunchRepeat: false), "")
    }

    private nonisolated static func free(_ world: Cleaner.World) -> Int64 {
        var disk = statfs()
        return statfs(world.home, &disk) == 0 ? Int64(disk.f_bavail) * Int64(disk.f_bsize) : 0
    }

    /// The removal while it runs, and its result.
    private var workMode: PanelMode {
        PanelMode(name: Self.workName, placeholder: "clean up storage", search: { [weak self] _ in
            guard let self, let s = session else { return .empty }
            switch s.phase {
            case .removing(let n, let count, let title, let freed):
                let label = "\(n + 1) of \(count)" + (freed > 0 ? " · \(Cleaner.size(freed, atMost: s.atMost)) freed" : "") + (s.stop.isAsked ? "" : " · Escape stops")
                return PanelResults([PanelItem(title: s.stop.isAsked ? "Stopping…" : "Removing \(title)", kind: ItemKind(label: label, standalone: true), keepsOpen: true, busy: true) {}])
            case .done(let outcomes): return PanelResults(result(outcomes, s))
            case .failed(let why): return PanelResults(Self.nothingRemoved(why))
            case .asked: return PanelResults([Self.row("Finder was asked to empty the Trash", "checkmark.circle", "it can take a while")])
            case .looking: return .empty
            }
        }, onClose: { [weak self] in
            guard let self, let s = session else { return }
            if case .removing = s.phase { s.stop.ask(); return host.refresh(Self.workName) }
            look()
            backToList()
        }, staysOpen: true, allowsLaunchRepeat: false)
    }

    private func result(_ outcomes: [Cleaner.Outcome], _ s: Session) -> [PanelItem] {
        let gone = outcomes.filter { $0.freed > 0 }, atMost = gone.contains { $0.item.size.shares && $0.item.way != .tool(CleanerTools.versions) }
        let freed = gone.reduce(0) { $0 + $1.freed }, trashed = outcomes.reduce(0) { $0 + $1.trashed }
        let untouched = outcomes.filter { $0.left == Cleaner.stoppedBefore }.count
        let trash = Self.row("\(Cleaner.size(trashed)) is in the Trash", "trash", "Return asks to empty it") { [weak self] in self?.askToEmpty() }
        var rows: [PanelItem] = []
        if freed > 0 {
            rows.append(Self.row("Freed \(Cleaner.size(freed, atMost: atMost))", "checkmark.circle", Self.things(gone.count)))
        } else if trashed > 0 {
            // Something harmless comes first, because the first row is highlighted.
            rows.append(Self.row("Moved \(Self.things(outcomes.filter { $0.trashed > 0 }.count)) to the Trash", "checkmark.circle", "empty it to free the space"))
        } else {
            rows.append(Self.row("Nothing was removed", "xmark.octagon"))
        }
        if trashed > 0 { rows.append(trash) }
        if untouched > 0 { rows.append(Self.row("Stopped: \(Self.things(untouched)) \(untouched == 1 ? "was" : "were") not touched", "hand.raised")) }
        for o in outcomes {
            guard let why = o.left, why != Cleaner.stoppedBefore else { continue }
            var row = Self.row((o.freed > 0 ? "Partly stays: " : "Stays: ") + o.item.title, "exclamationmark.triangle", why)
            row.openInApp = showInFinder(o.item, s.world)
            rows.append(row)
        }
        rows.append(Self.row("Free on this Mac: \(Cleaner.size(Self.free(s.world)))", "internaldrive", "before: \(Cleaner.size(s.freeBefore))"))
        rows.append(logRow(back: self.workMode))
        return rows
    }

    // MARK: The log

    private func logRow(back: @autoclosure @escaping () -> PanelMode) -> PanelItem {
        Self.row("What was removed", "list.bullet.rectangle", "the log") { [weak self] in
            guard let self, let world = session?.world else { return }
            let log = world.log, lines = Self.entries((try? String(contentsOf: log, encoding: .utf8)) ?? "", home: world.home)
            host.show(PanelMode(name: Self.logName, placeholder: "what was removed", search: { q in
                let shown = q.isEmpty ? lines : lines.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.about.localizedCaseInsensitiveContains(q) }
                return PanelResults(count: shown.count) { i in
                    var row = Self.row(shown[i].name, "text.alignleft", shown[i].about)
                    row.openInApp = ("Open the File", { NSWorkspace.shared.open(log) })
                    return row
                }
            }, onClose: { [weak self] in self?.host.show(back(), "") }), "")
        }
    }

    /// The newest lines of the log first, as what went and what became of it. The line written before a removal is
    /// only shown when none came after it, which means that Thyra was stopped in between.
    private static func entries(_ log: String, home: String) -> [(name: String, about: String)] {
        var out: [(name: String, about: String)] = [], last = ""
        for line in log.split(separator: "\n").suffix(1000).reversed() {
            let words = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let time = words.first?.prefix(16), words.count >= 2 else { continue }
            guard words.count >= 4 else { out.append((words[1], String(time))); continue }
            let path = words[3], name = (path as NSString).lastPathComponent
            if ["deleting", "moving", "clearing"].contains(where: words[1].hasPrefix), last == path { continue }
            last = path
            // Its name in the Trash, when it had to get another one there.
            let new = words.count > 4 ? (words[4] as NSString).lastPathComponent : name
            let what = words[1] + (new == name ? "" : " as “\(new)”")
            out.append((path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path, [what, words[2], String(time)].filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        return out
    }
}
