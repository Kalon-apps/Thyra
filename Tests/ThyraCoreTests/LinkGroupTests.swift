import Foundation
import Testing
@testable import ThyraCore

@Suite struct LinkGroupTests {
    @Test func parsesGroups() throws {
        #expect(Config.standard.linkGroups.isEmpty)
        let config = try Config.parse("""
        [link_groups.media]
        "Radarr movies" = "http://mini.example:7878"
        "Family start page" = "http://mini.example:3010"
        """)
        let group = try #require(config.linkGroups["media"])
        #expect(group.links.map(\.title) == ["Family start page", "Radarr movies"])
        #expect(group.links[1].url == URL(string: "http://mini.example:7878"))
        #expect(LinkGroup.commandID("media") == "media:search")
    }

    @Test func rejectsBadEntries() {
        #expect(throws: ConfigError.self) { try Config.parse("[link_groups.media]\nx = \"not a link\"") }
        #expect(throws: ConfigError.self) { try Config.parse("[link_groups.media]\nx = 3") }
        #expect(throws: ConfigError.self) { try Config.parse("[link_groups]\n\"a b\" = { x = \"http://a.b\" }") }
    }
}
