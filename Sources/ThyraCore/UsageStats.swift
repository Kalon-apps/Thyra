import Foundation

/// How often and how recently each result was launched, as an exponentially decaying score:
/// every launch adds 1 and the total halves every `halfLife`, so frequent and recent both count.
public struct UsageStats: Codable, Equatable, Sendable {
    public struct Record: Codable, Equatable, Sendable {
        public var score: Double
        public var last: Date
    }

    public private(set) var records: [String: Record] = [:]
    /// How many times each result was launched, in all. These do not decay and are not pruned.
    public private(set) var counts: [String: Int] = [:]
    public static let halfLife: TimeInterval = 3 * 24 * 3600

    public init() {}

    private enum CodingKeys: String, CodingKey { case records, counts }

    /// A file from before the counts has none.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        records = try c.decodeIfPresent([String: Record].self, forKey: .records) ?? [:]
        counts = try c.decodeIfPresent([String: Int].self, forKey: .counts) ?? [:]
    }

    public mutating func record(_ key: String, at date: Date = Date()) {
        records[key] = Record(score: value(key, at: date) + 1, last: date)
        counts[key, default: 0] += 1
    }

    /// How many times it was launched since the counts began; 0 for never.
    public func count(_ key: String) -> Int { counts[key] ?? 0 }

    /// The decayed score now; 0 for never launched.
    public func value(_ key: String, at date: Date = Date()) -> Double {
        guard let r = records[key] else { return 0 }
        return r.score * pow(0.5, max(0, date.timeIntervalSince(r.last)) / Self.halfLife)
    }

    /// Bonus added to a fuzzy match score. It is below the 1000 gap between match tiers, so usage
    /// reorders results within a tier (and lifts heavy-use fuzzy matches) without burying exact prefixes.
    public func boost(_ key: String, at date: Date = Date()) -> Int {
        let v = value(key, at: date)
        return Int(900 * v / (v + 2))
    }

    /// Items with real usage first, most used first; the rest keep their order.
    public func sorted<T>(_ items: [T], at date: Date = Date(), key: (T) -> String) -> [T] {
        let scored = items.enumerated().map { (item: $1, v: value(key($1), at: date), i: $0) }
        return scored.sorted { a, b in
            let ua = a.v >= Self.threshold, ub = b.v >= Self.threshold
            if ua != ub { return ua }
            if ua && a.v != b.v { return a.v > b.v }
            return a.i < b.i
        }.map(\.item)
    }

    /// Below this a record has decayed to irrelevance (one launch, about 13 days ago).
    static let threshold = 0.05

    /// Drops records that have decayed away, so the file doesn't grow forever.
    public mutating func prune(at date: Date = Date()) {
        records = records.filter { value($0.key, at: date) >= Self.threshold }
    }

    // MARK: Persistence

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(self).write(to: url, options: [.atomic])
    }

    public static func load(from url: URL) throws -> UsageStats {
        guard FileManager.default.fileExists(atPath: url.path) else { return UsageStats() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(UsageStats.self, from: Data(contentsOf: url))
    }

    /// `$XDG_DATA_HOME/thyra/usage.json`, next to the clipboard history.
    public static var storeURL: URL {
        ClipboardHistory.storeURL.deletingLastPathComponent().appendingPathComponent("usage.json")
    }
}
