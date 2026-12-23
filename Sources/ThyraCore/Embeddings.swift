import Foundation

/// Semantic search over short texts with an embedding model behind an OpenAI-compatible server
/// (POST <url>/embeddings): the texts to embed, the request and its reply, the kept vectors and the ranking.
public enum Embeddings {
    /// EmbeddingGemma wants a task written before each text; other models get the plain text.
    static func isGemma(_ model: String) -> Bool { model.lowercased().contains("embeddinggemma") }

    /// The text embedded for what the user typed.
    public static func query(_ text: String, model: String) -> String {
        isGemma(model) ? "task: search result | query: " + text : text
    }

    /// The text embedded for an app: its name, its category and the document kinds it opens, from its
    /// Info.plist (LSApplicationCategoryType, CFBundleDocumentTypes). The name alone tells a model little.
    public static func appDocument(name: String, info: [String: Any], model: String) -> String {
        var category = (info["LSApplicationCategoryType"] as? String ?? "")
            .replacingOccurrences(of: "public.app-category.", with: "").replacingOccurrences(of: "-", with: " ")
        if category.contains(".") { category = "" } // not one of Apple's categories
        var kinds: [String] = []
        for type in info["CFBundleDocumentTypes"] as? [[String: Any]] ?? [] {
            guard kinds.count < 6, let kind = type["CFBundleTypeName"] as? String, !kind.isEmpty, !kinds.contains(kind) else { continue }
            kinds.append(kind)
        }
        var text = name + (category.isEmpty ? " is an app for macOS" : " is a \(category) app for macOS")
        if !kinds.isEmpty { text += ". It opens: " + kinds.joined(separator: ", ") }
        return isGemma(model) ? "title: \(name) | text: \(text)" : text
    }

    /// The text embedded for a command: its id as words, "screenshot:ocr" as "screenshot ocr", then what it
    /// does from CommandDescriptions, so "keep awake" finds macos:caffeinate.
    public static func commandDocument(id: String, model: String, description: String? = nil) -> String {
        let words = id.replacingOccurrences(of: ":", with: " ").replacingOccurrences(of: "_", with: " ")
        guard let about = description ?? CommandDescriptions.all[id], !about.isEmpty else {
            return isGemma(model) ? "title: none | text: " + words : words
        }
        return isGemma(model) ? "title: \(words) | text: \(about)" : words + ": " + about
    }

    /// POST <base>/embeddings for these texts; nil when `base` is no http(s) address. `dimensions` above 0
    /// asks for vectors cut to that length (Matryoshka models), and `base64` for vectors as base64 floats,
    /// which a server writes and this reads much faster than JSON numbers when there are many.
    public static func request(base: String, model: String, input: [String], apiKey: String,
                               dimensions: Int = 0, base64: Bool = false) -> URLRequest? {
        var base = base.trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        var json: [String: Any] = ["model": model, "input": input]
        if dimensions > 0 { json["dimensions"] = dimensions }
        if base64 { json["encoding_format"] = "base64" }
        guard let url = URL(string: base + "/embeddings"), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let body = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.httpBody = body
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { r.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization") }
        return r
    }

    private struct Reply: Decodable {
        struct Item: Decodable {
            let index: Int?
            let embedding: [Float]

            enum Keys: String, CodingKey { case index, embedding }

            /// The vector is a list of numbers, or base64 of 32-bit little-endian floats.
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                index = try c.decodeIfPresent(Int.self, forKey: .index)
                if let text = try? c.decode(String.self, forKey: .embedding) {
                    guard let data = Data(base64Encoded: text), data.count % 4 == 0 else {
                        throw DecodingError.dataCorruptedError(forKey: .embedding, in: c, debugDescription: "not base64 floats")
                    }
                    embedding = Embeddings.floats(data)
                } else {
                    embedding = try c.decode([Float].self, forKey: .embedding)
                }
            }
        }
        let data: [Item]
    }

    /// 32-bit little-endian floats as numbers.
    static func floats(_ data: Data) -> [Float] {
        data.withUnsafeBytes { raw in
            (0..<data.count / 4).map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
        }
    }

    /// The vectors of a reply, in the order of the request's texts, each of length 1. Throws when the
    /// reply is not `count` vectors of one size. With `dimensions` above 0 each vector is cut to that many
    /// numbers, for a server that does not cut them itself, and a shorter one is an error.
    public static func vectors(from reply: Data, count: Int, dimensions: Int = 0) throws -> [[Float]] {
        guard let items = try? JSONDecoder().decode(Reply.self, from: reply).data else {
            throw ConfigError("the embeddings server sent no vectors: " + String(decoding: reply.prefix(200), as: UTF8.self))
        }
        let sorted = items.enumerated().sorted { ($0.element.index ?? $0.offset) < ($1.element.index ?? $1.offset) }.map(\.element.embedding)
        guard sorted.count == count, let size = sorted.first?.count, size > 0, sorted.allSatisfy({ $0.count == size }) else {
            throw ConfigError("the embeddings server sent \(sorted.count) vectors for \(count) texts")
        }
        guard dimensions > 0, size != dimensions else { return sorted.map(normalized) }
        guard size > dimensions else {
            throw ConfigError("the embeddings server sent vectors of \(size) numbers; \(dimensions) were asked for")
        }
        return sorted.map { normalized(Array($0.prefix(dimensions))) }
    }

    static func normalized(_ v: [Float]) -> [Float] {
        let length = v.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? v.map { $0 / length } : v
    }

    /// The keys that stand out for a query, best first, `limit` at most. Each group (apps, commands) is
    /// judged alone, because the similarities of differently written texts are on different scales: a
    /// key counts when its similarity is `threshold` standard deviations or more above the group's
    /// mean. Unrelated text is then close to every key and none stands out. Vectors have length 1.
    public static func rank(_ query: [Float], groups: [[(key: String, vector: [Float])]], threshold: Double, limit: Int) -> [String] {
        var out: [(key: String, z: Double)] = []
        for group in groups where group.count >= 4 {
            let scores = group.map { entry -> Double in
                guard entry.vector.count == query.count else { return 0 }
                var s: Float = 0
                for i in query.indices { s += query[i] * entry.vector[i] }
                return Double(s)
            }
            let mean = scores.reduce(0, +) / Double(scores.count)
            let deviation = (scores.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(scores.count)).squareRoot()
            guard deviation > 0 else { continue }
            for (i, s) in scores.enumerated() where (s - mean) / deviation >= threshold {
                out.append((group[i].key, (s - mean) / deviation))
            }
        }
        return out.sorted { $0.z > $1.z }.prefix(max(0, limit)).map(\.key)
    }
}

/// The vectors kept on disk, by the text they are for, so only new apps and commands are embedded.
public struct EmbeddingStore: Equatable, Sendable {
    public var model: String
    public var vectors: [String: [Float]]

    public init(model: String = "", vectors: [String: [Float]] = [:]) {
        self.model = model
        self.vectors = vectors
    }

    public static let storeURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/dev.thyra.Thyra/embeddings.json")

    private struct File: Codable {
        let model: String
        /// 32-bit floats, little-endian, base64.
        let vectors: [String: String]
    }

    /// Drops the vectors of texts no longer listed.
    public mutating func prune(keeping texts: Set<String>) {
        vectors = vectors.filter { texts.contains($0.key) }
    }

    public static func load(from url: URL) throws -> EmbeddingStore {
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        var store = EmbeddingStore(model: file.model)
        for (text, encoded) in file.vectors {
            guard let data = Data(base64Encoded: encoded), data.count % 4 == 0, !data.isEmpty else { continue }
            store.vectors[text] = Embeddings.floats(data)
        }
        return store
    }

    public func save(to url: URL) throws {
        let encoded = vectors.mapValues { v -> String in
            var data = Data(capacity: v.count * 4)
            for x in v { withUnsafeBytes(of: x.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
            return data.base64EncodedString()
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(File(model: model, vectors: encoded)).write(to: url, options: .atomic)
    }
}
