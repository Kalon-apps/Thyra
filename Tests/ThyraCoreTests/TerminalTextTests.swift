import Testing
@testable import ThyraCore

@Suite struct TerminalTextTests {
    @Test func readsColorsAndStyles() {
        let lines = TerminalText.parse("\u{1B}[0m\u{1B}[38;2;215;119;87m ▐\u{1B}[0m\u{1B}[2C\u{1B}[1mClaude\u{1B}[0m\r\n\u{1B}[31;48;5;208mx\u{1B}]0;title\u{07}y\u{1B}(B\u{1B}[39;49mz\n")
        #expect(lines.count == 3 && lines[2].isEmpty)
        let first = lines[0]
        #expect(first.map(\.text) == [" ▐", "  ", "Claude"])
        #expect(first[0].style.foreground == .rgb(215, 119, 87))
        #expect(first[1].style == TerminalText.Style() && first[2].style.bold)
        #expect(lines[1].map(\.text) == ["xy", "z"])
        #expect(lines[1][0].style.foreground == .indexed(1) && lines[1][0].style.background == .indexed(208))
        #expect(lines[1][1].style == TerminalText.Style())
    }

    @Test func plainTextAndColonColors() {
        #expect(TerminalText.parse("a\tb").map { $0.map(\.text) } == [["a\tb"]])
        let colon = TerminalText.parse("\u{1B}[38:2::1:2:3;4mq")[0][0].style
        #expect(colon.foreground == .rgb(1, 2, 3) && colon.underline)
        #expect(TerminalText.Color.indexed(16).components == (0, 0, 0) && TerminalText.Color.indexed(231).components == (255, 255, 255))
        #expect(TerminalText.Color.indexed(232).components == (8, 8, 8))
    }
}
