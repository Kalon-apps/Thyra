import Testing
import ThyraCore
@testable import Thyra

@Suite @MainActor struct HotkeyMoveTests {
    /// Option + V is clipboard:history's without any line in the file.
    @Test func keysGivenToAnotherItemLeaveTheCommandThatHadThemByDefault() throws {
        let keys = try KeyCombo(parsing: "alt+v")
        for file in ["", "[hotkeys.commands]\n\"clipboard:history\" = \"alt+v\"\n"] {
            let config = try Config.parse(file)
            try #require(config.commandHotkeys["clipboard:history"] == keys)
            for target in [HotkeyTarget.command("color:pick"), .app("Safari")] {
                let new = try Config.parse(AppDelegate.settingHotkey(keys, for: target, in: file, config: config))
                #expect(new.commandHotkeys["clipboard:history"] == nil)
            }
        }
    }
}
