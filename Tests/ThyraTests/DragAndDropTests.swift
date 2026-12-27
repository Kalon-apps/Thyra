import AppKit
import Testing
import ThyraCore
@testable import Thyra

/// Every test has a pasteboard and folders of its own; no drag is really started.
@Suite @MainActor struct DraggedContentTests {
    private let folder: TestFolder
    private let board = NSPasteboard.withUniqueName()

    init() throws { folder = try TestFolder() }

    private func file(_ name: String, _ text: String = "x") throws -> URL {
        let url = folder.url.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A history with one picture in it, and the picture.
    private func picture() throws -> (ClipboardMonitor, ClipEntry, Data) {
        let pixels = try #require(IconCache.bitmap(px: 8, space: CGColorSpaceCreateDeviceRGB()) { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) })
        let png = try #require(NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]))
        try png.write(to: folder.url.appendingPathComponent("a.png"))
        let entry = ClipEntry(image: ClipImage(file: "a.png", width: 8, height: 8, bytes: png.count), date: Date())
        let monitor = ClipboardMonitor(history: ClipboardHistory(limit: 5, entries: [ClipEntry(text: "newer", date: Date()), entry]),
                                       loadKey: nil, imageFolder: folder.url)
        monitor.draggedFolder = folder.url.appendingPathComponent("dragged")
        return (monitor, entry, png)
    }

    @Test func textGoesAsTextAndTheHistoryStaysAsItIs() {
        defer { folder.remove(); board.releaseGlobally() }
        let entries = ["newest", "two\nlines"].map { ClipEntry(text: $0, date: Date()) }
        let monitor = ClipboardMonitor(history: ClipboardHistory(limit: 5, entries: entries), loadKey: nil, imageFolder: folder.url)
        board.clearContents()
        board.writeObjects(monitor.dragged(entries[1]))
        #expect(board.string(forType: .string) == "two\nlines")
        #expect(monitor.history.entries == entries)
    }

    @Test func aPictureIsReadAndItsFileMadeOnlyWhenAskedFor() throws {
        defer { folder.remove(); board.releaseGlobally() }
        let (monitor, entry, png) = try picture()
        board.clearContents()
        board.writeObjects(monitor.dragged(entry))
        #expect(board.types?.contains(.fileURL) == true && board.types?.contains(.png) == true && board.types?.contains(.tiff) == true)
        #expect(!FileManager.default.fileExists(atPath: monitor.draggedFolder.path))
        #expect(board.data(forType: .png) == png)
        #expect(NSImage(data: try #require(board.data(forType: .tiff)))?.isValid == true)
        #expect(!FileManager.default.fileExists(atPath: monitor.draggedFolder.path))
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        let made = try #require(urls?.first)
        #expect(try Data(contentsOf: made) == png)
        #expect(made.lastPathComponent.range(of: #"^Image \d{4}-\d\d-\d\d at \d\d\.\d\d\.\d\d\.png$"#, options: .regularExpression) != nil, "\(made.lastPathComponent)")
        #expect(monitor.history.entries.map(\.text) == ["newer", ""])

        // A chat may still read the file a while after the drop.
        monitor.removeDraggedPictures()
        #expect(FileManager.default.fileExists(atPath: made.path))
        monitor.removeDraggedPictures(now: Date() + 3601)
        #expect(!FileManager.default.fileExists(atPath: made.path))
        #expect(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("a.png").path))
    }

    @Test func aPictureThatIsGoneCannotBeDragged() throws {
        defer { folder.remove(); board.releaseGlobally() }
        let (monitor, entry, _) = try picture()
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("a.png"))
        #expect(monitor.dragged(entry).isEmpty)
    }

    @Test func copiedFilesGoTogetherAsFiles() throws {
        defer { folder.remove(); board.releaseGlobally() }
        let files = [try file("one.txt"), try file("two.txt")]
        let monitor = ClipboardMonitor(history: ClipboardHistory(limit: 5), loadKey: nil, imageFolder: folder.url.appendingPathComponent("images"))
        board.clearContents()
        // As Finder does: every file, and their names as text.
        board.writeObjects(files.map { url in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            item.setString(url.lastPathComponent, forType: .string)
            return item
        })
        monitor.read(board)
        let entry = try #require(monitor.history.entries.first)
        #expect(entry.files == files.map(\.path))

        func dragged() -> [String] {
            board.clearContents()
            board.writeObjects(monitor.dragged(entry))
            return (board.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).map(\.path)
        }
        #expect(dragged() == files.map(\.path))
        try FileManager.default.removeItem(at: files[0])
        #expect(dragged() == [files[1].path])
        try FileManager.default.removeItem(at: files[1])
        #expect(monitor.dragged(entry).isEmpty)
    }

    @Test func aSecretIsNotKeptAndSoCannotBeDragged() {
        defer { folder.remove(); board.releaseGlobally() }
        let monitor = ClipboardMonitor(history: ClipboardHistory(limit: 5), loadKey: nil, imageFolder: folder.url)
        SecretClipboard.copy("synthetic-secret", clearAfter: 0, pasteboard: board)
        monitor.read(board)
        #expect(monitor.history.entries.isEmpty)
    }

    @Test func rowsThatAreFilesCanBeDragged() throws {
        defer { folder.remove(); board.releaseGlobally() }
        let launcher = ToldLauncher(), url = try file("report.pdf")
        let found = FilesExtension(host: launcher.host).item(FileRow(FileSearch.Hit(path: url.path, lastUsed: nil, modified: nil), home: "/"))
        #expect((found.drag?() as? [NSURL])?.map(\.path) == [url.path])
        try FileManager.default.removeItem(at: url)
        #expect(found.drag?().isEmpty == true)

        let monitor = ClipboardMonitor(history: ClipboardHistory(limit: 5, entries: [ClipEntry(text: "a", date: Date())]), loadKey: nil, imageFolder: folder.url)
        let clips = ClipboardExtension(host: launcher.host, monitor: monitor)
        #expect(clips.mode.search("")[0].drag?() as? [NSString] == ["a"])
    }
}

@Suite @MainActor struct DragTests {
    private let panel: LauncherPanel
    private let log = Log()
    private final class Log { var ran: [String] = [], drags: [[NSDraggingItem]] = [] }

    init() {
        _ = NSApplication.shared
        panel = LauncherPanel(config: Config.standard)
        let log = log
        panel.startDrag = { items, _ in log.drags.append(items) }
        panel.preview(PanelMode(name: "test", placeholder: "") { _ in
            PanelResults((0..<4).map { i in
                var row = PanelItem(title: "Row \(i)") { log.ran.append("Row \(i)") }
                if i == 2 { row.drag = { [] } } else if i > 0 { row.drag = { ["Row \(i)" as NSString] } }
                return row
            })
        })
    }

    private func mouse(_ type: NSEvent.EventType, row: Int, right: CGFloat = 0) throws -> NSEvent {
        let frame = panel.rows[row].frame
        let point = try #require(panel.contentView).convert(NSPoint(x: frame.midX + right, y: frame.midY), to: nil)
        return try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func drag(row: Int) throws {
        panel.mouseDown(with: try mouse(.leftMouseDown, row: row))
        panel.mouseDragged(with: try mouse(.leftMouseDragged, row: row, right: 10))
    }

    @Test func aClickWithAShakyHandStillOpens() throws {
        defer { panel.dismiss(restoreFocus: false) }
        panel.mouseDown(with: try mouse(.leftMouseDown, row: 1))
        panel.mouseDragged(with: try mouse(.leftMouseDragged, row: 1, right: 2))
        #expect(log.ran.isEmpty && panel.isVisible)
        panel.mouseUp(with: try mouse(.leftMouseUp, row: 1, right: 2))
        #expect(log.ran == ["Row 1"] && log.drags.isEmpty && !panel.isVisible)
        panel.mouseUp(with: try mouse(.leftMouseUp, row: 1))
        #expect(log.ran == ["Row 1"])
    }

    @Test func aRowThatCannotBeDraggedOpensOnThePress() throws {
        defer { panel.dismiss(restoreFocus: false) }
        panel.mouseDown(with: try mouse(.leftMouseDown, row: 0))
        #expect(log.ran == ["Row 0"])
        panel.mouseDragged(with: try mouse(.leftMouseDragged, row: 0, right: 30))
        panel.mouseUp(with: try mouse(.leftMouseUp, row: 0))
        #expect(log.ran == ["Row 0"] && log.drags.isEmpty)
    }

    @Test func theRowUnderThePointerIsDraggedAndNotOpened() throws {
        defer { panel.dismiss(restoreFocus: false) }
        try drag(row: 3)
        panel.mouseDragged(with: try mouse(.leftMouseDragged, row: 3, right: 40))
        panel.mouseUp(with: try mouse(.leftMouseUp, row: 3, right: 40))
        #expect(log.drags.count == 1 && log.ran.isEmpty)
        let item = try #require(log.drags.first?.first)
        #expect(item.item as? String == "Row 3")
        // Pressed beside its short title, the row's picture is still under the pointer.
        let row = panel.rows[3].frame
        #expect(item.draggingFrame.contains(NSPoint(x: row.midX, y: row.midY)) && item.draggingFrame.width < row.width / 2)
        #expect(panel.selected == 3 && panel.selectionView.frame == panel.rows[3].frame)
    }

    @Test func theLauncherStaysUntilTheDropAndThenCloses() throws {
        defer { panel.dismiss(restoreFocus: false) }
        let left = Notification(name: NSWindow.didResignKeyNotification)
        try drag(row: 1)
        panel.windowDidResignKey(left)
        #expect(panel.isVisible)
        panel.dragEnded(taken: true)
        #expect(!panel.isVisible && log.ran.isEmpty)
    }

    @Test func aDragGivenUpLeavesTheLauncherOpen() throws {
        defer { panel.dismiss(restoreFocus: false) }
        try drag(row: 1)
        panel.dragEnded(taken: false)
        #expect(panel.isVisible)
        // From here on it closes for another app as always.
        panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        #expect(!panel.isVisible)
    }

    @Test func aFileThatIsGoneIsSaidSoAndNothingHappens() throws {
        defer { panel.dismiss(restoreFocus: false) }
        try drag(row: 2)
        #expect(log.drags.isEmpty && !panel.dragging && panel.statusText == "Row 2 is no longer there")
        panel.mouseUp(with: try mouse(.leftMouseUp, row: 2))
        #expect(log.ran.isEmpty && panel.isVisible)
    }

    @Test func aDropAlwaysMakesACopy() {
        #expect(panel.operations(for: .outsideApplication) == .copy)
        #expect(panel.operations(for: .withinApplication) == [])
    }

    @Test func anotherAppInFrontDoesNotCloseItWhileDragging() {
        #expect(!AppDelegate.closesForAnotherApp(recording: false, dragging: true, closeOnFocusLoss: true, staysOpen: false))
    }
}
