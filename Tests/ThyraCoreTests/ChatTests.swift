import Foundation
import Testing
@testable import ThyraCore

@Suite struct ChatTests {
    @Test func makesAStreamedRequest() throws {
        let r = try #require(Chat.request(base: "http://127.0.0.1:8000/v1/", model: "qwen", question: "hi",
                                          system: "be brief", apiKey: "k", maxTokens: 50))
        #expect(r.url?.absoluteString == "http://127.0.0.1:8000/v1/chat/completions")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        let data = try #require(r.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["stream"] as? Bool == true)
        #expect(body["max_tokens"] as? Int == 50)
        #expect((body["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"] == false)
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages == [["role": "system", "content": "be brief"], ["role": "user", "content": "hi"]])
        #expect(Chat.request(base: "file:///x", model: "m", question: "q") == nil)
    }

    @Test func readsStreamLines() throws {
        #expect(try Chat.event(#"data: {"choices":[{"delta":{"content":"Four"}}]}"#) == .text("Four"))
        #expect(try Chat.event(#"data: {"choices":[{"delta":{"role":"assistant","content":""}}]}"#) == nil)
        #expect(try Chat.event("data: [DONE]") == .done)
        #expect(try Chat.event(": keep-alive") == nil)
        #expect(throws: ConfigError.self) { try Chat.event(#"data: {"error":{"message":"no model"}}"#) }
    }

    @Test func hidesThinking() {
        #expect(Chat.visible("<think>hmm</think>\n\nFour") == "Four")
        #expect(Chat.visible("<think>still going") == "")
        #expect(Chat.visible("reasoning</think>Four") == "Four")
        #expect(Chat.visible(" Four ") == "Four")
    }

    @Test func buriedAndItsKeys() throws {
        let d = Config.standard
        #expect(d.buriedApps.isEmpty && d.buriedCommands.isEmpty)
        #expect(d.keybinds.bury.map(\.configString) == ["cmd+b"])
        #expect(d.keybinds.setHotkey.map(\.configString) == ["cmd+h"])
        let c = try Config.parse("[buried]\napps = [\"Safari\"]\ncommands = [\"macos:sleep\"]")
        #expect(c.buriedApps == ["Safari"] && c.buriedCommands == ["macos:sleep"])
    }

    @Test func settingsHaveDefaults() throws {
        let s = try #require(Config.standard.extensions["ai"])
        #expect(s.enabled == false)
        #expect(try s.string("url") == "http://127.0.0.1:8000/v1")
        #expect(try s.string("model") == "Qwen4-35B-A3B-oQ4e-mtp")
        #expect(try s.bool("thinking") == false)
    }
}
