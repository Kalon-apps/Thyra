import AppKit
import ThyraCore

/// ai:ask asks a local chat model (an OpenAI-compatible server on this Mac, e.g. Qwen in oMLX)
/// one question. Type it and press Return; the answer streams into the panel. Return on the answer
/// copies it. Each question stands alone: the model is not shown earlier ones. The command and its
/// rows show the configured model's logo (HarnessLogo), and the texts name its family, e.g. "Qwen".
@MainActor
final class AskExtension: LauncherExtension {
    static let id = "ai"
    private static let modeName = "ai-ask"
    private let host: ExtensionHost
    private var url = "", model = "", apiKey = "", system = "", placeholder = ""
    private var thinking = false, useTyped = true, keepOpen = true
    private var maxTokens = 0

    /// The last question and what has come of it so far.
    private var question = ""
    private var answer = ""
    private var failure: String?
    private var task: Task<Void, Never>?
    /// A refresh is waiting, so the stream does not redraw the panel for every token.
    private var refreshQueued = false

    init(host: ExtensionHost) { self.host = host }

    func apply(_ s: ExtensionSettings) throws {
        url = try s.string("url")
        model = try s.string("model")
        apiKey = try s.string("api_key")
        system = try s.string("system")
        thinking = try s.bool("thinking")
        maxTokens = max(0, try s.int("max_tokens"))
        placeholder = try s.string("placeholder")
        useTyped = try s.bool("use_typed")
        keepOpen = try s.bool("keep_open")
        if placeholder.isEmpty { placeholder = "ask " + brand }
        guard Chat.request(base: url, model: model, question: "") != nil else {
            throw ConfigError("'extensions.ai.url' must be an http address")
        }
    }

    func disable() { stop() }

    /// The configured model's logo, or nil (the symbol shows) for a model HarnessLogo does not know.
    private var logo: NSImage? { HarnessLogo.image(for: model) }

    /// The model's family as people say it: the letters it starts with, e.g. "Qwen" for
    /// "Qwen4-35B-A3B-oQ4e-mtp"; the whole name when it starts with none.
    private var brand: String {
        let name = model.split(separator: "/").last.map(String.init) ?? model
        let letters = name.prefix { $0.isLetter }
        return letters.isEmpty ? name : String(letters)
    }

    private func stop() {
        task?.cancel()
        task = nil
    }

    var commands: [Command] {
        [Command(id: "ask",
                 withText: useTyped ? { [unowned self] text in
                     let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
                     if !q.isEmpty { ask(q) }
                     host.show(mode, q)
                 } : nil, image: logo) { [unowned self] in
            host.present(mode, "")
        }]
    }

    var mode: PanelMode {
        PanelMode(name: Self.modeName, placeholder: placeholder, search: { [unowned self] q in
            PanelResults([row(q.trimmingCharacters(in: .whitespacesAndNewlines))])
        }, showsDetail: true, detailOnly: true, staysOpen: keepOpen)
    }

    /// The one row: the answer to the typed question, or Return to ask it.
    private func row(_ typed: String) -> PanelItem {
        let shown = Chat.visible(answer)
        let answered = !question.isEmpty && (typed.isEmpty || typed == question)
        if !answered {
            return PanelItem(title: typed.isEmpty ? "Ask" : typed, symbol: "questionmark.bubble", image: logo, keepsOpen: true,
                             detail: { PanelDetail(id: "ask\u{1}hint", preview: .text("")) },
                             launchTitle: "Ask " + brand) { [unowned self] in
                guard !typed.isEmpty else { return }
                ask(typed)
            }
        }
        let busy = task != nil
        let text: String
        if let failure { text = failure + (shown.isEmpty ? "" : "\n\n" + shown) }
        else if shown.isEmpty { text = busy ? "…" : "(no answer)" }
        else { text = shown }
        let state = failure != nil ? "Failed" : busy ? "Answering" : "Done"
        // With nothing to copy, Return leaves the clipboard alone; after a failure it asks again.
        if shown.isEmpty {
            return PanelItem(title: question, symbol: "questionmark.bubble", image: logo, keepsOpen: true, busy: busy,
                             detail: { [question] in
                                 PanelDetail(id: "ask\u{1}\(question)\u{1}\(text.count)\u{1}\(state)", preview: .text(text), wrapsWords: true)
                             },
                             launchTitle: busy ? "Answering" : "Ask Again") { [unowned self] in
                if !busy { ask(question) }
            }
        }
        let copy = { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(shown, forType: .string) }
        return PanelItem(title: question, symbol: "questionmark.bubble", image: logo, busy: busy,
                         detail: { [question] in
                             PanelDetail(id: "ask\u{1}\(question)\u{1}\(text.count)\u{1}\(state)", preview: .text(text), wrapsWords: true)
                         },
                         copy: ("Copy Answer", copy), launchTitle: "Copy Answer", action: copy)
    }

    private func ask(_ q: String) {
        stop()
        question = q
        answer = ""
        failure = nil
        guard var request = Chat.request(base: url, model: model, question: q, system: system, apiKey: apiKey,
                                         thinking: thinking, maxTokens: maxTokens) else {
            failure = "'extensions.ai.url' must be an http address"
            return refresh()
        }
        request.timeoutInterval = 120 // the first request loads the model
        task = Task { [weak self] in
            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    var body = ""
                    for try await line in bytes.lines { body += line; if body.count > 300 { break } }
                    throw ConfigError("the model server answered \(http.statusCode): " + body.prefix(300))
                }
                for try await line in bytes.lines {
                    guard let self, !Task.isCancelled else { return }
                    switch try Chat.event(line) {
                    case .text(let t): answer += t; refresh(soon: true)
                    case .done: break
                    case nil: continue
                    }
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                failure = (error as? ConfigError)?.description ?? error.localizedDescription
            }
            guard let self, !Task.isCancelled else { return }
            task = nil
            refresh()
        }
        refresh()
    }

    private func refresh(soon: Bool = false) {
        guard soon else { return host.refresh(Self.modeName) }
        guard !refreshQueued else { return }
        refreshQueued = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard let self else { return }
            refreshQueued = false
            host.refresh(Self.modeName)
        }
    }
}
