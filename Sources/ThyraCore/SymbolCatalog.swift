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

    /// Every assigned, printable scalar that has a name, kept as bytes: "<name> <hex>\n" for each, in order.
    private struct NamedTable: Sendable {
        var haystack: [UInt8] = []
        var starts: [Int32] = []
        var nameEnds: [Int32] = []
        var scalars: [UInt32] = []

        func entry(_ i: Int) -> Entry {
            let scalar = Unicode.Scalar(scalars[i])!
            let name = String(decoding: haystack[Int(starts[i])..<Int(nameEnds[i])], as: UTF8.self)
            return Entry(glyph: String(Character(scalar)), name: name, codePoints: SymbolCatalog.codeText(scalars[i]))
        }

        func index(of value: UInt32) -> Int? {
            var low = 0, high = scalars.count
            while low < high {
                let mid = (low + high) / 2
                if scalars[mid] < value { low = mid + 1 } else { high = mid }
            }
            return low < scalars.count && scalars[low] == value ? low : nil
        }
    }

    private static let emoji = SymbolData.emoji.split(separator: "\n").map(IndexedEntry.init)
    private static let common = SymbolData.common.split(separator: "\n").map(IndexedEntry.init)
    /// Made once, when first used.
    private static let named: NamedTable = {
        let skipped: Set<Unicode.GeneralCategory> = [.control, .surrogate, .privateUse, .unassigned, .format,
                                                     .lineSeparator, .paragraphSeparator]
        let curated = Set(common.compactMap { $0.entry.glyph.unicodeScalars.count == 1 ? $0.entry.glyph.unicodeScalars.first!.value : nil })
        var table = NamedTable()
        table.haystack.reserveCapacity(6_000_000)
        for value in UInt32(0x20)...0x10FFFF where !curated.contains(value) {
            guard let scalar = Unicode.Scalar(value) else { continue }
            let properties = scalar.properties
            guard !skipped.contains(properties.generalCategory), let name = properties.name else { continue }
            table.starts.append(Int32(table.haystack.count))
            // Unicode character names use ASCII letters, digits, and separators.
            var separator = false
            for byte in name.utf8 {
                switch byte {
                case 65...90, 97...122, 48...57:
                    if separator { table.haystack.append(32) }
                    table.haystack.append(byte >= 65 ? byte | 32 : byte)
                    separator = false
                default:
                    separator = table.haystack.count > Int(table.starts.last!)
                }
            }
            table.nameEnds.append(Int32(table.haystack.count))
            table.haystack.append(32)
            table.haystack.append(contentsOf: String(value, radix: 16).utf8)
            table.haystack.append(10)
            table.scalars.append(value)
        }
        return table
    }()

    private let ordered: [IndexedEntry]
    /// The search text of every entry of ordered, each ended by a newline, for one fast scan per term.
    private let haystack: [UInt8]
    private let starts: [Int32]
    private let named: NamedTable?
    private let byGlyph: [String: Int]
    private let preferredNames: [String: String]

    private var count: Int { ordered.count + (named?.scalars.count ?? 0) }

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
        var found: [Int]?
        for term in terms {
            let needle = Array(term.utf8)
            if let candidates = found {
                found = haystack.withUnsafeBytes { hay in
                    needle.withUnsafeBytes { pin in
                        candidates.filter { index in
                            let start = Int(starts[index])
                            let end = index + 1 < starts.count ? Int(starts[index + 1]) : hay.count
                            return memmem(hay.baseAddress! + start, end - start, pin.baseAddress!, pin.count) != nil
                        }
                    }
                }
                if found!.isEmpty { break }
                continue
            }
            var hits: [Int] = []
            haystack.withUnsafeBytes { hay in
                needle.withUnsafeBytes { pin in
                    var row = 0
                    var at = 0
                    while let offset = ByteSearch.first(pin, in: hay, from: at) {
                        var low = row, high = starts.count - 1
                        if low == high || Int(starts[low + 1]) > offset { high = low }
                        while low < high {
                            let mid = (low + high + 1) / 2
                            if Int(starts[mid]) <= offset { low = mid } else { high = mid - 1 }
                        }
                        hits.append(low)
                        row = low + 1
                        at = low + 1 < starts.count ? Int(starts[low + 1]) : hay.count
                    }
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
        if let named { found += Self.matches(terms, named.haystack, named.starts).map { $0 + ordered.count } }
        var exact: [Int32] = []
        var matching: [Int32] = []
        for index in found where index != glyph {
            let isExact: Bool
            if index < ordered.count {
                let item = ordered[index]
                isExact = item.name == phrase || preferredNames[item.entry.glyph] == phrase
            } else {
                let table = named!, i = index - ordered.count
                let start = Int(table.starts[i]), end = Int(table.nameEnds[i])
                isExact = end - start == phraseBytes.count && table.haystack[start..<end].elementsEqual(phraseBytes)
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
