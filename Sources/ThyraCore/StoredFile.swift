import Foundation

/// A file Thyra both reads and writes, such as the saved links.
public enum StoredFile {
    /// Replaces the file in one step. A link (to a dotfiles folder, say) stays one: the file it names is written.
    public static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url.resolvingSymlinksInPath(), options: .atomic)
    }

    public static func write(_ text: String, to url: URL) throws {
        try write(Data(text.utf8), to: url)
    }

    /// What `read` makes of the file, or `empty` when it can't. Such a file is first moved aside, since the
    /// next save would write over it.
    public static func load<T>(_ url: URL, or empty: T, _ read: (URL) throws -> T) -> T {
        do { return try read(url) }
        catch {
            var aside = url.appendingPathExtension("unreadable"), n = 1
            while FileManager.default.fileExists(atPath: aside.path) {
                n += 1
                aside = url.appendingPathExtension("unreadable-\(n)")
            }
            do {
                try FileManager.default.moveItem(at: url, to: aside)
                NSLog("thyra: could not read \(url.path), moved it to \(aside.lastPathComponent): \(error)")
            } catch let failure {
                NSLog("thyra: could not read \(url.path): \(error); nor move it aside: \(failure)")
            }
            return empty
        }
    }
}
