/// The search field of the actions menu.
public enum ActionSearch {
    /// Indexes of the titles that match the text, best match first; every index, in order, for no text.
    public static func matching(_ query: String, in titles: [String]) -> [Int] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Array(titles.indices) }
        return titles.indices
            .compactMap { i in Fuzzy.score(q, titles[i]).map { (i, $0) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            .map(\.0)
    }
}
