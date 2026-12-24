import Foundation

/// Clean Up Storage: what may go, and how. Nothing outside the places named in this file can be removed,
/// whatever a setting, a link or a strange name says: everything that removes asks `refusal` first.
public enum Cleaner {
    /// What the list shows, each with its switch in [extensions.cleaner].
    public enum Kind: String, CaseIterable, Sendable {
        case apps = "app_caches", developer = "developer_caches", logs, builds = "old_builds", downloads = "old_downloads",
             trash, leftovers = "left_by_old_apps", backups = "iphone_backups"
    }

    /// How something goes. `tool` is the clean-up command of the developer tool with this id.
    public enum Way: Equatable, Sendable { case delete, trash, tool(String), shown }

    /// One thing that can go: a file or a folder, named by the parts of its path below the home folder.
    public struct Item: Identifiable, Sendable {
        public let kind: Kind
        public let parts: [String]
        public var title: String
        public var note = ""
        public var way: Way
        public var chosen: Bool
        /// Why it can't go now, such as "Quit Safari first".
        public var held: String?
        public var size: CleanerFiles.Measure
        public var id: String { parts.isEmpty ? title : parts.joined(separator: "/") }

        public init(kind: Kind, parts: [String], title: String, note: String = "", way: Way, chosen: Bool, held: String? = nil,
                    size: CleanerFiles.Measure) {
            self.kind = kind
            self.parts = parts
            self.title = title
            self.note = note
            self.way = way
            self.chosen = chosen
            self.held = held
            self.size = size
        }
    }

    public struct App: Equatable, Sendable {
        public let id: String, name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }

    /// Folders that macOS keeps from apps until someone allows them.
    public enum Protected: String, Sendable { case all = "AllFiles", downloads = "DownloadsFolder", documents = "DocumentsFolder", desktop = "DesktopFolder" }

    /// Everything outside this file that the clean-up asks or uses, so that tests can stand in for it.
    public struct World: Sendable {
        /// The home folder with links resolved.
        public let home: String
        public var log: URL
        public var now: @Sendable () -> Date = { Date() }
        public var installed: [App] = []
        public var running: @Sendable () -> [App] = { [] }
        /// Whether macOS knows an app with this id, wherever it is.
        public var knows: @Sendable (_ id: String) -> Bool = { _ in false }
        /// The program that has a file open below a path or has one of these names.
        public var user: @Sendable (_ path: String, _ names: [String]) -> String? = { CleanerUse.user(of: $0, named: $1) }
        /// Whether macOS lets Thyra look without asking anybody.
        public var mayRead: @Sendable (Protected) -> Bool = { CleanerUse.mayRead($0) }
        /// Moves something to the Trash and says where it lies there.
        public var trash: @Sendable (URL) throws -> URL? = {
            var now: NSURL?
            try FileManager.default.trashItem(at: $0, resultingItemURL: &now)
            return now as URL?
        }
        public var run: @Sendable (CleanerTools.Call, CleanerStop) -> (ok: Bool, output: String) = { CleanerTools.run($0, stop: $1) }
        /// Tools are only taken from here, not from the PATH.
        public var toolFolders = ["/opt/homebrew/bin", "/usr/local/bin"]
        /// Where OrbStack and Docker listen on this Mac while they run.
        public var dockerSockets: [String]

        public init(home: String, log: URL) {
            self.home = CleanerFiles.resolved(home) ?? home
            self.log = log
            dockerSockets = [self.home + "/.orbstack/run/docker.sock", self.home + "/.docker/run/docker.sock"]
        }
        public func path(_ parts: [String]) -> String { ([home] + parts).joined(separator: "/") }
    }

    public struct Settings: Equatable, Sendable {
        public var kinds = Set(Kind.allCases)
        /// Folders with projects and folders to leave alone, as full paths.
        public var projects: [String] = []
        public var leaveAlone: [String] = []
        public var days = 60
        /// Smaller things are not worth a line, and larger downloads are listed whatever they are.
        public var smallest: Int64 = 5_000_000, large: Int64 = 500_000_000

        public init() {}
        public init(_ s: ExtensionSettings) throws {
            kinds = try Set(Kind.allCases.filter { try s.bool($0.rawValue) })
            projects = try s.strings("projects").map { ($0 as NSString).expandingTildeInPath }
            leaveAlone = try s.strings("leave_alone").map {
                let path = ($0 as NSString).expandingTildeInPath
                // This setting only protects, so one that would do nothing is an error.
                guard path.hasPrefix("/"), !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { throw NoFullPath(entry: $0) }
                return path
            }
            days = max(1, try s.int("days"))
            // More than a billion megabytes is no disk's size, and would not fit once it is counted in bytes.
            smallest = Int64(min(1_000_000_000, max(0, try s.int("smallest_mb")))) * 1_000_000
            large = Int64(min(1_000_000_000, max(1, try s.int("large_mb")))) * 1_000_000
        }
    }
}

extension Cleaner {
    struct NoFullPath: Error, CustomStringConvertible {
        let entry: String
        var description: String { "“\(entry)” in leave_alone is not a full path" }
    }

    /// The settings in the text of config.toml.
    public static func settings(in text: String) throws -> Settings {
        guard let table = try Config.parse(text).extensions["cleaner"] else { throw ConfigError("'extensions.cleaner' is missing") }
        do { return try Settings(table) } catch let wrong as NoFullPath {
            let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let start = lines.firstIndex { !$0.hasPrefix("#") && $0.contains("leave_alone") } ?? 0
            let line = lines.indices.dropFirst(start).first { lines[$0].contains("\"\(wrong.entry)\"") || lines[$0].contains("'\(wrong.entry)'") } ?? start
            throw ConfigError("line \(line + 1): \(wrong)")
        }
    }
}

/// Asks work that is under way to stop.
public final class CleanerStop: @unchecked Sendable {
    private let lock = NSLock()
    private var asked = false
    public init() {}
    public var isAsked: Bool { lock.lock(); defer { lock.unlock() }; return asked }
    public func ask() { lock.lock(); asked = true; lock.unlock() }
}
