import Foundation
import Testing
@testable import ThyraCore

@Suite struct SteamTests {
    @Test func gamesFromEveryLibrary() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("thyra-steam-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let other = root.appendingPathComponent("Other").path
        for dir in ["Steam/steamapps", "Other/steamapps/common/Portal 2/Portal 2.app"] {
            try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try """
        "libraryfolders"
        {
        \t"0"
        \t{
        \t\t"path"\t\t"\(root.path)/Steam"
        \t}
        \t"1"
        \t{
        \t\t"path"\t\t"\(other)"
        \t}
        }
        """.write(to: root.appendingPathComponent("Steam/steamapps/libraryfolders.vdf"), atomically: true, encoding: .utf8)
        func manifest(_ id: String, _ name: String, _ dir: String) -> String {
            "\"AppState\"\n{\n\t\"appid\"\t\t\"\(id)\"\n\t\"name\"\t\t\"\(name)\"\n\t\"installdir\"\t\t\"\(dir)\"\n}\n"
        }
        try manifest("620", "Portal 2", "Portal 2").write(toFile: other + "/steamapps/appmanifest_620.acf", atomically: true, encoding: .utf8)
        try manifest("228980", "Steamworks Common Redistributables", "Steamworks Shared")
            .write(toFile: root.path + "/Steam/steamapps/appmanifest_228980.acf", atomically: true, encoding: .utf8)
        try manifest("440", "Team Fortress 2", "Team Fortress 2")
            .write(toFile: root.path + "/Steam/steamapps/appmanifest_440.acf", atomically: true, encoding: .utf8)

        let games = Steam.games(root: root.path + "/Steam")
        #expect(games.map(\.name) == ["Portal 2", "Team Fortress 2"])
        #expect(games[0].launchURL?.absoluteString == "steam://rungameid/620")
        #expect(Steam.app(in: games[0].folder) == other + "/steamapps/common/Portal 2/Portal 2.app")
        #expect(Steam.search(games, "tf").first?.name == "Team Fortress 2")
        #expect(Steam.games(root: root.path + "/none").isEmpty)
    }

    @Test func defaults() throws {
        let s = try #require(Config.standard.extensions["steam"])
        #expect(s.enabled == false)
        #expect(try s.bool("root_search"))
    }

    @Test func manifestFallbackAndInvalidID() {
        let game = Steam.game(manifest: "\"appid\" \"620\"\n\"Name\" \"Portal 2\"", library: "/Steam")
        #expect(game?.folder == "/Steam/steamapps/common/Portal 2")
        #expect(Steam.game(manifest: "\"appid\" \"../bad\"\n\"name\" \"Bad\"", library: "/Steam") == nil)
    }
}
