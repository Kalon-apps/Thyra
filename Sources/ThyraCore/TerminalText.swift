/// A terminal's text with its escape sequences (Rex's "vt" format) read into lines of styled runs.
/// Colors and styles (SGR) are kept, cursor-forward becomes spaces, every other sequence is dropped.
public enum TerminalText {
    public enum Color: Equatable, Sendable {
        /// One of the 256 palette colors; 0–15 are the terminal's named colors.
        case indexed(Int)
        case rgb(Int, Int, Int)

        /// The color as red, green and blue from 0 to 255, xterm's palette for indexed ones.
        public var components: (r: Int, g: Int, b: Int) {
            switch self {
            case .rgb(let r, let g, let b): return (r, g, b)
            case .indexed(let i) where i < 16: return TerminalText.named[i]
            case .indexed(let i) where i < 232:
                let level = [0, 95, 135, 175, 215, 255], n = i - 16
                return (level[n / 36], level[n / 6 % 6], level[n % 6])
            case .indexed(let i):
                let v = 8 + (min(i, 255) - 232) * 10
                return (v, v, v)
            }
        }
    }

    public struct Style: Equatable, Sendable {
        /// nil is the terminal's default.
        public var foreground: Color?
        public var background: Color?
        public var bold = false, dim = false, italic = false, underline = false, strike = false, inverse = false
        public init() {}
    }

    public struct Run: Equatable, Sendable {
        public var text: String
        public var style: Style
    }

    static let named: [(r: Int, g: Int, b: Int)] = [
        (0, 0, 0), (205, 49, 49), (13, 188, 121), (229, 229, 16), (36, 114, 200), (188, 63, 188), (17, 168, 205), (229, 229, 229),
        (102, 102, 102), (241, 76, 76), (35, 209, 139), (245, 245, 67), (59, 142, 234), (214, 112, 214), (41, 184, 219), (255, 255, 255),
    ]

    /// The lines of the text, each a list of runs that share a style; a line may have no runs.
    public static func parse(_ s: String) -> [[Run]] {
        var lines: [[Run]] = [], line: [Run] = [], style = Style()
        func put(_ text: String, _ st: Style) {
            guard !text.isEmpty else { return }
            if let last = line.last, last.style == st { line[line.count - 1].text += text } else { line.append(Run(text: text, style: st)) }
        }
        let u = Array(s.unicodeScalars)
        var i = 0, pending = ""
        func flush() { put(pending, style); pending = "" }
        while i < u.count {
            let c = u[i]
            switch c {
            case "\u{1B}":
                flush()
                i += 1
                guard i < u.count else { break }
                switch u[i] {
                case "[":
                    // CSI: parameters up to a final byte from @ to ~.
                    var params = ""
                    i += 1
                    while i < u.count, !(0x40...0x7E).contains(u[i].value) { params.unicodeScalars.append(u[i]); i += 1 }
                    guard i < u.count else { break }
                    switch u[i] {
                    case "m" where !params.hasPrefix("?") && !params.hasPrefix(">"): sgr(params, &style)
                    case "C":
                        var gap = style
                        gap.background = nil; gap.underline = false; gap.strike = false; gap.inverse = false
                        put(String(repeating: " ", count: max(1, Int(params) ?? 1)), gap)
                    default: break
                    }
                case "]", "P", "_", "^", "X":
                    // A string ended by BEL or ESC \.
                    i += 1
                    while i < u.count, u[i] != "\u{07}", !(u[i] == "\u{1B}" && i + 1 < u.count && u[i + 1] == "\\") { i += 1 }
                    if i < u.count, u[i] == "\u{1B}" { i += 1 }
                case "(", ")", "*", "+", "#", "%": i += 1   // one more byte names the character set
                default: break
                }
            case "\n":
                flush()
                lines.append(line)
                line = []
            case "\t": pending.unicodeScalars.append(c)
            default:
                if c.value >= 0x20, c.value != 0x7F { pending.unicodeScalars.append(c) }
            }
            i += 1
        }
        flush()
        lines.append(line)
        return lines
    }

    /// Applies "Select Graphic Rendition" parameters, e.g. "1;38;2;255;0;0" or "38:5:208".
    static func sgr(_ params: String, _ st: inout Style) {
        // Each group is split on ":" too, so 38:2::r:g:b and 38;2;r;g;b both read.
        var groups = params.split(separator: ";", omittingEmptySubsequences: false).map {
            $0.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        }
        if groups.isEmpty { groups = [[0]] }
        var g = 0
        func color(_ sub: [Int?]) -> Color? {
            // Colon form: everything is in this group.
            if sub.count > 1 {
                if sub[1] == 5, sub.count > 2, let n = sub[2] { return .indexed(n) }
                if sub[1] == 2 {
                    let v = sub.dropFirst(2).compactMap { $0 }
                    if v.count >= 3 { return .rgb(v[v.count - 3], v[v.count - 2], v[v.count - 1]) }
                }
                return nil
            }
            // Semicolon form: the values are the next groups.
            func next() -> Int? { g += 1; return g < groups.count ? groups[g].first ?? nil : nil }
            switch next() {
            case 5: return next().map { .indexed($0) }
            case 2:
                guard let r = next(), let gr = next(), let b = next() else { return nil }
                return .rgb(r, gr, b)
            default: return nil
            }
        }
        while g < groups.count {
            let sub = groups[g]
            switch sub.first.flatMap({ $0 }) ?? 0 {
            case 0: st = Style()
            case 1: st.bold = true
            case 2: st.dim = true
            case 3: st.italic = true
            case 4: st.underline = sub.count < 2 || sub[1] != 0
            case 7: st.inverse = true
            case 9: st.strike = true
            case 21: st.underline = true
            case 22: st.bold = false; st.dim = false
            case 23: st.italic = false
            case 24: st.underline = false
            case 27: st.inverse = false
            case 29: st.strike = false
            case let n where (30...37).contains(n): st.foreground = .indexed(n - 30)
            case 38: st.foreground = color(sub)
            case 39: st.foreground = nil
            case let n where (40...47).contains(n): st.background = .indexed(n - 40)
            case 48: st.background = color(sub)
            case 49: st.background = nil
            case let n where (90...97).contains(n): st.foreground = .indexed(n - 90 + 8)
            case let n where (100...107).contains(n): st.background = .indexed(n - 100 + 8)
            default: break
            }
            g += 1
        }
    }
}
