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

    /// What was copied in a file manager is put back as files, with their names beside them as before.
    @Test func copiedFilesComeBackAsFiles() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ["a.txt", "b.txt"].map { folder.appendingPathComponent($0).path }
        for file in files { try Data().write(to: URL(fileURLWithPath: file)) }
        let monitor = ClipboardMonitor(loadKey: nil, imageFolder: folder.appendingPathComponent("images"))
        let entry = ClipEntry(text: "a.txt\nb.txt", date: Date(), files: files)
        func copied() -> [String] {
            (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.path)
        }

        #expect(monitor.copy(entry, to: pasteboard))
        #expect(copied() == files)
        #expect(pasteboard.string(forType: .string) == entry.text)

        // One that is gone is left out; with none left the names are still there.
        try FileManager.default.removeItem(atPath: files[0])
        #expect(monitor.copy(entry, to: pasteboard))
        #expect(copied() == [files[1]])
        try FileManager.default.removeItem(atPath: files[1])
        #expect(monitor.copy(entry, to: pasteboard))
        #expect(copied().isEmpty)
        #expect(pasteboard.string(forType: .string) == entry.text)
    }

    /// A spreadsheet puts its cells on the clipboard as text and as a picture of them.
    @Test func textThatComesWithAPictureOfItIsKeptAsText() {
        #expect(ClipboardMonitor.textWins("a\t1\nb\t2"))
        #expect(ClipboardMonitor.textWins("see https://example.com/a.png here"))
        #expect(!ClipboardMonitor.textWins(nil))
        #expect(!ClipboardMonitor.textWins(" \n"))
        // A browser's "Copy Image" may add the image's address.
        #expect(!ClipboardMonitor.textWins("https://example.com/a.png\n"))
    }
}
