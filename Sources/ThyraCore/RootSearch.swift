import Foundation

/// The search over everything the launcher lists. It finds what was meant, in this order: names that
/// begin with the text, names with a word that begins with it, names with the text inside a word, then
/// the rest: names with letters left out ("actmon" for Activity Monitor), and names whose hidden words
/// (a command's id) fit. Letters may be left out only where the next ones begin a word, and hidden words
/// count only from their beginning, so "teams" doesn't find "Wallpaper folder" by letters lying about.
///
/// The names are laid out once in one byte buffer, so a keystroke allocates only its result.
public struct RootSearch: Sendable {
    public let count: Int
    /// The shown name of item i, then its hidden words: bytes[edges[2i]..<edges[2i + 1]] and up to edges[2i + 2].
    private let bytes: [UInt8]
    /// Packed bitset: bit k is whether a word begins at bytes[k].
    private let begins: [UInt64]
    private let edges: [Int]
    /// Length of each shown name, the tie-break between equal scores.
    private let lengths: [Int]
    /// Separate byte-modulo-64 bitmasks for each item's shown name and hidden words.
    private let shownMasks: [UInt64]
    private let hiddenMasks: [UInt64]
    /// Precomputed word-start bitmask for the first 64 bytes of each item's shown name (for fits(leavingOut:)).
    private let shownWordBits: [UInt64]

    public init(shown: [String], hidden: [String]) {
        count = shown.count
        var bytes: [UInt8] = [], begins: [UInt64] = [], edges = [0]
        var shownMasks: [UInt64] = [], hiddenMasks: [UInt64] = [], shownWordBits: [UInt64] = []
        shownMasks.reserveCapacity(count)
        hiddenMasks.reserveCapacity(count)
        shownWordBits.reserveCapacity(count)
        @inline(__always)
        func appendBegin(_ flag: Bool, at idx: Int) {
            let word = idx >> 6
            if word >= begins.count { begins.append(0) }
            if flag { begins[word] |= 1 &<< (idx & 63) }
        }
        for (name, words) in zip(shown, hidden) {
            var masksPair: (UInt64, UInt64) = (0, 0)
            var wordBits: UInt64 = 0
            for (partIdx, text) in [name, words].enumerated() {
                let partStart = bytes.count
                var partMask: UInt64 = 0
                var before: FileSearch.Sign?
                if text.utf8.allSatisfy({ $0 < 0x80 }) {
                    for b in text.utf8 {
                        let sign = FileSearch.Sign(ascii: b)
                        let lb = sign == .upper ? b | 0x20 : b
                        let idx = bytes.count
                        let isWord = sign.beginsWord(after: before)
                        bytes.append(lb)
                        appendBegin(isWord, at: idx)
                        partMask |= 1 &<< UInt64(lb)
                        if partIdx == 0, isWord, idx - partStart < 64 {
                            wordBits |= 1 &<< UInt64(idx - partStart)
                        }
                        before = sign
                    }
                } else {
                    for c in text {
                        let sign = FileSearch.Sign(c), from = bytes.count
                        let isWord = sign.beginsWord(after: before)
                        for b in Self.folded(String(c)).utf8 {
                            let idx = bytes.count
                            bytes.append(b)
                            let flag = idx == from && isWord
                            appendBegin(flag, at: idx)
                            partMask |= 1 &<< UInt64(b)
                            if partIdx == 0, flag, idx - partStart < 64 {
                                wordBits |= 1 &<< UInt64(idx - partStart)
                            }
                        }
                        before = sign
                    }
                }
                edges.append(bytes.count)
                if partIdx == 0 { masksPair.0 = partMask } else { masksPair.1 = partMask }
            }
            shownMasks.append(masksPair.0)
            hiddenMasks.append(masksPair.1)
            shownWordBits.append(wordBits)
        }
        (self.bytes, self.begins, self.edges) = (bytes, begins, edges)
        (self.shownMasks, self.hiddenMasks, self.shownWordBits) = (shownMasks, hiddenMasks, shownWordBits)
        lengths = shown.map { min($0.utf8.count, 0xFFFFF) }
    }

    /// Without upper case and accents, so "pokemon" finds "Pokémon".
    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Trims and folds a query into UTF-8 bytes without touching Foundation for ASCII queries.
    private static func foldedQuery(_ query: String) -> [UInt8] {
        if query.utf8.allSatisfy({ $0 < 0x80 }) {
            var q: [UInt8] = []
            q.reserveCapacity(query.utf8.count)
            for b in query.utf8 {
                q.append(b >= 0x41 && b <= 0x5A ? b | 0x20 : b)
            }
            while let last = q.last, last == 0x20 || last == 0x09 { q.removeLast() }
            let lead = q.prefix { $0 == 0x20 || $0 == 0x09 }.count
            if lead > 0 { q.removeFirst(lead) }
            return q
        }
        return Array(Self.folded(query.trimmingCharacters(in: .whitespaces)).utf8)
    }

    /// The items that fit the query, best first; equal ones by the length of their names, then in the
    /// list's order. `boost` is empty or holds a bonus below 1000 for each item, so how often something is
    /// used decides only among those that fit equally well.
    public func rank(_ query: String, boost: [Int] = [], anyWordOrder: Bool = Fuzzy.anyWordOrder) -> [Int] {
        let q = Self.foldedQuery(query)
        guard !q.isEmpty else { return [] }
        let words: [[UInt8]] = anyWordOrder && q.contains(0x20) ? q.split(separator: 0x20).map(Array.init) : []
        let required = Fuzzy.requiredBytes(q)
        // One sortable word per hit: inverted score, then length, then position in the list.
        var keys: [UInt64] = []
        bytes.withUnsafeBufferPointer { bytes in
            begins.withUnsafeBufferPointer { begins in
                q.withUnsafeBufferPointer { q in
                    for i in 0..<count {
                        let sm = shownMasks[i], hm = hiddenMasks[i]
                        guard (sm | hm) & required == required else { continue }
                        let shownFitsMask = sm & required == required
                        let hiddenFitsMask = hm & required == required
                        let shown = Text(bytes, begins, edges[2 * i]..<edges[2 * i + 1])
                        let hidden = Text(bytes, begins, edges[2 * i + 1]..<edges[2 * i + 2])
                        guard var score = Self.score(q, words, shown, hidden,
                                                     shownFitsMask: shownFitsMask,
                                                     hiddenFitsMask: hiddenFitsMask,
                                                     wordBits: shownWordBits[i]) else { continue }
                        if !boost.isEmpty { score += min(boost[i], 990) }
                        keys.append(UInt64(0xFFFF - score) << 44 | UInt64(lengths[i]) << 24 | UInt64(i))
                    }
                }
            }
        }
        keys.sort()
        return keys.map { Int($0 & 0xFF_FFFF) }
    }

    @inline(__always)
    private static func score(_ q: UnsafeBufferPointer<UInt8>, _ words: [[UInt8]], _ shown: Text, _ hidden: Text,
                              shownFitsMask: Bool, hiddenFitsMask: Bool, wordBits: UInt64) -> Int? {
        if shownFitsMask {
            switch shown.place(of: q) {
            case .beginning: return 3000
            case .word: return 2000
            case .inside: return 1000
            case nil: break
            }
            if shown.fits(leavingOut: q, words: wordBits) { return 3 }
        }
        if hiddenFitsMask, hidden.hasWord(q) { return 2 }
        // Each typed word begins a word, shown or not, in any order.
        if words.count > 1, words.allSatisfy({ $0.withUnsafeBufferPointer { shown.hasWord($0) || hidden.hasWord($0) } }) { return 1 }
        return nil
    }

    private enum Place { case beginning, word, inside }

    /// One name, or one item's hidden words.
    private struct Text {
        let bytes: UnsafeBufferPointer<UInt8>
        let begins: UnsafeBufferPointer<UInt64>
        let start: Int

        @inline(__always)
        init(_ bytes: UnsafeBufferPointer<UInt8>, _ begins: UnsafeBufferPointer<UInt64>, _ range: Range<Int>) {
            self.bytes = UnsafeBufferPointer(rebasing: bytes[range])
            self.begins = begins
            self.start = range.lowerBound
        }

        @inline(__always)
        private func beginsAt(_ i: Int) -> Bool {
            let idx = start + i
            return (begins[idx >> 6] & (1 &<< (idx & 63))) != 0
        }

        /// The best place the text is at. A typed space also stands for : - _ . or /
        @inline(__always)
        func place(of q: UnsafeBufferPointer<UInt8>) -> Place? {
            let limit = bytes.count - q.count
            guard limit >= 0 else { return nil }
            let first = q[0]
            var found: Place?
            var i = 0
            while i <= limit {
                if Fuzzy.same(first, bytes[i]), isAtRest(i, q) {
                    if i == 0 { return .beginning }
                    if beginsAt(i) { return .word }
                    found = .inside
                }
                i += 1
            }
            return found
        }

        @inline(__always)
        func hasWord(_ q: UnsafeBufferPointer<UInt8>) -> Bool {
            let limit = bytes.count - q.count
            guard limit >= 0 else { return false }
            let first = q[0]
            var i = 0
            while i <= limit {
                if beginsAt(i), Fuzzy.same(first, bytes[i]), isAtRest(i, q) { return true }
                i += 1
            }
            return false
        }

        @inline(__always)
        private func isAtRest(_ i: Int, _ q: UnsafeBufferPointer<UInt8>) -> Bool {
            var j = 1
            while j < q.count, Fuzzy.same(q[j], bytes[i + j]) { j += 1 }
            return j == q.count
        }

        /// Whether the letters are there in order, each right after the one before it or at the beginning
        /// of a later word. `at` has a bit for every place the last letter can be, in the first 64 bytes.
        func fits(leavingOut q: UnsafeBufferPointer<UInt8>, words: UInt64) -> Bool {
            let n = min(bytes.count, 64)
            var at: UInt64 = 0, first = true
            for letter in q where letter != 0x20 {
                var next = words
                if !first {
                    // After the first place the letter before can be; the lowest bit and all below it go.
                    next &= ~(at ^ (at &- 1))
                    next |= at << 1
                }
                var here: UInt64 = 0
                for i in 0..<n where bytes[i] == letter { here |= 1 << UInt64(i) }
                at = next & here
                if at == 0 { return false }
                first = false
            }
            return !first
        }
    }
}
