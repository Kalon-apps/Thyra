import Testing
@testable import ThyraCore

struct ItemAliasesTests {
    @Test func parsesTypedAliases() {
        #expect(ItemAliases.parse(" ff, fox ,,FF ") == ["ff", "fox"])
        #expect(ItemAliases.parse("  ").isEmpty)
    }

    @Test func writesOneAsStringAndMoreAsArray() {
        #expect(ItemAliases.literal([]) == nil)
        #expect(ItemAliases.literal(["ff"]) == "\"ff\"")
        #expect(ItemAliases.literal(["a", "b"]) == "[\"a\", \"b\"]")
    }

    @Test func readsAliasesFromConfig() throws {
        let c = try Config.parse("""
        [aliases.apps]
        Firefox = "ff"
        "Visual Studio Code" = ["code", " editor ", ""]

        [aliases.commands]
        "clipboard:history" = "clip"
        """)
        #expect(c.appAliases["Firefox"] == ["ff"])
        #expect(c.appAliases["Visual Studio Code"] == ["code", "editor"])
        #expect(c.commandAliases["clipboard:history"] == ["clip"])
        #expect(Config.standard.appAliases.isEmpty && Config.standard.commandAliases.isEmpty)
        #expect(throws: ConfigError.self) { try Config.parse("[aliases.apps]\nFirefox = 1") }
    }

    @Test func aliasFindsItem() {
        let name = ItemAliases.searchName("Firefox", ["web"])
        #expect(Fuzzy.score("web", name) != nil)
        #expect(Fuzzy.score("fire", name) == 3000)
        #expect(ItemAliases.removing(["WEB"], from: ["web", "ff"]) == ["ff"])
    }

    @Test func writerRoundTrips() throws {
        let text = ConfigWriter.set("", table: "aliases.apps", key: "Visual Studio Code", literal: ItemAliases.literal(["code", "vs"]))
        #expect(try Config.parse(text).appAliases["Visual Studio Code"] == ["code", "vs"])
    }
}
