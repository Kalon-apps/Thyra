import Foundation

/// The title an agent gives its terminal, e.g. Claude Code's "✳ Fix the login bug", made fit for a row.
public enum AgentTitle {
    /// The title without the status marks and spinners agents put before it; nil when nothing is left,
    /// it only names the program, or it is a tag such as "<task-notification>", which Claude Code shows
    /// when a background task's result was the last input it took.
    public static func clean(_ raw: String?, app: String) -> String? {
        guard var raw else { return nil }
        // Pi: "π - <session> - <folder>" or "π - <folder>". The folder is on the row already; keep the session name.
        if raw.hasPrefix("π - ") {
            let parts = raw.dropFirst(4).components(separatedBy: " - ")
            guard parts.count > 1 else { return nil }
            raw = parts.dropLast().joined(separator: " - ")
        }
        if raw.trimmingCharacters(in: .whitespaces).range(of: #"^<[A-Za-z][\w-]*>"#, options: .regularExpression) != nil { return nil }
        let text = String(raw.drop { !$0.isLetter && !$0.isNumber }).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower == app.lowercased() || ["claude", "claude code", "claude-code", "codex", "zsh", "bash", "fish"].contains(lower) { return nil }
        return text
    }

    /// The folder of an agent, short enough for the right of its row: whole when it has `limit` characters
    /// at most, else its last part, cut with an ellipsis when that is too long too. 0 = no limit.
    public static func shortFolder(_ folder: String, limit: Int) -> String {
        guard limit > 0, folder.count > limit else { return folder }
        let last = folder.split(separator: "/").last.map(String.init) ?? folder
        return last.count > limit ? last.prefix(max(1, limit - 1)) + "…" : last
    }
}
