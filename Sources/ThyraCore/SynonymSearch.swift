import Foundation

public enum SynonymSearch {
    public static func choices(_ senses: [Sense], excluding word: String) -> [Sense] {
        struct Choice: Decodable {
            let sense: Int
            let text: String
        }
        guard let choices = try? LuaPlugin.call("words:synonym_search", "choices", senses.map(\.text), as: [Choice].self) else {
            return []
        }
        // Swift lowercases Unicode and compares canonically equivalent forms.
        var seen = Set([word.lowercased()])
        return choices.compactMap { choice in
            guard choice.sense > 0, choice.sense <= senses.count, seen.insert(choice.text.lowercased()).inserted else { return nil }
            return Sense(partOfSpeech: senses[choice.sense - 1].partOfSpeech, text: choice.text)
        }
    }
}
