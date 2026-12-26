import Testing
@testable import ThyraCore

/// Entries shaped like the system dictionary's, with invented text.
@Suite struct DictionaryShapeTests {
    private func gloss(_ text: String) -> [String] { DictionaryText.definitions(text).map { "\($0.partOfSpeech ?? "-"): \($0.text)" } }

    @Test func partsOfSpeechOfTwoWordsOrWithACommaBeginABlock() {
        #expect(gloss("tenth | tɛnθ | ordinal number 1 after the ninth. verb to divide by ten.")
                == ["ordinal number: after the ninth", "verb: to divide by ten"])
        #expect(gloss("some | sʌm | determiner, adjective a little of. pronoun a few of them")
                == ["determiner: a little of", "pronoun: a few of them"])
        #expect(gloss("may | meɪ | modal verb expressing a wish. noun a blossom")
                == ["modal verb: expressing a wish", "noun: a blossom"])
    }

    @Test func aColonInsideBracketsDoesNotEndAMeaning() {
        #expect(gloss("one | wʌn | cardinal number (Roman numeral: i, I) the lowest number: one apple.")
                == ["cardinal number: (Roman numeral: i, I) the lowest number"])
    }

    @Test func thePronunciationAloneIsNoMeaning() {
        #expect(gloss("noun | naʊn | noun a naming word.") == ["noun: a naming word"])
    }
}
