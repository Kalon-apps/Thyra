import Foundation
import Testing
@testable import ThyraCore

@Suite struct SystemSettingsTests {
    let terms: [String: Any] = [
        "mouseTab": ["localizableStrings": [
            ["title": "Mouse sensitivity", "index": "double-click, click, track, speed, cursor, pointer"],
            ["title": "Mouse buttons", "index": "primary, secondary, scroll, wheel"],
            ["title": "Mouse buttons", "index": "duplicate"],
        ]],
    ]

    var entries: [SystemSettings.Entry] {
        [SystemSettings.Entry(title: "Mouse", pane: "Mouse", paneID: "com.apple.Mouse-Settings.extension", anchor: nil)]
            + SystemSettings.options(pane: "Mouse", paneID: "com.apple.Mouse-Settings.extension", searchTerms: terms)
            + [SystemSettings.Entry(title: "Wallpaper", pane: "Wallpaper", paneID: "com.apple.Wallpaper-Settings.extension", anchor: nil)]
    }

    @Test func readsOptionsOncePerTitle() {
        let opts = SystemSettings.options(pane: "Mouse", paneID: "m", searchTerms: terms)
        #expect(opts.map(\.title) == ["Mouse sensitivity", "Mouse buttons"])
        #expect(opts[0].anchor == "mouseTab")
        #expect(opts[0].url?.absoluteString == "x-apple.systempreferences:m?mouseTab")
    }

    @Test func ranksPanesThenOptionsThenKeywords() {
        #expect(SystemSettings.search("mouse", in: entries, limit: 5).map(\.title) == ["Mouse", "Mouse buttons", "Mouse sensitivity"])
        #expect(SystemSettings.search("pointer", in: entries, limit: 5).map(\.title) == ["Mouse sensitivity"])
        #expect(SystemSettings.search("mouse scroll", in: entries, limit: 5).map(\.title) == ["Mouse buttons"])
        #expect(SystemSettings.search("wallp", in: entries, limit: 5).first?.title == "Wallpaper")
        #expect(SystemSettings.search(" ", in: entries, limit: 5).isEmpty)
    }

    @Test func rootSearchListsWhatWasMeant() {
        let index = SystemSettings.Index(entries)
        func found(_ q: String) -> [String] { index.rootSearch(q, limit: 5).map(\.title) }
        #expect(found("mouse") == ["Mouse", "Mouse buttons", "Mouse sensitivity"])
        #expect(found("pointer") == ["Mouse sensitivity"] && found("mouse scroll") == ["Mouse buttons"])
        #expect(found("wallp") == ["Wallpaper"])
        #expect(found("olling").isEmpty && found("msy").isEmpty && found("").isEmpty)
    }

    @Test func languageFallbacks() {
        #expect(SystemSettings.candidates(["en-GB", "fr"]) == ["en_GB", "en", "fr", "en_AU"])
    }

    @Test func readsTheInstalledPanes() {
        let all = SystemSettings.load(languages: ["en"])
        // Only meaningful on a Mac with System Settings extensions (macOS 13+).
        guard !all.isEmpty else { return }
        #expect(all.contains { $0.title == "Wallpaper" && $0.anchor == nil })
        #expect(all.contains { $0.anchor != nil })
    }

    /// The rules the index implements, applied one entry at a time.
    private func plainSearch(_ query: String, in entries: [SystemSettings.Entry]) -> [SystemSettings.Entry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let words = q.split(separator: " ").map(String.init)
        var hits: [(entry: SystemSettings.Entry, score: Int, at: Int)] = []
        for (at, e) in entries.enumerated() {
            var best = Fuzzy.score(q, e.title).map { $0 + (e.anchor == nil ? 100 : 0) } ?? -1
            if best < 1000 {
                if e.keywords.split(separator: ",").contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(q) }) {
                    best = max(best, 800)
                } else if e.anchor != nil, words.count > 1 || q.count >= 3 {
                    let text = (e.title + " " + e.pane + " " + e.keywords).lowercased()
                    if words.allSatisfy({ text.contains($0) }) { best = max(best, 600) }
                }
            }
            if best > 0 { hits.append((e, best, at)) }
        }
        hits.sort {
            $0.score != $1.score ? $0.score > $1.score
                : $0.entry.title.count != $1.entry.title.count ? $0.entry.title.count < $1.entry.title.count : $0.at < $1.at
        }
        return hits.map(\.entry)
    }

    @Test func indexMatchesThePlainRules() {
        let installed = SystemSettings.load(languages: ["en"])
        let queries = ["mouse", "pointer", "mouse scroll", "wallp", "wi", "wifi", "dark mode", "tap", "tap, click", "key rep",
                       "displays", "night", "blue", "sound output", "vpn", "é", "Trackpad ", "a", "zzzz", "s c r", "lock screen"]
        for all in [entries, installed] {
            let index = SystemSettings.Index(all)
            for q in queries { #expect(index.search(q, limit: .max) == plainSearch(q, in: all), "\(q)") }
        }
    }
}
