import AppKit
import Testing
import ThyraCore
@testable import Thyra

@Suite @MainActor struct InputMethodTests {
    /// While a word is still being written, Return, the arrows and Escape are the input method's.
    @Test func aWordStillBeingWrittenIsSeen() throws {
        let panel = LauncherPanel(config: Config.standard)
        #expect(panel.makeFirstResponder(panel.input))
        let editor = try #require(panel.input.currentEditor() as? NSTextView)
        #expect(!panel.composing)
        editor.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(panel.composing)
        editor.unmarkText()
        #expect(!panel.composing)
    }
}

@Suite @MainActor struct FrontAppTests {
    /// With the panel kept open, the person goes on to another app; a paste and Escape belong there.
    @Test func theAppInUseWhileThePanelIsOpenIsTheOneToGoBackTo() throws {
        let panel = LauncherPanel(config: Config.standard)
        // Only named in the notification; nothing is done to it.
        let other = try #require(NSWorkspace.shared.runningApplications.first {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        })
        panel.watchApps(true)
        defer { panel.watchApps(false) }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                                   userInfo: [NSWorkspace.applicationUserInfoKey: other])
        #expect(panel.previousApp == other)
    }
}

@Suite struct LatePasteTests {
    /// A password that took a second to read is pasted only where it was asked for.
    @Test func aPasteThatComesLaterStaysWithItsApp() {
        #expect(AppDelegate.mayPaste(panelOpen: false, target: 10, front: 10))
        #expect(!AppDelegate.mayPaste(panelOpen: false, target: 10, front: 11))
        #expect(!AppDelegate.mayPaste(panelOpen: true, target: 10, front: 10))
        #expect(!AppDelegate.mayPaste(panelOpen: false, target: nil, front: 10))
    }
}

@Suite struct KeepOpenTests {
    /// Another app coming to the front closes the launcher, but not a view that stays open.
    @Test func aViewThatStaysOpenIsNotClosedByAnotherApp() {
        #expect(AppDelegate.closesForAnotherApp(recording: false, closeOnFocusLoss: true, staysOpen: false))
        #expect(!AppDelegate.closesForAnotherApp(recording: false, closeOnFocusLoss: true, staysOpen: true))
        #expect(!AppDelegate.closesForAnotherApp(recording: true, closeOnFocusLoss: true, staysOpen: false))
        #expect(!AppDelegate.closesForAnotherApp(recording: false, closeOnFocusLoss: false, staysOpen: false))
    }
}
