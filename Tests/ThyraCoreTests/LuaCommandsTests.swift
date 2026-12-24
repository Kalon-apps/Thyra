import Foundation
import Testing
@testable import ThyraCore

@Suite struct LuaCommandsTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("commands/lib"),
                                                withIntermediateDirectories: true)
        return root
    }

    @Test func discoveryAndRemoval() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = root.appendingPathComponent("config.toml")
        let file = root.appendingPathComponent("commands/demo.lua")
        try """
        --[[thyra
        name = "Demo"
        description = "List listening TCP ports"
        argument = "Text"
        confirm = true
        timeout = 2
        output = "copy"
        app = "com.apple.finder"
        words = "sockets"
        ]]
        error("only when invoked")
        """.write(to: file, atomically: true, encoding: .utf8)
        try "--[[thyra\noutput = \"oops\"\n]]".write(to: root.appendingPathComponent("commands/bad.lua"),
                                                       atomically: true, encoding: .utf8)
        let loaded = LuaCommands(configURL: config)
        #expect(loaded.errors.count == 1)
        #expect(loaded.scripts.count == 1)
        let script = try #require(loaded.scripts["lua:demo"])
        #expect(script.name == "Demo")
        #expect(script.semanticDescription == "Demo: List listening TCP ports")
        #expect(script.confirm && script.timeout == 2 && script.output == .copy)
        #expect(script.argument == "Text")
        #expect(script.app == "com.apple.finder" && script.words == "sockets")
        try FileManager.default.removeItem(at: file)
        #expect(LuaCommands(configURL: config).scripts.isEmpty)
        try FileManager.default.removeItem(at: root)
        try LuaCommands(configURL: config).validate()
    }

    @Test(.enabled(if: LuaCommands.interpreter != nil))
    func runAndCheck() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = root.appendingPathComponent("config.toml")
        let file = root.appendingPathComponent("commands/test.lua")
        try "return 'hello'".write(to: root.appendingPathComponent("commands/lib/message.lua"),
                                   atomically: true, encoding: .utf8)
        try """
        assert(thyra.query ~= "")
        return {require("lib.message"), thyra.query}
        """.write(to: file, atomically: true, encoding: .utf8)
        let loaded = LuaCommands(configURL: config)
        try loaded.validate()
        let script = try #require(loaded.scripts["lua:test"])
        #expect(script.semanticDescription == CommandDescriptions.script(name: "test"))
        try "invalid !".write(to: file, atomically: true, encoding: .utf8)
        let changed = LuaCommands(configURL: config)
        #expect(changed.scripts != loaded.scripts)
        #expect(throws: ConfigError.self) { try changed.validate() }
        let query = "🍋 $(echo hi) '\n\""
        let result = try await ScriptRunner.run(script, query: query).get()
        #expect(result == "hello\n" + query)
        guard case .failure(let failure) = await ScriptRunner.run(script, query: "") else {
            Issue.record("Expected Lua assertion failure")
            return
        }
        #expect(failure.stderr.contains("test.lua"))
    }

    @Test func structuredResultsOnlyOpenWebLinks() throws {
        for url in ["file:///tmp/foo", "javascript:alert(1)", "relative", "http:///missing-host"] {
            #expect(throws: ConfigError.self) {
                try ScriptItem.decode(#"[{"title":"Title","url":"\#(url)"}]"#)
            }
        }
        #expect(throws: ConfigError.self) { try ScriptItem.decode(#"[{"title":""}]"#) }
        #expect(try ScriptItem.decode("[]").isEmpty)
    }

    @Test(.enabled(if: LuaCommands.interpreter != nil))
    func structuredResultsPreserveTextAndLinks() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for mode in ["items", "search"] {
            let file = root.appendingPathComponent("commands/results.lua")
            try #"""
            --[[thyra
            output = "\#(mode)"
            argument = "Type to filter"
            ]]
            return {
                {title = thyra.query, label = "noun", detail = "first\nsecond"},
                {title = "Open", url = "https://example.org/test?q=one&b=2"}
            }
            """#.write(to: file, atomically: true, encoding: .utf8)
            let commands = LuaCommands(configURL: root.appendingPathComponent("config.toml"))
            let script = try #require(commands.scripts["lua:results"])
            #expect(script.isList)
            let query = "🍋 \"quote\" \\ \t\n"
            let json = try await ScriptRunner.run(script, query: query).get()
            let rows = try ScriptItem.decode(json)
            #expect(rows.count == 2)
            #expect(rows[0].title == query && rows[0].label == "noun" && rows[0].detail == "first\nsecond")
            #expect(rows[1].url?.absoluteString == "https://example.org/test?q=one&b=2")
        }
    }
}
