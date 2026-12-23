import Foundation
import os

/// The panes of System Settings and the options inside them, read from the settings extensions macOS
/// ships (/System/Library/ExtensionKit/Extensions): each names its pane, its icon and, in a
/// .searchTerms file per language, the options it has with the words System Settings' own search uses.
public enum SystemSettings {
    public struct Entry: Sendable, Equatable {
        /// The option, or the pane's own name for the pane itself.
        public let title: String
        /// The pane it is in, e.g. "Trackpad".
        public let pane: String
        /// The pane's extension bundle id, e.g. "com.apple.Trackpad-Settings.extension".
        public let paneID: String
        /// Where in the pane the option is; nil for the pane itself.
        public let anchor: String?
        /// Lowercased words that also find it, e.g. "tap, click, scroll".
        public let keywords: String
        /// The pane's SF Symbol, e.g. "magicmouse.fill".
        public let symbol: String?

        public init(title: String, pane: String, paneID: String, anchor: String?, keywords: String = "", symbol: String? = nil) {
            self.title = title
            self.pane = pane
            self.paneID = paneID
            self.anchor = anchor
            self.keywords = keywords.lowercased()
            self.symbol = symbol
        }

        /// Opens System Settings at the pane, and at the option where it supports that.
        public var url: URL? {
            URL(string: "x-apple.systempreferences:" + paneID + (anchor.map { "?" + $0 } ?? ""))
        }
    }

    public static let extensionsDirectory = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions")

    /// Every pane and option installed, in the first of `languages` each pane is translated into.
    public static func load(from directory: URL = extensionsDirectory,
                            languages: [String] = Locale.preferredLanguages) -> [Entry] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return [] }
        var entries: [Entry] = []
        var seenPanes = Set<String>()
        for name in names.sorted() where name.hasSuffix(".appex") {
            autoreleasepool {
                let contents = directory.appendingPathComponent(name).appendingPathComponent("Contents")
                guard let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")) as? [String: Any],
                      let attributes = info["EXAppExtensionAttributes"] as? [String: Any],
                      (attributes["EXExtensionPointIdentifier"] as? String)?.hasPrefix("com.apple.Settings.extension") == true,
                      let settings = attributes["SettingsExtensionAttributes"] as? [String: Any],
                      let id = info["CFBundleIdentifier"] as? String else { return }
                if settings["allowsXAppleSystemPreferencesURLScheme"] as? Bool == false { return }
                let resources = contents.appendingPathComponent("Resources")
                // Only panes with a translated name are ones System Settings lists; the rest are internal.
                guard let loctable = NSDictionary(contentsOf: resources.appendingPathComponent("InfoPlist.loctable")) as? [String: Any],
                      let pane = localized(loctable, languages)?["CFBundleDisplayName"] as? String,
                      !pane.isEmpty, seenPanes.insert(id).inserted else { return }
                let icons = (info["CFBundleIcons"] as? [String: Any])?["ISGraphicIconConfiguration"] as? [String: Any]
                let symbol = icons?["ISSymbolName"] as? String
                entries.append(Entry(title: pane, pane: pane, paneID: id, anchor: nil, symbol: symbol))
                if let terms = searchTerms(in: resources, file: settings["searchTermsFileName"] as? String, languages) {
                    entries += options(pane: pane, paneID: id, symbol: symbol, searchTerms: terms)
                }
            }
        }
        return entries
    }

    /// The options in one pane's .searchTerms: anchor → {localizableStrings: [{title, index}]}.
    public static func options(pane: String, paneID: String, symbol: String? = nil, searchTerms: [String: Any]) -> [Entry] {
        var out: [Entry] = []
        var seen = Set<String>()
        for anchor in searchTerms.keys.sorted() {
            guard let strings = (searchTerms[anchor] as? [String: Any])?["localizableStrings"] as? [[String: Any]] else { continue }
            for s in strings {
                guard let title = (s["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
                      title != pane, seen.insert(title.lowercased()).inserted else { continue }
                out.append(Entry(title: title, pane: pane, paneID: paneID, anchor: anchor,
                                 keywords: s["index"] as? String ?? "", symbol: symbol))
            }
        }
        return out
    }

    /// Entries for a query, best first; see `Index.search`. Anything searching on every keystroke should
    /// build the `Index` once instead.
    public static func search(_ query: String, in entries: [Entry], limit: Int) -> [Entry] {
        Index(entries).search(query, limit: limit)
    }

    /// The entries prepared for searching on every keystroke: root search is ready immediately, while
    /// the dedicated mode's extra corpora are built only when `search(_:limit:)` is used and can be
    /// released when the panel closes.
    public struct Index: Sendable {
        private struct ModeIndex: Sendable {
            let titles: SearchIndex
            /// Characters in each title, the tie-break between equal scores.
            let titleLengths: [Int]
            /// Each entry's keywords, trimmed, each led by a newline: "\ntap\nclick".
            let keywords: Corpus
            /// Title, pane and keywords of each option; empty for a pane, which is found by its name alone.
            let text: Corpus

            init(_ entries: [Entry]) {
                titles = SearchIndex(names: entries.map(\.title))
                titleLengths = entries.map(\.title.count)
                keywords = Corpus(entries.map {
                    $0.keywords.split(separator: ",").map { "\n" + $0.trimmingCharacters(in: .whitespaces) }.joined()
                })
                text = Corpus(entries.map { $0.anchor == nil ? "" : ($0.title + " " + $0.pane + " " + $0.keywords).lowercased() })
            }
        }

        public let entries: [Entry]
        /// The same by the rules of the root search, where a pane comes before its options.
        private let root: RootSearch
        private let rootBoost: [Int]
        private let modeLock = OSAllocatedUnfairLock<ModeIndex?>(initialState: nil)

        public init(_ entries: [Entry]) {
            self.entries = entries
            root = RootSearch(shown: entries.map(\.title), hidden: entries.map { $0.anchor == nil ? "" : $0.pane + " " + $0.keywords })
            rootBoost = entries.map { $0.anchor == nil ? 100 : 0 }
        }

        /// Releases the dedicated mode's search corpora while keeping `rootSearch` ready.
        public func releaseModeIndex() {
            modeLock.withLock { $0 = nil }
        }

        private func modeIndex() -> ModeIndex {
            if let existing = modeLock.withLock({ $0 }) { return existing }
            let built = ModeIndex(entries)
            return modeLock.withLock { state in
                if let existing = state { return existing }
                state = built
                return built
            }
        }

        /// The entries for a query in the root search, which lists only what was clearly meant.
        public func rootSearch(_ query: String, limit: Int) -> [Entry] {
            root.rank(query, boost: rootBoost).prefix(limit).map { entries[$0] }
        }

        /// Entries for a query, best first: by name (panes before their options), then by a keyword
        /// starting with the query, then by every word of the query appearing somewhere in the option.
        public func search(_ query: String, limit: Int) -> [Entry] {
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            guard !q.isEmpty else { return [] }
            let m = modeIndex()
            var best = [Int](repeating: -1, count: entries.count)
            m.titles.matches(q) { i, score in best[i] = score + (entries[i].anchor == nil ? 100 : 0) }
            // A substring of the name (1000 and up) outranks whatever the keywords and words could add.
            m.keywords.each(containing: "\n" + q) { i in if best[i] < 800 { best[i] = 800 } }
            let words = q.split(separator: " ")
            if words.count > 1 || q.count >= 3 {
                // matched[i] counts the leading words found in entry i.
                var matched = [Int](repeating: 0, count: entries.count)
                for (n, word) in words.enumerated() {
                    m.text.each(containing: word) { i in if matched[i] == n { matched[i] = n + 1 } }
                }
                for i in entries.indices where matched[i] == words.count && best[i] < 600 { best[i] = 600 }
            }
            let hits = entries.indices.filter { best[$0] > 0 }.sorted {
                best[$0] != best[$1] ? best[$0] > best[$1]
                    : m.titleLengths[$0] != m.titleLengths[$1] ? m.titleLengths[$0] < m.titleLengths[$1] : $0 < $1
            }
            return hits.prefix(limit).map { entries[$0] }
        }
    }

    private static func localized(_ table: [String: Any], _ languages: [String]) -> [String: Any]? {
        for lang in candidates(languages) { if let t = table[lang] as? [String: Any] { return t } }
        return nil
    }

    private static func searchTerms(in resources: URL, file: String?, _ languages: [String]) -> [String: Any]? {
        guard let file else { return nil }
        for lang in candidates(languages) {
            let url = resources.appendingPathComponent("\(lang).lproj/\(file).searchTerms")
            if let d = NSDictionary(contentsOf: url) as? [String: Any] { return d }
        }
        return nil
    }

    /// "en-GB" → en_GB, en; always ending in en, then the other Englishes: panes developed in English
    /// often have no "en" entry, only en_GB and en_AU.
    static func candidates(_ languages: [String]) -> [String] {
        var out: [String] = []
        for l in languages {
            let full = l.replacingOccurrences(of: "-", with: "_")
            out.append(full)
            if let base = full.split(separator: "_").first { out.append(String(base)) }
        }
        out.append("en")
        if out.contains(where: { $0.hasPrefix("en") }) { out += ["en_GB", "en_AU"] }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }
}
