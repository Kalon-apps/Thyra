import AppKit
import Testing
@testable import ThyraCore
@testable import Thyra

/// A command that names an app shows that app's icon. Nothing opens a window.
@MainActor
@Suite struct CommandIconTests {
    private static let finder = "/System/Library/CoreServices/Finder.app"
    /// The app's delegate lives as long as the app, and its extensions count on that.
    private static var kept: [AppDelegate] = []

    private func launcher(_ settings: String, lua: String? = nil) throws -> AppDelegate {
        let launcher = AppDelegate()
        Self.kept.append(launcher)
        launcher.config = try Config.parse("[search]\nrank_by_usage = false\n[extensions]\nclipboard = { enabled = false }\nscreenshot = { enabled = false }\n" + settings)
        if let lua {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root.appendingPathComponent("commands"), withIntermediateDirectories: true)
            try lua.write(to: root.appendingPathComponent("commands/demo.lua"), atomically: true, encoding: .utf8)
            launcher.luaScripts = LuaCommands(configURL: root.appendingPathComponent("config.toml")).scripts
        }
        launcher.panel = LauncherPanel(config: launcher.config)
        return launcher
    }
    private func row(_ launcher: AppDelegate, _ typed: String) -> PanelItem? {
        let results = launcher.appsMode.search(typed)
        return (0..<results.count).map { results[$0] }.first
    }

    @Test(arguments: [finder, finder + "/", "com.apple.finder"])
    func bothKindsOfCommandsShowTheIconOfAnApp(_ app: String) throws {
        let table = try launcher("[scripts.demo]\nname = 'Demo'\nrun = 'true'\nsymbol = 'star'\napp = '\(app)'")
        #expect(row(table, "demo")?.iconPath == Self.finder)
        let lua = try launcher("", lua: "--[[thyra\nname = 'Demo'\nsymbol = 'star'\napp = '\(app)'\n]]\n")
        #expect(row(lua, "demo")?.iconPath == Self.finder)
        #expect(row(lua, "demo")?.symbol == "star")  // for the pages it opens, and for the time the app is gone
    }

    @Test(arguments: ["/Applications/No Such App.app", "org.example.no-such-app", "Finder.app"])
    func withoutTheAppItIsTheSymbol(_ app: String) throws {
        let item = try #require(try row(launcher("[scripts.demo]\nname = 'Demo'\nrun = 'true'\nsymbol = 'star'\napp = '\(app)'"), "demo"))
        #expect(item.iconPath == nil && item.symbol == "star")
    }

    /// Whoever picks a symbol in the settings sees it, also in the list of what is buried.
    @Test func aSymbolFromTheSettingsWins() throws {
        let demo = "[scripts.demo]\nname = 'Demo'\nrun = 'true'\napp = 'com.apple.finder'\n"
        let item = try #require(try row(launcher(demo + "[commands.symbols]\n'script:demo' = 'moon'"), "demo"))
        #expect(item.iconPath == nil && item.symbol == "moon")
        let buried = try launcher(demo + "[buried]\ncommands = ['script:demo']").dredgeMode.search("demo")
        #expect(buried.count == 1 && buried[0].iconPath == Self.finder)
    }

    /// The folder of the apps is looked through again now and then: that is when an app that came or went counts.
    @Test func anAppThatComesLaterIsSeenWithTheNextLookAtTheApps() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app")
        let l = try launcher("[scripts.demo]\nname = 'Demo'\nrun = 'true'\napp = '\(app.path)'")
        #expect(row(l, "demo")?.iconPath == nil)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        #expect(row(l, "demo")?.iconPath == nil)  // nothing is looked up while somebody types
        l.apps = [AppEntry(name: "Later", path: app.path)]
        #expect(row(l, "demo")?.iconPath == app.path)
        #expect(row(l, "later")?.iconPath == app.path)  // the same picture, kept once
    }

    @Test func hiddenWordsFindItAndAreNotShown() throws {
        let l = try launcher("[scripts.demo]\nname = 'Kalon Look'\nrun = 'true'\nwords = 'bar style'")
        #expect(row(l, "bar look")?.title == "Kalon Look" && row(l, "bar style")?.title == "Kalon Look")
        #expect(row(l, "bar colours")?.title != "Kalon Look")
    }

    /// Another program that writes commands reads here what this version takes: an older one refuses a command with a word it does not know.
    @Test func theAppSaysWhatACommandMayHold() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try String(contentsOf: root.appendingPathComponent("scripts/bundle.sh"), encoding: .utf8)
        let line = try #require(bundle.split(separator: "\n").first { $0.contains("<key>ThyraCommandKeys</key>") })
        #expect(line.contains("<string>" + ScriptCommand.keys.joined(separator: " ") + "</string>"), "\(line)")
        #expect(bundle.contains("<key>ThyraActionKeys</key><string>" + ScriptItem.Action.keys.joined(separator: " ") + "</string>"))
    }
}
