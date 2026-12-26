import CoreServices
import Foundation
import ThyraCore

/// Looks words up in the dictionaries Dictionary.app has installed.
/// Definitions use the public DCSCopyTextDefinition; choosing a dictionary by name (for the
/// thesaurus) and the further words spelled alike need DictionaryServices' unexported calls, looked up at
/// runtime so a missing symbol only disables that part.
@MainActor
final class Dictionary {
    struct Entry {
        var senses: [Sense] = []
        var synonyms: [Sense] = []
        var origins: [String] = []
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
        let texts = Self.texts(word, in: definitions.isEmpty ? nil : defs)
        entry.senses = texts.flatMap(DictionaryText.definitions)
        entry.origins = texts.compactMap(DictionaryText.origin)
        if let thesaurus = dictionary(named: thesaurus.isEmpty ? "Thesaurus" : thesaurus) {
            entry.synonyms = Self.texts(word, in: thesaurus).flatMap(DictionaryText.synonyms)
        }
        return entry
    }

    /// The texts of a word and of those spelled alike, such as the bank of a river and the one for money.
    /// `text` gives only the first of them.
    static func texts(_ word: String, in dict: DCSDictionary?, records: Records? = Dictionary.records) -> [String] {
        guard let first = text(word, in: dict) else { return [] }
        guard let records else { return [first] }
        for dictionary in dict.map({ [$0] }) ?? active {
            let found = records(word, dictionary)
            if found.contains(first) { return DictionaryText.spelledAlike(first, word: word, among: found) }
        }
        return [first]
    }

    /// The texts of all records a dictionary finds for a word.
    typealias Records = (_ word: String, DCSDictionary) -> [String]
    private typealias CopyRecords = @convention(c) (AnyObject, CFString, UInt, CFIndex) -> Unmanaged<CFTypeRef>?
    private typealias CopyData = @convention(c) (AnyObject, CFIndex) -> Unmanaged<CFTypeRef>?
    private typealias GetActive = @convention(c) () -> Unmanaged<CFArray>?

    /// nil where macOS lacks a call, and before macOS 26, where their shape was not checked. The numbers are
    /// those DCSCopyTextDefinition itself uses: how to search, 10 records at most, and the format, text.
    static let records: Records? = {
        guard #available(macOS 26, *) else { return nil }
        let handle = dlopen(nil, RTLD_NOW)
        guard let c = dlsym(handle, "DCSCopyRecordsForSearchString"), let d = dlsym(handle, "DCSRecordCopyData") else { return nil }
        let copyRecords = unsafeBitCast(c, to: CopyRecords.self), copyData = unsafeBitCast(d, to: CopyData.self)
        return { word, dictionary in
            guard let found = copyRecords(dictionary, word as CFString, 0x10000, 10)?.takeRetainedValue() as? [AnyObject] else { return [] }
            return found.compactMap { copyData($0, 3)?.takeRetainedValue() as? String }
        }
    }()

    /// The dictionaries switched on in Dictionary.app, in its order.
    private static var active: [DCSDictionary] {
        guard let get = dlsym(dlopen(nil, RTLD_NOW), "DCSGetActiveDictionaries") else { return [] }
        let all = unsafeBitCast(get, to: GetActive.self)()?.takeUnretainedValue() as [AnyObject]?
        return (all ?? []).map { unsafeBitCast($0, to: DCSDictionary.self) }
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
