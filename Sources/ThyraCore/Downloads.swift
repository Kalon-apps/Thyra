import Foundation
import UniformTypeIdentifiers

/// The files in a downloads folder, for downloads:show_last, and the movies and pictures under folders, for downloads:show_last_media.
public enum Downloads {
    public static func locatorURL(for path: String) -> URL? {
        var components = URLComponents()
        components.scheme = "locator"
        components.host = "reveal"
        components.queryItems = [URLQueryItem(name: "path", value: path)]
        return components.url
    }

    public struct Entry: Equatable, Sendable {
        public let path: String
        /// When the file came into the folder.
        public let added: Date
        public init(path: String, added: Date) {
            self.path = path
            self.added = added
        }
    }

    public static func isPartial(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension
        return (try? LuaPlugin.call("downloads:show_last", "isPartial", ext, as: Bool.self)) ?? true
    }

    private static func selected<T>(_ values: [T], indices: [Int]) -> [T] {
        indices.compactMap { $0 > 0 && $0 <= values.count ? values[$0 - 1] : nil }
    }

    /// What is directly in the folder: files and folders. Hidden ones and downloads that are not complete are skipped.
    public static func entries(in folder: String) -> [Entry] {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder).resolvingSymlinksInPath(), includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        let indices = (try? LuaPlugin.call("downloads:show_last", "complete", urls.map(\.pathExtension), as: [Int].self)) ?? []
        return selected(urls, indices: indices).map { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return Entry(path: url.path, added: v?.addedToDirectoryDate ?? v?.creationDate ?? v?.contentModificationDate ?? .distantPast)
        }
    }

    private static func mediaTypes(_ ext: String) -> [String: Bool] {
        let type = UTType(filenameExtension: ext)
        return ["image": type?.conforms(to: .image) == true, "movie": type?.conforms(to: .movie) == true]
    }

    public static func isMedia(_ path: String) -> Bool {
        let facts = mediaTypes((path as NSString).pathExtension)
        return (try? LuaPlugin.call("downloads:show_last_media", "isMedia", facts, as: Bool.self)) ?? false
    }

    /// Every movie and picture under the folders. Hidden files and folders are skipped, and so are
    /// downloads that are not complete and what is inside a package (a Photos library, an app).
    public static func media(in folders: [String]) -> [Entry] {
        var entries: [Entry] = []
        var files: [[String: Any]] = []
        var types: [String: [String: Bool]] = [:]
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey, .isRegularFileKey]
        for folder in folders {
            guard let walk = FileManager.default.enumerator(at: URL(fileURLWithPath: folder).resolvingSymlinksInPath(), includingPropertiesForKeys: keys,
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walk {
                let ext = url.pathExtension
                if types[ext] == nil { types[ext] = mediaTypes(ext) }
                var facts: [String: Any] = types[ext] ?? [:]
                let v = try? url.resourceValues(forKeys: Set(keys))
                facts["regular"] = v?.isRegularFile == true
                facts["path"] = url.path
                files.append(facts)
                entries.append(Entry(path: url.path, added: v?.addedToDirectoryDate ?? v?.creationDate ?? v?.contentModificationDate ?? .distantPast))
            }
        }
        let indices = (try? LuaPlugin.call("downloads:show_last_media", "media", files, as: [Int].self)) ?? []
        return selected(entries, indices: indices)
    }

    /// Both commands use the same ordering and only reveal paths from the native scan.
    public static func last(_ entries: [Entry]) -> Entry? {
        let input: [[String: Any]] = entries.map {
            ["path": $0.path.precomposedStringWithCanonicalMapping, "added": $0.added.timeIntervalSinceReferenceDate]
        }
        guard let index = try? LuaPlugin.call("downloads:show_last", "last", input, as: Int.self),
              index > 0, index <= entries.count else { return nil }
        return entries[index - 1]
    }
}
