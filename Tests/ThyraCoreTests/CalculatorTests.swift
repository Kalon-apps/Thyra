import Testing
@testable import ThyraCore

@Suite struct CalculatorTests {
    @Test func evaluates() {
        #expect(Calculator.evaluate("1 + 2 * 3") == 7)
        #expect(Calculator.evaluate("(1 + 2) * 3") == 9)
        #expect(Calculator.evaluate("2 ^ 3 ^ 2") == 512)
        #expect(Calculator.evaluate("-2 ^ 2") == -4)
        #expect(Calculator.evaluate("10 / 4") == 2.5)
        #expect(Calculator.evaluate("7 % 3") == 1)
        #expect(Calculator.evaluate("3x4") == 12)
        #expect(Calculator.evaluate(".5 + .25") == 0.75)
    }

    @Test func ignoresNonCalculations() {
        #expect(Calculator.evaluate("42") == nil)
        #expect(Calculator.evaluate("safari") == nil)
        #expect(Calculator.evaluate("1 +") == nil)
        #expect(Calculator.evaluate("1 / 0") == nil)
        #expect(Calculator.evaluate("") == nil)
    }

    @Test func formats() {
        #expect(Calculator.format(7) == "7")
        #expect(Calculator.format(2.5) == "2.5")
        #expect(Calculator.format(1.0 / 3) == "0.333333333333")
        #expect(Calculator.format(-4) == "-4")
    }
}
