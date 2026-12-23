import Foundation

/// What a Claude Code session is about, read from its own files, for when the terminal title says nothing
/// useful. Claude Code titles its terminal after the latest input it took, and a background task finishing
/// is delivered as input too, so the title can become "<task-notification>". The transcript keeps the last
/// prompt you typed (`last-prompt`) and a title it wrote for the session (`ai-title`).
public final class ClaudeSessions: @unchecked Sendable {
    public static let shared = ClaudeSessions()

    private let home: URL
    private let lock = NSLock()
    /// Titles by transcript path, kept while the transcript stays the same size.
    private var cache: [String: (size: UInt64, title: String?)] = [:]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    /// The last prompt typed in the session the Claude Code process `pid` runs, or its AI-written title.
    public func title(pid: Int32) -> String? {
        let info = home.appendingPathComponent(".claude/sessions/\(pid).json")
        guard let data = try? Data(contentsOf: info),
              let v = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let session = v["sessionId"] as? String, let cwd = v["cwd"] as? String else { return nil }
        let transcript = home.appendingPathComponent(".claude/projects")
            .appendingPathComponent(Self.projectFolder(cwd)).appendingPathComponent(session + ".jsonl")
        guard let handle = try? FileHandle(forReadingFrom: transcript) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        lock.lock()
        if let hit = cache[transcript.path], hit.size == size { lock.unlock(); return hit.title }
        lock.unlock()
        // Both records are written again every turn, so the end of a long transcript has them.
        let tail = min(size, 512 * 1024)
        try? handle.seek(toOffset: size - tail)
        let title = (try? handle.read(upToCount: Int(tail))).flatMap { Self.title(transcriptTail: String(decoding: $0, as: UTF8.self)) }
        lock.lock()
        cache[transcript.path] = (size, title)
        lock.unlock()
        return title
    }

    /// Claude Code's folder for a project: its path with every character but letters and digits made "-".
    static func projectFolder(_ cwd: String) -> String {
        String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// The newest last prompt in the end of a transcript, else the newest AI-written title.
    static func title(transcriptTail: String) -> String? {
        var aiTitle: String?
        for line in transcriptTail.split(separator: "\n").reversed() {
            guard line.contains("\"last-prompt\"") || (aiTitle == nil && line.contains("\"ai-title\"")),
                  let v = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if v["type"] as? String == "last-prompt", let prompt = v["lastPrompt"] as? String,
               let first = prompt.split(whereSeparator: \.isNewline).first.map({ $0.trimmingCharacters(in: .whitespaces) }),
               !first.isEmpty, !first.hasPrefix("<") {
                return first
            }
            if v["type"] as? String == "ai-title", let t = v["aiTitle"] as? String, !t.isEmpty { aiTitle = t }
        }
        return aiTitle
    }
}
