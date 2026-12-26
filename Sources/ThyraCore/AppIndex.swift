import Foundation

public struct AppEntry: Hashable {
    public let name: String
    public let path: String
    public init(name: String, path: String) {
        // Names and paths come from Foundation as bridged strings, which are slow to hash and compare;
        // they are looked up on every redraw, so they are kept as native ones.
        var name = name, path = path
        name.makeContiguousUTF8()
        path.makeContiguousUTF8()
        self.name = name
        self.path = path
    }
}

public enum AppIndex {
    /// Finds .app bundles under the given directories, not descending into bundles themselves.
    /// A path that is itself a .app bundle (e.g. Finder, which lives in CoreServices) is listed as it is.
    public static func scan(paths: [String], maxDepth: Int) -> [AppEntry] {
        let fm = FileManager.default
        var seen = Set<String>()
        var out: [AppEntry] = []

        // The directory listing already carries each entry's type, so plain folders need no extra stat.
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let resourceKeys = Set(keys)
        func walk(_ dir: String, _ depth: Int) {
            // Listing a URL does not follow a link at its end. Shown paths are still built from `dir`.
            guard let items = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dir, isDirectory: true).resolvingSymlinksInPath(),
                                                         includingPropertiesForKeys: keys,
                                                         options: []) else { return }
            for url in items {
                let item = url.lastPathComponent
                guard !item.hasPrefix(".") else { continue }
                let path = (dir as NSString).appendingPathComponent(item)
                let values = try? url.resourceValues(forKeys: resourceKeys)
                if item.hasSuffix(".app") {
                    let real = values?.isSymbolicLink == true ? (path as NSString).resolvingSymlinksInPath : path
                    if seen.insert(real).inserted {
                        out.append(AppEntry(name: String(item.dropLast(4)), path: path))
                    }
                } else if depth < maxDepth {
                    if values?.isSymbolicLink == true {
                        var isDir: ObjCBool = false
                        if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { walk(path, depth + 1) }
                    } else if values?.isDirectory == true {
                        walk(path, depth + 1)
                    }
                }
            }
        }

        for p in paths {
            let path = (p as NSString).expandingTildeInPath
            if path.hasSuffix(".app") {
                let real = (path as NSString).resolvingSymlinksInPath
                if fm.fileExists(atPath: real), seen.insert(real).inserted {
                    out.append(AppEntry(name: String((path as NSString).lastPathComponent.dropLast(4)), path: path))
                }
            } else {
                walk(path, 0)
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func search(_ query: String, in entries: [AppEntry], limit: Int) -> [AppEntry] {
        Fuzzy.rank(query, entries, limit: limit, name: \.name)
    }
}

public enum Fuzzy {
    /// Items matching the query, best first; ties go to the shorter name. An empty query matches nothing.
    /// `boost` adds to an item's match score, e.g. for launch frequency.
    public static func rank<T>(_ query: String, _ items: [T], limit: Int, name: (T) -> String,
                               boost: (T) -> Int = { _ in 0 }) -> [T] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        var hits: [(item: T, score: Int, length: Int)] = []
        hits.reserveCapacity(items.count)
        for item in items {
            let n = name(item)
            if let s = score(lowercased: q, n.lowercased()) { hits.append((item, s + boost(item), n.utf8.count)) }
        }
        hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.length < $1.length }
        return hits.prefix(limit).map(\.item)
    }

    /// search.any_word_order: a query of two or more words that doesn't match as written matches a name
    /// that each of its words matches, in any order.
    public static var anyWordOrder = true

    /// Higher is better; nil means no match. Prefix > word start > substring > subsequence > words in
    /// any order. A space in the query also matches a separator (: - _ . /), so "thyra restart" finds
    /// "thyra:restart", and the subsequence step skips the query's spaces. With `anyWordOrder`,
    /// "import p" finds "photos:import": 1 to 301, a tenth of the worst word's score.
    public static func score(_ query: String, _ candidate: String) -> Int? {
        score(lowercased: query.lowercased(), candidate.lowercased())
    }

    /// `score` for a query and candidate that are already lowercased, so a search lowercases its query once.
    static func score(lowercased q: String, _ c: String) -> Int? {
        // Nearly every name and query is ASCII, where bytes are characters and nothing needs allocating.
        let fast: Int?? = q.utf8.withContiguousStorageIfAvailable { qb in
            c.utf8.withContiguousStorageIfAvailable { cb -> Int?? in
                isASCII(qb) && isASCII(cb) ? .some(score(ascii: qb, cb)) : nil
            } ?? nil
        } ?? nil
        if let fast { return fast }
        return score(characters: q, c)
    }

    /// Characters between words in a name: space - _ . : /
    @inline(__always)
    static func isSeparator(_ b: UInt8) -> Bool { b == 0x20 || b == 0x2D || b == 0x5F || b == 0x2E || b == 0x3A || b == 0x2F }

    @inline(__always)
    static func same(_ q: UInt8, _ c: UInt8) -> Bool { q == c || (q == 0x20 && isSeparator(c)) }

    static func isSeparator(_ ch: Character) -> Bool { ch == " " || ch == "-" || ch == "_" || ch == "." || ch == ":" || ch == "/" }

    @inline(__always)
    static func isASCII(_ b: UnsafeBufferPointer<UInt8>) -> Bool {
        var or: UInt8 = 0
        for x in b { or |= x }
        return or < 0x80
    }

    /// For ASCII queries a non-ASCII grapheme can only contribute one gap. Preserve that
    /// distance even for emoji and combining marks, without splitting the name on each search.
    /// Normalize first because some characters (e.g. the Greek question mark) equal ASCII.
    /// Swift reports LF for the CRLF grapheme's asciiValue, but it doesn't equal LF.
    static func projectedBytes(_ text: String) -> [UInt8] {
        text.precomposedStringWithCanonicalMapping.map { $0 == "\r\n" ? 0xFF : ($0.asciiValue ?? 0xFF) }
    }

    /// Spaces can stand for separators or be skipped altogether. A missing bit for
    /// anything else rules out both ordered matching and the any-word-order fallback.
    static func requiredBytes(_ query: [UInt8]) -> UInt64 {
        query.reduce(0) { $1 == 32 ? $0 : $0 | (1 &<< $1) }
    }

    /// The score for lowercased ASCII bytes; the same rules as `score(characters:)`.
    @inline(__always)
    static func score(ascii q: UnsafeBufferPointer<UInt8>, _ c: UnsafeBufferPointer<UInt8>) -> Int? {
        if let s = ordered(ascii: q, c) { return s }
        guard anyWordOrder, q.contains(0x20) else { return nil }
        var worst = Int.max, words = 0, i = 0
        let n = q.count
        while i < n {
            if q[i] == 0x20 { i += 1; continue }
            var j = i
            while j < n && q[j] != 0x20 { j += 1 }
            guard let s = ordered(ascii: UnsafeBufferPointer(rebasing: q[i..<j]), c) else { return nil }
            worst = min(worst, s)
            words += 1
            i = j
        }
        return words > 1 ? 1 + worst / 10 : nil
    }

    /// The score of the query as written.
    @inline(__always)
    static func ordered(ascii q: UnsafeBufferPointer<UInt8>, _ c: UnsafeBufferPointer<UInt8>) -> Int? {
        let n = q.count, m = c.count
        if n == 0 { return 0 }
        if n > m { return nil }
        // First occurrence as a substring: at the start, after a separator, or anywhere.
        let first = q[0], lastStart = m - n
        var i = 0
        while i <= lastStart {
            if same(first, c[i]) {
                var j = 1
                while j < n && same(q[j], c[i + j]) { j += 1 }
                if j == n {
                    if i == 0 { return 3000 }
                    return isSeparator(c[i - 1]) ? 2000 : 1000
                }
            }
            i += 1
        }
        // Subsequence: reward word-start hits, penalize gaps.
        var qi = 0, score = 500, last = -1, idx = 0
        while idx < m && qi < n {
            if q[qi] == 0x20 { qi += 1; continue }
            if c[idx] == q[qi] {
                if last >= 0 { score -= (idx - last - 1) * 3 }
                if idx == 0 || isSeparator(c[idx - 1]) { score += 10 }
                last = idx
                qi += 1
            }
            idx += 1
        }
        while qi < n && q[qi] == 0x20 { qi += 1 }
        return qi == n ? max(score, 1) : nil
    }

    static func score(characters q: String, _ c: String) -> Int? {
        if let s = ordered(characters: q, c) { return s }
        guard anyWordOrder else { return nil }
        let words = q.split(separator: " ")
        guard words.count > 1 else { return nil }
        var worst = Int.max
        for w in words {
            guard let s = ordered(characters: String(w), c) else { return nil }
            worst = min(worst, s)
        }
        return 1 + worst / 10
    }

    static func ordered(characters q: String, _ c: String) -> Int? {
        if q.isEmpty { return 0 }
        let qs = Array(q), cs = Array(c)
        if qs.count > cs.count { return nil }
        do {
            for i in 0...(cs.count - qs.count) {
                var j = 0
                while j < qs.count && (qs[j] == cs[i + j] || (qs[j] == " " && isSeparator(cs[i + j]))) { j += 1 }
                if j == qs.count { return i == 0 ? 3000 : isSeparator(cs[i - 1]) ? 2000 : 1000 }
            }
        }
        // Subsequence: reward word-start hits, penalize gaps.
        let wanted = qs.filter { $0 != " " }
        var qi = 0, score = 500, last = -1
        for (idx, ch) in cs.enumerated() where qi < wanted.count && ch == wanted[qi] {
            if last >= 0 { score -= (idx - last - 1) * 3 }
            if idx == 0 || isSeparator(cs[idx - 1]) { score += 10 }
            last = idx
            qi += 1
        }
        return qi == wanted.count ? max(score, 1) : nil
    }
}

/// A fixed list of names prepared for searching on every keystroke: lowercased once into one byte
/// buffer, so ranking a query allocates only its result.
public struct SearchIndex: Sendable {
    public let count: Int
    /// One byte per character for ASCII searches. Name i is bytes[starts[i]..<starts[i + 1]].
    private let bytes: [UInt8]
    private let starts: [Int]
    /// Length of each name as written, the tie-break between equal scores.
    private let lengths: [Int]
    /// Lowercased names that aren't ASCII, matched by character instead; "" for the rest.
    private let lowered: [String]
    /// A bit for each byte modulo 64. A missing bit rules out a match before fuzzy scoring.
    private let masks: [UInt64]

    public init(names: [String]) {
        count = names.count
        var bytes: [UInt8] = [], starts = [0], lengths: [Int] = [], lowered: [String] = []
        var masks: [UInt64] = []
        for name in names {
            let low = name.lowercased()
            let isASCII = low.utf8.allSatisfy { $0 < 0x80 }
            let start = bytes.count
            if isASCII { bytes.append(contentsOf: low.utf8) }
            else { bytes.append(contentsOf: Fuzzy.projectedBytes(low)) }
            starts.append(bytes.count)
            lengths.append(min(name.utf8.count, 0xFFFFF))
            lowered.append(isASCII ? "" : low)
            masks.append(bytes[start...].reduce(0) { $0 | (1 &<< $1) })
        }
        self.masks = masks
        (self.bytes, self.starts, self.lengths, self.lowered) = (bytes, starts, lengths, lowered)
    }

    /// Indices of the names matching the query, best first, exactly as `Fuzzy.rank` orders them (equal
    /// score and length keep the list's order). `boost` is empty or holds one bonus per name.
    public func rank(_ query: String, boost: [Int] = []) -> [Int] {
        let boosted = boost.count == count
        // One sortable word per hit: inverted score, then length, then position in the list.
        var keys: [UInt64] = []
        keys.reserveCapacity(count)
        matches(query) { i, s in
            let total = min(max(s + (boosted ? boost[i] : 0), 0), 0xFFFF)
            keys.append(UInt64(0xFFFF - total) << 44 | UInt64(lengths[i]) << 24 | UInt64(i))
        }
        keys.sort()
        return keys.map { Int($0 & 0xFF_FFFF) }
    }

    /// Calls `hit` with the position and `Fuzzy.score` of every name matching the query, in list order.
    @inline(__always)
    func matches(_ query: String, _ hit: (_ index: Int, _ score: Int) -> Void) {
        // Trim and lowercase an ASCII query in place; anything else goes through Foundation.
        var q: [UInt8] = []
        var qASCII = query.utf8.allSatisfy { $0 < 0x80 }
        if qASCII {
            q.reserveCapacity(query.utf8.count)
            for b in query.utf8 { q.append(b >= 0x41 && b <= 0x5A ? b | 0x20 : b) }
            while let l = q.last, l == 0x20 || l == 0x09 { q.removeLast() }
            let lead = q.prefix { $0 == 0x20 || $0 == 0x09 }.count
            if lead > 0 { q.removeFirst(lead) }
        } else {
            q = Array(query.trimmingCharacters(in: .whitespaces).lowercased().utf8)
            qASCII = q.allSatisfy { $0 < 0x80 }
        }
        guard !q.isEmpty, count > 0 else { return }
        // Keep the character matcher for non-ASCII queries and CRLF in a mixed string.
        let project = qASCII && !q.contains(13)
        let text = project ? "" : String(decoding: q, as: UTF8.self)
        let required = Fuzzy.requiredBytes(q)
        bytes.withUnsafeBufferPointer { all in
            q.withUnsafeBufferPointer { qb in
                for i in 0..<count {
                    let s: Int?
                    if project || lowered[i].isEmpty {
                        if !qASCII || masks[i] & required != required { continue }
                        s = Fuzzy.score(ascii: qb, UnsafeBufferPointer(rebasing: all[starts[i]..<starts[i + 1]]))
                    } else {
                        s = Fuzzy.score(characters: text, lowered[i])
                    }
                    if let s { hit(i, s) }
                }
            }
        }
    }
}

/// Lowercased texts end to end, so finding the ones that contain a substring is one pass over one buffer.
struct Corpus: Sendable {
    private let bytes: [UInt8]
    /// Text `i` is `bytes[ends[i - 1]..<ends[i]]`.
    private let ends: [Int]

    init(_ texts: [String]) {
        var bytes: [UInt8] = [], ends: [Int] = []
        for t in texts {
            bytes.append(contentsOf: t.utf8)
            ends.append(bytes.count)
        }
        (self.bytes, self.ends) = (bytes, ends)
    }

    /// Calls `found` with the position of each text containing `needle`, in order, once each.
    func each(containing needle: some StringProtocol, _ found: (Int) -> Void) {
        let needle = Array(needle.utf8)
        guard !needle.isEmpty, needle.count <= bytes.count else { return }
        bytes.withUnsafeBytes { hay in
            needle.withUnsafeBytes { pin in
                var from = 0, i = 0
                while let at = ByteSearch.first(pin, in: hay, from: from) {
                    while ends[i] <= at { i += 1 }
                    // A match running past the end of its text belongs to none.
                    if at + pin.count <= ends[i] { found(i); from = ends[i] } else { from = at + 1 }
                }
            }
        }
    }
}
