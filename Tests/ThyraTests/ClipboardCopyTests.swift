import AppKit
import Testing
import ThyraCore
@testable import Thyra

@Suite @MainActor struct ClipboardCopyTests {
    @Test func anImageThatIsGoneLeavesTheClipboardAsItWas() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("kept", forType: .string)
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-images-\(UUID().uuidString)")
        let monitor = ClipboardMonitor(loadKey: nil, imageFolder: empty)
        let gone = ClipEntry(image: ClipImage(file: "gone.png", width: 1, height: 1, bytes: 1), date: Date(), source: nil, sourcePath: nil)
        #expect(!monitor.copy(gone, to: pasteboard))
        #expect(pasteboard.string(forType: .string) == "kept")
    }
}
