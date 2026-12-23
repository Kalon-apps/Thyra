import Foundation
import Testing
@testable import ThyraCore

@Suite struct LighterTests {
    @Test func unicodeCatalogRepeatedConstructionMatches() {
        let first = SymbolCatalog(.unicode)
        let second = SymbolCatalog(.unicode)
        #expect(first.search("arrow") == second.search("arrow"))
        #expect(first.search("latin small letter a with grave").first == second.search("latin small letter a with grave").first)
        #expect(first.search("U+2318").first?.glyph == "⌘")
        #expect(first.search("").count == second.search("").count)
    }
}
