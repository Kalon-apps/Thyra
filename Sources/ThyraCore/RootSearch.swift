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
    /// A bit for each byte modulo 64. A missing bit rules an item out before anything is compared.
    private let masks: [UInt64]

    public init(shown: [String], hidden: [String]) {
        count = shown.count
        var bytes: [UInt8] = [], begins: [Bool] = [], edges = [0], masks: [UInt64] = []
        for (name, words) in zip(shown, hidden) {
            let start = bytes.count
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
            masks.append(bytes[start...].reduce(0) { $0 | 1 &<< UInt64($1) })
        }
        (self.bytes, self.begins, self.edges, self.masks) = (bytes, begins, edges, masks)
        lengths = shown.map { min($0.utf8.count, 0xFFFFF) }
    }

    /// Without upper case and accents, so "pokemon" finds "Pokémon".
    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The items that fit the query, best first; equal ones by the length of their names, then in the
    /// list's order. `boost` is empty or holds a bonus below 1000 for each item, so how often something is
    /// used decides only among those that fit equally well.
    public func rank(_ query: String, boost: [Int] = [], anyWordOrder: Bool = Fuzzy.anyWordOrder) -> [Int] {
        let q = Array(Self.folded(query.trimmingCharacters(in: .whitespaces)).utf8)
        guard !q.isEmpty else { return [] }
        let words = anyWordOrder ? q.split(separator: 0x20).map(Array.init) : []
        let required = Fuzzy.requiredBytes(q)
        // One sortable word per hit: inverted score, then length, then position in the list.
        var keys: [UInt64] = []
        bytes.withUnsafeBufferPointer { bytes in
            begins.withUnsafeBufferPointer { begins in
                q.withUnsafeBufferPointer { q in
                    for i in 0..<count where masks[i] & required == required {
                        let shown = Text(bytes, begins, edges[2 * i]..<edges[2 * i + 1])
                        let hidden = Text(bytes, begins, edges[2 * i + 1]..<edges[2 * i + 2])
                        guard var score = Self.score(q, words, shown, hidden) else { continue }
                        if !boost.isEmpty { score += min(boost[i], 990) }
                        keys.append(UInt64(0xFFFF - score) << 44 | UInt64(lengths[i]) << 24 | UInt64(i))
                    }
                }
            }
        }
        keys.sort()
        return keys.map { Int($0 & 0xFF_FFFF) }
    }

    private static func score(_ q: UnsafeBufferPointer<UInt8>, _ words: [[UInt8]], _ shown: Text, _ hidden: Text) -> Int? {
        switch shown.place(of: q) {
        case .beginning: return 3000
        case .word: return 2000
        case .inside: return 1000
        case nil: break
        }
        if shown.fits(leavingOut: q) { return 3 }
        if hidden.hasWord(q) { return 2 }
        // Each typed word begins a word, shown or not, in any order.
        if words.count > 1, words.allSatisfy({ $0.withUnsafeBufferPointer { shown.hasWord($0) || hidden.hasWord($0) } }) { return 1 }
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
            var found: Place?
            var i = 0
            while i <= bytes.count - q.count {
                if isAt(i, q) {
                    if i == 0 { return .beginning }
                    if begins[i] { return .word }
                    found = .inside
                }
                i += 1
            }
            return found
        }

        @inline(__always)
        func hasWord(_ q: UnsafeBufferPointer<UInt8>) -> Bool {
            var i = 0
            while i <= bytes.count - q.count {
                if begins[i], isAt(i, q) { return true }
                i += 1
            }
            return false
        }

        @inline(__always)
        private func isAt(_ i: Int, _ q: UnsafeBufferPointer<UInt8>) -> Bool {
            var j = 0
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
