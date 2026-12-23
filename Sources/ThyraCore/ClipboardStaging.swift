import Foundation

/// Private temporary exports. Owners release on cancel/close; active transfers retain until done.
@MainActor
public final class ClipboardStaging {
    private var references: [URL: Int] = [:]
    public init() {}

    public func write(_ data: Data, name: String, under base: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let dir = base.appendingPathComponent("thyra-send-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let file = dir.appendingPathComponent((name as NSString).lastPathComponent)
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            try? FileManager.default.removeItem(at: dir)
            throw CocoaError(.fileWriteUnknown)
        }
        references[file] = 1
        return file
    }

    public func retain(_ files: [URL]) {
        for file in files where references[file] != nil { references[file, default: 0] += 1 }
    }

    public func release(_ files: [URL]) {
        for file in files {
            guard let count = references[file] else { continue }
            if count > 1 { references[file] = count - 1 }
            else {
                references[file] = nil
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            }
        }
    }
}
