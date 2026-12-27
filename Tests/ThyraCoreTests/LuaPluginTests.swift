import Foundation
import Testing
@testable import ThyraCore

@Suite struct LuaPluginTests {
    @Test func bundledModules() throws {
        try LuaPlugin.validate()
        #expect(Set(LuaPlugin.ids).count == LuaPlugin.ids.count)
        for id in LuaPlugin.ids { #expect(CommandDescriptions.all[id] != nil) }
        #expect(throws: ConfigError.self) { try LuaPlugin.call("../bogus", "run", "", as: String.self) }
        #expect(throws: ConfigError.self) { try LuaPlugin.call("macos:sleep", "missing", "", as: String.self) }
    }

    @Test func plansWithoutSideEffects() throws {
        struct Plan: Decodable {
            let event: String?
            let releaseTimeout: Double?
            let appleScript: String?
            let awake: Bool?
        }
        for (name, code) in ["sleep":"slep", "restart":"rest", "shut_down":"shut"] {
            let plan = try LuaPlugin.call("macos:" + name, "run", false, as: Plan.self)
            #expect(plan.event == code)
            #expect((plan.releaseTimeout != nil) == (name == "sleep"))
        }
        for active in [true, false] {
            let plan = try LuaPlugin.call("macos:caffeinate", "run", active, as: Plan.self)
            #expect(plan.awake == !active)
        }
        let spotify = try LuaPlugin.call("spotify:play_pause", "run", false, as: Plan.self)
        #expect(spotify.appleScript?.contains("playpause") == true)
        let trash = try LuaPlugin.call("macos:empty_trash", "run", false, as: Plan.self)
        #expect(trash.appleScript?.contains("empty trash") == true)
    }

    @Test func overrideRegistrationAndRemoval() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("plugins/macos")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("ports.lua")
        let config = root.appendingPathComponent("config.toml")
        try "error('only on invocation')".write(to: file, atomically: true, encoding: .utf8)
        let loaded = LuaCommands(configURL: config)
        let script = try #require(loaded.scripts["macos:ports"])
        #expect(script.name == "macos:ports")
        #expect(ScriptCommand.commandID("macos:ports") == "macos:ports")
        #expect(ScriptCommand.commandID("lua:ports") == "script:lua:ports")
        try FileManager.default.removeItem(at: file)
        #expect(LuaCommands(configURL: config).scripts.isEmpty)
    }

    @Test(.enabled(if: LuaCommands.interpreter != nil))
    func literalArgumentsAndActions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("commands")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try """
        --[[thyra
        output = "items"
        ]]
        local value = assert(thyra.exec({"/usr/bin/printf", "%s", thyra.query}))
        return {{title = "Example", symbol = "link", actions = {
            {title = "Copy", copy = value}, {title = "Start", run = {"/bin/echo", value, "two words"}},
            {title = "Visit", url = "https://example.org"}
        }}}
        """.write(to: folder.appendingPathComponent("demo.lua"), atomically: true, encoding: .utf8)
        let loaded = LuaCommands(configURL: root.appendingPathComponent("config.toml"))
        let script = try #require(loaded.scripts["lua:demo"])
        let query = "O'Brien $(echo test) $HOME \n 🍋"
        let json = try await ScriptRunner.run(script, query: query).get()
        let row = try #require(ScriptItem.decode(json).first)
        #expect(row.symbol == "link")
        #expect(row.actions?.first?.copy == query)
        #expect(row.actions?[1].run == ["/bin/echo", query, "two words"])
        #expect(row.actions?.last?.url?.host == "example.org")
        for wrong in [#""run":[]"#, #""run":["echo"]"#, #""run":["/bin/echo"],"copy":"a""#, #""run":["/bin/echo","a\u0000b"]"#] {
            #expect(throws: ConfigError.self, "\(wrong)") { try ScriptItem.decode("[{\"title\":\"Bad\",\"actions\":[{\"title\":\"Go\",\(wrong)}]}]") }
        }
        #expect(throws: ConfigError.self) {
            try ScriptItem.decode(#"[{"title":"Bad","actions":[{"title":"Open","url":"file:///tmp/x"}]}]"#)
        }
    }
}
