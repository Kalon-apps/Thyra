import Foundation
import Testing
@testable import Thyra

@Suite @MainActor struct AskRowTests {
    private static var kept: [AppDelegate] = []

    /// Return on an answer that has no text yet, or failed, must not put that nothing on the clipboard.
    @Test func anEmptyAnswerIsNotCopied() throws {
        let launcher = AppDelegate()
        Self.kept.append(launcher)
        launcher.panel = LauncherPanel(config: launcher.config)
        // With no address the question fails at once, and nothing is sent.
        let ask = AskExtension(host: launcher.extensionHost)
        ask.mode.search("why")[0].action()
        let row = ask.mode.search("why")[0]
        try #require(row.keepsOpen)
        #expect(row.copy == nil)
        row.action() // asks again
        #expect(ask.mode.search("why")[0].keepsOpen)
    }
}
