import Carbon
import Testing
@testable import Thyra

@Suite @MainActor struct KeyboardLayoutTests {
    /// Reads an installed layout; the one in use is not changed.
    private func layout(_ name: String) throws -> TISInputSource {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout." + name] as CFDictionary
        let found = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
        return try #require(found?.first)
    }

    @Test func pasteAndCopyArePressedWhereTheLayoutHasThem() throws {
        #expect(KeyboardLayout.keyCode("v", usual: 9, in: try layout("US")) == 9)
        // On Dvorak the key in the place of V types K.
        #expect(KeyboardLayout.keyCode("v", usual: 9, in: try layout("Dvorak")) == 47)
        #expect(KeyboardLayout.keyCode("c", usual: 8, in: try layout("Dvorak")) == 34)
        // This one goes back to QWERTY while Command is held.
        #expect(KeyboardLayout.keyCode("v", usual: 9, in: try layout("DVORAK-QWERTYCMD")) == 9)
        #expect(KeyboardLayout.keyCode("v", usual: 9, in: try layout("Russian")) == 9)
    }
}
