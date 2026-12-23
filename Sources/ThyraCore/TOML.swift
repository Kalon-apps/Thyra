import Foundation

/// A value from the subset of TOML that Thyra understands:
/// tables, dotted/quoted keys, strings, integers, floats, booleans, arrays and inline tables.
public enum TOMLValue: Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([TOMLValue])
    case table([String: TOMLValue])

    public var string: String? { if case .string(let v) = self { return v }; return nil }
    public var int: Int? { if case .int(let v) = self { return v }; return nil }
    public var double: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        default: return nil
        }
    }
    public var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
    public var array: [TOMLValue]? { if case .array(let v) = self { return v }; return nil }
    public var table: [String: TOMLValue]? { if case .table(let v) = self { return v }; return nil }

    public subscript(key: String) -> TOMLValue? { table?[key] }
}

public struct TOMLError: Error, CustomStringConvertible, Equatable {
    public let message: String
    public let line: Int
    public var description: String { "line \(line): \(message)" }
}

public struct TOMLParser {
    private let chars: [Character]
    private var i = 0
    private var line = 1

    public static func parse(_ text: String) throws -> [String: TOMLValue] {
        var parser = TOMLParser(chars: Array(text.replacingOccurrences(of: "\r\n", with: "\n")))
        return try parser.document()
    }

    private init(chars: [Character]) { self.chars = chars }

    private var peek: Character? { i < chars.count ? chars[i] : nil }

    private mutating func advance() {
        if chars[i] == "\n" { line += 1 }
        i += 1
    }

    private func fail(_ message: String) -> TOMLError { TOMLError(message: message, line: line) }

    private mutating func expect(_ c: Character) throws {
        guard peek == c else { throw fail("expected '\(c)'") }
        advance()
    }

    private mutating func skipInlineSpace() {
        while let c = peek, c == " " || c == "\t" { advance() }
    }

    private mutating func skipComment() {
        if peek == "#" { while let c = peek, c != "\n" { advance() } }
    }

    /// Skips whitespace, newlines and comments.
    private mutating func skipTrivia() {
        while let c = peek {
            if c == " " || c == "\t" || c == "\n" || c == "\r" { advance() }
            else if c == "#" { skipComment() }
            else { break }
        }
    }

    private mutating func endOfLine() throws {
        skipInlineSpace()
        skipComment()
        if peek == "\r" { advance() }
        guard peek == nil || peek == "\n" else { throw fail("unexpected '\(peek!)' after value") }
    }

    private mutating func document() throws -> [String: TOMLValue] {
        var root: [String: TOMLValue] = [:]
        var current: [String] = []
        while true {
            skipTrivia()
            guard let c = peek else { break }
            if c == "[" {
                advance()
                skipInlineSpace()
                current = try keyPath()
                skipInlineSpace()
                try expect("]")
                try Self.insert(&root, current[...], nil, line: line)
            } else {
                let path = try keyPath()
                skipInlineSpace()
                try expect("=")
                skipInlineSpace()
                let v = try value()
                try Self.insert(&root, (current + path)[...], v, line: line)
            }
            try endOfLine()
        }
        return root
    }

    /// Inserts a value at a key path; a nil value only makes sure the table exists.
    private static func insert(_ dict: inout [String: TOMLValue], _ path: ArraySlice<String>,
                               _ value: TOMLValue?, line: Int) throws {
        guard let key = path.first else { return }
        let rest = path.dropFirst()
        if rest.isEmpty, let value {
            guard dict[key] == nil else { throw TOMLError(message: "duplicate key '\(key)'", line: line) }
            dict[key] = value
            return
        }
        var sub: [String: TOMLValue]
        switch dict[key] {
        case nil: sub = [:]
        case .table(let t)?: sub = t
        default: throw TOMLError(message: "'\(key)' is not a table", line: line)
        }
        try insert(&sub, rest, value, line: line)
        dict[key] = .table(sub)
    }

    private mutating func keyPath() throws -> [String] {
        var parts = [try key()]
        skipInlineSpace()
        while peek == "." {
            advance()
            skipInlineSpace()
            parts.append(try key())
            skipInlineSpace()
        }
        return parts
    }

    private mutating func key() throws -> String {
        if peek == "\"" { return try basicString() }
        if peek == "'" { return try literalString() }
        var s = ""
        while let c = peek, c.isLetter || c.isNumber || c == "_" || c == "-" { s.append(c); advance() }
        guard !s.isEmpty else { throw fail("expected a key") }
        return s
    }

    private mutating func value() throws -> TOMLValue {
        guard let c = peek else { throw fail("expected a value") }
        switch c {
        case "\"": return .string(try basicString())
        case "'": return .string(try literalString())
        case "[": return try arrayValue()
        case "{": return try inlineTable()
        default: return try scalar()
        }
    }

    private mutating func basicString() throws -> String {
        try expect("\"")
        var s = ""
        while true {
            guard let c = peek, c != "\n" else { throw fail("unterminated string") }
            advance()
            if c == "\"" { return s }
            if c == "\\" {
                guard let e = peek, e != "\n" else { throw fail("unterminated string") }
                advance()
                switch e {
                case "b": s.append("\u{8}")
                case "f": s.append("\u{C}")
                case "n": s.append("\n")
                case "t": s.append("\t")
                case "r": s.append("\r")
                case "\"": s.append("\"")
                case "\\": s.append("\\")
                case "u", "U":
                    let n = e == "u" ? 4 : 8
                    var hex = ""
                    for _ in 0..<n {
                        guard let h = peek, h.isHexDigit else { throw fail("invalid unicode escape") }
                        hex.append(h)
                        advance()
                    }
                    guard let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) else {
                        throw fail("invalid unicode escape")
                    }
                    s.unicodeScalars.append(scalar)
                default: throw fail("invalid escape '\\\(e)'")
                }
            } else {
                s.append(c)
            }
        }
    }

    private mutating func literalString() throws -> String {
        try expect("'")
        var s = ""
        while true {
            guard let c = peek, c != "\n" else { throw fail("unterminated string") }
            advance()
            if c == "'" { return s }
            s.append(c)
        }
    }

    private mutating func arrayValue() throws -> TOMLValue {
        try expect("[")
        var items: [TOMLValue] = []
        while true {
            skipTrivia()
            if peek == "]" { advance(); return .array(items) }
            items.append(try value())
            skipTrivia()
            if peek == "," { advance() }
            else if peek == "]" { advance(); return .array(items) }
            else { throw fail("expected ',' or ']' in array") }
        }
    }

    private mutating func inlineTable() throws -> TOMLValue {
        try expect("{")
        var dict: [String: TOMLValue] = [:]
        skipInlineSpace()
        if peek == "}" { advance(); return .table(dict) }
        while true {
            skipInlineSpace()
            let path = try keyPath()
            try expect("=")
            skipInlineSpace()
            try Self.insert(&dict, path[...], try value(), line: line)
            skipInlineSpace()
            if peek == "," { advance() }
            else if peek == "}" { advance(); return .table(dict) }
            else { throw fail("expected ',' or '}' in inline table") }
        }
    }

    private static let scalarEnd: Set<Character> = [" ", "\t", "\r", "\n", ",", "]", "}", "#"]

    private mutating func scalar() throws -> TOMLValue {
        var s = ""
        while let c = peek, !TOMLParser.scalarEnd.contains(c) { s.append(c); advance() }
        switch s {
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "": throw fail("expected a value")
        default: break
        }
        let digits = s.replacingOccurrences(of: "_", with: "")
        if let v = Int(digits) { return .int(v) }
        if let v = Double(digits) { return .double(v) }
        throw fail("invalid value '\(s)'")
    }
}

extension TOMLValue {
    /// Recursively merges overlay on top of base; tables merge, everything else is replaced.
    public static func merge(_ base: [String: TOMLValue], _ overlay: [String: TOMLValue]) -> [String: TOMLValue] {
        var out = base
        for (k, v) in overlay {
            if case .table(let b)? = out[k], case .table(let o) = v {
                out[k] = .table(merge(b, o))
            } else {
                out[k] = v
            }
        }
        return out
    }
}
