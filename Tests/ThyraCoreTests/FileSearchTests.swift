import Foundation
import Testing
@testable import ThyraCore

@Suite struct FileSearchTests {
    @Test func queries() {
        #expect(FileSearch.query(for: "  ") == nil)
        #expect(FileSearch.query(for: "inv 2024") ==
            "kMDItemFSName == \"inv*\"cdw && kMDItemFSName == \"2024*\"cdw && kMDItemContentType != \"com.apple.application-bundle\"")
        #expect(FileSearch.escape("a\"b*c") == "a\\\"b\\*c")
    }

    @Test func noise() {
        let ex: Set = ["Library", "node_modules"]
        #expect(FileSearch.isNoise("/Users/me/Library/Caches/x.txt", excluded: ex))
        #expect(FileSearch.isNoise("/Users/me/p/.build/x.o", excluded: ex))
        #expect(FileSearch.isNoise("/Users/me/p/node_modules/a/README.md", excluded: ex))
        #expect(!FileSearch.isNoise("/Users/me/Documents/README.md", excluded: ex))
    }

    @Test func ranking() {
        let old = Date(timeIntervalSince1970: 0), new = Date()
        let hits = [FileSearch.Hit(path: "/a/my-report.pdf", lastUsed: new, modified: new),
                    FileSearch.Hit(path: "/a/report-old.pdf", lastUsed: old, modified: old),
                    FileSearch.Hit(path: "/a/report.pdf", lastUsed: old, modified: old)]
        #expect(FileSearch.rank(hits, for: "rep").map(\.name) == ["report.pdf", "report-old.pdf", "my-report.pdf"])
    }

    @Test func wordStarts() {
        #expect(FileSearch.matches("Invoice-2024.pdf", "inv 2024"))
        #expect(FileSearch.matches("my-report.pdf", "rep"))
        #expect(FileSearch.matches("ScreenshotExtension.swift", "screen"))
        #expect(FileSearch.matches("ScreenshotExtension.swift", "ext"))
        #expect(!FileSearch.matches("prepare.txt", "rep"))
        #expect(FileSearch.folder(of: "/Users/me/Documents/a.txt", home: "/Users/me") == "~/Documents")
        #expect(FileSearch.folder(of: "/tmp/a.txt", home: "/Users/me") == "/tmp")
    }
}
