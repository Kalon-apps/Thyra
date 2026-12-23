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

        /// Internal fast initializer when keywords are already lowercased (e.g. from the validated cache).
        fileprivate init(rawTitle: String, pane: String, paneID: String, anchor: String?, lowerKeywords: String, symbol: String?) {
            self.title = rawTitle
            self.pane = pane
            self.paneID = paneID
            self.anchor = anchor
            self.keywords = lowerKeywords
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

    /// Read-only mmap-backed binary cache of System Settings entries and their RootSearch index:
    /// header (48 B) + entry records (N × 48 B) + deduplicated UTF-8 strings + pad8 + RootSearch blob.
    struct MappedCache: Sendable {
        static let magic: UInt64 = 0x5448_5952_5345_5431 // "THYRSET1"
        static let headerSize = 48
        static let recordSize = 48
        private static let nilOffset: UInt32 = 0xFFFF_FFFF

        let data: Data
        let count: Int
        let stringsOffset: Int
        let stringsBytes: Int
        let root: RootSearch

        init?(mapped data: Data, expectedMtime: Int64, expectedLangHash: UInt64) {
            guard data.count >= Self.headerSize else { return nil }
            let hdr = data.withUnsafeBytes { raw -> (UInt64, Int64, UInt64, UInt32, UInt32, UInt32, UInt32, UInt64) in
                (
                    UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self)),
                    Int64(littleEndian: raw.loadUnaligned(fromByteOffset: 8, as: Int64.self)),
                    UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 16, as: UInt64.self)),
                    UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 24, as: UInt32.self)),
                    UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 28, as: UInt32.self)),
                    UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 32, as: UInt32.self)),
                    UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 36, as: UInt32.self)),
                    UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 40, as: UInt64.self)),
                )
            }
            guard hdr.0 == Self.magic, hdr.1 == expectedMtime, hdr.2 == expectedLangHash, hdr.7 == 0 else { return nil }
            let n = Int(hdr.3), sBytes = Int(hdr.4), rOff = Int(hdr.5), rBytes = Int(hdr.6)
            let (recordsBytes, o1) = n.multipliedReportingOverflow(by: Self.recordSize)
            let (strOff, o2) = Self.headerSize.addingReportingOverflow(recordsBytes)
            let (strEnd, o3) = strOff.addingReportingOverflow(sBytes)
            let (padded, o4) = strEnd.addingReportingOverflow(7)
            let expectedRootOff = padded & ~7
            let (expectedTotal, o5) = rOff.addingReportingOverflow(rBytes)
            guard !o1, !o2, !o3, !o4, !o5, rOff == expectedRootOff, data.count == expectedTotal else { return nil }

            let valid = data.withUnsafeBytes { raw -> Bool in
                for i in 0..<n {
                    let rec = Self.headerSize + i * Self.recordSize
                    for field in 0..<6 {
                        let off = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: rec + field * 8, as: UInt32.self))
                        let len = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: rec + field * 8 + 4, as: UInt32.self))
                        let optional = (field == 3 || field == 5)
                        if off == Self.nilOffset {
                            if !optional || len != 0 { return false }
                        } else {
                            let (end, ov) = Int(off).addingReportingOverflow(Int(len))
                            if ov || end > sBytes { return false }
                        }
                    }
                }
                return true
            }
            guard valid else { return nil }

            let rootSlice = data[rOff..<(rOff + rBytes)]
            guard let root = RootSearch(mapped: rootSlice), root.count == n else { return nil }

            self.data = data
            self.count = n
            self.stringsOffset = strOff
            self.stringsBytes = sBytes
            self.root = root
        }

        @inline(__always)
        func isPane(_ i: Int) -> Bool {
            data.withUnsafeBytes { raw in
                let off = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: Self.headerSize + i * Self.recordSize + 24, as: UInt32.self))
                return off == Self.nilOffset
            }
        }

        func entry(_ i: Int) -> Entry {
            data.withUnsafeBytes { raw in
                let rec = Self.headerSize + i * Self.recordSize
                func str(_ field: Int) -> String {
                    let off = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: rec + field * 8, as: UInt32.self)))
                    let len = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: rec + field * 8 + 4, as: UInt32.self)))
                    guard len > 0 else { return "" }
                    return String(decoding: UnsafeRawBufferPointer(rebasing: raw[(stringsOffset + off)..<(stringsOffset + off + len)]), as: UTF8.self)
                }
                func optStr(_ field: Int) -> String? {
                    let off = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: rec + field * 8, as: UInt32.self))
                    if off == Self.nilOffset { return nil }
                    let len = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: rec + field * 8 + 4, as: UInt32.self)))
                    guard len > 0 else { return "" }
                    return String(decoding: UnsafeRawBufferPointer(rebasing: raw[(stringsOffset + Int(off))..<(stringsOffset + Int(off) + len)]), as: UTF8.self)
                }
                return Entry(rawTitle: str(0), pane: str(1), paneID: str(2), anchor: optStr(3), lowerKeywords: str(4), symbol: optStr(5))
            }
        }

        func allEntries() -> [Entry] {
            (0..<count).map(entry(_:))
        }

        func paneEntries() -> [Entry] {
            var out: [Entry] = []
            for i in 0..<count where isPane(i) { out.append(entry(i)) }
            return out
        }

        static func buildData(entries: [Entry], dirMtime: Int64, langHash: UInt64) -> Data {
            var stringPool: [UInt8] = []
            stringPool.reserveCapacity(entries.count * 64)
            var dedup: [String: (UInt32, UInt32)] = [:]

            func intern(_ s: String, share: Bool) -> (UInt32, UInt32) {
                if share, let hit = dedup[s] { return hit }
                let off = UInt32(stringPool.count)
                let utf8 = s.utf8
                stringPool.append(contentsOf: utf8)
                let pair = (off, UInt32(utf8.count))
                if share { dedup[s] = pair }
                return pair
            }

            let rootData = RootSearch.encode(
                shown: entries.map(\.title),
                hidden: entries.map { $0.anchor == nil ? "" : $0.pane + " " + $0.keywords }
            )

            var records: [(UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32)] = []
            records.reserveCapacity(entries.count)
            for e in entries {
                let t = intern(e.title, share: false)
                let p = intern(e.pane, share: true)
                let pid = intern(e.paneID, share: true)
                let a = e.anchor.map { intern($0, share: false) } ?? (Self.nilOffset, 0)
                let k = intern(e.keywords, share: false)
                let sym = e.symbol.map { intern($0, share: true) } ?? (Self.nilOffset, 0)
                records.append((t.0, t.1, p.0, p.1, pid.0, pid.1, a.0, a.1, k.0, k.1, sym.0, sym.1))
            }

            let n = entries.count
            let strOff = Self.headerSize + n * Self.recordSize
            let strEnd = strOff + stringPool.count
            let rootOff = (strEnd + 7) & ~7
            var out = Data(count: rootOff + rootData.count)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.baseAddress!
                var m = Self.magic.littleEndian; memcpy(dst, &m, 8)
                var mt = dirMtime.littleEndian; memcpy(dst + 8, &mt, 8)
                var lh = langHash.littleEndian; memcpy(dst + 16, &lh, 8)
                var c = UInt32(n).littleEndian; memcpy(dst + 24, &c, 4)
                var sb = UInt32(stringPool.count).littleEndian; memcpy(dst + 28, &sb, 4)
                var ro = UInt32(rootOff).littleEndian; memcpy(dst + 32, &ro, 4)
                var rb = UInt32(rootData.count).littleEndian; memcpy(dst + 36, &rb, 4)
                var r: UInt64 = 0; memcpy(dst + 40, &r, 8)
                for (i, rec) in records.enumerated() {
                    let base = Self.headerSize + i * Self.recordSize
                    let vals: [UInt32] = [rec.0, rec.1, rec.2, rec.3, rec.4, rec.5, rec.6, rec.7, rec.8, rec.9, rec.10, rec.11]
                    for (f, v) in vals.enumerated() {
                        var le = v.littleEndian
                        memcpy(dst + base + f * 4, &le, 4)
                    }
                }
                if !stringPool.isEmpty {
                    _ = stringPool.withUnsafeBytes { memcpy(dst + strOff, $0.baseAddress!, stringPool.count) }
                }
                if !rootData.isEmpty {
                    _ = rootData.withUnsafeBytes { memcpy(dst + rootOff, $0.baseAddress!, rootData.count) }
                }
            }
            return out
        }

        static func directoryMtime(of directory: URL) -> Int64 {
            var st = stat()
            guard stat(directory.path, &st) == 0 else { return 0 }
            return Int64(st.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(st.st_mtimespec.tv_nsec)
        }

        static func languageHash(_ languages: [String]) -> UInt64 {
            var h: UInt64 = 14_695_981_039_346_656_037
            for lang in languages {
                for b in lang.utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
                h = (h ^ 0) &* 1_099_511_628_211
            }
            return h
        }

        static func defaultCacheURL(languages: [String]) -> URL {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("thyra", isDirectory: true)
            let os = ProcessInfo.processInfo.operatingSystemVersionString
                .map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
            let lh = String(format: "%016llx", languageHash(languages))
            return base.appendingPathComponent("system-settings-v1-\(String(os))-\(lh).bin")
        }
    }

    /// The entries prepared for searching on every keystroke: root search is ready immediately (and
    /// backed by a read-only mmap cache when loaded via `loadCached`), while the dedicated mode's extra
    /// corpora are built only when `search(_:limit:)` is used and released when the panel closes.
    public struct Index: Sendable {
        private enum Storage: Sendable {
            case array([Entry], RootSearch)
            case mapped(MappedCache)
        }

        private struct ModeIndex: Sendable {
            let entries: [Entry]
            let titles: SearchIndex
            /// Characters in each title, the tie-break between equal scores.
            let titleLengths: [Int]
            /// Each entry's keywords, trimmed, each led by a newline: "\ntap\nclick".
            let keywords: Corpus
            /// Title, pane and keywords of each option; empty for a pane, which is found by its name alone.
            let text: Corpus

            init(_ entries: [Entry]) {
                self.entries = entries
                titles = SearchIndex(names: entries.map(\.title))
                titleLengths = entries.map(\.title.count)
                keywords = Corpus(entries.map {
                    $0.keywords.split(separator: ",").map { "\n" + $0.trimmingCharacters(in: .whitespaces) }.joined()
                })
                text = Corpus(entries.map { $0.anchor == nil ? "" : ($0.title + " " + $0.pane + " " + $0.keywords).lowercased() })
            }
        }

        private let storage: Storage
        private let modeLock = OSAllocatedUnfairLock<ModeIndex?>(initialState: nil)

        public init(_ entries: [Entry]) {
            let root = RootSearch(shown: entries.map(\.title), hidden: entries.map { $0.anchor == nil ? "" : $0.pane + " " + $0.keywords })
            self.storage = .array(entries, root)
        }

        fileprivate init(mapped: MappedCache) {
            self.storage = .mapped(mapped)
        }

        /// Loads from the validated read-only mmap cache when current (keyed by OS build, preferred
        /// languages, and extensions directory mtime), or parses and writes the cache on miss/mismatch.
        public static func loadCached(from directory: URL = extensionsDirectory,
                                      languages: [String] = Locale.preferredLanguages,
                                      cacheURL: URL? = nil) -> Index {
            let url = cacheURL ?? MappedCache.defaultCacheURL(languages: languages)
            let mtime = MappedCache.directoryMtime(of: directory)
            let langHash = MappedCache.languageHash(languages)
            if let mapped = try? Data(contentsOf: url, options: .mappedIfSafe),
               let cache = MappedCache(mapped: mapped, expectedMtime: mtime, expectedLangHash: langHash) {
                return Index(mapped: cache)
            }
            var builtData: Data?
            var fallbackEntries: [Entry] = []
            autoreleasepool {
                let entries = SystemSettings.load(from: directory, languages: languages)
                let data = MappedCache.buildData(entries: entries, dirMtime: mtime, langHash: langHash)
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url, options: .atomic)
                    builtData = data
                } catch {
                    fallbackEntries = entries
                }
            }
            if builtData != nil,
               let mapped = try? Data(contentsOf: url, options: .mappedIfSafe),
               let cache = MappedCache(mapped: mapped, expectedMtime: mtime, expectedLangHash: langHash) {
                malloc_zone_pressure_relief(nil, 0)
                return Index(mapped: cache)
            }
            if let builtData, let cache = MappedCache(mapped: builtData, expectedMtime: mtime, expectedLangHash: langHash) {
                return Index(mapped: cache)
            }
            return Index(fallbackEntries)
        }

        public var entries: [Entry] {
            switch storage {
            case .array(let list, _): return list
            case .mapped(let cache): return cache.allEntries()
            }
        }

        /// Top-level panes (`anchor == nil`) without materializing option strings from the mmap cache.
        public var panes: [Entry] {
            switch storage {
            case .array(let list, _): return list.filter { $0.anchor == nil }
            case .mapped(let cache): return cache.paneEntries()
            }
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
            switch storage {
            case .array(let list, let root):
                return root.rank(query) { list[$0].anchor == nil ? 100 : 0 }.prefix(limit).map { list[$0] }
            case .mapped(let cache):
                return cache.root.rank(query) { cache.isPane($0) ? 100 : 0 }.prefix(limit).map { cache.entry($0) }
            }
        }

        /// Entries for a query, best first: by name (panes before their options), then by a keyword
        /// starting with the query, then by every word of the query appearing somewhere in the option.
        public func search(_ query: String, limit: Int) -> [Entry] {
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            guard !q.isEmpty else { return [] }
            let m = modeIndex()
            let entries = m.entries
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
