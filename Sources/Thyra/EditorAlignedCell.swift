import AppKit

/// A text field cell that draws its text where the field editor puts it. NSTextFieldCell draws the
/// text some points higher than the field editor does, so the text of the search bar jumped when it
/// lost focus, as when the actions menu (⌘K) opens.
final class EditorAlignedCell: NSTextFieldCell {
    /// A field with this cell.
    static func field() -> NSTextField {
        let field = NSTextField()
        let cell = EditorAlignedCell(textCell: "")
        cell.isEditable = true
        cell.isSelectable = true
        field.cell = cell
        return field
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        if (controlView as? NSTextField)?.currentEditor() != nil {
            return super.drawInterior(withFrame: cellFrame, in: controlView)
        }
        // The field editor's text container leaves 2 points of line fragment padding at each side.
        let rect = drawingRect(forBounds: cellFrame).insetBy(dx: 2, dy: 0)
        attributedStringValue.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
