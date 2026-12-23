import Testing
@testable import ThyraCore

@Suite struct ByteSearchTests {
    @Test func firstMatchAtEveryAlignment() {
        for length in [1, 2, 3, 5, 15, 16, 17, 31, 32, 33, 80] {
            // Most positions have the right end bytes but the wrong middle.
            var needle = [UInt8](repeating: 42, count: length)
            needle[length / 2] = 7
            for offset in 0..<48 {
                let hay = [UInt8](repeating: 42, count: offset) + needle
                hay.withUnsafeBytes { text in
                    needle.withUnsafeBytes { pin in
                        #expect(ByteSearch.first(pin, in: text, from: 0) == offset)
                        #expect(ByteSearch.first(pin, in: text, from: offset / 2) == offset)
                        #expect(ByteSearch.first(pin, in: text, from: offset + 1) == nil)
                    }
                }
            }
        }
    }

    @Test func matchesOncePerRowWithoutCrossingBoundaries() {
        let rows = ["", "x", "ab", "aba", "baba", "", "abababa", "⌘👩‍💻", "⌘", "👩‍💻", String(repeating: "a", count: 65)]
        let corpus = Corpus(rows)
        for term in ["a", "aba", "bab", "ba", "xaba", "baba", "⌘👩‍💻", "👩‍💻", "aaaa", String(repeating: "a", count: 33)] {
            var hits: [Int] = []
            corpus.each(containing: term) { hits.append($0) }
            #expect(hits == rows.indices.filter { rows[$0].contains(term) })
        }
        Corpus([]).each(containing: "x") { _ in Issue.record("Match in empty index") }
        corpus.each(containing: "") { _ in Issue.record("Empty query matched") }
    }
}
