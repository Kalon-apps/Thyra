import Foundation

/// A named list of web links under [link_groups.<id>], shown as the command "<id>:search". The command opens
/// a list of its links; typing filters them by title or address, and Enter opens one.
public struct LinkGroup: Equatable, Sendable {
    public struct Link: Equatable, Sendable {
        public let title: String
        public let url: URL
        public init(title: String, url: URL) { (self.title, self.url) = (title, url) }
    }

    public let links: [Link]

    /// The command id of a group: "<id>:search".
    public static func commandID(_ id: String) -> String { id + ":search" }

    static func parse(_ value: TOMLValue?) throws -> [String: LinkGroup] {
        guard let value else { return [:] }
        guard let groups = value.table else { throw ConfigError("'link_groups' must be a table") }
        var result: [String: LinkGroup] = [:]
        for id in groups.keys.sorted() {
            let path = "link_groups.\(id)"
            guard !id.isEmpty, id.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
            }) else {
                throw ConfigError("'\(path)' has an invalid id. Use letters, digits, '_' or '-'")
            }
            guard let table = groups[id]?.table else { throw ConfigError("'\(path)' must be a table of titles and addresses") }
            var links: [Link] = []
            for title in table.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                guard let text = table[title]?.string, let url = URL(string: text), url.scheme != nil, url.host != nil else {
                    throw ConfigError("'\(path).\(title)' must be a web address such as \"https://example.com\"")
                }
                links.append(Link(title: title, url: url))
            }
            result[id] = LinkGroup(links: links)
        }
        return result
    }
}
