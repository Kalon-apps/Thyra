import AppKit
import Testing
import ThyraCore
@testable import Thyra

@Suite @MainActor struct RecordingTests {
    /// While a hotkey is recorded all global ones rest; keys typed in another app never end that.
    @Test func goingToAnotherAppEndsTheRecording() throws {
        let panel = try LauncherPanel(config: Config.parse("close_on_focus_loss = false\n"))
        var recording: [Bool] = []
        panel.onRecording = { recording.append($0) }
        panel.startRecording(.app("Sample"), title: "Sample")
        #expect(panel.isRecordingHotkey && recording == [true])
        panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        #expect(!panel.isRecordingHotkey)
        #expect(recording == [true, false])
        // Without a recording nothing is registered again.
        panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        #expect(recording == [true, false])
    }
}
