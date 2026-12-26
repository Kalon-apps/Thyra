import AppKit
import Testing
import ThyraCore
@testable import Thyra

@Suite(.serialized) @MainActor struct LaunchAndQuitTests {
    /// The app's delegate lives as long as the app, and its extensions count on that.
    private static var kept: [AppDelegate] = []

    private func launcher() -> AppDelegate {
        let launcher = AppDelegate()
        Self.kept.append(launcher)
        return launcher
    }

    /// At the start the config is only read, not applied.
    @Test func searchSettingsCountAsSoonAsTheConfigIsRead() throws {
        let launcher = launcher()
        defer { AgentRows.typedLast = true; AgentRows.folderLimit = 12; Fuzzy.anyWordOrder = true }
        launcher.config = try Config.parse("[search]\nany_word_order = false\nagents_last = false\nagent_folder = 3\n")
        #expect(!Fuzzy.anyWordOrder && !AgentRows.typedLast && AgentRows.folderLimit == 3)
    }

    @Test func quittingClearsACopiedPassword() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let launcher = launcher()
        SecretClipboard.copy("synthetic-secret", clearAfter: 30, pasteboard: pasteboard)
        launcher.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        #expect(pasteboard.string(forType: .string) == nil)
        // One that was set to stay is not taken away.
        SecretClipboard.copy("synthetic-secret", clearAfter: 0, pasteboard: pasteboard)
        launcher.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        #expect(pasteboard.string(forType: .string) == "synthetic-secret")
    }
}
