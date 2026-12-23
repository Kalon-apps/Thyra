import Foundation
import Testing
@testable import ThyraCore

/// The root search finds what was meant: letters may be left out only where the next ones begin a word,
/// and what is not shown (a command's id) counts only from the start of a word.
@Suite struct RootSearchTests {
    @Test func whatIsShownDecides() {
        let shown = ["Microsoft Teams", "Teamfight Tactics", "Wallpaper folder", "Open the bar’s menu", "Night light on or off", "Activity Monitor", "Reload Config"]
        let hidden = ["", "", "lua:dbar-set-wallpaper-folder-images-pictures", "lua:dbar-do-panel-menu-apple-shutdown-items",
                      "lua:dbar-do-night-light-toggle-warm-blue", "", "thyra:reload_config"]
        let index = RootSearch(shown: shown, hidden: hidden)
        func found(_ q: String) -> [String] { index.rank(q).map { shown[$0] } }
        #expect(found("teams") == ["Microsoft Teams"])
        #expect(found("team") == ["Teamfight Tactics", "Microsoft Teams"])
        #expect(found("actmon") == ["Activity Monitor"])
        #expect(found("act mon") == ["Activity Monitor"])
        #expect(found("mon act") == ["Activity Monitor"])
        #expect(found("nl") == ["Night light on or off"])
        #expect(found("warm") == ["Night light on or off"])
        #expect(found("light warm") == ["Night light on or off"])  // one word is shown, the other is not
        #expect(found("shutdown") == ["Open the bar’s menu"])  // a name that is not ASCII
        #expect(found("hutdown").isEmpty && found("allpape") == ["Wallpaper folder"])
        #expect(found("thyra reload") == ["Reload Config"])
        #expect(found("aim").isEmpty && found("").isEmpty && found("  ").isEmpty)
    }

    @Test func levelsComeInOrderAndUsageDecidesWithin() {
        // The beginning, a word's beginning, the middle of a word, then left out letters and what is not shown.
        let shown = ["Clock", "Alarm Clock", "Oclock", "Chrome Lock", "Timer"]
        let index = RootSearch(shown: shown, hidden: ["", "", "", "", "macos:clock"])
        #expect(index.rank("clock") == [0, 1, 2, 3, 4])
        #expect(index.rank("clock", boost: [0, 0, 899, 0, 899]) == [0, 1, 2, 4, 3])
        #expect(index.rank("  CLOCK ") == index.rank("clock"))
        let two = RootSearch(shown: ["Notes", "Notion"], hidden: ["", ""])
        #expect(two.rank("not") == [0, 1])
        #expect(two.rank("not", boost: [0, 300]) == [1, 0])
    }

    @Test func wordsBeginWhereAPersonSeesThem() {
        let shown = ["QuickTime Player", "1Password", "System Settings", "Pokémon TCG", "Dropbox", "macos:shut_down", "Reset-Tool", "Über", "メモ帳", "the bar’s end"]
        let index = RootSearch(shown: shown, hidden: shown.map { _ in "" })
        func found(_ q: String) -> [String] { index.rank(q).map { shown[$0] } }
        #expect(found("qt") == ["QuickTime Player"])
        #expect(found("syset") == ["System Settings"])  // "sy", then the word that begins with "set"
        #expect(found("pokemon") == ["Pokémon TCG"] && found("POKÉ") == ["Pokémon TCG"] && found("ptcg") == ["Pokémon TCG"])
        #expect(found("drop box") == ["Dropbox"])  // nothing is left out
        #expect(found("shut down") == ["macos:shut_down"] && found("macos down") == ["macos:shut_down"])
        #expect(found("resettool") == ["Reset-Tool"] && found("reset tool") == ["Reset-Tool"])
        #expect(found("uber") == ["Über"] && found("メモ") == ["メモ帳"] && found("帳") == ["メモ帳"])
        #expect(found("tse").isEmpty)  // the s after an apostrophe begins no word
        #expect(index.rank("password") == [1])
        #expect(found(String(repeating: "a", count: 5000)).isEmpty)
    }

    @Test func wordOrderIsASetting() {
        let index = RootSearch(shown: ["Photos Import"], hidden: [""])
        #expect(index.rank("import ph") == [0] && index.rank("import otos").isEmpty)
        #expect(index.rank("import ph", anyWordOrder: false).isEmpty)
    }
}
