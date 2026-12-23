import Foundation

/// How a picked color is written when copied.
public enum ColorFormat: String, CaseIterable {
    case hex, rgb, hsl

    /// Formats sRGB components in 0...1.
    public func string(_ c: PickedColor) -> String {
        let r = Int((c.r * 255).rounded()), g = Int((c.g * 255).rounded()), b = Int((c.b * 255).rounded())
        switch self {
        case .hex:
            return String(format: "#%02X%02X%02X", r, g, b)
        case .rgb:
            return "rgb(\(r), \(g), \(b))"
        case .hsl:
            let (h, s, l) = c.hsl
            return "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
        }
    }
}

/// A color taken from the screen, in sRGB.
public struct PickedColor: Codable, Equatable {
    public let r, g, b: Double
    public var date: Date

    public init(r: Double, g: Double, b: Double, date: Date = Date()) {
        self.r = r; self.g = g; self.b = b; self.date = date
    }

    public static func == (a: PickedColor, b: PickedColor) -> Bool {
        ColorFormat.hex.string(a) == ColorFormat.hex.string(b)
    }

    /// Hue in degrees, saturation and lightness in 0...1.
    public var hsl: (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2, d = mx - mn
        guard d > 0 else { return (0, 0, l) }
        let s = d / (1 - abs(2 * l - 1))
        var h: Double
        switch mx {
        case r: h = ((g - b) / d).truncatingRemainder(dividingBy: 6)
        case g: h = (b - r) / d + 2
        default: h = (r - g) / d + 4
        }
        h *= 60
        if h < 0 { h += 360 }
        return (h, s, l)
    }
}

/// Recently picked colors, newest first, without duplicates.
public struct ColorHistory {
    public private(set) var entries: [PickedColor]
    public var limit: Int { didSet { trim() } }

    public init(limit: Int, entries: [PickedColor] = []) {
        self.limit = max(1, limit)
        self.entries = entries
        trim()
    }

    public mutating func add(_ color: PickedColor) {
        entries.removeAll { $0 == color }
        entries.insert(color, at: 0)
        trim()
    }

    private mutating func trim() {
        if entries.count > limit { entries.removeLast(entries.count - limit) }
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(entries).write(to: url, options: [.atomic])
    }

    public static func load(from url: URL, limit: Int) throws -> ColorHistory {
        guard FileManager.default.fileExists(atPath: url.path) else { return ColorHistory(limit: limit) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return ColorHistory(limit: limit, entries: try decoder.decode([PickedColor].self, from: Data(contentsOf: url)))
    }

    /// Next to the clipboard history: `$XDG_DATA_HOME/thyra/colors.json`.
    public static var storeURL: URL {
        ClipboardHistory.storeURL.deletingLastPathComponent().appendingPathComponent("colors.json")
    }
}
