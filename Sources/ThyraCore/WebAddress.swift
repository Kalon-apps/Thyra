import Foundation

/// Recognises a web address typed into the search bar, such as `example.com/docs`, `https://x.org`
/// or `localhost:3000`, so Enter can open it in the default browser.
public enum WebAddress {
    /// The URL `text` names, or nil if it doesn't look like a web address. Addresses without a scheme
    /// get https://, or http:// for localhost and IP addresses.
    public static func url(from text: String) -> URL? {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, !s.contains(where: \.isWhitespace) else { return nil }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let url = URL(string: s), let host = url.host, !host.isEmpty else { return nil }
            return url
        }
        if lower.contains("://") { return nil }
        guard let host = hostPart(of: s), let kind = classify(host) else { return nil }
        // Such a name on its own is a file that is being looked for.
        if kind == .domain, host == s, fileEndings.contains((s as NSString).pathExtension.lowercased()) { return nil }
        return URL(string: (kind == .local ? "http://" : "https://") + s)
    }

    /// Common file endings that are not also top-level domains (as md, sh, zip and app are).
    private static let fileEndings: Set<String> = ["pdf", "txt", "docx", "xlsx", "pptx", "jpg", "jpeg", "png", "gif", "csv",
                                                   "json", "dmg", "pkg", "swift", "toml", "yaml", "log", "html"]

    private enum HostKind { case domain, local }

    /// The host of a scheme-less address: everything before the first / ? or #, without a :port.
    private static func hostPart(of s: String) -> String? {
        let end = s.firstIndex(where: { "/?#".contains($0) }) ?? s.endIndex
        var host = s[..<end]
        if let colon = host.firstIndex(of: ":") {
            let port = host[host.index(after: colon)...]
            guard !port.isEmpty, port.count <= 5, port.allSatisfy(\.isASCIIDigit) else { return nil }
            host = host[..<colon]
        }
        return host.isEmpty ? nil : String(host)
    }

    private static func classify(_ host: String) -> HostKind? {
        if host.lowercased() == "localhost" { return .local }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        if labels.count == 4, labels.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isASCIIDigit) && Int($0)! <= 255 }) {
            return .local
        }
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2, tld.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        for label in labels {
            guard !label.isEmpty, label.count <= 63, label.first != "-", label.last != "-",
                  label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        }
        return .domain
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
