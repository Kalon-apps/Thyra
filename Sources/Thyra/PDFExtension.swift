import AppKit
import ThyraCore

/// pdf:open lists the PDFs under the configured folders, newest first, and opens the chosen one in the
/// configured app. The list is made in the background at launch and again when a PDF under the folders
/// changes, so the command shows it at once. The files extension opens PDFs from the root search through this too.
@MainActor
final class PDFExtension: LauncherExtension {
    static let id = "pdf"
    private static let modeName = "pdf"
    private let host: ExtensionHost
    private var folders: [String] = []
    private var excluded: Set<String> = []
    private var app = "", placeholder = ""
    private var docs: [PDFs.Doc] = []
    private var loaded = false
    /// Counts changes of the settings, so a listing of the old folders that ends late is dropped.
    private var generation = 0
    private var listing = false
    /// Something changed while a listing ran: list again after it.
    private var stale = false
    private var listedAt = Date.distantPast
    private var watcher: DirectoryWatcher?
    /// The actions of a file's row in the ⌘K menu, e.g. Send to Phone.
    private let actions: (String) -> [PanelAction]
    private var active = false
    private let home = NSHomeDirectory()

    init(host: ExtensionHost, actions: @escaping (String) -> [PanelAction] = { _ in [] }) {
        self.host = host
        self.actions = actions
    }

    func apply(_ s: ExtensionSettings) throws {
        let paths = try s.strings("paths").map { ($0 as NSString).expandingTildeInPath }
        let skip = Set(try s.strings("exclude"))
        app = try s.string("app")
        placeholder = try s.string("placeholder")
        guard !active || paths != folders || skip != excluded else { return }
        reset()
        folders = paths
        excluded = skip
        active = true
        watch()
        load()
    }

    func disable() {
        reset()
        active = false
    }

    private func reset() {
        generation += 1
        watcher = nil
        docs = []
        loaded = false
        listing = false
        stale = false
        listedAt = .distantPast
    }

    private func watch() {
        // FSEvents reports real paths, whatever symlinks the configured ones go through.
        let real = folders.map { folder -> String in
            guard let path = realpath(folder, nil) else { return folder }
            defer { free(path) }
            return String(cString: path)
        }
        let excluded = excluded, library = home + "/Library"
        watcher = DirectoryWatcher(paths: real, latency: 2, relevant: { path, flags in
            // Events were dropped: anything may have changed.
            if flags & kFSEventStreamEventFlagMustScanSubDirs != 0 { return true }
            let moved = flags & kFSEventStreamEventFlagItemIsDir != 0 && flags & kFSEventStreamEventFlagItemRenamed != 0
            return PDFs.affects(path, movedFolder: moved, folders: real, excluding: excluded, library: library)
        }) { [weak self] in
            guard let self, active else { return }
            load()
        }
    }

    var commands: [Command] {
        [Command(id: "open") { [unowned self] in
            // The watcher keeps the list current. This is for folders it can't watch, e.g. on a server.
            if watcher == nil || Date().timeIntervalSince(listedAt) > 300 { load() }
            host.present(mode, "")
        }]
    }

    /// Opens a PDF in the configured app. false when the extension is off or the file is not a PDF:
    /// the caller then opens the file itself.
    func open(_ path: String) -> Bool {
        guard active, PDFs.isPDF(path) else { return false }
        let url = URL(fileURLWithPath: path)
        guard !app.isEmpty else { NSWorkspace.shared.open(url); return true }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", (app as NSString).expandingTildeInPath, path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        // The app is not installed: use the default app.
        p.terminationHandler = { p in
            if p.terminationStatus != 0 { DispatchQueue.main.async { NSWorkspace.shared.open(url) } }
        }
        do { try p.run() } catch { NSWorkspace.shared.open(url) }
        return true
    }

    /// Lists the folders off the main thread; the last list stays in use until the new one is ready.
    private func load() {
        guard !listing else { stale = true; return }
        listing = true
        stale = false
        let folders = folders, excluded = excluded, generation = generation
        Task.detached(priority: .utility) {
            let found = PDFs.list(in: folders, excluding: excluded)
            await MainActor.run { [weak self] in
                guard let self, self.generation == generation else { return }
                self.listing = false
                self.listedAt = Date()
                // The first listing always redraws: an empty one must replace the "Listing PDFs…" row too.
                let first = !self.loaded
                self.loaded = true
                if first || found != self.docs {
                    self.docs = found
                    self.host.refresh(Self.modeName)
                }
                if self.stale { self.load() }
            }
        }
    }

    private var mode: PanelMode {
        PanelMode(name: Self.modeName, placeholder: placeholder, search: { [unowned self] q in
            if !loaded {
                return PanelResults([PanelItem(title: "Listing PDFs…", keepsOpen: true, busy: true) {}])
            }
            if docs.isEmpty {
                let places = folders.map { FileSearch.folder(of: $0 + "/x", home: home) }.joined(separator: ", ")
                return PanelResults([PanelItem(title: "No PDFs in \(places)", keepsOpen: true) {}])
            }
            let shown = PDFs.search(docs, q)
            return PanelResults(count: shown.count) { [unowned self] i in
                let doc = shown[i]
                return PanelItem(title: doc.name, iconPath: doc.path,
                                 kind: ItemKind(label: FileSearch.folder(of: doc.path, home: home), standalone: true),
                                 restoresFocus: false, extraActions: actions(doc.path),
                                 drag: { PanelItem.files([doc.path]) }) { [unowned self] in _ = open(doc.path) }
            }
        }, onClose: host.backToRoot)
    }
}
