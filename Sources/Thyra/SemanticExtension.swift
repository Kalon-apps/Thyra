import AppKit
import ThyraCore

/// Finds apps and commands by what they are: "video editor" finds iMovie. A local embedding model
/// (an OpenAI-compatible server on this Mac, e.g. oMLX with EmbeddingGemma 2) gives a vector for each
/// app and command once, kept on disk, and one for the typed text; the closest ones that stand out are
/// listed after the apps and commands that match by name.
@MainActor
final class SemanticExtension: LauncherExtension {
    static let id = "semantic"
    private let host: ExtensionHost
    private var url = "", model = "", apiKey = ""
    private var limit = 4, minChars = 3
    private var threshold = 3.0

    private var store = EmbeddingStore()
    private var loaded = false
    /// The catalog keys, names and script descriptions the index was made for.
    private var synced: (keys: [String], names: [String], descriptions: [String: String]) = ([], [], [:])
    private var syncedGeneration = -2
    private var syncing: Task<Void, Never>?
    /// Apps and commands apart: Embeddings.rank judges each group alone.
    private var groups: [[(key: String, vector: [Float])]] = []
    /// Ranked keys per typed text, until the index changes.
    private var answers: [String: [String]] = [:]
    private var asking: (text: String, task: Task<Void, Never>)?
    /// The keys of the last answer, shown while the next one is on its way, so the rows do not flicker.
    private var last: [String] = []
    /// After a failed request the server is left alone until then.
    private var retryAt = Date.distantPast

    init(host: ExtensionHost) { self.host = host }

    func apply(_ s: ExtensionSettings) throws {
        let before = (url, model, apiKey)
        url = try s.string("url")
        model = try s.string("model")
        apiKey = try s.string("api_key")
        limit = max(0, try s.int("limit"))
        threshold = try s.double("threshold")
        minChars = max(1, try s.int("min_chars"))
        guard Embeddings.request(base: url, model: model, input: [], apiKey: apiKey) != nil else {
            throw ConfigError("'extensions.semantic.url' must be an http address")
        }
        answers = [:]
        if before != (url, model, apiKey) { reset() }
    }

    func disable() { reset() }
    func panelDidClose() { last = [] }

    private func reset() {
        syncing?.cancel()
        syncing = nil
        asking?.task.cancel()
        asking = nil
        synced = ([], [], [:])
        syncedGeneration = -2
        store = EmbeddingStore()
        loaded = false
        groups = []
        answers = [:]
        last = []
        retryAt = .distantPast
    }

    func everything() -> [PanelItem] { [.hint("Type what an app does, such as video editor")] }

    func trail(for query: String) -> [PanelItem] {
        guard limit > 0, !host.warming() else { return [] }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard text.count >= minChars else { return [] }
        if syncing == nil, Date() >= retryAt {
            let gen = host.catalogGeneration()
            if gen < 0 || gen != syncedGeneration {
                let catalog = host.catalog()
                if catalog != synced {
                    sync(catalog.keys, catalog.names, catalog.descriptions, generation: gen)
                } else {
                    syncedGeneration = gen
                }
            }
        }
        guard !groups.isEmpty else { return [] }
        if let ranked = answers[text] { last = ranked } else { ask(text) }
        return host.catalogRows(last, limit)
    }

    // MARK: Index

    /// Embeds the apps and commands that have no vector yet, then makes the index.
    private func sync(_ keys: [String], _ names: [String], _ descriptions: [String: String], generation: Int) {
        let model = model
        syncing = Task { [weak self] in
            let kept = await Task.detached(priority: .utility) { try? EmbeddingStore.load(from: EmbeddingStore.storeURL) }.value
            let texts = await Task.detached(priority: .userInitiated) {
                zip(keys, names).map { key, name -> String in
                    guard key.hasPrefix("app:") else {
                        let id = String(key.dropFirst("command:".count))
                        return Embeddings.commandDocument(id: id, model: model, description: descriptions[id])
                    }
                    let plist = URL(fileURLWithPath: String(key.dropFirst(4))).appendingPathComponent("Contents/Info.plist")
                    return Embeddings.appDocument(name: name, info: NSDictionary(contentsOf: plist) as? [String: Any] ?? [:], model: model)
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            if !loaded { store = kept ?? EmbeddingStore(); loaded = true }
            if store.model != model { store = EmbeddingStore(model: model) }
            var failed = false
            let missing = Array(Set(texts.filter { self.store.vectors[$0] == nil })).sorted()
            for start in stride(from: 0, to: missing.count, by: 32) {
                let batch = Array(missing[start..<min(start + 32, missing.count)])
                do {
                    let vectors = try await embed(batch)
                    guard !Task.isCancelled else { return }
                    for (text, vector) in zip(batch, vectors) { store.vectors[text] = vector }
                } catch {
                    guard !Task.isCancelled else { return }
                    fail(error)
                    failed = true
                    break
                }
            }
            if !missing.isEmpty, !failed {
                store.prune(keeping: Set(texts))
                let snapshot = store
                AppDelegate.ioQueue.async {
                    do { try snapshot.save(to: EmbeddingStore.storeURL) }
                    catch { NSLog("thyra: could not save the embeddings: \(error)") }
                }
            }
            var apps: [(key: String, vector: [Float])] = [], commands: [(key: String, vector: [Float])] = []
            for (key, text) in zip(keys, texts) {
                guard let vector = store.vectors[text] else { continue }
                if key.hasPrefix("app:") { apps.append((key, vector)) } else { commands.append((key, vector)) }
            }
            groups = [apps, commands]
            answers = [:]
            // After a failure `synced` stays as it was, so the next search past retryAt tries again.
            if !failed {
                synced = (keys, names, descriptions)
                syncedGeneration = generation
                // Drop duplicate vector storage now that `groups` holds the active vectors.
                store.vectors.removeAll(keepingCapacity: false)
                loaded = false
            }
            syncing = nil
            host.refresh("apps")
        }
    }

    // MARK: Query

    private func ask(_ text: String) {
        guard asking?.text != text, Date() >= retryAt else { return }
        asking?.task.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let vector = try await embed([Embeddings.query(text, model: model)])[0]
                guard !Task.isCancelled else { return }
                let ranked = Embeddings.rank(vector, groups: groups, threshold: threshold, limit: limit * 3 + 4)
                if answers.count > 500 { answers = [:] }
                answers[text] = ranked
                asking = nil
                if ranked != last { host.refresh("apps") }
            } catch {
                guard !Task.isCancelled else { return }
                asking = nil
                fail(error)
            }
        }
        asking = (text, task)
    }

    private func embed(_ texts: [String]) async throws -> [[Float]] {
        guard var request = Embeddings.request(base: url, model: model, input: texts, apiKey: apiKey) else {
            throw ConfigError("'extensions.semantic.url' must be an http address")
        }
        request.timeoutInterval = 30 // the first request loads the model
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ConfigError("the embeddings server answered \(http.statusCode): " + String(decoding: data.prefix(200), as: UTF8.self))
        }
        return try Embeddings.vectors(from: data, count: texts.count)
    }

    private func fail(_ error: Error) {
        NSLog("thyra: semantic search: \(error.localizedDescription); again in 30 s")
        retryAt = Date().addingTimeInterval(30)
    }
}
