import Testing
@testable import ThyraCore

@Suite struct TypewriteTests {
    @Test func preservesGraphemesAndDropsOnlyTrailingBreaks() {
        let text = "👩🏽‍💻\r\ne\u{301}\u{2028}\t\r\u{85}\u{2029}"
        #expect(Typewrite.strokes(text) == [.text("👩🏽‍💻"), .key(36), .text("e\u{301}"), .key(36), .key(48)])
        #expect(Typewrite.strokes("\r\n\u{B}\u{C}").isEmpty)
        #expect(Typewrite.strokes("").isEmpty)
    }
}
