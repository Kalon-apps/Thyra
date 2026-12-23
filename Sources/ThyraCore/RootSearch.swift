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
    /// Whether a word begins at each byte.
    private let begins: [Bool]
    private let edges: [Int]
    /// Length of each shown name, the tie-break between equal scores.
    private let lengths: [Int]
    /// A bit for each byte modulo 64 across shown and hidden. A missing bit rules an item out first.
    private let masks: [UInt64]
    /// Narrower bitmasks consulted only after `masks[i]` passes.
    private struct Filter: Sendable {
        let shownMask: UInt64
        let shownStarts: UInt64
        let hiddenMask: UInt64
        let hiddenStarts: UInt64
        let hiddenBigrams: UInt64
    }
    private let filters: [Filter]

    @inline(__always)
    private static func bigramBit(_ a: UInt8, _ b: UInt8) -> UInt64 {
        1 &<< ((UInt64(a) &* 31 &+ UInt64(b)) & 63)
    }

    public init(shown: [String], hidden: [String]) {
        count = shown.count
        var bytes: [UInt8] = [], begins: [Bool] = [], edges = [0], masks: [UInt64] = []
        var filters: [Filter] = []
        filters.reserveCapacity(shown.count)
        masks.reserveCapacity(shown.count)
        for (name, words) in zip(shown, hidden) {
            let shownStart = bytes.count
            for text in [name, words] {
                var before: FileSearch.Sign?
                if text.utf8.allSatisfy({ $0 < 0x80 }) {
                    for b in text.utf8 {
                        let sign = FileSearch.Sign(ascii: b)
                        bytes.append(sign == .upper ? b | 0x20 : b)
                        begins.append(sign.beginsWord(after: before))
                        before = sign
                    }
                } else {
                    for c in text {
                        let sign = FileSearch.Sign(c), from = bytes.count
                        bytes.append(contentsOf: Self.folded(String(c)).utf8)
                        begins.append(contentsOf: repeatElement(false, count: bytes.count - from))
                        if from < bytes.count { begins[from] = sign.beginsWord(after: before) }
                        before = sign
                    }
                }
                edges.append(bytes.count)
            }
            let shownEnd = edges[edges.count - 2]
            let hiddenEnd = bytes.count
            var sMask: UInt64 = 0, sStarts: UInt64 = 0
            for j in shownStart..<shownEnd {
                let bit = UInt64(1) &<< UInt64(bytes[j])
                sMask |= bit
                if begins[j] { sStarts |= bit }
            }
            var hMask: UInt64 = 0, hStarts: UInt64 = 0, hBigrams: UInt64 = 0
            for j in shownEnd..<hiddenEnd {
                let bit = UInt64(1) &<< UInt64(bytes[j])
                hMask |= bit
                if begins[j] {
                    hStarts |= bit
                    if j + 1 < hiddenEnd { hBigrams |= Self.bigramBit(bytes[j], bytes[j + 1]) }
                }
            }
            masks.append(sMask | hMask)
            filters.append(Filter(shownMask: sMask, shownStarts: sStarts,
                                  hiddenMask: hMask, hiddenStarts: hStarts, hiddenBigrams: hBigrams))
        }
        (self.bytes, self.begins, self.edges, self.masks, self.filters) = (bytes, begins, edges, masks, filters)
        lengths = shown.map { min($0.utf8.count, 0xFFFFF) }
    }

    /// Without upper case and accents, so "pokemon" finds "Pokémon".
    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Trims leading/trailing whitespace and folds case/diacritics; pure ASCII avoids Foundation/ICU.
    static func queryBytes(_ query: String) -> [UInt8] {
        if query.utf8.allSatisfy({ $0 < 0x80 }) {
            var q: [UInt8] = []
            q.reserveCapacity(query.utf8.count)
            for b in query.utf8 { q.append(b >= 0x41 && b <= 0x5A ? b | 0x20 : b) }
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
        let q = Self.queryBytes(query)
        guard !q.isEmpty else { return [] }
        let words: [[UInt8]] = anyWordOrder && q.contains(0x20) ? q.split(separator: 0x20).map(Array.init) : []
        let required = Fuzzy.requiredBytes(q)
        let qFirst = q[0]
        let qFirstBit: UInt64 = qFirst == 0x20 ? 0 : (1 &<< UInt64(qFirst))
        let qBigram: UInt64 = (q.count >= 2 && qFirst != 0x20 && q[1] != 0x20) ? Self.bigramBit(qFirst, q[1]) : 0
        let wordsStartMask: UInt64 = words.count > 1 ? words.reduce(0) { $0 | (1 &<< UInt64($1[0])) } : 0
        // One sortable word per hit: inverted score, then length, then position in the list.
        var keys: [UInt64] = []
        bytes.withUnsafeBufferPointer { bytes in
            begins.withUnsafeBufferPointer { begins in
                q.withUnsafeBufferPointer { q in
                    for i in 0..<count where masks[i] & required == required {
                        let f = filters[i]
                        let shown = Text(bytes, begins, edges[2 * i]..<edges[2 * i + 1])
                        let hidden = Text(bytes, begins, edges[2 * i + 1]..<edges[2 * i + 2])
                        guard var score = Self.score(q, words, required, qFirstBit, qBigram, wordsStartMask, f, shown, hidden) else { continue }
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
    private static func score(_ q: UnsafeBufferPointer<UInt8>, _ words: [[UInt8]], _ required: UInt64,
                              _ qFirstBit: UInt64, _ qBigram: UInt64, _ wordsStartMask: UInt64,
                              _ f: Filter, _ shown: Text, _ hidden: Text) -> Int? {
        if f.shownMask & required == required {
            switch shown.place(of: q) {
            case .beginning: return 3000
            case .word: return 2000
            case .inside: return 1000
            case nil: break
            }
            if (qFirstBit == 0 || f.shownStarts & qFirstBit != 0), shown.fits(leavingOut: q) { return 3 }
        }
        if f.hiddenMask & required == required,
           (qFirstBit == 0 || f.hiddenStarts & qFirstBit != 0),
           (qBigram == 0 || f.hiddenBigrams & qBigram != 0),
           hidden.hasWord(q) { return 2 }
        // Each typed word begins a word, shown or not, in any order.
        if words.count > 1,
           (f.shownStarts | f.hiddenStarts) & wordsStartMask == wordsStartMask,
           words.allSatisfy({ $0.withUnsafeBufferPointer { shown.hasWord($0) || hidden.hasWord($0) } }) { return 1 }
        return nil
    }

    private enum Place { case beginning, word, inside }

    /// One name, or one item's hidden words.
    private struct Text {
        let bytes: UnsafeBufferPointer<UInt8>
        let begins: UnsafeBufferPointer<Bool>

        @inline(__always)
        init(_ bytes: UnsafeBufferPointer<UInt8>, _ begins: UnsafeBufferPointer<Bool>, _ range: Range<Int>) {
            self.bytes = UnsafeBufferPointer(rebasing: bytes[range])
            self.begins = UnsafeBufferPointer(rebasing: begins[range])
        }

        /// The best place the text is at. A typed space also stands for : - _ . or /
        @inline(__always)
        func place(of q: UnsafeBufferPointer<UInt8>) -> Place? {
            let qCount = q.count, limit = bytes.count - qCount
            guard limit >= 0 else { return nil }
            let first = q[0]
            var found: Place?
            var i = 0
            if first != 0x20 {
                while i <= limit {
                    if bytes[i] == first, isAtTail(i, q) {
                        if i == 0 { return .beginning }
                        if begins[i] { return .word }
                        found = .inside
                    }
                    i += 1
                }
            } else {
                while i <= limit {
                    if isAt(i, q) {
                        if i == 0 { return .beginning }
                        if begins[i] { return .word }
                        found = .inside
                    }
                    i += 1
                }
            }
            return found
        }

        @inline(__always)
        func hasWord(_ q: UnsafeBufferPointer<UInt8>) -> Bool {
            let qCount = q.count, limit = bytes.count - qCount
            guard limit >= 0 else { return false }
            let first = q[0]
            var i = 0
            if first != 0x20 {
                while i <= limit {
                    if begins[i], bytes[i] == first, isAtTail(i, q) { return true }
                    i += 1
                }
            } else {
                while i <= limit {
                    if begins[i], isAt(i, q) { return true }
                    i += 1
                }
            }
            return false
        }

        @inline(__always)
        private func isAt(_ i: Int, _ q: UnsafeBufferPointer<UInt8>) -> Bool {
            var j = 0
            while j < q.count, Fuzzy.same(q[j], bytes[i + j]) { j += 1 }
            return j == q.count
        }

        @inline(__always)
        private func isAtTail(_ i: Int, _ q: UnsafeBufferPointer<UInt8>) -> Bool {
            var j = 1
            while j < q.count, Fuzzy.same(q[j], bytes[i + j]) { j += 1 }
            return j == q.count
        }

        /// Whether the letters are there in order, each right after the one before it or at the beginning
        /// of a later word. `at` has a bit for every place the last letter can be, in the first 64 bytes.
        func fits(leavingOut q: UnsafeBufferPointer<UInt8>) -> Bool {
            let n = min(bytes.count, 64)
            var words: UInt64 = 0
            for i in 0..<n where begins[i] { words |= 1 << UInt64(i) }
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
