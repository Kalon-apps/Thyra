import Darwin
import Foundation

/// Removes what was chosen. Each thing is checked again right before it goes.
extension Cleaner {
    public struct Outcome: Sendable {
        public let item: Item
        public var freed: Int64 = 0, trashed: Int64 = 0
        /// Where it lies in the Trash now.
        public var place: String?
        /// Why all or part of it is still there; nil when it went.
        public var left: String?
    }

    public static let stoppedBefore = "you stopped before it"

    /// Writes one line of its own into the log.
    public static func note(_ words: String, _ world: World) throws { try Log(world).add([words]) }

    /// Throws only when the log can't be written, before anything is removed.
    /// `progress` hears the number of the thing that is next and what was freed until then.
    public static func clean(_ items: [Item], _ world: World, _ settings: Settings, stop: CleanerStop,
                             progress: (Int, Int64) -> Void = { _, _ in }) throws -> [Outcome] {
        let log = try Log(world)
        var out: [Outcome] = []
        for (n, item) in items.enumerated() {
            progress(n, out.reduce(0) { $0 + $1.freed })
            var outcome = Outcome(item: item)
            if stop.isAsked { outcome.left = stoppedBefore } else {
                do { try remove(item, &outcome, world, settings, log, stop) } catch {
                    outcome.left = switch error {
                    case let trouble as CleanerFiles.Trouble: trouble.words
                    case is CancellationError: stoppedBefore
                    default: (error as NSError).localizedFailureReason ?? error.localizedDescription
                    }
                }
            }
            if outcome.left != nil || outcome.freed + outcome.trashed > 0 || !stop.isAsked { log.result(outcome) }
            out.append(outcome)
        }
        return out
    }

    private static func remove(_ item: Item, _ outcome: inout Outcome, _ world: World, _ settings: Settings, _ log: Log, _ stop: CleanerStop) throws {
        if let why = refusal(item.parts, item.way, settings, home: world.home) ?? held(item, world, settings) { return outcome.left = why }
        if item.way == .tool(CleanerTools.docker) {
            guard let call = CleanerTools.dockerCall(["builder", "prune", "--all", "--force"], world) else { return outcome.left = "Docker does not run any more" }
            try log.begin(item)
            let reply = world.run(call, stop)
            outcome.freed = max(0, item.size.bytes - (dockerCache(world, stop) ?? item.size.bytes))
            if !reply.ok { outcome.left = lastLine(reply.output) } else if outcome.freed == 0 { outcome.left = "Docker removed nothing" }
            return
        }
        if item.way == .tool(CleanerTools.versions) {
            if CleanerTools.versionsLeftAlone(world, settings) { return outcome.left = "your settings leave it alone" }
            guard let call = CleanerTools.versionsCall(world), let before = CleanerTools.replacedVersions(world, settings, stop) else { return outcome.left = "nothing is replaced any more" }
            try log.begin(item)
            let reply = world.run(call, stop)
            let after = CleanerTools.stillThere(before.sizes.keys, program: call.program)
            outcome.freed = before.sizes.reduce(0) { $0 + (after.contains($1.key) ? 0 : $1.value) }
            if !reply.ok { outcome.left = lastLine(reply.output) } else if outcome.freed == 0 { outcome.left = "Homebrew still needs them all" }
            return
        }

        let now = try CleanerFiles.measure(home: world.home, item.parts, watch: item.kind == .apps, stop: stop)
        if let why = trouble(now) { return outcome.left = why }
        let path = world.path(item.parts)
        switch item.way {
        case .shown: outcome.left = "it is only shown"

        case .tool(let id):
            guard now.inode == item.size.inode, now.device == item.size.device, now.isFolder else { throw CleanerFiles.Trouble.changed }
            guard let tool = CleanerTools.all.first(where: { $0.id == id }), let call = CleanerTools.call(tool, world) else { return outcome.left = "its program is gone" }
            try log.begin(item)
            let reply = world.run(call, stop)
            let after = try? CleanerFiles.measure(home: world.home, item.parts)
            outcome.freed = max(0, now.bytes - (after?.bytes ?? 0))
            if !reply.ok { outcome.left = lastLine(reply.output) } else if outcome.freed == 0 { outcome.left = "\(tool.title) removed nothing here" }

        case .delete:
            guard now == item.size else { throw CleanerFiles.Trouble.changed }
            try log.begin(item)
            let done = try CleanerFiles.remove(home: world.home, item.parts, expected: now, stop: stop)
            outcome.freed = done.freed
            if done.stopped { outcome.left = "you stopped, the rest stays" } else if let first = done.left.first {
                outcome.left = done.leftCount == 1 ? "\(first.name) stays: \(first.why)" : "\(done.leftCount) files stay: \(first.why)"
            }

        case .trash:
            guard now == item.size else { throw CleanerFiles.Trouble.changed }
            if item.kind == .builds {
                guard let marker = builds[item.parts.last!],
                      try list(item.parts.dropLast(), world).contains(marker) else { return outcome.left = "its project is gone" }
            }
            try log.begin(item)
            let folders = item.kind == .logs && now.isFolder ? CleanerFiles.folders(home: world.home, item.parts) : []
            outcome.place = try world.trash(URL(fileURLWithPath: path, isDirectory: now.isFolder))?.path
            var st = stat()
            guard lstat(path, &st) != 0 || st.st_ino != now.inode else { return outcome.left = "it is still there" }
            outcome.trashed = now.bytes
            // Many programs write their next log only when the folder for it is there.
            for folder in folders { CleanerFiles.makeFolder(home: world.home, folder.parts, mode: folder.mode) }
        }
    }

    private static func list(_ parts: [String], _ world: World) throws -> [String] { try CleanerFiles.list(home: world.home, parts).map(\.name) }

    private static func lastLine(_ output: String) -> String {
        output.split(separator: "\n").last { !$0.allSatisfy(\.isWhitespace) }.map { String($0.prefix(200)) } ?? "it failed and did not say why"
    }

    // MARK: The log

    /// One line before each removal and one after it, in a file that only its owner can read. Between tabs: the time, what
    /// happened, the size, the full path, and the full path in the Trash.
    private final class Log {
        private let file: FileHandle
        private let home: String
        private let date = DateFormatter()

        init(_ world: World) throws {
            let url = world.log
            home = world.home
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let opened = Darwin.open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
            guard opened >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            file = FileHandle(fileDescriptor: opened, closeOnDealloc: true)
            date.locale = Locale(identifier: "en_US_POSIX")
            date.dateFormat = "yyyy-MM-dd HH:mm:ss"
        }

        /// A removal that can't be written down does not happen.
        func begin(_ item: Item) throws {
            let what = switch item.way { case .trash: "moving to the Trash"; case .tool: "clearing with its own command"; default: "deleting" }
            try write(what, item.size.bytes, item)
        }

        func result(_ o: Outcome) {
            let what = o.trashed > 0 ? "now in the Trash" : o.freed > 0 ? "deleted" : "not removed"
            try? write(o.left.map { "\(what) (\($0))" } ?? (o.freed + o.trashed > 0 ? what : "deleted"), o.freed + o.trashed, o.item, o.place)
        }

        private func write(_ what: String, _ bytes: Int64, _ item: Item, _ place: String? = nil) throws {
            let sized = bytes > 0 ? size(bytes, atMost: item.size.shares) : ""
            try add([what, sized, item.parts.isEmpty ? item.title : home + "/" + item.parts.joined(separator: "/")] + (place.map { [$0] } ?? []))
        }

        func add(_ words: [String]) throws {
            let safe = ([date.string(from: Date())] + words).map { word in
                word.unicodeScalars.map { $0 == "\n" ? "\\n" : $0.value < 32 || $0.value == 127 ? "\\u{\(String($0.value, radix: 16))}" : String($0) }.joined()
            }
            try file.write(contentsOf: Data((safe.joined(separator: "\t") + "\n").utf8))
        }
    }

    /// `atMost` when copies elsewhere may keep a part of the space.
    public static func size(_ bytes: Int64, atMost: Bool = false) -> String {
        (atMost ? "up to " : "") + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
