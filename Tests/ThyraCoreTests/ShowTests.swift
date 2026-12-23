import Testing
@testable import ThyraCore

/// [show]: every kind of row of the root search has a switch.
@Suite struct ShowTests {
    @Test func everythingButAgentsIsOnByDefault() throws {
        let c = try Config.parse("")
        #expect(c.show == Config.Show(apps: true, macCommands: true, launcherCommands: true, ownCommands: true, links: true,
                                      webAddresses: true, fallbacks: true, labels: true, hide: []))
        #expect(try c.extensions["rex"]?.bool("in_root") == false && c.extensions["herdr"]?.bool("in_root") == false)
        for id in ["macos:sleep", "clipboard:history", "thyra:settings", "script:google", "script:lua:note", "work:search"] {
            #expect(c.listsCommand(id))
        }
    }

    @Test func eachKindOfCommandHasItsSwitch() throws {
        let ids = ["macos:sleep", "pick_color", "clipboard:history", "thyra:settings", "script:google", "script:lua:note", "work:search"]
        let links = "\n[link_groups.work]\nWiki = \"https://example.com\""
        func left(_ text: String) throws -> [String] {
            let c = try Config.parse(text + links)
            return ids.filter(c.listsCommand)
        }
        #expect(try left("[show]\nmac_commands = false") == ["thyra:settings", "script:google", "script:lua:note", "work:search"])
        #expect(try left("[show]\nlauncher_commands = false") == ["macos:sleep", "pick_color", "clipboard:history", "script:google", "script:lua:note", "work:search"])
        #expect(try left("[show]\nown_commands = false") == ["macos:sleep", "pick_color", "clipboard:history", "thyra:settings"])
    }

    @Test func aGroupIsHiddenByTheBeginningOfItsIds() throws {
        let c = try Config.parse("[show]\nhide = [\"script:lua:dbar-\", \"clipboard:\"]")
        #expect(!c.listsCommand("script:lua:dbar-mute") && !c.listsCommand("clipboard:history"))
        #expect(c.listsCommand("script:lua:mine") && c.listsCommand("macos:sleep"))
        // An empty text begins every id; it hides nothing.
        #expect(try Config.parse("[show]\nhide = [\"\"]").listsCommand("macos:sleep"))
        #expect(throws: ConfigError.self) { try Config.parse("[show]\nhide = \"clipboard:\"") }
        #expect(throws: ConfigError.self) { try Config.parse("[show]\napps = 1") }
    }
}
