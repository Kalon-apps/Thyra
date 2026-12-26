import AppKit
import ThyraCore

/// Questions asked inside the launcher, never in a window of their own: text and secrets are typed in
/// the search field, one field after the other, and a file is chosen from a list. Close goes back.
@MainActor
struct PanelPrompt {
    let host: ExtensionHost
    static let modeName = "prompt", fileModeName = "prompt-file"

    enum Field {
        /// A name and the text it starts with.
        case text(String, String = "")
        /// Typed as dots; it can't be empty.
        case secret(String)
        case masked(String, String)

        var name: String {
            switch self {
            case .text(let name, _), .secret(let name), .masked(let name, _): return name
            }
        }
        var isSecret: Bool { switch self { case .secret, .masked: return true; case .text: return false } }
        var start: String { switch self { case .text(_, let value), .masked(_, let value): return value; case .secret: return "" } }
    }

    /// One row for each sentence, so a row is short enough to show whole.
    private static func lines(_ info: String) -> [String] {
        info.replacingOccurrences(of: ". ", with: ".\n").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func notes(_ info: String) -> [PanelItem] {
        Self.lines(info).map { PanelItem(title: $0, symbol: "info.circle", keepsOpen: true) {} }
    }

    func confirm(_ title: String, button: String, symbol: String, cancel: (() -> Void)? = nil,
                 done: @escaping () -> Void) {
        host.show(PanelMode(name: Self.modeName, placeholder: "confirm") { _ in
            PanelResults([PanelItem(title: title, symbol: symbol,
                                    kind: ItemKind(label: button, standalone: true), keepsOpen: true, action: done)])
        } onClose: {
            if let cancel { cancel() } else { host.root("") }
        }, "")
    }

    /// Asks for the fields in order. Enter takes the typed text; after the last field 'done' gets them all.
    /// 'cancel' runs on close; without it close goes to the root search.
    func ask(_ title: String, _ info: String = "", _ fields: [Field], button: String, symbol: String = "lock",
             cancel: (() -> Void)? = nil, done: @escaping ([String]) -> Void) {
        step(title, info, fields, button, symbol, cancel, done, [])
    }

    private func step(_ title: String, _ info: String, _ fields: [Field], _ button: String, _ symbol: String,
                      _ cancel: (() -> Void)?, _ done: @escaping ([String]) -> Void, _ values: [String]) {
        host.show(stepMode(title, info, fields, button, symbol, cancel, done, values), fields[values.count].start)
    }

    /// The view that takes one field; --snapshot --prompt draws the first.
    func stepMode(_ title: String, _ info: String, _ fields: [Field], _ button: String, _ symbol: String = "lock",
                  _ cancel: (() -> Void)? = nil, _ done: @escaping ([String]) -> Void = { _ in }, _ values: [String] = []) -> PanelMode {
        let field = fields[values.count], last = values.count == fields.count - 1
        let host = host
        let heading = fields.count > 1 ? "\(title): \(field.name) (\(values.count + 1) of \(fields.count))" : title
        var mode = PanelMode(name: Self.modeName, placeholder: field.name.lowercased()) { q in
            let missing = field.isSecret && q.isEmpty
            let label = missing ? "Type the \(field.name.lowercased())" : last ? button : "Next"
            let main = PanelItem(title: heading, symbol: symbol, kind: ItemKind(label: label, standalone: true), keepsOpen: true) {
                guard !missing else { return }
                if last { done(values + [q]) } else { step(title, info, fields, button, symbol, cancel, done, values + [q]) }
            }
            return PanelResults([main] + notes(info))
        } onClose: {
            if let cancel { cancel() } else { host.root("") }
        }
        mode.secret = field.isSecret
        return mode
    }

    // MARK: Files

    private struct Found: Sendable {
        let path: String
        let modified: Date
        var name: String { (path as NSString).lastPathComponent }
    }

    private final class Listing {
        /// Files of the wanted kinds from Spotlight, the newest first; nil while it looks.
        var found: [Found]?
        var folder = ""
        var entries: [(found: Found, isFolder: Bool)] = []
    }

    /// Spotlight's files with these extensions in the home folder, the newest first.
    private nonisolated static func find(_ types: [String]) -> [Found] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["-onlyin", NSHomeDirectory(), types.map { "kMDItemFSName == \"*.\($0)\"c" }.joined(separator: " || ")]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let home = NSHomeDirectory()
        var all: [Found] = []
        for line in text.split(separator: "\n") {
            let path = String(line)
            guard !FileSearch.isNoise(String(path.dropFirst(home.count)), excluded: ["Library", "node_modules"]),
                  let date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date else { continue }
            all.append(Found(path: path, modified: date))
        }
        return Array(all.sorted { $0.modified > $1.modified }.prefix(500))
    }

    /// Asks for one file with one of these extensions (any file when 'types' is empty). The list starts
    /// with the newest such files; text that starts with "~" or "/" is a path, and lists that folder.
    func file(_ title: String, _ info: String = "", types: [String], button: String, cancel: (() -> Void)? = nil, done: @escaping (URL) -> Void) {
        host.show(fileMode(title, info, types: types, button: button, cancel: cancel, done: done), "")
    }

    /// The view that lists the files; it starts the look for them. --snapshot --prompt-file draws it.
    func fileMode(_ title: String, _ info: String = "", types: [String], button: String, cancel: (() -> Void)? = nil,
                  done: @escaping (URL) -> Void = { _ in }) -> PanelMode {
        let host = host, listing = Listing()
        let kinds = types.map { "." + $0 }.joined(separator: ", ")
        let dates = RelativeDateTimeFormatter()
        func row(_ f: Found, isFolder: Bool) -> PanelItem {
            let folder = FileSearch.folder(of: f.path, home: NSHomeDirectory())
            if isFolder {
                return PanelItem(title: f.name + "/", iconPath: f.path, kind: ItemKind(label: "Open folder", standalone: true), keepsOpen: true,
                                 copy: PanelItem.copyPath(f.path)) {
                    host.setQuery((f.path as NSString).abbreviatingWithTildeInPath + "/")
                }
            }
            let when = dates.localizedString(for: f.modified, relativeTo: Date())
            return PanelItem(title: f.name, iconPath: f.path, kind: ItemKind(label: "\(button) · \(folder) · \(when)", standalone: true), keepsOpen: true) {
                done(URL(fileURLWithPath: f.path))
            }
        }
        let help = [PanelItem(title: title, symbol: "doc.badge.arrow.up", keepsOpen: true) {}] + notes(info)
            + [PanelItem(title: "Type ~/ or / to look in a folder", symbol: "folder", keepsOpen: true) {}]
        func rows(_ shown: [(found: Found, isFolder: Bool)], none: String) -> PanelResults {
            let lead = shown.isEmpty ? [PanelItem(title: none, symbol: "questionmark.folder", keepsOpen: true) {}] : []
            return PanelResults(count: lead.count + shown.count + help.count) { i in
                if i < lead.count { return lead[i] }
                let k = i - lead.count
                return k < shown.count ? row(shown[k].found, isFolder: shown[k].isFolder) : help[k - shown.count]
            }
        }
        let mode = PanelMode(name: Self.fileModeName, placeholder: types.isEmpty ? "file in ~/Downloads, or a path" : "\(kinds) file") { typed in
            // With no kinds there is nothing to ask Spotlight for: plain text narrows the Downloads folder.
            let q = types.isEmpty && !typed.hasPrefix("/") && !typed.hasPrefix("~") ? "~/Downloads/" + typed : typed
            if q.hasPrefix("/") || q.hasPrefix("~") {
                let full = (q as NSString).expandingTildeInPath
                let whole = q.hasSuffix("/") || q == "~"
                let folder = whole ? full : (full as NSString).deletingLastPathComponent
                let typed = whole ? "" : (full as NSString).lastPathComponent.lowercased()
                if listing.folder != folder {
                    listing.folder = folder
                    let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
                    let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder).resolvingSymlinksInPath(), includingPropertiesForKeys: keys)) ?? []
                    listing.entries = urls.compactMap { url in
                        let v = try? url.resourceValues(forKeys: Set(keys))
                        let isFolder = v?.isDirectory ?? false
                        guard isFolder || types.isEmpty || types.contains(url.pathExtension.lowercased()) else { return nil }
                        return (Found(path: url.path, modified: v?.contentModificationDate ?? .distantPast), isFolder)
                    }.sorted { $0.found.modified > $1.found.modified }
                }
                let shown = listing.entries.filter { e in
                    let name = e.found.name.lowercased()
                    return typed.isEmpty ? !name.hasPrefix(".") : name.contains(typed)
                }
                return rows(shown, none: types.isEmpty ? "No file here" : "No \(kinds) file or folder here")
            }
            guard let found = listing.found else {
                return PanelResults([PanelItem(title: "Looking for \(kinds) files…", keepsOpen: true, busy: true) {}] + help)
            }
            let typed = q.trimmingCharacters(in: .whitespaces)
            let shown = typed.isEmpty ? found : Fuzzy.rank(typed, found, limit: .max, name: { $0.name })
            return rows(shown.map { ($0, false) }, none: "No \(kinds) file found")
        } onClose: {
            if let cancel { cancel() } else { host.root("") }
        }
        if !types.isEmpty {
            Task {
                listing.found = await Task.detached(priority: .userInitiated) { Self.find(types) }.value
                host.refresh(Self.fileModeName)
            }
        }
        return mode
    }
}
