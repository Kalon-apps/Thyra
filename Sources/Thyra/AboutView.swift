import AppKit
import ThyraCore

/// The page of thyra:about: the picture, the name, and whose work it is. It is made when it is shown and goes
/// when something else is, and the picture with it.
final class AboutView: FlippedView {
    static let family = [(mark: "kalon", name: "Kalon, the status bar"), (mark: "galene", name: "Galene, the window manager"),
                         (mark: "theke", name: "Theke, the file manager")]

    init(frame: NSRect, appearance a: Config.Appearance, font: NSFont, info: [String: Any], resources: URL?) {
        super.init(frame: frame)
        let pad = a.padding, side = max(0, min(270, frame.width * 0.35, frame.height - pad * 2)).rounded()
        // The drawing keeps a margin of its own inside the picture, as every app icon does.
        let picture = NSImageView(frame: NSRect(x: pad, y: 0, width: side, height: side))
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.image = resources.flatMap { NSImage(contentsOf: $0.appendingPathComponent("AppIcon.icns")) }
        picture.setAccessibilityElement(false)

        let text = NSTextField(wrappingLabelWithString: "")
        text.attributedStringValue = words(a, font, info)
        text.cell?.truncatesLastVisibleLine = true
        let x = picture.frame.maxX + pad * 2, width = max(0, min(frame.width - x - pad * 3, 480))
        let wanted = ceil(text.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude)).height)

        let row = relatives(a, font, resources)
        let rowHeight = row.map(\.frame.height).max() ?? 0
        // The others of the family only where there is room for them.
        let left = picture.frame.minX + (side * 0.1).rounded()
        let fits = wanted + rowHeight + pad * 5 <= frame.height && left + (row.last?.frame.maxX ?? 0) + pad <= frame.width
        let free = frame.height - (fits ? rowHeight + pad * 2 : 0)
        let height = min(wanted, free - pad * 2)
        text.frame = NSRect(x: x, y: ((free - height) / 2).rounded(), width: width, height: height)
        picture.frame.origin.y = ((free - side) / 2).rounded()
        [picture, text].forEach(addSubview)
        guard fits else { return }
        for view in row {
            view.frame.origin.x += left
            view.frame.origin.y = (frame.height - pad * 2 - rowHeight + (rowHeight - view.frame.height) / 2).rounded()
            addSubview(view)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    private func words(_ a: Config.Appearance, _ font: NSFont, _ info: [String: Any]) -> NSAttributedString {
        let version = info["CFBundleShortVersionString"] as? String ?? "development build"
        let commit = (info["ThyraCommit"] as? String).map { " (\($0))" } ?? ""
        let bright = NSColor(a.foreground), quiet = NSColor(a.dimmed), all = NSMutableAttributedString()
        func add(_ line: String, _ size: Double, _ color: NSColor, after: Double) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = a.fontSize * after
            style.lineSpacing = 2
            all.append(NSAttributedString(string: (all.length > 0 ? "\n" : "") + line, attributes: [
                .font: NSFont(descriptor: font.fontDescriptor, size: a.fontSize * size) ?? font, .foregroundColor: color, .paragraphStyle: style,
            ]))
        }
        add("Thyra", 2, bright, after: 0.2)
        add(Origin.meaning, 1, bright, after: 0.5)
        add(Origin.picture, 0.85, quiet, after: 0.5)
        add(Origin.purpose, 0.85, quiet, after: 1.1)
        add("Version \(version)\(commit)", 0.85, bright, after: 0.25)
        add(Origin.licence, 0.85, bright, after: 0.25)
        add("\(Origin.credit). \(Origin.note).", 0.85, bright, after: 0)
        return all
    }

    /// The marks of the others with their names, one beside the other from 0.
    private func relatives(_ a: Config.Appearance, _ font: NSFont, _ resources: URL?) -> [NSView] {
        var views: [NSView] = [], x = 0.0
        let size = (a.fontSize * 1.15).rounded()
        for one in Self.family {
            guard let mark = resources.flatMap({ NSImage(contentsOf: $0.appendingPathComponent("marks/\(one.mark).pdf")) }) else { continue }
            mark.isTemplate = true
            let picture = NSImageView(frame: NSRect(x: x, y: 0, width: size, height: size))
            picture.imageScaling = .scaleProportionallyUpOrDown
            picture.image = mark
            picture.contentTintColor = NSColor(a.dimmed)
            let name = NSTextField(labelWithString: one.name)
            name.font = NSFont(descriptor: font.fontDescriptor, size: a.fontSize * 0.75) ?? font
            name.textColor = NSColor(a.dimmed)
            name.sizeToFit()
            name.frame.origin.x = picture.frame.maxX + 6
            x = name.frame.maxX + a.padding * 2.5
            views += [picture, name]
        }
        return views
    }
}
