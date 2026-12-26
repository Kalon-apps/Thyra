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

/// Words spelled alike have an entry each. The texts are shaped like those of the system dictionaries, with invented words.
@Suite struct SpelledAlikeTests {
    private let one = "bim 1 | bɪm | noun 1 a wall along a river.", two = "bim 2 | bɪm | noun 1 a house for coins. ORIGIN invented."

    @Test func everyWordSpelledAlikeCounts() {
        let others = ["Bim | bɪm | noun a month", "bim, Ada | bɪm | (born 1900), a writer", "bimmer | (also bim) noun a car", one, two, "bim 3 noun a third"]
        #expect(DictionaryText.spelledAlike(one, word: "bim", among: others) == [one, others[0], two, others[5]])
        // Found by another of its forms.
        #expect(DictionaryText.spelledAlike(one, word: "bims", among: [one, two]) == [one, two])
        #expect(DictionaryText.spelledAlike(one, word: "Bim", among: [one, two]) == [one, two])
    }

    @Test func aThesaurusHasTheNumberAtTheWord() {
        let first = "bim1 noun 1 the bims of the lake. edge, side", second = "bim2 British English informal noun 1 a coin bim. vault"
        #expect(DictionaryText.spelledAlike(first, word: "bim", among: [first, second, "bimbam verb 1 to bim. ring"]) == [first, second])
    }

    @Test func aWordAloneStaysAlone() {
        let ran = "rin | rɪn | verb (past; ran | ran |) 1 to go fast"
        #expect(DictionaryText.spelledAlike(ran, word: "ran", among: [ran, "RAN abbreviation Royal Navy"]) == [ran])
        #expect(DictionaryText.spelledAlike("New Bim | njuː | a city", word: "new bim", among: ["New Bim | njuː | a city", "New Bimton | a town"]) == ["New Bim | njuː | a city"])
        // What macOS gives by its known call has to be among them; else they are not believed.
        #expect(DictionaryText.spelledAlike(one, word: "bim", among: [two]) == [one])
        #expect(DictionaryText.spelledAlike(one, word: "bim", among: []) == [one])
    }
}
