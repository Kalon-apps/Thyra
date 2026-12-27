import AppKit
import CoreServices
import ThyraCore
import UniformTypeIdentifiers
import os

/// Files from the Spotlight index, listed after apps and commands as you type. Each keystroke starts a
/// query on a background queue and stops the one before it; until the new answer arrives, the last
/// answer stays on screen, narrowed to what still matches, so the list never empties and refills.
@MainActor
final class FilesExtension: LauncherExtension {
    static let id = "files"
    private let host: ExtensionHost
    private var scopes: [String] = []
    private var excluded: Set<String> = []
    private var maxResults = 8
    private var minLength = 2

    /// The last answer and the text it was for.
    private var answered = ""
    private var hits: [FileRow] = []
    /// The text the newest query is for.
    private var asked = ""
    /// Provisional matches for the current text, reused when another extension refreshes the list.
    private var shown: [FileRow] = []
    private let runner = Runner()
    /// File icons by type, so a folder of PDFs loads one icon.
    private var icons: [String: NSImage] = [:]
    private let home = NSHomeDirectory()
    /// Opens a file some other way, e.g. a PDF in the pdf extension's app; false leaves it to the default app.
    private let opener: (String) -> Bool
    /// The actions of a file's row in the ⌘K menu, e.g. Send to Phone.
    private let actions: (String) -> [PanelAction]

    init(host: ExtensionHost, actions: @escaping (String) -> [PanelAction] = { _ in [] }, opener: @escaping (String) -> Bool = { _ in false }) {
        self.host = host
        self.opener = opener
        self.actions = actions
    }

    func apply(_ s: ExtensionSettings) throws {
        runner.cancel()
        scopes = try s.strings("paths").map { ($0 as NSString).expandingTildeInPath }
        excluded = Set(try s.strings("exclude"))
        maxResults = max(1, try s.int("max_results"))
        minLength = max(1, try s.int("min_length"))
        answered = ""
        asked = ""
        hits = []
        shown = []
    }

    func disable() { runner.cancel() }

    func panelDidClose() {
        runner.cancel()
        asked = ""
    }

    func everything() -> [PanelItem] {
        [.hint(minLength > 1 ? "Type at least \(minLength) letters of a file's name" : "Type a part of a file's name")]
    }

    func trail(for query: String) -> [PanelItem] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.prefix(minLength).count >= minLength, !text.allSatisfy(\.isWhitespace) else {
            if !asked.isEmpty { runner.cancel(); asked = "" }
            return host.prefix(Self.id).isEmpty ? [] : everything()
        }
        if text != asked {
            shown = []
            for hit in hits where text == answered || FileSearch.matches(hit.name, text) {
                shown.append(hit)
                if shown.count == maxResults { break }
            }
            // Only the next open needs a fresh query.
            if !host.warming() { search(text) }
        }
        return shown.map(item)
    }

    private func search(_ text: String) {
        asked = text
        let scopes = scopes, excluded = excluded, limit = maxResults, home = home
        runner.run(text, scopes: scopes) { [weak self] found, generation in
            // Off the main thread: drop the noise and rank, then hand over what will be shown.
            let kept = FileSearch.rank(found.filter { !FileSearch.isNoise($0.path, excluded: excluded) }, for: text)
            let top = kept.prefix(limit * 2).map { FileRow($0, home: home) }
            let visible = Array(top.prefix(limit))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.runner.isCurrent(generation) else { return }
                    self.answered = text
                    self.hits = top
                    if self.shown != visible {
                        self.shown = visible
                        self.host.refresh("apps")
                    }
                }
            }
        }
    }

    func item(_ hit: FileRow) -> PanelItem {
        PanelItem(title: hit.name, image: icon(hit.iconKey),
                  kind: ItemKind(label: hit.folder, standalone: true),
                  restoresFocus: false,
                  copy: hit.isDirectory ? PanelItem.copyPath(hit.path) : nil,
                  // Taildrop takes files only.
                  extraActions: hit.isDirectory ? [] : actions(hit.path),
                  drag: { PanelItem.files([hit.path]) }) { [opener] in
            if !opener(hit.path) { NSWorkspace.shared.open(URL(fileURLWithPath: hit.path)) }
        }
    }

    private func icon(_ key: String) -> NSImage {
        if let hit = icons[key] { return hit }
        let type = key == "/folder" ? UTType.folder : (UTType(filenameExtension: key) ?? .data)
        let made = NSWorkspace.shared.icon(for: type)
        icons[key] = made
        return made
    }
}

/// Prepare only the top hits on the Spotlight queue. Reusing the last answer as
/// the user types must never stat an extensionless file on the main thread.
struct FileRow: Equatable, Sendable {
    let path: String, name: String, folder: String, iconKey: String
    let isDirectory: Bool

    init(_ hit: FileSearch.Hit, home: String) {
        path = hit.path
        name = hit.name
        folder = FileSearch.folder(of: path, home: home)
        let ext = (path as NSString).pathExtension.lowercased()
        var isDir: ObjCBool = false
        isDirectory = FileManager.default.fileExists(atPath: hit.path, isDirectory: &isDir) && isDir.boolValue
        iconKey = ext.isEmpty && isDirectory ? "/folder" : ext
    }
}

/// Runs one Spotlight query at a time on its own queue; starting another stops the one running.
private final class Runner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "thyra.files", qos: .userInitiated)
    private let stops = DispatchQueue(label: "thyra.files.stop", qos: .userInitiated)
    private let state = OSAllocatedUnfairLock<(generation: Int, running: MDQuery?)>(uncheckedState: (0, nil))
    /// How many results Spotlight is asked for, before noise is dropped and the rest ranked.
    private let fetch = 300

    func isCurrent(_ generation: Int) -> Bool {
        state.withLockUnchecked { $0.generation == generation }
    }

    @discardableResult
    func cancel() -> Int {
        let (generation, old) = state.withLockUnchecked { s in
            s.generation += 1
            defer { s.running = nil }
            return (s.generation, s.running)
        }
        // Stopping can wait on Spotlight. Do it outside the lock and off both the typing
        // thread and the serial queue blocked in MDQueryExecute. Each query is stopped once.
        if let old { stops.async { MDQueryStop(old) } }
        return generation
    }

    func run(_ text: String, scopes: [String], done: @escaping @Sendable ([FileSearch.Hit], Int) -> Void) {
        let generation = cancel()
        queue.async { [self] in
            // A newer query was asked for while this one waited: skip it.
            guard isCurrent(generation), let spotlight = FileSearch.query(for: text),
                  let q = MDQueryCreate(kCFAllocatorDefault, spotlight as CFString, nil, nil) else { return }
            MDQuerySetSearchScope(q, scopes as CFArray, 0)
            MDQuerySetMaxCount(q, fetch)
            let start = state.withLockUnchecked { s in
                guard s.generation == generation else { return false }
                s.running = q
                return true
            }
            guard start else { return }
            MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue))
            let current = state.withLockUnchecked { s -> Bool in
                if s.running === q { s.running = nil }
                return s.generation == generation
            }
            guard current else { return }
            var hits: [FileSearch.Hit] = []
            let n = MDQueryGetResultCount(q)
            hits.reserveCapacity(n)
            for i in 0..<n {
                if i % 16 == 0, !isCurrent(generation) { return }
                guard let raw = MDQueryGetResultAtIndex(q, i) else { continue }
                let item = unsafeBitCast(raw, to: MDItem.self)
                guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { continue }
                hits.append(FileSearch.Hit(path: path, lastUsed: MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date,
                                           modified: MDItemCopyAttribute(item, kMDItemContentModificationDate) as? Date))
            }
            if isCurrent(generation) { done(hits, generation) }
        }
    }
}
