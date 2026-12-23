import Foundation

/// The search over everything the launcher lists. It finds what was meant, in this order: names that
/// begin with the text, names with a word that begins with it, names with the text inside a word, then
/// the rest: names with letters left out ("actmon" for Activity Monitor), and names whose hidden words
/// (a command's id) fit. Letters may be left out only where the next ones begin a word, and hidden words
/// count only from their beginning, so "teams" doesn't find "Wallpaper folder" by letters lying about.
///
/// The names are laid out once in one flat byte buffer (which may be read-only mmap'd from disk),
/// with word-start flags packed as 1 bit per byte, so a keystroke allocates only its result.
public struct RootSearch: Sendable {
    static let magic: UInt64 = 0x5448_5952_5254_5331 // "THYRRTS1"
    static let headerSize = 24

    public let count: Int
    private let data: Data
    private let masksOffset: Int
    private let edgesOffset: Int
    private let lengthsOffset: Int
    private let beginsOffset: Int
    private let bytesOffset: Int
    private let bytesCount: Int

    public init(shown: [String], hidden: [String]) {
        let encoded = Self.encode(shown: shown, hidden: hidden)
        self = RootSearch(mapped: encoded)!
    }

    init?(mapped data: Data) {
        guard data.count >= Self.headerSize else { return nil }
        let hdr = data.withUnsafeBytes { raw -> (UInt64, UInt32, UInt32, UInt32, UInt32) in
            (
                UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self)),
                UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self)),
                UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 12, as: UInt32.self)),
                UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 16, as: UInt32.self)),
                UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 20, as: UInt32.self)),
            )
        }
        guard hdr.0 == Self.magic, hdr.4 == 0 else { return nil }
        let n = Int(hdr.1), bCount = Int(hdr.2), bBytes = Int(hdr.3)
        guard n >= 0, bCount >= 0, bBytes == (bCount + 7) / 8 else { return nil }
        let (masksBytes, o1) = n.multipliedReportingOverflow(by: 8)
        let (edgeCount, o2) = n.multipliedReportingOverflow(by: 2)
        let (edgeCountPlus1, o3) = edgeCount.addingReportingOverflow(1)
        let (edgesBytes, o4) = edgeCountPlus1.multipliedReportingOverflow(by: 4)
        let (lengthsBytes, o5) = n.multipliedReportingOverflow(by: 4)
        let masksOff = Self.headerSize
        let (edgesOff, o6) = masksOff.addingReportingOverflow(masksBytes)
        let (lengthsOff, o7) = edgesOff.addingReportingOverflow(edgesBytes)
        let (beginsOff, o8) = lengthsOff.addingReportingOverflow(lengthsBytes)
        let (bytesOff, o9) = beginsOff.addingReportingOverflow(bBytes)
        let (expected, o10) = bytesOff.addingReportingOverflow(bCount)
        guard !o1, !o2, !o3, !o4, !o5, !o6, !o7, !o8, !o9, !o10, data.count == expected else { return nil }

        let valid = data.withUnsafeBytes { raw -> Bool in
            var prevEdge = 0
            for k in 0..<edgeCountPlus1 {
                let e = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: edgesOff + k * 4, as: UInt32.self)))
                if k == 0 && e != 0 { return false }
                if e < prevEdge || e > bCount { return false }
                prevEdge = e
            }
            for i in 0..<n {
                let len = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: lengthsOff + i * 4, as: UInt32.self)))
                if len > 0xFFFFF { return false }
            }
            return true
        }
        guard valid else { return nil }

        self.count = n
        self.data = data
        self.masksOffset = masksOff
        self.edgesOffset = edgesOff
        self.lengthsOffset = lengthsOff
        self.beginsOffset = beginsOff
        self.bytesOffset = bytesOff
        self.bytesCount = bCount
    }

    var encodedData: Data { data }

    static func encode(shown: [String], hidden: [String]) -> Data {
        let n = min(shown.count, hidden.count)
        var bytes: [UInt8] = []
        var begins: [UInt8] = []
        var edges: [UInt32] = [0]
        var masks: [UInt64] = []
        var lengths: [UInt32] = []
        edges.reserveCapacity(n * 2 + 1)
        masks.reserveCapacity(n)
        lengths.reserveCapacity(n)

        @inline(__always)
        func appendBegin(_ flag: Bool) {
            let bitIndex = bytes.count - 1
            let byteIndex = bitIndex >> 3
            if byteIndex >= begins.count { begins.append(0) }
            if flag { begins[byteIndex] |= 1 << (bitIndex & 7) }
        }

        for i in 0..<n {
            let name = shown[i], words = hidden[i]
            let start = bytes.count
            for text in [name, words] {
                var before: FileSearch.Sign?
                if text.utf8.allSatisfy({ $0 < 0x80 }) {
                    for b in text.utf8 {
                        let sign = FileSearch.Sign(ascii: b)
                        bytes.append(sign == .upper ? b | 0x20 : b)
                        appendBegin(sign.beginsWord(after: before))
                        before = sign
                    }
                } else {
                    for c in text {
                        let sign = FileSearch.Sign(c), from = bytes.count
                        let folded = Self.folded(String(c))
                        for b in folded.utf8 {
                            bytes.append(b)
                            appendBegin(bytes.count - 1 == from ? sign.beginsWord(after: before) : false)
                        }
                        before = sign
                    }
                }
                edges.append(UInt32(bytes.count))
            }
            var mask: UInt64 = 0
            for idx in start..<bytes.count { mask |= 1 &<< UInt64(bytes[idx]) }
            masks.append(mask)
            lengths.append(UInt32(min(name.utf8.count, 0xFFFFF)))
        }

        let bCount = bytes.count
        let bBytes = (bCount + 7) / 8
        if begins.count < bBytes { begins.append(contentsOf: repeatElement(0, count: bBytes - begins.count)) }
        let masksOff = Self.headerSize
        let edgesOff = masksOff + n * 8
        let lengthsOff = edgesOff + (n * 2 + 1) * 4
        let beginsOff = lengthsOff + n * 4
        let bytesOff = beginsOff + bBytes
        var out = Data(count: bytesOff + bCount)
        out.withUnsafeMutableBytes { raw in
            let dst = raw.baseAddress!
            var m = Self.magic.littleEndian; memcpy(dst, &m, 8)
            var c = UInt32(n).littleEndian; memcpy(dst + 8, &c, 4)
            var bc = UInt32(bCount).littleEndian; memcpy(dst + 12, &bc, 4)
            var bb = UInt32(bBytes).littleEndian; memcpy(dst + 16, &bb, 4)
            var r: UInt32 = 0; memcpy(dst + 20, &r, 4)
            for i in 0..<n {
                var v = masks[i].littleEndian; memcpy(dst + masksOff + i * 8, &v, 8)
            }
            for k in 0..<edges.count {
                var v = edges[k].littleEndian; memcpy(dst + edgesOff + k * 4, &v, 4)
            }
            for i in 0..<n {
                var v = lengths[i].littleEndian; memcpy(dst + lengthsOff + i * 4, &v, 4)
            }
            if bBytes > 0 {
                _ = begins.withUnsafeBytes { memcpy(dst + beginsOff, $0.baseAddress!, bBytes) }
            }
            if bCount > 0 {
                _ = bytes.withUnsafeBytes { memcpy(dst + bytesOff, $0.baseAddress!, bCount) }
            }
        }
        return out
    }

    /// Without upper case and accents, so "pokemon" finds "Pokémon".
    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The items that fit the query, best first; equal ones by the length of their names, then in the
    /// list's order. `boost` is empty or holds a bonus below 1000 for each item, so how often something is
    /// used decides only among those that fit equally well.
    public func rank(_ query: String, boost: [Int] = [], anyWordOrder: Bool = Fuzzy.anyWordOrder) -> [Int] {
        rank(query, anyWordOrder: anyWordOrder) { boost.isEmpty ? 0 : boost[$0] }
    }

    /// Same as `rank(_:boost:anyWordOrder:)` with a caller-supplied bonus closure, avoiding a separate
    /// boost array when bonuses derive from another table.
    func rank(_ query: String, anyWordOrder: Bool = Fuzzy.anyWordOrder, boostFor: (Int) -> Int) -> [Int] {
        let q = Array(Self.folded(query.trimmingCharacters(in: .whitespaces)).utf8)
        guard !q.isEmpty, count > 0 else { return [] }
        let words = anyWordOrder ? q.split(separator: 0x20).map(Array.init) : []
        let required = Fuzzy.requiredBytes(q)
        // One sortable word per hit: inverted score, then length, then position in the list.
        var keys: [UInt64] = []
        data.withUnsafeBytes { raw in
            let base = raw.baseAddress!
            let allBytes = UnsafeBufferPointer(start: (base + bytesOffset).assumingMemoryBound(to: UInt8.self), count: bytesCount)
            let beginsBase = (base + beginsOffset).assumingMemoryBound(to: UInt8.self)
            q.withUnsafeBufferPointer { q in
                for i in 0..<count {
                    let mask = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: masksOffset + i * 8, as: UInt64.self))
                    guard mask & required == required else { continue }
                    let e0 = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: edgesOffset + (2 * i) * 4, as: UInt32.self)))
                    let e1 = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: edgesOffset + (2 * i + 1) * 4, as: UInt32.self)))
                    let e2 = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: edgesOffset + (2 * i + 2) * 4, as: UInt32.self)))
                    let shown = Text(allBytes, beginsBase, e0..<e1)
                    let hidden = Text(allBytes, beginsBase, e1..<e2)
                    guard var score = Self.score(q, words, shown, hidden) else { continue }
                    let bonus = boostFor(i)
                    if bonus != 0 { score += min(bonus, 990) }
                    let len = UInt64(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: lengthsOffset + i * 4, as: UInt32.self)))
                    keys.append(UInt64(0xFFFF - score) << 44 | len << 24 | UInt64(i))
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
        let beginsBase: UnsafePointer<UInt8>
        let baseIndex: Int

        @inline(__always)
        init(_ bytes: UnsafeBufferPointer<UInt8>, _ beginsBase: UnsafePointer<UInt8>, _ range: Range<Int>) {
            self.bytes = UnsafeBufferPointer(rebasing: bytes[range])
            self.beginsBase = beginsBase
            self.baseIndex = range.lowerBound
        }

        @inline(__always)
        private func begins(_ i: Int) -> Bool {
            let g = baseIndex + i
            return (beginsBase[g >> 3] & (1 << (g & 7))) != 0
        }

        /// The best place the text is at. A typed space also stands for : - _ . or /
        @inline(__always)
        func place(of q: UnsafeBufferPointer<UInt8>) -> Place? {
            var found: Place?
            var i = 0
            while i <= bytes.count - q.count {
                if isAt(i, q) {
                    if i == 0 { return .beginning }
                    if begins(i) { return .word }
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
                if begins(i), isAt(i, q) { return true }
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
            for i in 0..<n where begins(i) { words |= 1 << UInt64(i) }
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
