import Foundation

/// One of the lists of the root search: the normal one, or what is behind one prefix. A search looks only
/// at the names of its list.
public struct RootList: Sendable {
    /// The positions of its items among everything there is.
    public let items: [Int]
    /// A bonus for each item, in the order of `items`, or empty; see RootSearch.rank.
    public var boosts: [Int] = []
    /// The items as listed before anything is typed.
    public var ordered: [Int]
    private let index: RootSearch
    /// The item that each alias in small letters belongs to.
    private let aliases: [String: Int]

    init(items: [Int], names: [String], hidden: [String], aliases: [[String]]) {
        self.items = items
        ordered = items
        index = RootSearch(shown: items.map { ItemAliases.searchName(names[$0], aliases[$0]) }, hidden: items.map { hidden[$0] })
        var owners: [String: Int] = [:]
        for i in items { for a in aliases[i] where owners[a.lowercased()] == nil { owners[a.lowercased()] = i } }
        self.aliases = owners
    }

    /// The lists by their prefixes. The normal one is under the empty text and always there.
    public static func lists(names: [String], hidden: [String], aliases: [[String]], prefixes: [String]) -> [String: RootList] {
        var items = Swift.Dictionary(grouping: names.indices) { prefixes[$0] }
        items["", default: []] += []
        return items.mapValues { RootList(items: $0, names: names, hidden: hidden, aliases: aliases) }
    }

    /// The items that fit the text, best first. The one with exactly this alias comes before all others.
    public func rank(_ query: String) -> [Int] {
        var found = index.rank(query, boost: boosts).map { items[$0] }
        if !aliases.isEmpty, let hit = aliases[query.trimmingCharacters(in: .whitespaces).lowercased()] {
            found.removeAll { $0 == hit }
            found.insert(hit, at: 0)
        }
        return found
    }
}
