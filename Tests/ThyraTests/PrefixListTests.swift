import AppKit
import ThyraCore
import Testing
@testable import Thyra

/// The root search with prefixes, from the typed text to its rows. Nothing opens a window.
@MainActor
@Suite struct PrefixListTests {
    /// The extensions of this test, the others off: none of them asks macOS or a server for anything.
    private static let extensions = """
    [extensions]
    clipboard = { enabled = false }
    brew = { enabled = true }
    dictionary = { enabled = false }
    screenshot = { enabled = false }
    symbols = { enabled = false }
    uninstall = { enabled = false }
    """
    private static let commands = """
    [scripts.bar-wallpaper]
    name = "Next wallpaper"
    run = "true"
    [scripts.bar-mute]
    name = "Mute"
    run = "true"
    [scripts.wall-note]
    name = "Wall note"
    run = "true"
    [scripts.say]
    name = "Speak"
    run = "true"
    argument = "text"
    """

    /// The app's delegate lives as long as the app, and its extensions count on that.
    private static var kept: [AppDelegate] = []

    private func launcher(_ prefixes: String, _ more: String = "") throws -> AppDelegate {
        let launcher = AppDelegate()
        Self.kept.append(launcher)
        let search = more.contains("[search]") ? "" : "[search]\nrank_by_usage = false\n"
        launcher.config = try Config.parse("[prefix]\n\(prefixes)\n\(search)\(more)\n\(Self.commands)\n\(more.contains("[extensions") ? "" : Self.extensions)")
        launcher.apps = [AppEntry(name: "Safari", path: "/a/Safari.app"), AppEntry(name: "Wallpaper Engine", path: "/a/Wallpaper Engine.app")]
        launcher.links = SavedLinks(entries: ["https://github.com/a", "https://gitlab.com", "https://example.com/wall"], aliases: ["https://gitlab.com": "gl"])
        launcher.panel = LauncherPanel(config: launcher.config)
        return launcher
    }
    private func titles(_ launcher: AppDelegate, _ typed: String) -> [String] {
        let results = launcher.appsMode.search(typed)
        return (0..<results.count).map { results[$0].title }
    }
    private let bar = "[prefix.commands]\n\"script:bar-\" = \";\"\n"

    @Test func theNormalListLeavesOutWhatHasAPrefix() throws {
        let plain = try launcher("")
        #expect(titles(plain, "wall") == ["Wall note", "Wallpaper Engine", "Next wallpaper", "https://example.com/wall"])
        let l = try launcher("links = \"/\"\n" + bar)
        #expect(titles(l, "wall") == ["Wall note", "Wallpaper Engine"])
        #expect(titles(l, "; wall") == ["Next wallpaper"] && titles(l, ";wall") == ["Next wallpaper"])
        #expect(titles(l, ";") == ["Mute", "Next wallpaper"])
        #expect(titles(l, "/ git") == ["https://github.com/a", "gl — https://gitlab.com"])
        #expect(titles(l, "/").count == 3 && titles(l, "/gl").first == "gl — https://gitlab.com")
        #expect(titles(l, "git").isEmpty && titles(l, "12 * 8") == ["96"])
        #expect(!titles(l, "").contains("Mute") && titles(l, "").contains("Safari"))
        // Clearing the prefix of the links puts them into the normal list again.
        #expect(try titles(launcher(bar), "git").count == 2)
    }

    /// What a command offers to choose from is found from the normal list too, also with a prefix for the command
    /// itself. It is never there before something is typed, and only a few at a time.
    @Test func choicesOfACommandAreFound() throws {
        let some = "\n[scripts.bar-desktop]\nname = \"Use a saved desktop\"\nrun = \"true\"\nchoices = [\"Old Gruvboxy\", "
            + (1...50).map { "\"Plain \($0)\"" }.joined(separator: ", ") + "]\n"
        let l = try launcher(bar, some + "search_choices = true\n")
        for typed in ["gruv", "gbox", "; gruv"] { #expect(titles(l, typed).first == "Old Gruvboxy", "\(typed)") }
        #expect(titles(l, "plain").count == 5 && !titles(l, "g").contains("Old Gruvboxy"))
        #expect(!titles(l, "").contains("Old Gruvboxy") && !titles(l, ";").contains("Old Gruvboxy"))
        #expect(titles(l, "wall").first == "Wall note")
        #expect(try titles(launcher(bar, some), "gruv").isEmpty)
        #expect(try titles(launcher(bar, some + "search_choices = true\n[show]\nhide = [\"script:bar-\"]\n"), "gruv").isEmpty)
    }

    @Test func whatIsOffIsNowhere() throws {
        let l = try launcher("links = \"/\"\napps = \"a\"\n" + bar, "[show]\nlinks = false\napps = false\nhide = [\"script:bar-\"]")
        for typed in ["/", "a ", ";"] { #expect(titles(l, typed) == ["Nothing to show here"], "\(typed)") }
        for typed in ["/ git", "a saf", "; wall", "git", "saf"] { #expect(titles(l, typed).isEmpty, "\(typed)") }
    }

    @Test func aPrefixAloneListsAllAlsoWhenTheListStartsEmpty() throws {
        let l = try launcher(bar, "[search]\nexpanded = false")
        #expect(titles(l, "").isEmpty && Set(titles(l, ";")) == ["Mute", "Next wallpaper"])
    }

    @Test func severalKindsShareAPrefix() throws {
        let l = try launcher("links = \";\"\ncalculator = \";\"\n" + bar)
        #expect(titles(l, ";wall") == ["Next wallpaper", "https://example.com/wall"])
        #expect(titles(l, ";") == ["Mute", "Next wallpaper"] + l.links.entries.map { $0 == "https://gitlab.com" ? "gl — " + $0 : $0 } + ["Type a sum, such as 2 * 3"])
        #expect(titles(l, "; 2 * 3").first == "6" && titles(l, "2 * 3").isEmpty)
    }

    @Test func kindsThatNeedTextSayWhatToType() throws {
        let l = try launcher("files = \"'\"\nweb_addresses = \"@\"\ncalculator = \"=\"\nbrew = \"b\"")
        #expect(titles(l, "'") == ["Type at least 2 letters of a file's name"] && titles(l, "'i") == titles(l, "'"))
        #expect(titles(l, "@") == ["Type a web address, such as example.com"] && titles(l, "=") == ["Type a sum, such as 2 * 3"])
        #expect(titles(l, "@ example.com") == ["https://example.com"] && titles(l, "example.com") == ["https://example.com/wall"])
        #expect(titles(l, "=2*3") == ["6"])
        #expect(titles(l, "b ") == ["Type install or uninstall and a name, or upgrade"])
        #expect(titles(l, "b upgrade") == ["Upgrade everything"] && titles(l, "b brew upgrade") == ["Upgrade everything"])
        #expect(!titles(l, "brew upgrade").contains("Upgrade everything"))
        #expect(try titles(launcher(""), "brew upgrade").first == "Upgrade everything")
    }

    /// They are for text that nothing else fits, so another prefix has none of them.
    @Test func commandsAtTheEndGetTheTextWithoutThePrefix() throws {
        let search = "[search]\nfallbacks = [\"script:say\"]"
        let plain = try launcher(bar, search)
        #expect(titles(plain, "zzz") == ["Speak"] && titles(plain, "; zzz").isEmpty)
        let l = try launcher("fallbacks = \"?\"", search)
        #expect(titles(l, "zzz").isEmpty && titles(l, "? zzz") == ["Speak"] && titles(l, "?") == ["Speak"])
    }

    /// Rows that the search by meaning finds are apps and commands: the normal list leaves out those with a prefix.
    @Test func foundByMeaningIsNotAWayAround() throws {
        let l = try launcher(bar)
        let keys = ["command:script:bar-mute", "app:/a/Safari.app"]
        _ = titles(l, "zzz")
        #expect(l.catalogRows(keys, limit: 5).map(\.title) == ["Safari"])
        _ = titles(l, "; zzz")
        #expect(l.catalogRows(keys, limit: 5).map(\.title) == ["Mute", "Safari"])
    }

    @Test func gamesAndPagesOfSystemSettingsAreAllThere() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-prefix-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
        for (id, name) in [("620", "Portal 2"), ("440", "Team Fortress 2")] {
            try "\"appid\" \"\(id)\"\n\"name\" \"\(name)\"\n\"installdir\" \"\(name)\"\n"
                .write(to: folder.appendingPathComponent("steamapps/appmanifest_\(id).acf"), atomically: true, encoding: .utf8)
        }
        let l = try launcher("steam = \"g\"\nsystem_settings = \"%\"", """
        [extensions]
        clipboard = { enabled = false }
        steam = { enabled = true, path = "\(folder.path)" }
        system_settings = { enabled = true }
        """)
        for _ in 0..<100 where titles(l, "g ").count < 2 || titles(l, "%").count < 5 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(titles(l, "g ") == ["Portal 2", "Team Fortress 2"] && titles(l, "g p") == ["Portal 2"] && titles(l, "portal").isEmpty)
        // Three are enough beside everything else, but not when only they are searched.
        #expect(titles(l, "%").count > 10 && titles(l, "%di").count > 3 && titles(l, "displays").isEmpty)
    }

    @Test func allAgentsShowBehindThePrefix() async throws {
        let list = AgentList<String>(host: host(prefix: "a"), source: .init(
            name: "Test", id: "test", missing: "", stopped: "",
            label: { AgentLabel(title: $0, dir: "", app: "claude", status: $0 == "Builds" ? "working" : "idle", place: "") },
            fetch: { { ["Builds", "Waits"] } }, send: { _, _ in }, show: { _ in }, read: { _ in nil }))
        for _ in 0..<100 where list.everything().isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(list.everything().map(\.title) == ["Builds", "Waits"] && list.lead(for: "").map(\.title) == ["Builds"])
        list.stop()
    }

    // MARK: ways into the root search

    private func host(prefix: String, root: @escaping (String) -> Void = { _ in }) -> ExtensionHost {
        ExtensionHost(present: { _, _ in }, show: { _, _ in }, root: root, setQuery: { _ in }, refresh: { _ in }, paste: {},
                      symbol: { _, fallback in fallback }, iconPoints: { 24 }, warming: { false }, catalog: { ([], [], [:]) }, uses: { _ in 0 },
                      prefix: { _ in prefix }, commandPrefix: { _ in prefix }, scopes: { [] }, catalogRows: { _, _ in [] },
                      appearance: { Config.standard.appearance })
    }
    @Test func commandsThatOpenTheSearchTypeThePrefixToo() throws {
        for (prefix, wanted) in [("", "brew install "), ("b", "b install ")] {
            var typed: [String] = []
            let host = host(prefix: prefix) { typed.append($0) }
            let brew = BrewExtension(host: host)
            try #require(brew.commands.first { $0.id == "install" }).run()
            host.root(command: "macos:sleep", "Sleep")
            #expect(typed == [wanted, prefix.isEmpty ? "Sleep" : "b Sleep"])
        }
    }

    @Test func aCommandListsThePrefixes() throws {
        let l = try launcher("files = \"'\"\nlinks = \"/\"\nlauncher_commands = \">\"\n" + bar)
        #expect(titles(l, "prefix").first == "Prefixes" && titles(l, "> prefix").isEmpty)  // found without knowing one
        let shown = l.extensionHost.scopes()
        #expect(shown.map(\.finds) == ["Bar commands", "Files", "Launcher commands", "Saved links"] && shown.map(\.prefix) == [";", "'", ">", "/"])
        #expect(try launcher("").extensionHost.scopes().isEmpty)
    }

    // MARK: what the launcher shows

    @Test func theSearchSaysWhereItLooks() throws {
        let l = try launcher("links = \"/\"\n" + bar)
        let panel = try #require(l.panel)
        panel.prewarm(l.appsMode, query: "wall")
        let wide = panel.field.frame.width
        #expect(panel.scopeLabel.stringValue.isEmpty)
        panel.prewarm(l.appsMode, query: ";wall")
        #expect(panel.scopeLabel.frame.width >= panel.scopeLabel.fittingSize.width)  // all of it is there
        #expect(panel.scopeLabel.stringValue == "Bar commands" && panel.rows.first?.isHidden == false)
        #expect(panel.field.frame.maxX < panel.scopeLabel.frame.minX && panel.scopeLabel.frame.maxX <= panel.frame.width)
        panel.prewarm(l.appsMode, query: "/")
        #expect(panel.scopeLabel.stringValue == "Saved links")
        panel.prewarm(l.appsMode, query: "")  // Backspace: it is only text
        #expect(panel.scopeLabel.stringValue.isEmpty && panel.field.frame.width == wide)
    }

    /// Pictures of the list, for looking at: THYRA_PICTURES=folder, and THYRA_LOOK=file for the look of a settings file.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THYRA_PICTURES"] != nil)) func pictures() throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try #require(environment["THYRA_PICTURES"]))
        let l = try launcher("links = \"/\"\nfiles = \"'\"\n" + bar)
        if let file = environment["THYRA_LOOK"] {
            l.config.appearance = try Config.load(from: URL(fileURLWithPath: file)).appearance
            l.config.appearance.glass = false
            l.panel = LauncherPanel(config: l.config)
        }
        for (name, typed) in [("list-normal", "wall"), ("list-prefix-alone", ";"), ("list-prefix", "; wall"), ("list-links", "/ git"), ("list-files", "'")] {
            l.panel.prewarm(l.appsMode, query: typed)
            try draw(l.panel, folder.appendingPathComponent(name + ".png"))
        }
        l.panel.prewarm(l.thyra.prefixesMode)
        try draw(l.panel, folder.appendingPathComponent("list-of-prefixes.png"))
    }
    private func draw(_ panel: LauncherPanel, _ file: URL) throws {
        let view = try #require(panel.contentView)
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?.write(to: file)
    }
}
