import AppKit
import ThyraCore

/// The row under the pressed button, as it was then: the list may change before the drag begins.
struct PressedRow {
    let item: PanelItem
    let content: RowContent
    let frame: NSRect
    /// Where the button went down, in the window.
    let point: NSPoint
}

/// Rows dragged out of the launcher and dropped in other apps.
extension LauncherPanel: NSDraggingSource {
    var dragging: Bool { dragEndedAt == .infinity }

    override func mouseDragged(with event: NSEvent) {
        guard let row = pressed else { return super.mouseDragged(with: event) }
        let moved = hypot(event.locationInWindow.x - row.point.x, event.locationInWindow.y - row.point.y)
        // A click with a shaky hand is still a click.
        guard moved > 4 else { return }
        pressed = nil
        drag(row, event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let row = pressed else { return super.mouseUp(with: event) }
        pressed = nil
        launch(row.item)
    }

    private func drag(_ row: PressedRow, _ event: NSEvent) {
        refresh() // the dragged row is the chosen one
        let contents = row.item.drag?() ?? []
        guard !contents.isEmpty else { return showStatus("\(row.item.title) is no longer there") }
        let picture = RowView.picture(of: row.content, size: row.frame.size, style: style, background: NSColor(config.appearance.background).withAlphaComponent(1))
        // Under the pointer, also when the button went down beside a short title.
        let x = max(row.frame.minX, row.point.x - picture.size.width + 20)
        let items = contents.enumerated().map { i, content in
            let item = NSDraggingItem(pasteboardWriter: content)
            item.setDraggingFrame(NSRect(origin: NSPoint(x: x, y: row.frame.minY), size: picture.size), contents: i == 0 ? picture : nil)
            return item
        }
        dragEndedAt = .infinity
        startDrag(items, event)
    }

    /// A drop closes the launcher, as an action does. A drag that was given up leaves it open.
    func dragEnded(taken: Bool) {
        dragEndedAt = ProcessInfo.processInfo.systemUptime
        // An app that came to the front with the drop keeps the focus.
        if taken, isVisible { dismiss(restoreFocus: NSApp.isActive) }
    }

    /// Always a copy, also in Finder on the same disk and whatever keys are held.
    func operations(for context: NSDraggingContext) -> NSDragOperation { context == .outsideApplication ? .copy : [] }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        operations(for: context)
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragEnded(taken: !operation.isEmpty)
        if lostFocus { refocus() }
    }
}
