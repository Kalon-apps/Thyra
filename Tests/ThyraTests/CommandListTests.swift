import AppKit
import Testing
@testable import Thyra
@testable import ThyraCore

/// A command that shows a list of its own, to choose from by typing.
@Suite(.enabled(if: LuaCommands.interpreter != nil)) @MainActor struct CommandListTests {
    /// Opens the command, and keeps what makes its rows alive.
    private func open(_ lua: String, in folder: TestFolder, _ launcher: ToldLauncher, patience: Double = 20) throws -> ScriptCommands {
        let commands = folder.url.appendingPathComponent("commands")
        try FileManager.default.createDirectory(at: commands, withIntermediateDirectories: true)
        try ("--[[thyra\nname = \"Desktops\"\noutput = \"items\"\nargument = \"Search desktops\"\n]]\n" + lua)
            .write(to: commands.appendingPathComponent("list.lua"), atomically: true, encoding: .utf8)
        let script = try #require(LuaCommands(configURL: folder.url.appendingPathComponent("config.toml")).scripts["lua:list"])
        let all = ScriptCommands(host: launcher.host, current: { _ in script }, dismiss: { launcher.close() }, paste: { nil })
        let command = all.command("lua:list", script)
        all.patience = patience  // a busy Mac starts Lua late
        command.run()
        return all
    }
    private static let two = """
        local rows = {}
        for _, name in ipairs({"Minimal monochrome", "Old Gruvboxy", "Nord at night"}) do
            rows[#rows + 1] = {title = name, actions = {{title = "Use", run = {"/usr/bin/touch", thyra.directory .. "/" .. name}}}}
        end
        return rows
        """

    @Test func returnRunsTheChosenOne() async throws {
        let folder = try TestFolder(), launcher = ToldLauncher()
        defer { folder.remove() }
        let commands = try open(Self.two, in: folder, launcher)
        try await launcher.wait { launcher.titles().count == 3 }
        for typed in ["gruv", "gbox", "GRUVBOXY", "old gr"] { #expect(launcher.titles(typed).first == "Old Gruvboxy", "\(typed)") }
        let row = try #require(launcher.rows("gruv").first)
        #expect(row.launchTitle == "Use")
        row.action()
        let made = folder.url.appendingPathComponent("commands/Old Gruvboxy").path
        try await launcher.wait { FileManager.default.fileExists(atPath: made) }
        withExtendedLifetime(commands) {}
    }
    /// A command that says itself what there is to choose from: no Lua is needed before one is chosen.
    @Test func choicesAreThereWithoutRunningAnything() async throws {
        let folder = try TestFolder(), launcher = ToldLauncher()
        defer { folder.remove() }
        let commands = folder.url.appendingPathComponent("commands"), listed = ([#""Old Gruvboxy""#, #""Tokyo \"Night\" 東京""#] + (1...300).map { "\"Desktop \($0)\"" }).joined(separator: ", ")
        try FileManager.default.createDirectory(at: commands, withIntermediateDirectories: true)
        try """
        --[[thyra
        name = "Use a saved desktop"
        output = "silent"
        argument = "Search desktops"
        choices = [\(listed)]
        search_choices = true
        ]]
        thyra.exec({"/usr/bin/touch", thyra.directory .. "/" .. thyra.query})
        """.write(to: commands.appendingPathComponent("use.lua"), atomically: true, encoding: .utf8)
        let script = try #require(LuaCommands(configURL: folder.url.appendingPathComponent("config.toml")).scripts["lua:use"])
        #expect(script.choices.count == 302 && script.searchChoices)
        let all = ScriptCommands(host: launcher.host, current: { _ in script }, dismiss: { launcher.close() }, paste: { nil })
        all.command("lua:use", script).run()
        #expect(launcher.titles().count == 302 && launcher.titles().first == "Old Gruvboxy")
        for typed in ["gruv", "gbox", "GRUV", "old gr"] { #expect(launcher.titles(typed).first == "Old Gruvboxy", "\(typed)") }
        #expect(launcher.titles("東京").count == 1 && launcher.titles("zzz") == ["No matches"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: commands.path) == ["use.lua"])
        try #require(launcher.rows("gbox").first).action()
        let made = commands.appendingPathComponent("Old Gruvboxy").path
        try await launcher.wait { FileManager.default.fileExists(atPath: made) }
        #expect(launcher.showing == nil)
        withExtendedLifetime(all) {}
    }
    /// The first thing to be seen is the list itself, and not a line that says it is coming.
    @Test func theListIsThereAtOnce() async throws {
        let folder = try TestFolder(), launcher = ToldLauncher()
        defer { folder.remove() }
        launcher.show(PanelMode(name: "apps", placeholder: "") { _ in .empty })
        let commands = try open(Self.two, in: folder, launcher)
        #expect(launcher.showing == "apps")
        try await launcher.wait { launcher.showing != "apps" }
        #expect(launcher.titles().count == 3)
        withExtendedLifetime(commands) {}
    }
    @Test func aSlowOneSaysThatItIsComing() async throws {
        let folder = try TestFolder(), launcher = ToldLauncher()
        defer { folder.remove() }
        // It goes on only when somebody opens the other end of this pipe.
        let gate = folder.url.appendingPathComponent("gate").path
        #expect(mkfifo(gate, 0o600) == 0)
        let commands = try open("io.open(\"\(gate)\"):close()\n" + Self.two, in: folder, launcher, patience: 0.15)
        try await launcher.wait { launcher.showing != nil }
        #expect(launcher.titles() == ["Running Desktops…"])
        var end: Int32 = -1
        try await launcher.wait {
            if end < 0 { end = Darwin.open(gate, O_WRONLY | O_NONBLOCK) }
            return end >= 0
        }
        close(end)
        try await launcher.wait { launcher.titles().count == 3 }
        withExtendedLifetime(commands) {}
    }
    /// Somebody who opened something else meanwhile is not pulled back.
    @Test func itDoesNotComeOverSomethingElse() async throws {
        let folder = try TestFolder(), launcher = ToldLauncher()
        defer { folder.remove() }
        launcher.show(PanelMode(name: "apps", placeholder: "") { _ in .empty })
        let commands = try open(Self.two, in: folder, launcher)
        launcher.show(PanelMode(name: "files", placeholder: "") { _ in .empty })
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(launcher.showing == "files")
        withExtendedLifetime(commands) {}
    }
}
