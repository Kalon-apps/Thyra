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
