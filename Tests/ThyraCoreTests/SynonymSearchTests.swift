import Testing
@testable import ThyraCore

@Suite struct SynonymSearchTests {
    @Test func interleavesSensesAndDeduplicatesUnicode() {
        let senses = [
            Sense(partOfSpeech: "noun", text: "[usage] CAFÉ, coffee shop; British English informal, dated caff."),
            Sense(partOfSpeech: nil, text: "café, bistro; literary gathering place"),
        ]
        let choices = SynonymSearch.choices(senses, excluding: "BISTRO")
        #expect(choices == [
            Sense(partOfSpeech: "noun", text: "CAFÉ"),
            Sense(partOfSpeech: "noun", text: "coffee shop"),
            Sense(partOfSpeech: "noun", text: "caff"),
            Sense(partOfSpeech: nil, text: "gathering place"),
        ])
        #expect(SynonymSearch.choices([], excluding: "missing").isEmpty)
    }
}
