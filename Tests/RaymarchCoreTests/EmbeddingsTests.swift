import Foundation
import Testing
@testable import RaymarchCore

@Suite struct EmbeddingsTests {
    @Test func writesTextsForTheModel() {
        let info: [String: Any] = [
            "LSApplicationCategoryType": "public.app-category.video",
            "CFBundleDocumentTypes": [["CFBundleTypeName": "Movie"], ["CFBundleTypeName": "Movie"], ["CFBundleTypeName": "Project"], ["x": 1]],
        ]
        #expect(Embeddings.appDocument(name: "Cut", info: info, model: "embeddinggemma-2-bf16")
                == "title: Cut | text: Cut is a video app for macOS. It opens: Movie, Project")
        #expect(Embeddings.appDocument(name: "Cut", info: [:], model: "other") == "Cut is an app for macOS")
        #expect(Embeddings.appDocument(name: "Cut", info: ["LSApplicationCategoryType": "com.example.odd"], model: "other") == "Cut is an app for macOS")
        #expect(Embeddings.commandDocument(id: "words:no_such", model: "EmbeddingGemma") == "title: none | text: words no such")
        #expect(Embeddings.commandDocument(id: "no_such", model: "other") == "no such")
        #expect(Embeddings.commandDocument(id: "macos:caffeinate", model: "EmbeddingGemma")
                == "title: macos caffeinate | text: " + CommandDescriptions.all["macos:caffeinate"]!)
        #expect(Embeddings.commandDocument(id: "x", model: "other", description: "does y") == "x: does y")
        #expect(Embeddings.query("video editor", model: "embeddinggemma-2-bf16") == "task: search result | query: video editor")
        #expect(Embeddings.query("video editor", model: "other") == "video editor")
    }

    @Test func makesTheRequest() throws {
        let r = try #require(Embeddings.request(base: "http://127.0.0.1:8000/v1/", model: "m", input: ["a", "b"], apiKey: "k"))
        #expect(r.url?.absoluteString == "http://127.0.0.1:8000/v1/embeddings")
        #expect(r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        let sent = try #require(r.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(body["model"] as? String == "m")
        #expect(body["input"] as? [String] == ["a", "b"])
        let open = try #require(Embeddings.request(base: "http://localhost:1/v1", model: "m", input: [], apiKey: ""))
        #expect(open.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(Embeddings.request(base: "", model: "m", input: [], apiKey: "") == nil)
        #expect(Embeddings.request(base: "ftp://x/v1", model: "m", input: [], apiKey: "") == nil)
    }

    @Test func readsTheReplyInRequestOrder() throws {
        let reply = Data(#"{"object":"list","data":[{"index":1,"embedding":[0,2]},{"index":0,"embedding":[3,4]}]}"#.utf8)
        #expect(try Embeddings.vectors(from: reply, count: 2) == [[0.6, 0.8], [0, 1]])
        #expect(throws: ConfigError.self) { try Embeddings.vectors(from: reply, count: 3) }
        #expect(throws: ConfigError.self) { try Embeddings.vectors(from: Data(#"{"error":"no"}"#.utf8), count: 1) }
        #expect(throws: ConfigError.self) { try Embeddings.vectors(from: Data(#"{"data":[{"embedding":[1]},{"embedding":[1,2]}]}"#.utf8), count: 2) }
    }

    @Test func ranksWhatStandsOutInEachGroup() {
        func unit(_ x: Float, _ y: Float) -> [Float] { Embeddings.normalized([x, y]) }
        // Twelve keys far from the query and two near it; the commands are on a scale of their own.
        var apps: [(key: String, vector: [Float])] = (0..<12).map { ("app:far\($0)", unit(0, 1)) }
        apps.append(("app:near", unit(1, 0.1)))
        var commands: [(key: String, vector: [Float])] = (0..<12).map { ("command:far\($0)", unit(0.5, 1)) }
        commands.append(("command:near", unit(1, 0)))
        let q = unit(1, 0)
        #expect(Embeddings.rank(q, groups: [apps, commands], threshold: 3, limit: 4) == ["app:near", "command:near"])
        #expect(Embeddings.rank(q, groups: [apps, commands], threshold: 3, limit: 1).count == 1)
        #expect(Embeddings.rank(q, groups: [apps, commands], threshold: 9, limit: 4) == [])
        // Text that is as close to every key as to any other finds nothing.
        #expect(Embeddings.rank(unit(0, 1), groups: [Array(apps.prefix(12))], threshold: 3, limit: 4) == [])
        // A group too small to have an average is left out.
        #expect(Embeddings.rank(q, groups: [Array(apps.suffix(2))], threshold: 0, limit: 4) == [])
    }

    @Test func storeKeepsVectorsOnDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("raymarch-embeddings-\(UUID().uuidString)/e.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var store = EmbeddingStore(model: "m", vectors: ["a": [0.25, -1.5, 3], "b": [1], "gone": [2]])
        store.prune(keeping: ["a", "b"])
        try store.save(to: url)
        let back = try EmbeddingStore.load(from: url)
        #expect(back == EmbeddingStore(model: "m", vectors: ["a": [0.25, -1.5, 3], "b": [1]]))
        #expect(throws: (any Error).self) { try EmbeddingStore.load(from: url.appendingPathExtension("none")) }
    }

    @Test func asksForShortVectorsAsBase64() throws {
        let r = try #require(Embeddings.request(base: "http://127.0.0.1:8000/v1", model: "m", input: ["a"], apiKey: "", dimensions: 256, base64: true))
        let sent = try #require(r.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(body["dimensions"] as? Int == 256)
        #expect(body["encoding_format"] as? String == "base64")
        let plain = try #require(Embeddings.request(base: "http://127.0.0.1:8000/v1", model: "m", input: ["a"], apiKey: ""))
        let plainSent = try #require(plain.httpBody)
        let plainBody = try #require(try JSONSerialization.jsonObject(with: plainSent) as? [String: Any])
        #expect(plainBody["dimensions"] == nil && plainBody["encoding_format"] == nil)

        // [3, 4] and [0, 2] as 32-bit little-endian floats.
        func base64(_ v: [Float]) -> String { v.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString() }
        let reply = Data(#"{"data":[{"index":0,"embedding":"\#(base64([3, 4]))"},{"index":1,"embedding":"\#(base64([0, 2]))"}]}"#.utf8)
        #expect(try Embeddings.vectors(from: reply, count: 2) == [[0.6, 0.8], [0, 1]])
        // A server that does not cut the vectors: they are cut here, and made length 1 again.
        #expect(try Embeddings.vectors(from: reply, count: 2, dimensions: 1) == [[1], [0]])
        #expect(throws: ConfigError.self) { try Embeddings.vectors(from: reply, count: 2, dimensions: 3) }
        #expect(throws: ConfigError.self) { try Embeddings.vectors(from: Data(#"{"data":[{"embedding":"abc"}]}"#.utf8), count: 1) }
    }

    @Test func settingsHaveDefaults() throws {
        let s = try #require(Config.standard.extensions["semantic"])
        #expect(s.enabled == false)
        #expect(try s.string("url") == "http://127.0.0.1:8000/v1")
        #expect(try s.string("model") == "embeddinggemma-2-bf16")
        #expect(try s.string("api_key") == "")
        #expect(try s.int("limit") == 4)
        #expect(try s.double("threshold") == 3)
        #expect(try s.int("min_chars") == 3)
    }
}
