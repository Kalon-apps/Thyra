import CoreServices
import Foundation
import ThyraCore

/// Looks words up in the dictionaries Dictionary.app has installed.
/// Definitions use the public DCSCopyTextDefinition; choosing a dictionary by name (for the
/// thesaurus) needs DictionaryServices' unexported listing calls, looked up at runtime so a
/// missing symbol only disables that part.
@MainActor
final class Dictionary {
    struct Entry {
        var senses: [Sense] = []
        var synonyms: [Sense] = []
        var origin: String?
    }

    private typealias CopyAvailable = @convention(c) () -> Unmanaged<CFSet>?
    private typealias GetName = @convention(c) (AnyObject) -> Unmanaged<CFString>?
    private var byName: [String: DCSDictionary?] = [:]
    private var entries: [String: Entry] = [:]

    /// `lookup`, with the last entries kept: a list makes its rows again on every key.
    func entry(_ word: String, definitions: String, thesaurus: String) -> Entry {
        let key = word + "\u{1}" + definitions + "\u{1}" + thesaurus
        if let kept = entries[key] { return kept }
        if entries.count > 300 { entries = [:] }
        let entry = lookup(word, definitions: definitions, thesaurus: thesaurus)
        entries[key] = entry
        return entry
    }

    /// `definitions` and `thesaurus` name dictionaries (part of a name is enough); empty = the defaults.
    func lookup(_ word: String, definitions: String, thesaurus: String) -> Entry {
        var entry = Entry()
        let defs = definitions.isEmpty ? nil : dictionary(named: definitions)
        if let text = Self.text(word, in: definitions.isEmpty ? nil : defs) {
            entry.senses = DictionaryText.definitions(text)
            entry.origin = DictionaryText.origin(text)
        }
        if let thesaurus = dictionary(named: thesaurus.isEmpty ? "Thesaurus" : thesaurus),
           let text = Self.text(word, in: thesaurus) {
            entry.synonyms = DictionaryText.synonyms(text)
        }
        return entry
    }

    /// The text of a word's entry; nil = every active dictionary, in the order of Dictionary.app.
    nonisolated static func text(_ word: String, in dict: DCSDictionary?) -> String? {
        let length = (word as NSString).length
        return DCSCopyTextDefinition(dict, word as CFString, CFRange(location: 0, length: length))?
            .takeRetainedValue() as String?
    }

    /// The first installed dictionary whose name contains `name`, cached.
    private func dictionary(named name: String) -> DCSDictionary? {
        if let hit = byName[name] { return hit }
        let found = Self.find(named: name)
        if found == nil { NSLog("thyra: no dictionary named like '\(name)'") }
        byName[name] = found
        return found
    }

    /// The first installed dictionary whose name contains `name`.
    nonisolated static func find(named name: String) -> DCSDictionary? {
        var found: DCSDictionary?
        let handle = dlopen(nil, RTLD_NOW)
        if let a = dlsym(handle, "DCSCopyAvailableDictionaries"), let n = dlsym(handle, "DCSDictionaryGetName"),
           let all = unsafeBitCast(a, to: CopyAvailable.self)()?.takeRetainedValue() as NSSet? {
            let getName = unsafeBitCast(n, to: GetName.self)
            let named = all.allObjects.map { d in (d as AnyObject, getName(d as AnyObject)?.takeUnretainedValue() as String? ?? "") }
            // Prefer an exact name, then the shortest name containing the text.
            let match = named.first { $0.1 == name }
                ?? named.filter { $0.1.localizedCaseInsensitiveContains(name) }.min { $0.1.count < $1.1.count }
            found = match.map { unsafeBitCast($0.0, to: DCSDictionary.self) }
        }
        return found
    }
}
