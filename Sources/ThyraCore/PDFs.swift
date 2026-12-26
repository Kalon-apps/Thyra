import Foundation

/// The PDFs under a set of folders, for pdf:open.
public enum PDFs {
    public struct Doc: Equatable, Sendable {
        public let path: String
        public let modified: Date
        public init(path: String, modified: Date) {
            self.path = path
            self.modified = modified
        }
        /// The file name without ".pdf".
        public var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    public static func isPDF(_ path: String) -> Bool { (path as NSString).pathExtension.lowercased() == "pdf" }

    /// Whether a change at this path can change the list: a PDF, or a moved folder that may hold some,
    /// in a place that `list` looks at. `library` is ~/Library, a hidden folder with constant changes.
    public static func affects(_ path: String, movedFolder: Bool, folders: [String], excluding skipped: Set<String>,
                               library: String) -> Bool {
        guard movedFolder || isPDF(path) else { return false }
        return folders.contains { folder in
            let root = folder.hasSuffix("/") ? folder : folder + "/"
            guard path.hasPrefix(root) else { return false }
            if path.hasPrefix(library + "/"), !root.hasPrefix(library + "/") { return false }
            return !path.dropFirst(root.count).split(separator: "/").contains { $0.hasPrefix(".") || skipped.contains(String($0)) }
        }
    }

    /// Every PDF under the folders, changed most recently first. Hidden files and folders are skipped,
    /// and so is what is inside a package or a folder named in `excluding`. A PDF found under two folders is listed once.
    public static func list(in folders: [String], excluding skipped: Set<String> = []) -> [Doc] {
        var docs: [Doc] = []
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        for folder in folders {
            guard let walk = FileManager.default.enumerator(at: URL(fileURLWithPath: folder).resolvingSymlinksInPath(), includingPropertiesForKeys: keys,
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walk {
                if skipped.contains(url.lastPathComponent) { walk.skipDescendants(); continue }
                guard isPDF(url.path) else { continue }
                let values = try? url.resourceValues(forKeys: Set(keys))
                guard values?.isRegularFile == true else { continue }
                docs.append(Doc(path: url.path, modified: values?.contentModificationDate ?? .distantPast))
            }
        }
        // Only cross the bridge during a scan. Keep URLs and full precision dates native.
        let input: [String: Any] = [
            "paths": docs.map { $0.path.precomposedStringWithCanonicalMapping },
            "modified": docs.map { $0.modified.timeIntervalSinceReferenceDate },
        ]
        guard let order = try? LuaPlugin.call("pdf:open", "list", input, as: [Int].self) else { return [] }
        return order.compactMap { $0 > 0 && $0 <= docs.count ? docs[$0 - 1] : nil }
    }

    /// The PDFs matching what is typed, best first; all of them, in the order given, when nothing is typed.
    public static func search(_ docs: [Doc], _ query: String) -> [Doc] {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? docs : Fuzzy.rank(query, docs, limit: .max, name: \.name)
    }
}
