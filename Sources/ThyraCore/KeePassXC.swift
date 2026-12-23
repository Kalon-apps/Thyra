import Foundation

/// Reading `keepassxc-cli` output.
public enum KeePassXC {
    /// Entry paths from `keepassxc-cli ls -R -f`: groups (ending in "/"), empty-group markers and the
    /// recycle bin are left out.
    public static func entries(fromListing text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            let s = String(line)
            if s.hasSuffix("/") || s.hasSuffix("[empty]") || s.hasPrefix("Recycle Bin/") { return nil }
            return s
        }
    }

    /// The attribute `keepassxc-cli show -a` printed: its output without the one newline it adds.
    public static func attribute(fromShow text: String) -> String {
        text.hasSuffix("\n") ? String(text.dropLast()) : text
    }

    /// Whether a failed command's error output means the master password was wrong.
    public static func isWrongPassword(_ stderr: String) -> Bool {
        stderr.localizedCaseInsensitiveContains("invalid credentials")
    }
}
