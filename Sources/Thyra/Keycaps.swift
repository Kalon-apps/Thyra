import AppKit
import ThyraCore

/// Draws keys as small outlined caps, e.g. [⌥] [A], measuring each key once. Coordinates are flipped.
final class Keycaps {
    let font: NSFont
    let textColor: NSColor
    let borderColor: NSColor
    let capHeight: CGFloat

    private let gap: CGFloat = 4, inset: CGFloat = 5, minWidth: CGFloat = 18
    private let attributes: CFDictionary

    private struct Cap {
        let width: CGFloat
        /// Size of what is drawn inside: the text's line, or the symbol.
        let size: NSSize
        let line: CTLine?
        let ascent: CGFloat
        let image: NSImage?
        /// Where the symbol's drawn ink sits inside `size`, flipped (y down): symbols carry uneven padding.
        var ink = NSRect.zero
    }
    private var caps: [String: Cap] = [:]

    init(font: NSFont, textColor: NSColor, borderColor: NSColor) {
        self.font = font
        self.textColor = textColor
        self.borderColor = borderColor
        capHeight = ceil(font.ascender - font.descender) + 4
        attributes = [kCTFontAttributeName as String: font,
                      kCTForegroundColorAttributeName as String: textColor.cgColor] as CFDictionary
    }

    /// Keys drawn as an SF Symbol instead of text: Hyper (⌃⌥⇧⌘) is a small outlined diamond, and shift uses
    /// the SF shift arrow, since the font's ⇧ glyph is hard to read; it is scaled down to sit beside letters.
    private func symbol(for key: String) -> NSImage? {
        let name: String, scale: CGFloat, weight: NSFont.Weight, color: NSColor
        switch key.lowercased() {
        case "hyper": (name, scale, weight, color) = ("diamond", 0.72, .semibold, textColor)
        case "⇧": (name, scale, weight, color) = ("shift", 0.7, .medium, textColor)
        default: return nil
        }
        return NSImage(systemSymbolName: name, accessibilityDescription: key)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: font.pointSize * scale, weight: weight)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color])))
    }

    /// The bounds of the image's visible pixels, in its own points (y up); the whole image if it has none.
    private static func inkBounds(_ image: NSImage) -> NSRect {
        let scale: CGFloat = 4, w = Int(ceil(image.size.width * scale)), h = Int(ceil(image.size.height * scale))
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return NSRect(origin: .zero, size: image.size) }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return NSRect(origin: .zero, size: image.size) }
        var minX = w, maxX = -1, minRow = h, maxRow = -1
        for row in 0..<h { for x in 0..<w where data[row * w + x] > 40 {
            minX = min(minX, x); maxX = max(maxX, x); minRow = min(minRow, row); maxRow = max(maxRow, row)
        } }
        guard maxX >= 0 else { return NSRect(origin: .zero, size: image.size) }
        // Bitmap rows run top down in memory.
        return NSRect(x: CGFloat(minX) / scale, y: CGFloat(h - 1 - maxRow) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxRow - minRow + 1) / scale)
    }

    private func cap(_ key: String) -> Cap {
        if let hit = caps[key] { return hit }
        let cap: Cap
        if let image = symbol(for: key) {
            // The symbol's size, shrunk if needed to leave a 3pt margin inside its cap.
            let room = capHeight - 6, s = image.size
            let size = s.height > room ? NSSize(width: s.width * room / s.height, height: room) : s
            let k = size.width / s.width, b = Self.inkBounds(image)
            let ink = NSRect(x: b.minX * k, y: (s.height - b.maxY) * k, width: b.width * k, height: b.height * k)
            cap = Cap(width: max(minWidth, ceil(size.width) + inset * 2), size: size, line: nil, ascent: 0, image: image, ink: ink)
        } else {
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, key as CFString, attributes))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            cap = Cap(width: max(minWidth, ceil(width) + inset * 2),
                      size: NSSize(width: width, height: ascent + descent + leading), line: line, ascent: ascent, image: nil)
        }
        caps[key] = cap
        return cap
    }

    func size(_ keys: [String]) -> NSSize {
        guard !keys.isEmpty else { return .zero }
        var width = gap * CGFloat(keys.count - 1)
        for k in keys { width += cap(k).width }
        return NSSize(width: width, height: capHeight)
    }

    /// Draws the caps with their top left corner at `origin`. The context's text matrix must be flipped.
    func draw(_ keys: [String], at origin: NSPoint, in ctx: CGContext) {
        guard !keys.isEmpty else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setShouldAntialias(true)

        // Snap the outer edge once. Cap widths and gaps are whole points, even at 2x.
        let pixel = ctx.convertToDeviceSpace(origin)
        let start = ctx.convertToUserSpace(CGPoint(x: pixel.x.rounded(), y: pixel.y.rounded()))
        var x = start.x
        let stroke: CGFloat = 1.5
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(stroke)
        for k in keys {
            let c = cap(k)
            let box = NSRect(x: x, y: start.y, width: c.width, height: capHeight)
                .insetBy(dx: stroke / 2, dy: stroke / 2)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.strokePath()
            if let image = c.image {
                // Symbols are drawn by AppKit, which needs its own context around ours when a row is drawing.
                let current = NSGraphicsContext.current
                let wrap = current?.cgContext !== ctx
                if wrap { NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true) }
                // Centre the ink, not the image's padded frame.
                image.draw(in: NSRect(x: box.midX - c.ink.midX, y: box.midY - c.ink.midY,
                                      width: c.size.width, height: c.size.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                if wrap { NSGraphicsContext.current = current }
            } else if let line = c.line {
                // The line's top sits on a whole point, as drawing a string at a point puts it.
                ctx.textPosition = CGPoint(x: box.midX - c.size.width / 2, y: (box.midY - c.size.height / 2).rounded(.down) + c.ascent)
                CTLineDraw(line, ctx)
            }
            x += c.width + gap
        }
    }
}

/// Key caps as a view of their own, for the footer and the actions menu.
/// Draws into a compact 8-bit CGImage via updateLayer() instead of an AppKit rgba64 backing store.
final class KeycapsView: NSView {
    var keys: [String] = [] {
        didSet { if keys != oldValue { invalidateIntrinsicContentSize(); drawn = nil; needsDisplay = true } }
    }
    var font = NSFont.systemFont(ofSize: 11) { didSet { restyle() } }
    var textColor = NSColor.labelColor { didSet { restyle() } }
    var borderColor = NSColor.separatorColor { didSet { restyle() } }

    private var made: Keycaps?
    private var caps: Keycaps {
        if let made { return made }
        let caps = Keycaps(font: font, textColor: textColor, borderColor: borderColor)
        made = caps
        return caps
    }
    private struct Drawn: Equatable {
        let keys: [String]
        let size: CGSize
        let scale: CGFloat
    }
    private var drawn: Drawn?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func restyle() {
        made = nil
        drawn = nil
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override var intrinsicContentSize: NSSize { caps.size(keys) }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { drawn = nil; needsDisplay = true }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        drawn = nil
        needsDisplay = true
    }

    override func updateLayer() {
        guard let layer, let window else { return }
        let scale = window.backingScaleFactor
        let state = Drawn(keys: keys, size: bounds.size, scale: scale)
        if drawn == state { return }
        drawn = state
        let w = Int((bounds.width * scale).rounded()), h = Int((bounds.height * scale).rounded())
        guard !keys.isEmpty, w > 0, h > 0 else { layer.contents = nil; return }
        let space = window.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let bpr = w * 4, size = bpr * h
        guard let pixels = calloc(size, 1) else { return }
        guard let ctx = CGContext(data: pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr,
                                  space: space, bitmapInfo: IconCache.bitmapInfo),
              let provider = CGDataProvider(dataInfo: nil, data: pixels, size: size,
                                            releaseData: { _, data, _ in free(UnsafeMutableRawPointer(mutating: data)) })
        else { free(pixels); return }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        caps.draw(keys, at: NSPoint(x: 0, y: (bounds.height - caps.capHeight) / 2), in: ctx)
        let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bpr, space: space,
                          bitmapInfo: CGBitmapInfo(rawValue: IconCache.bitmapInfo), provider: provider,
                          decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        if layer.contentsScale != scale { layer.contentsScale = scale }
        layer.contents = img
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        caps.draw(keys, at: NSPoint(x: 0, y: (bounds.height - caps.capHeight) / 2), in: ctx)
    }
}
