import AppKit
import ThyraCore

/// Draws the visible cells in one view and shows the selected item's details below them.
final class PanelGridView: FlippedView {
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private var cells: [String] = []
    private var selected: Int?
    private var layout = PanelGrid(width: 1, height: 1, cellSize: 1)
    private var foreground = NSColor.labelColor
    private var selection = NSColor.selectedContentBackgroundColor
    private var attributes: [NSAttributedString.Key: Any] = [:]
    private var lineHeight: CGFloat = 0
    private var padding: CGFloat = 0

    var detailHeight: CGFloat { lineHeight * 2 + padding * 2 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
    }

    required init?(coder: NSCoder) { fatalError("PanelGridView has no nib") }

    func style(_ appearance: Config.Appearance, font: NSFont) {
        foreground = NSColor(appearance.foreground)
        selection = NSColor(appearance.selection)
        padding = appearance.padding
        title.font = font
        title.textColor = foreground
        detail.font = font
        detail.textColor = NSColor(appearance.dimmed)
        lineHeight = LauncherPanel.lineHeight(font)
        attributes = [:]
        needsDisplay = true
    }

    func show(_ cells: [String], selected: Int?, title: String, detail: String, layout: PanelGrid) {
        if self.cells != cells || self.layout.cellWidth != layout.cellWidth || self.layout.cellHeight != layout.cellHeight
            || self.layout.columns != layout.columns || attributes.isEmpty {
            self.cells = cells
            self.layout = layout
            attributes = [
                .font: NSFont.systemFont(ofSize: max(1, min(layout.cellWidth, layout.cellHeight) * 0.56)),
                .foregroundColor: foreground,
            ]
            needsDisplay = true
        } else if self.selected != selected {
            if let old = self.selected { setNeedsDisplay(cellFrame(old)) }
            if let selected { setNeedsDisplay(cellFrame(selected)) }
        }
        self.selected = selected

        if self.title.stringValue != title { self.title.stringValue = title }
        if self.detail.stringValue != detail { self.detail.stringValue = detail }
        let y = Double(layout.rowCount(for: cells.count)) * layout.cellHeight + padding
        self.title.frame = NSRect(x: 0, y: y, width: bounds.width, height: lineHeight)
        self.detail.frame = self.title.frame.offsetBy(dx: 0, dy: lineHeight)
    }

    private func cellFrame(_ index: Int) -> NSRect {
        NSRect(x: Double(index % layout.columns) * layout.cellWidth,
               y: Double(index / layout.columns) * layout.cellHeight,
               width: layout.cellWidth, height: layout.cellHeight)
    }

    func cell(at point: NSPoint) -> Int? {
        guard bounds.contains(point), layout.cellWidth > 0, layout.cellHeight > 0,
              point.y < Double(layout.rowCount(for: cells.count)) * layout.cellHeight else { return nil }
        let index = Int(point.y / layout.cellHeight) * layout.columns + Int(point.x / layout.cellWidth)
        return cells.indices.contains(index) ? index : nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        for (index, cell) in cells.enumerated() {
            let frame = cellFrame(index)
            guard frame.intersects(dirtyRect) else { continue }

            if index == selected {
                selection.setFill()
                NSBezierPath(roundedRect: frame.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6).fill()
            }
            let glyph = cell as NSString
            var style = attributes
            var size = glyph.size(withAttributes: style)
            let room = max(1, frame.width - 6)
            if size.width > room, let font = style[.font] as? NSFont {
                style[.font] = NSFont.systemFont(ofSize: max(1, font.pointSize * room / size.width))
                size = glyph.size(withAttributes: style)
            }
            glyph.draw(at: NSPoint(x: (frame.midX - size.width / 2).rounded(),
                                   y: (frame.midY - size.height / 2).rounded()), withAttributes: style)
        }
    }
}
