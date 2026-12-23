import Foundation

/// Evaluates typed arithmetic such as `2 * (3 + 4) ^ 2 / 7`: + - * / % ^, parentheses and unary minus.
/// Only text with at least one operator counts, so a bare number still searches for apps.
public enum Calculator {
    /// The value of `text`, or nil if it isn't a calculation or the answer isn't a finite number.
    public static func evaluate(_ text: String) -> Double? {
        var p = Parser(Array(text.utf8))
        guard let value = p.expression(), p.atEnd, p.sawOperator, value.isFinite else { return nil }
        return value
    }

    /// The answer as it is shown and copied: whole numbers without a decimal point, others to 12 significant digits.
    public static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        var s = String(format: "%.12g", value)
        if s.contains("e") { return s }
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s
    }

    private struct Parser {
        let bytes: [UInt8]
        var i = 0
        var sawOperator = false

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        var atEnd: Bool { mutating get { skipSpaces(); return i == bytes.count } }

        mutating func skipSpaces() { while i < bytes.count, bytes[i] == 0x20 || bytes[i] == 0x09 { i += 1 } }

        mutating func take(_ chars: String) -> UInt8? {
            skipSpaces()
            guard i < bytes.count, chars.utf8.contains(bytes[i]) else { return nil }
            i += 1
            return bytes[i - 1]
        }

        // expression := term (('+' | '-') term)*
        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while let op = take("+-") {
                sawOperator = true
                guard let rhs = term() else { return nil }
                value = op == UInt8(ascii: "+") ? value + rhs : value - rhs
            }
            return value
        }

        // term := power (('*' | 'x' | '/' | '%') power)*
        mutating func term() -> Double? {
            guard var value = unary() else { return nil }
            while let op = take("*x/%") {
                sawOperator = true
                guard let rhs = unary() else { return nil }
                switch op {
                case UInt8(ascii: "/"): value /= rhs
                case UInt8(ascii: "%"): value = value.truncatingRemainder(dividingBy: rhs)
                default: value *= rhs
                }
            }
            return value
        }

        // unary := '-' unary | '+' unary | power
        mutating func unary() -> Double? {
            if take("-") != nil { return unary().map { -$0 } }
            if take("+") != nil { return unary() }
            return power()
        }

        // power := atom ('^' unary)?   (right-associative, binds tighter than unary minus on its left)
        mutating func power() -> Double? {
            guard let base = atom() else { return nil }
            guard take("^") != nil else { return base }
            sawOperator = true
            guard let exponent = unary() else { return nil }
            return pow(base, exponent)
        }

        // atom := number | '(' expression ')'
        mutating func atom() -> Double? {
            if take("(") != nil {
                sawOperator = true
                guard let value = expression(), take(")") != nil else { return nil }
                return value
            }
            skipSpaces()
            let start = i
            while i < bytes.count, (bytes[i] >= 0x30 && bytes[i] <= 0x39) || bytes[i] == UInt8(ascii: ".") || bytes[i] == UInt8(ascii: "_") { i += 1 }
            guard i > start else { return nil }
            let digits = String(decoding: bytes[start..<i].filter { $0 != UInt8(ascii: "_") }, as: UTF8.self)
            return Double(digits)
        }
    }
}
