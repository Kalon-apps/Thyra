import AppKit
import ThyraCore

/// words:dictionary looks up what you type (or the selected word) in the macOS dictionaries. The list
/// has the definitions, then the synonyms from a thesaurus, then the origin, each with its part of
/// speech at the right; the pane beside it has the whole text of the selected one, with its examples.
/// Choosing a row copies its text.
@MainActor
final class DictionaryExtension: LauncherExtension {
    static let id = "dictionary"
    private let host: ExtensionHost
    private let dictionary = Dictionary()
    private var definitions = "", thesaurus = "", placeholder = ""
    private var useTyped = true
    private var keepOpen = true
    /// Whether the launcher is open, so the selected word is only copied out of another app.
    private let launcherVisible: () -> Bool

    init(host: ExtensionHost, launcherVisible: @escaping () -> Bool) {
        self.host = host
        self.launcherVisible = launcherVisible
    }

    func apply(_ s: ExtensionSettings) throws {
        definitions = try s.string("definitions")
        thesaurus = try s.string("thesaurus")
        placeholder = try s.string("placeholder")
        useTyped = try s.bool("use_typed")
        keepOpen = try s.bool("keep_open")
    }

    var commands: [Command] {
        var list = [Command(id: "dictionary",
                            withText: useTyped ? { [unowned self] in host.show(searchMode, $0) } : nil, scope: "words") { [unowned self] in
            host.present(searchMode, SelectedText.word(allowCopy: !launcherVisible()))
        }]
        list.append(Command(id: "synonym_search",
                            withText: useTyped ? { [unowned self] in host.show(synonymMode, $0) } : nil, scope: "words") { [unowned self] in
            host.present(synonymMode, SelectedText.word(allowCopy: !launcherVisible()))
        })
        return list
    }

    // MARK: Search

    var searchMode: PanelMode {
        PanelMode(name: "dictionary", placeholder: placeholder, search: { [unowned self] q in
            let word = q.trimmingCharacters(in: .whitespacesAndNewlines)
            return word.isEmpty ? .empty : PanelResults(rows(for: word))
        }, onClose: host.backToRoot, showsDetail: true, staysOpen: keepOpen)
    }

    private func copy(_ text: String) -> () -> Void {
        { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
    }

    private var lastSuggestions: (word: String, candidates: [String])?

    /// Ask macOS only on a miss. A repeated panel refresh can reuse the spell checker's answer.
    private func suggestions(for word: String) -> [String] {
        guard (3...64).contains(word.utf16.count), word.allSatisfy(\.isLetter) else { return [] }
        if let lastSuggestions, lastSuggestions.word == word { return lastSuggestions.candidates }
        let checker = NSSpellChecker.shared
        let range = NSRange(location: 0, length: word.utf16.count)
        let guesses = checker.guesses(forWordRange: range, in: word, language: nil, inSpellDocumentWithTag: 0)
        let completions = checker.completions(forPartialWordRange: range, in: word, language: nil, inSpellDocumentWithTag: 0)
        let candidates = DictionaryText.suggestions(for: word, guesses: guesses ?? [], completions: completions ?? [])
        lastSuggestions = (word, candidates)
        return candidates
    }

    /// Only offer spellings that open a real entry in the configured dictionaries.
    private func suggestionRows(for word: String) -> [PanelItem] {
        var rows: [PanelItem] = []
        for candidate in suggestions(for: word) {
            let entry = dictionary.entry(candidate, definitions: definitions, thesaurus: thesaurus)
            let definition = outline(entry)
            let preview = definition.isEmpty ? entry.synonyms.map(\.text).joined(separator: "\n") : definition
            guard !preview.isEmpty else { continue }
            rows.append(PanelItem(title: candidate, iconPath: nil, kind: ItemKind(label: "Suggestion"), keepsOpen: true,
                                  detail: { PanelDetail(id: word + "\u{1}suggest:" + candidate, preview: .text(preview),
                                                        wrapsWords: true, information: [("Suggestion for", word, nil)]) },
                                  launchTitle: "Look Up", action: { [host] in host.setQuery(candidate) }))
            if rows.count == 5 { break }
        }
        return rows
    }

    /// The whole entry as text: the definitions under their parts of speech, then the origin.
    private func outline(_ entry: Dictionary.Entry) -> String {
        var text = DictionaryText.outline(entry.senses)
        if !entry.origins.isEmpty { text += (text.isEmpty ? "" : "\n\n") + "origin\n" + entry.origins.joined(separator: "\n") }
        return text
    }

    /// A row for each definition, list of synonyms and the origin. The part of speech is not in the
    /// title: it is short at the right ("adj."), and in full in the pane.
    private func rows(for word: String) -> [PanelItem] {
        let entry = dictionary.entry(word, definitions: definitions, thesaurus: thesaurus)
        func row(_ text: String, label: String, id: String, preview: String, kind: String, partOfSpeech: String?) -> PanelItem {
            var info: [(label: String, value: String, iconPath: String?)] = [("Word", word, nil)]
            if let partOfSpeech { info.append(("Part of speech", partOfSpeech, nil)) }
            info.append(("Kind", kind, nil))
            return PanelItem(title: text, kind: ItemKind(label: label),
                             detail: { PanelDetail(id: word + "\u{1}" + id, preview: .text(preview), wrapsWords: true, information: info) },
                             action: copy(text))
        }
        var items: [PanelItem] = []
        for (i, s) in entry.senses.enumerated() {
            let examples = s.examples.map { "“\($0)”" }.joined(separator: "\n")
            items.append(row(s.text, label: DictionaryText.label(s.partOfSpeech) ?? "def.", id: "d\(i)",
                             preview: examples.isEmpty ? s.text : s.text + "\n\n" + examples, kind: "Definition", partOfSpeech: s.partOfSpeech))
        }
        for (i, s) in entry.synonyms.enumerated() {
            items.append(row(s.text, label: "syn.", id: "s\(i)", preview: s.text, kind: "Synonyms", partOfSpeech: s.partOfSpeech))
        }
        for (i, origin) in entry.origins.enumerated() {
            items.append(row(origin, label: "orig.", id: "o\(i)", preview: origin, kind: "Origin", partOfSpeech: nil))
        }
        return items.isEmpty ? suggestionRows(for: word) : items
    }

    // MARK: Synonyms

    var synonymMode: PanelMode {
        PanelMode(name: "synonym-search", placeholder: "find synonyms for a word", search: { [unowned self] q in
            let word = q.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else { return .empty }
            let entry = dictionary.entry(word, definitions: definitions, thesaurus: thesaurus)
            let matches = SynonymSearch.choices(entry.synonyms, excluding: word)
            guard !matches.isEmpty else {
                return PanelResults([PanelItem(title: "No synonyms found for “\(word)”", keepsOpen: true) {}])
            }
            return PanelResults(count: matches.count) { [unowned self] i in
                let match = matches[i]
                return PanelItem(title: match.text,
                                 kind: ItemKind(label: DictionaryText.label(match.partOfSpeech) ?? "syn."),
                                 detail: { [unowned self] in
                    let definition = outline(dictionary.entry(match.text, definitions: definitions, thesaurus: thesaurus))
                    return PanelDetail(id: word + "\u{1}" + match.text,
                                       preview: .text(definition.isEmpty ? match.text : definition), wrapsWords: true,
                                       information: [("Synonym of", word, nil)])
                }, action: copy(match.text))
            }
        }, onClose: host.backToRoot, showsDetail: true, staysOpen: keepOpen)
    }
}
