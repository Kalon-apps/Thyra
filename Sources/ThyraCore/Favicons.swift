import Foundation

/// Finds the icon of a web page (its favicon) for search.link_favicons: reads the page's
/// `<link rel="icon">` tags and names the file an icon is kept in.
public enum Favicons {
    /// The size, in pixels, an icon is best at: enough for a row on a 2x display.
    static let wanted = 64

    /// The addresses to try for the icon of `page`, best first: the icons its HTML names, the nearest
    /// to `wanted` pixels first, then /favicon.ico. Only http and https addresses.
    public static func candidates(page: URL, html: String?) -> [URL] {
        var found: [(url: URL, size: Int)] = []
        for tag in tags(named: "link", in: html ?? "") {
            let rel = (attribute("rel", in: tag) ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
            // mask-icon is one color, for Safari's pinned tabs.
            guard rel.contains("icon") || rel.contains(where: { $0.hasPrefix("apple-touch-icon") }) else { continue }
            guard let href = attribute("href", in: tag).map(unescaped), !href.isEmpty,
                  let url = URL(string: href.trimmingCharacters(in: .whitespaces), relativeTo: page)?.absoluteURL,
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { continue }
            let vector = (attribute("type", in: tag) ?? "").lowercased().contains("svg") || url.pathExtension.lowercased() == "svg"
            let size = vector ? wanted : size(attribute("sizes", in: tag)) ?? (rel.contains("icon") ? 32 : 180)
            found.append((url, size))
        }
        // Large enough comes first, the smallest of those first; then the too small, the largest first.
        func rank(_ size: Int) -> Int { size >= wanted ? size - wanted : 100_000 + wanted - size }
        var out = found.enumerated().sorted { (rank($0.element.size), $0.offset) < (rank($1.element.size), $1.offset) }.map(\.element.url)
        if let fallback = URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL { out.append(fallback) }
        var unique: [URL] = []
        for url in out where !unique.contains(url) { unique.append(url) }
        return unique
    }

    /// What the icons of a link are kept under: its host without www., and the port if it has one, so
    /// links of one site share an icon. nil for an address without a host.
    public static func key(for link: String) -> String? {
        guard let url = URL(string: link), var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let safe = String(host.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" })
        return url.port.map { "\(safe)_\($0)" } ?? safe
    }

    /// The largest side in a sizes attribute such as "32x32 180x180"; nil for none or "any".
    static func size(_ sizes: String?) -> Int? {
        sizes?.lowercased().split(whereSeparator: \.isWhitespace)
            .compactMap { $0.split(separator: "x").compactMap { Int($0) }.max() }.max()
    }

    /// The text of each `<name …>` tag, between the name and the `>`.
    static func tags(named name: String, in html: String) -> [Substring] {
        var out: [Substring] = []
        var rest = html[...]
        while let open = rest.range(of: "<" + name, options: .caseInsensitive) {
            rest = rest[open.upperBound...]
            guard let next = rest.first, next.isWhitespace || next == "/" || next == ">" else { continue }
            guard let close = rest.firstIndex(of: ">") else { break }
            out.append(rest[..<close])
            rest = rest[close...]
        }
        return out
    }

    /// The value of an attribute in a tag's text: quoted with " or ', or bare.
    static func attribute(_ name: String, in tag: Substring) -> String? {
        var rest = tag
        while let hit = rest.range(of: name, options: .caseInsensitive) {
            let before = hit.lowerBound == tag.startIndex ? " " : tag[tag.index(before: hit.lowerBound)]
            rest = rest[hit.upperBound...]
            guard before.isWhitespace || before == "\"" || before == "'" else { continue }
            var value = rest.drop(while: \.isWhitespace)
            guard value.first == "=" else { continue }
            value = value.dropFirst().drop(while: \.isWhitespace)
            if let quote = value.first, quote == "\"" || quote == "'" {
                let body = value.dropFirst()
                return String(body.prefix { $0 != quote })
            }
            return String(value.prefix { !$0.isWhitespace })
        }
        return nil
    }

    private static func unescaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#38;", with: "&")
    }
}
