import Foundation
import Testing
import ThyraCore
@testable import Thyra

@Suite @MainActor struct DictionaryRecordsTests {
    /// With the dictionaries of this Mac, where they number words spelled alike, as the English ones do.
    @Test func allWordsSpelledAlikeAreLookedUp() throws {
        var numbered = 0
        for word in ["bank", "bear", "second", "row"] {
            guard let first = Dictionary.text(word, in: nil) else { continue }
            let texts = Dictionary.texts(word, in: nil)
            #expect(texts.first == first)
            guard first.hasPrefix(word + " 1 "), Dictionary.records != nil else { continue }
            numbered += 1
            #expect(texts.contains { $0.hasPrefix(word + " 2 ") }, "\(word)")
            let entry = Dictionary().lookup(word, definitions: "", thesaurus: "")
            #expect(entry.senses.count > DictionaryText.definitions(first).count, "\(word)")
        }
        print("words with a number on this Mac: \(numbered)")
    }

    @Test func withoutTheCallsOfMacOSTheFirstWordIsLeft() {
        for word in ["bank", "", "zzzxq", String(repeating: "x", count: 150)] {
            let first = Dictionary.text(word, in: nil)
            #expect(Dictionary.texts(word, in: nil, records: nil) == (first.map { [$0] } ?? []))
            #expect(Dictionary.texts(word, in: nil) { _, _ in [] } == (first.map { [$0] } ?? []))
            #expect(Dictionary.texts(word, in: nil).first == first)
        }
    }
}
