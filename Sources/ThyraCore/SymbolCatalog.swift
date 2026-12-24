import Foundation

public enum SymbolSkinTone: String, CaseIterable, Sendable {
    case none = ""
    case light
    case mediumLight = "medium-light"
    case medium
    case mediumDark = "medium-dark"
    case dark

    fileprivate var scalar: UInt32? {
        switch self {
        case .none: return nil
        case .light: return 0x1F3FB
        case .mediumLight: return 0x1F3FC
        case .medium: return 0x1F3FD
        case .mediumDark: return 0x1F3FE
        case .dark: return 0x1F3FF
        }
    }
}

extension SymbolData {
    /// Expand the regular five-tone families emitted by generate-symbols.py in picker order.
    static let emoji: String = {
        var rows: [String] = []
        for line in emojiPatterns.split(separator: "\n") {
            guard line.contains("{code}") else { rows.append(String(line)); continue }
            let fields = line.split(separator: "\t")
            let keywords = fields.count > 2 ? fields[2].components(separatedBy: " | ") : []
            for tone in SymbolSkinTone.allCases {
                guard let scalar = tone.scalar else { continue }
                let label = tone.rawValue + " skin tone"
                let codes = fields[0].replacingOccurrences(of: "{code}", with: String(scalar, radix: 16, uppercase: true))
                let name = fields[1].replacingOccurrences(of: "{tone}", with: label)
                rows.append([codes, name, (keywords + [label]).sorted().joined(separator: " | ")].joined(separator: "\t"))
            }
        }
        return rows.joined(separator: "\n")
    }()
}

public struct SymbolPickerSettings {
    public let cellSize: Int
    public let skinTone: SymbolSkinTone
    public let emojiPlaceholder: String
    public let unicodePlaceholder: String

    public init(_ settings: ExtensionSettings) throws {
        emojiPlaceholder = try settings.string("emoji_placeholder")
        unicodePlaceholder = try settings.string("unicode_placeholder")
        cellSize = try settings.int("cell_size")
        guard cellSize > 0 else { throw ConfigError("extensions.symbols.cell_size must be positive") }
        let tone = try settings.string("skin_tone")
        guard let skinTone = SymbolSkinTone(rawValue: tone) else {
            throw ConfigError("extensions.symbols.skin_tone must be empty, light, medium-light, medium, medium-dark or dark")
        }
        self.skinTone = skinTone
    }
}

/// Which characters a catalog holds: the emoji, or every named Unicode character.
public enum SymbolKind: String, CaseIterable, Sendable {
    case emoji
    case unicode
}

/// The Unicode emoji catalog, or the named Unicode characters with common ones first, in picker order.
public struct SymbolCatalog: Sendable {
    public struct Entry: Equatable, Sendable {
        public let glyph: String
        public let name: String
        public let codePoints: String
    }

    /// What a search found: entries made only when read, so a list of every character costs little.
    public struct Results: RandomAccessCollection, Equatable, Sendable {
        let catalog: SymbolCatalog
        let indices_: [Int32]?
        // The empty query puts up to 64 recently used glyphs first. Keep the
        // permutation as that prefix and the holes it left in the original list.
        private let recent: [Int]
        private let skipped: [Int]

        fileprivate init(catalog: SymbolCatalog, indices_: [Int32]?, recent: [Int] = []) {
            self.catalog = catalog
            self.indices_ = indices_
            self.recent = recent
            self.skipped = recent.isEmpty ? [] : Set(recent).sorted()
        }

        public var startIndex: Int { 0 }
        public var endIndex: Int { indices_?.count ?? (catalog.count + recent.count - skipped.count) }
        public subscript(position: Int) -> Entry { catalog.entry(row(position)) }

        private func row(_ position: Int) -> Int {
            if let indices_ { return Int(indices_[position]) }
            if position < recent.count { return recent[position] }
            var i = position - recent.count
            for hole in skipped {
                if hole > i { break }
                i += 1
            }
            return i
        }

        public static func == (a: Results, b: Results) -> Bool {
            guard a.count == b.count else { return false }
            if let x = a.indices_, let y = b.indices_ { return x == y }
            if a.indices_ == nil && b.indices_ == nil && a.recent == b.recent { return true }
            return a.indices.allSatisfy { a.row($0) == b.row($0) }
        }
    }

    private struct IndexedEntry: Sendable {
        let entry: Entry
        let name: String
        let searchText: String
        let tones: Set<UInt32>
        let base: String

        init(_ line: Substring) {
            let parts = line.split(separator: "\t")
            let codes = parts[0].split(separator: " ")
            let scalars = codes.map { UnicodeScalar(UInt32($0, radix: 16)!)! }
            let glyph = String(String.UnicodeScalarView(scalars))
            entry = Entry(glyph: glyph, name: String(parts[1]),
                          codePoints: codes.map { "U+" + $0 }.joined(separator: " "))
            name = SymbolCatalog.words(entry.name).joined(separator: " ")
            let keywords = parts.count > 2 ? SymbolCatalog.words(String(parts[2])).joined(separator: " ") : ""
            searchText = name + " " + keywords + " " + codes.joined(separator: " ").lowercased()
            tones = Set(scalars.lazy.map(\.value).filter { (0x1F3FB...0x1F3FF).contains($0) })
            base = String(String.UnicodeScalarView(scalars.filter { $0.value != 0xFE0F && !(0x1F3FB...0x1F3FF).contains($0.value) }))
        }

        var isToneVariant: Bool { !tones.isEmpty && !base.isEmpty }
    }

    /// Every assigned, printable scalar that has a name, kept as flat bytes:
    /// header (24 B) + starts (N×Int32) + nameEnds (N×Int32) + scalars (N×UInt32) + haystack ("<name> <hex>\n").
    /// Cached on disk and mapped read-only so the table takes no dirty memory even while in use.
    struct NamedTable: Sendable {
        private static let magic: UInt64 = 0x5448_5952_554E_4931 // "THYRUNI1"
        static let headerSize = 24

        let data: Data
        let count: Int
        let startsOffset: Int
        let nameEndsOffset: Int
        let scalarsOffset: Int
        let haystackOffset: Int
        let haystackCount: Int

        init?(mapped data: Data, curatedHash: UInt64) {
            guard data.count >= Self.headerSize else { return nil }
            let header = data.withUnsafeBytes { raw -> (UInt64, UInt32, UInt32, UInt64) in
                (
                    UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self)),
                    UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self)),
                    UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 12, as: UInt32.self)),
                    UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 16, as: UInt64.self)),
                )
            }
            guard header.0 == Self.magic, header.3 == curatedHash else { return nil }
            let n = Int(header.1), h = Int(header.2)
            guard n >= 0, h >= 0, !(n > 0 && h == 0) else { return nil }
            let (tableBytes, overflow1) = n.multipliedReportingOverflow(by: 12)
            let (headerAndTable, overflow2) = Self.headerSize.addingReportingOverflow(tableBytes)
            let (expected, overflow3) = headerAndTable.addingReportingOverflow(h)
            guard !overflow1, !overflow2, !overflow3, data.count == expected else { return nil }

            let startsOff = Self.headerSize
            let nameEndsOff = Self.headerSize + n * 4
            let scalarsOff = Self.headerSize + n * 8
            let valid = data.withUnsafeBytes { raw -> Bool in
                var prevEnd = 0
                var prevScalar: UInt32 = 0
                for i in 0..<n {
                    let s = Int(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: startsOff + i * 4, as: Int32.self)))
                    let e = Int(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: nameEndsOff + i * 4, as: Int32.self)))
                    let sc = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: scalarsOff + i * 4, as: UInt32.self))
                    if s < prevEnd || e < s || e > h { return false }
                    if Unicode.Scalar(sc) == nil { return false }
                    if i > 0 && sc <= prevScalar { return false }
                    prevEnd = e
                    prevScalar = sc
                }
                return true
            }
            guard valid else { return nil }

            self.data = data
            self.count = n
            self.startsOffset = startsOff
            self.nameEndsOffset = nameEndsOff
            self.scalarsOffset = scalarsOff
            self.haystackOffset = Self.headerSize + n * 12
            self.haystackCount = h
        }

        @inline(__always)
        func start(_ i: Int) -> Int {
            data.withUnsafeBytes { Int(Int32(littleEndian: $0.loadUnaligned(fromByteOffset: startsOffset + i * 4, as: Int32.self))) }
        }

        @inline(__always)
        func nameEnd(_ i: Int) -> Int {
            data.withUnsafeBytes { Int(Int32(littleEndian: $0.loadUnaligned(fromByteOffset: nameEndsOffset + i * 4, as: Int32.self))) }
        }

        @inline(__always)
        func scalar(_ i: Int) -> UInt32 {
            data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: scalarsOffset + i * 4, as: UInt32.self)) }
        }

        func entry(_ i: Int) -> Entry {
            let value = scalar(i)
            let s = Unicode.Scalar(value)!
            let from = haystackOffset + start(i), to = haystackOffset + nameEnd(i)
            let name = data.withUnsafeBytes { raw in
                String(decoding: UnsafeRawBufferPointer(rebasing: raw[from..<to]), as: UTF8.self)
            }
            return Entry(glyph: String(Character(s)), name: name, codePoints: SymbolCatalog.codeText(value))
        }

        func index(of value: UInt32) -> Int? {
            data.withUnsafeBytes { raw in
                var low = 0, high = count
                while low < high {
                    let mid = (low + high) / 2
                    let midVal = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: scalarsOffset + mid * 4, as: UInt32.self))
                    if midVal < value { low = mid + 1 } else { high = mid }
                }
                guard low < count else { return nil }
                let found = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: scalarsOffset + low * 4, as: UInt32.self))
                return found == value ? low : nil
            }
        }

        func isExactName(_ i: Int, phrase: [UInt8]) -> Bool {
            data.withUnsafeBytes { raw in
                let s = Int(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: startsOffset + i * 4, as: Int32.self)))
                let e = Int(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: nameEndsOffset + i * 4, as: Int32.self)))
                guard e - s == phrase.count else { return false }
                let slice = UnsafeRawBufferPointer(rebasing: raw[(haystackOffset + s)..<(haystackOffset + e)])
                return slice.elementsEqual(phrase)
            }
        }

        func withHaystackAndStarts<R>(_ body: (UnsafeRawBufferPointer, Int, (Int) -> Int) -> R) -> R {
            data.withUnsafeBytes { raw in
                let hay = UnsafeRawBufferPointer(rebasing: raw[haystackOffset..<(haystackOffset + haystackCount)])
                let base = startsOffset
                return body(hay, count) { i in
                    Int(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: base + i * 4, as: Int32.self)))
                }
            }
        }

        static func curatedHash() -> UInt64 {
            var h: UInt64 = 14_695_981_039_346_656_037
            for b in SymbolData.common.utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
            return h
        }

        /// Extracts the single-scalar curated code points directly from SymbolData.common
        /// without materializing the static IndexedEntry array.
        static func curatedScalars() -> Set<UInt32> {
            var out = Set<UInt32>()
            out.reserveCapacity(768)
            for line in SymbolData.common.split(separator: "\n") {
                let codes = line.prefix { $0 != "\t" }
                if !codes.contains(" "), let value = UInt32(codes, radix: 16) {
                    out.insert(value)
                }
            }
            return out
        }

        static func cacheURL() -> URL {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("thyra", isDirectory: true)
            let os = ProcessInfo.processInfo.operatingSystemVersionString
                .map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
            return base.appendingPathComponent("unicode-named-v1-\(String(os)).bin")
        }

        /// Fast startup check: reads only the 24-byte header and file size without mapping the table.
        static func hasValidHeader(at url: URL, curatedHash: UInt64) -> Bool {
            let fd = open(url.path, O_RDONLY)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            var st = stat()
            guard fstat(fd, &st) == 0, st.st_size >= Self.headerSize else { return false }
            var buf = [UInt8](repeating: 0, count: Self.headerSize)
            guard read(fd, &buf, Self.headerSize) == Self.headerSize else { return false }
            return buf.withUnsafeBytes { raw in
                let m = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self))
                let n = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self)))
                let h = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 12, as: UInt32.self)))
                let ch = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 16, as: UInt64.self))
                guard m == Self.magic, ch == curatedHash, !(n > 0 && h == 0) else { return false }
                let (tb, o1) = n.multipliedReportingOverflow(by: 12)
                let (ht, o2) = Self.headerSize.addingReportingOverflow(tb)
                let (expected, o3) = ht.addingReportingOverflow(h)
                return !o1 && !o2 && !o3 && Int64(expected) == st.st_size
            }
        }

        /// Builds and writes the cache file if missing or header-mismatched, without retaining any table in memory.
        static func ensureCache(at url: URL = cacheURL()) {
            let hash = curatedHash()
            guard !hasValidHeader(at: url, curatedHash: hash) else { return }
            autoreleasepool {
                let built = buildData(curated: curatedScalars(), curatedHash: hash)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? built.write(to: url, options: .atomic)
            }
        }

        static func loadOrBuild(at url: URL = cacheURL()) -> NamedTable {
            let hash = curatedHash()
            if let mapped = try? Data(contentsOf: url, options: .mappedIfSafe),
               let table = NamedTable(mapped: mapped, curatedHash: hash) {
                return table
            }
            let built = buildData(curated: curatedScalars(), curatedHash: hash)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try built.write(to: url, options: .atomic)
                if let mapped = try? Data(contentsOf: url, options: .mappedIfSafe),
                   let table = NamedTable(mapped: mapped, curatedHash: hash) {
                    return table
                }
            } catch { }
            return NamedTable(mapped: built, curatedHash: hash)!
        }

        static func buildData(curated: Set<UInt32>, curatedHash: UInt64) -> Data {
            var haystack: [UInt8] = []
            haystack.reserveCapacity(6_000_000)
            var starts: [Int32] = []
            starts.reserveCapacity(160_000)
            var nameEnds: [Int32] = []
            nameEnds.reserveCapacity(160_000)
            var scalars: [UInt32] = []
            scalars.reserveCapacity(160_000)
            let hexDigits: [UInt8] = [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 97, 98, 99, 100, 101, 102]
            var hexBuf: [UInt8] = [0, 0, 0, 0, 0, 0]

            for value in UInt32(0x20)...0x10FFFF {
                guard let scalar = Unicode.Scalar(value) else { continue }
                let properties = scalar.properties
                switch properties.generalCategory {
                case .control, .surrogate, .privateUse, .unassigned, .format, .lineSeparator, .paragraphSeparator:
                    continue
                default:
                    break
                }
                if curated.contains(value) { continue }
                guard let name = properties.name else { continue }
                let entryStart = haystack.count
                starts.append(Int32(entryStart))
                var separator = false
                for byte in name.utf8 {
                    switch byte {
                    case 65...90:
                        if separator { haystack.append(32) }
                        haystack.append(byte | 32)
                        separator = false
                    case 97...122, 48...57:
                        if separator { haystack.append(32) }
                        haystack.append(byte)
                        separator = false
                    default:
                        separator = haystack.count > entryStart
                    }
                }
                nameEnds.append(Int32(haystack.count))
                haystack.append(32)
                var v = value
                var len = 0
                repeat {
                    hexBuf[len] = hexDigits[Int(v & 0xF)]
                    v >>= 4
                    len += 1
                } while v != 0
                while len > 0 {
                    len -= 1
                    haystack.append(hexBuf[len])
                }
                haystack.append(10)
                scalars.append(value)
            }

            let n = scalars.count, h = haystack.count
            var out = Data(count: Self.headerSize + n * 12 + h)
            out.withUnsafeMutableBytes { raw in
                let base = raw.baseAddress!
                var m = Self.magic.littleEndian
                memcpy(base, &m, 8)
                var c = UInt32(n).littleEndian
                memcpy(base + 8, &c, 4)
                var hl = UInt32(h).littleEndian
                memcpy(base + 12, &hl, 4)
                var ch = curatedHash.littleEndian
                memcpy(base + 16, &ch, 8)
                _ = starts.withUnsafeBytes { memcpy(base + Self.headerSize, $0.baseAddress!, n * 4) }
                _ = nameEnds.withUnsafeBytes { memcpy(base + Self.headerSize + n * 4, $0.baseAddress!, n * 4) }
                _ = scalars.withUnsafeBytes { memcpy(base + Self.headerSize + n * 8, $0.baseAddress!, n * 4) }
                _ = haystack.withUnsafeBytes { memcpy(base + Self.headerSize + n * 12, $0.baseAddress!, h) }
            }
            return out
        }
    }

    /// Filename of the current build/OS Unicode named-character cache inside ~/Library/Caches/thyra.
    public static var currentNamedCacheFileName: String {
        NamedTable.cacheURL().lastPathComponent
    }

    /// True if the on-disk Unicode named-character cache file exists and its header matches this build/OS.
    public static var hasValidNamedCache: Bool {
        NamedTable.hasValidHeader(at: NamedTable.cacheURL(), curatedHash: NamedTable.curatedHash())
    }

    /// Ensures the on-disk Unicode named-character cache exists without keeping any catalog in memory.
    public static func ensureNamedCache() {
        NamedTable.ensureCache()
    }

    private static let emoji = SymbolData.emoji.split(separator: "\n").map(IndexedEntry.init)
    private static let common = SymbolData.common.split(separator: "\n").map(IndexedEntry.init)
    /// Made once, when first used, and mapped read-only from disk.
    private static let named: NamedTable = NamedTable.loadOrBuild()

    private let ordered: [IndexedEntry]
    /// The search text of every entry of ordered, each ended by a newline, for one fast scan per term.
    private let haystack: [UInt8]
    private let starts: [Int32]
    private let named: NamedTable?
    private let byGlyph: [String: Int]
    private let preferredNames: [String: String]

    private var count: Int { ordered.count + (named?.count ?? 0) }

    private func entry(_ index: Int) -> Entry {
        index < ordered.count ? ordered[index].entry : named!.entry(index - ordered.count)
    }

    public init(_ kind: SymbolKind = .emoji, skinTone: SymbolSkinTone = .none) {
        var ordered: [IndexedEntry] = []
        var preferredNames: [String: String] = [:]
        if kind == .unicode {
            ordered = Self.common
            named = Self.named
        } else {
            named = nil
            let variants = Self.emoji.filter(\.isToneVariant)
            let preferred = skinTone.scalar.map { tone in
                Dictionary(variants.filter { $0.tones == [tone] }.map { ($0.base, $0) },
                           uniquingKeysWith: { first, _ in first })
            } ?? [:]
            var promoted = Set<String>()
            var demoted: [IndexedEntry] = []
            for item in Self.emoji where !item.isToneVariant {
                if let variant = preferred[item.base], promoted.insert(variant.entry.glyph).inserted {
                    ordered.append(variant)
                    preferredNames[variant.entry.glyph] = item.name
                    demoted.append(item)
                } else {
                    ordered.append(item)
                }
            }
            ordered.append(contentsOf: demoted)
            ordered.append(contentsOf: variants.filter { !promoted.contains($0.entry.glyph) })
        }
        var seen = Set<String>()
        self.ordered = ordered.filter { seen.insert($0.entry.glyph).inserted }
        byGlyph = Dictionary(self.ordered.enumerated().map { ($1.entry.glyph, $0) }, uniquingKeysWith: { first, _ in first })
        self.preferredNames = preferredNames
        var bytes: [UInt8] = []
        var starts: [Int32] = []
        for item in self.ordered {
            starts.append(Int32(bytes.count))
            bytes.append(contentsOf: item.searchText.utf8)
            bytes.append(10)
        }
        haystack = bytes
        self.starts = starts
    }

    /// Indexes into starts of the texts in haystack that have every term.
    private static func matches(_ terms: [Substring], _ haystack: [UInt8], _ starts: [Int32]) -> [Int] {
        haystack.withUnsafeBytes { hay in
            matches(terms, hay: hay, rowCount: starts.count) { Int(starts[$0]) }
        }
    }

    private static func matches(_ terms: [Substring], hay: UnsafeRawBufferPointer, rowCount: Int, startOf: (Int) -> Int) -> [Int] {
        guard rowCount > 0 else { return [] }
        var found: [Int]?
        for term in terms {
            let needle = Array(term.utf8)
            if let candidates = found {
                found = needle.withUnsafeBytes { pin in
                    candidates.filter { index in
                        let start = startOf(index)
                        let end = index + 1 < rowCount ? startOf(index + 1) : hay.count
                        return memmem(hay.baseAddress! + start, end - start, pin.baseAddress!, pin.count) != nil
                    }
                }
                if found!.isEmpty { break }
                continue
            }
            var hits: [Int] = []
            needle.withUnsafeBytes { pin in
                var row = 0
                var at = 0
                while let offset = ByteSearch.first(pin, in: hay, from: at) {
                    var low = row, high = rowCount - 1
                    if low == high || startOf(low + 1) > offset { high = low }
                    while low < high {
                        let mid = (low + high + 1) / 2
                        if startOf(mid) <= offset { low = mid } else { high = mid - 1 }
                    }
                    hits.append(low)
                    row = low + 1
                    at = low + 1 < rowCount ? startOf(low + 1) : hay.count
                }
            }
            found = hits
            if hits.isEmpty { break }
        }
        return found ?? []
    }

    private func index(ofGlyph glyph: String) -> Int? {
        if let i = byGlyph[glyph] { return i }
        guard let named, glyph.unicodeScalars.count == 1, let i = named.index(of: glyph.unicodeScalars.first!.value) else { return nil }
        return ordered.count + i
    }

    public func search(_ query: String, recent: [String] = []) -> Results {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return Results(catalog: self, indices_: nil, recent: recent.compactMap(index(ofGlyph:)))
        }
        let glyph = index(ofGlyph: text) ?? Self.codePoint(text).flatMap { index(ofGlyph: String(Character($0))) }
        if let glyph, !text.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0)) }) {
            return Results(catalog: self, indices_: [Int32(glyph)])
        }
        var terms = Self.words(text)
        guard !terms.isEmpty else { return Results(catalog: self, indices_: glyph.map { [Int32($0)] } ?? []) }
        let phrase = terms.joined(separator: " ")
        let phraseBytes = Array(phrase.utf8)
        // Match the longest term first so "a circle" doesn't produce nearly
        // the entire table as candidates. Only exact names depend on term order.
        if terms.count > 1, let longest = terms.indices.max(by: { terms[$0].utf8.count < terms[$1].utf8.count }) {
            terms.swapAt(0, longest)
        }
        var found = Self.matches(terms, haystack, starts)
        if let named {
            let namedHits = named.withHaystackAndStarts { hay, count, startOf in
                Self.matches(terms, hay: hay, rowCount: count, startOf: startOf)
            }
            found += namedHits.map { $0 + ordered.count }
        }
        var exact: [Int32] = []
        var matching: [Int32] = []
        for index in found where index != glyph {
            let isExact: Bool
            if index < ordered.count {
                let item = ordered[index]
                isExact = item.name == phrase || preferredNames[item.entry.glyph] == phrase
            } else {
                isExact = named!.isExactName(index - ordered.count, phrase: phraseBytes)
            }
            if isExact {
                exact.append(Int32(index))
            } else {
                matching.append(Int32(index))
            }
        }
        return Results(catalog: self, indices_: (glyph.map { [Int32($0)] } ?? []) + exact + matching)
    }

    /// "U+2318", "u+2318" or "0x2318" as a scalar.
    static func codePoint(_ text: String) -> Unicode.Scalar? {
        let lower = text.lowercased()
        guard let prefix = ["u+", "0x"].first(where: lower.hasPrefix) else { return nil }
        return UInt32(lower.dropFirst(prefix.count), radix: 16).flatMap(Unicode.Scalar.init)
    }

    static func codeText(_ value: UInt32) -> String {
        let hex = String(value, radix: 16, uppercase: true)
        return "U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
    }

    public static func recording(_ glyph: String, in recent: [String]) -> [String] {
        [glyph] + recent.lazy.filter { $0 != glyph }.prefix(63)
    }

    private static func words(_ text: String) -> [Substring] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }
    }
}
