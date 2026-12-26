import AppKit
import ThyraCore

/// Picks colors from anywhere on screen with the system magnifier (NSColorSampler, which needs no
/// screen-recording permission), copies them in the configured format and remembers them.
@MainActor
final class ColorPicker {
    private(set) var history = ColorHistory(limit: 50)
    private var settings = Config.standard.colorPicker
    private var sampler: NSColorSampler?
    private var swatches: [String: NSImage] = [:]

    private let url: URL

    init(url: URL = ColorHistory.storeURL) {
        self.url = url
        // All of them: the configured number is not known until `apply`, which cuts to it.
        let limit = Int.max
        history = StoredFile.load(url, or: ColorHistory(limit: limit)) { try ColorHistory.load(from: $0, limit: limit) }
    }

    func apply(_ settings: Config.ColorPicker) {
        self.settings = settings
        history.limit = settings.maxItems
    }

    func text(_ color: PickedColor) -> String { settings.format.string(color) }

    /// Shows the magnifier; a click copies and records the color, Escape cancels.
    func pick() {
        let sampler = NSColorSampler()
        self.sampler = sampler
        sampler.show { [weak self] picked in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sampler = nil
                guard let c = picked?.usingColorSpace(.sRGB) else { return }
                let color = PickedColor(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
                self.history.add(color)
                self.save()
                self.copy(color)
            }
        }
    }

    func copy(_ color: PickedColor) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text(color), forType: .string)
    }

    /// A rounded square filled with the color, for result rows.
    func swatch(_ color: PickedColor, size: CGFloat, border: NSColor) -> NSImage {
        let key = "\(ColorFormat.hex.string(color))-\(size)"
        if let hit = swatches[key] { return hit }
        let fill = NSColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1)
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), xRadius: size * 0.22, yRadius: size * 0.22)
            fill.setFill()
            path.fill()
            border.setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
        swatches[key] = image
        return image
    }

    private func save() {
        do { try history.save(to: url) } catch { NSLog("thyra: could not save colors: \(error)") }
    }
}
