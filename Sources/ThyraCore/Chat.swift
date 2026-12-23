import Foundation

/// One question to a chat model behind an OpenAI-compatible server (POST <url>/chat/completions), e.g.
/// Qwen in oMLX on this Mac: the request, and the text in each line of its streamed reply.
public enum Chat {
    /// A streamed request for one answer; nil when `base` is no http(s) address. `thinking` false asks
    /// a Qwen model to answer at once, without its reasoning first.
    public static func request(base: String, model: String, question: String, system: String = "",
                               apiKey: String = "", thinking: Bool = false, maxTokens: Int = 0) -> URLRequest? {
        let base = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let url = URL(string: base + "/chat/completions"), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        var messages: [[String: String]] = []
        if !system.isEmpty { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": question])
        var body: [String: Any] = [
            "model": model, "messages": messages, "stream": true,
            "chat_template_kwargs": ["enable_thinking": thinking],
        ]
        if maxTokens > 0 { body["max_tokens"] = maxTokens }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization") }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    public enum Event: Equatable {
        case text(String)
        case done
    }

    /// What one line of the server-sent events says: more answer text, the end, or nothing (keep-alives,
    /// role-only chunks, reasoning). An error the server sends in the stream throws.
    public static func event(_ line: String) throws -> Event? {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return nil }
        if let error = object["error"] {
            let message = (error as? [String: Any])?["message"] as? String ?? String(describing: error)
            throw ConfigError("the model server: " + message)
        }
        guard let choice = (object["choices"] as? [[String: Any]])?.first,
              let content = (choice["delta"] as? [String: Any])?["content"] as? String, !content.isEmpty else { return nil }
        return .text(content)
    }

    /// The answer without a <think> block the model wrote first; an open one (still thinking) hides all after it.
    public static func visible(_ text: String) -> String {
        var text = text
        while let open = text.range(of: "<think>") {
            if let close = text.range(of: "</think>", range: open.upperBound..<text.endIndex) {
                text.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                text.removeSubrange(open.lowerBound..<text.endIndex)
            }
        }
        if let close = text.range(of: "</think>") { text.removeSubrange(text.startIndex..<close.upperBound) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
