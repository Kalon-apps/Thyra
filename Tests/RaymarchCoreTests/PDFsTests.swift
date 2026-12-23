import Foundation
import Testing
@testable import RaymarchCore

@Suite struct PDFsTests {
    @Test func listsNewestFirstAndSkipsOthers() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("raymarch-pdfs-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("sub/.hidden"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        func make(_ name: String, age: TimeInterval) throws {
            let url = root.appendingPathComponent(name)
            try Data().write(to: url)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        }
        try make("old.pdf", age: 300)
        try make("sub/New Book.PDF", age: 10)
        try make("notes.txt", age: 1)
        try make("sub/.hidden/secret.pdf", age: 1)
        try make("node_modules/pkg/dep.pdf", age: 1)
        #expect(PDFs.list(in: [root.path]).count == 3)
        let docs = PDFs.list(in: [root.path, root.appendingPathComponent("sub").path], excluding: ["node_modules"])
        #expect(docs.map(\.name) == ["New Book", "old"])
        #expect(PDFs.search(docs, " ") == docs)
        #expect(PDFs.search(docs, "book").map(\.name) == ["New Book"])
        #expect(PDFs.isPDF("/a/b.Pdf") && !PDFs.isPDF("/a/pdf"))
    }

    @Test func onlyChangesInListedPlacesAffectTheList() {
        func affects(_ path: String, moved: Bool = false, folders: [String] = ["/u"]) -> Bool {
            PDFs.affects(path, movedFolder: moved, folders: folders, excluding: ["node_modules"], library: "/u/Library")
        }
        #expect(affects("/u/a.pdf") && affects("/u/d/B.PDF") && affects("/u/books", moved: true))
        #expect(!affects("/u/a.txt") && !affects("/user/a.pdf"))
        #expect(!affects("/u/.cache/a.pdf") && !affects("/u/p/node_modules/a.pdf") && !affects("/u/Library/a.pdf"))
        #expect(!affects("/u/Library/x", moved: true))
        #expect(affects("/u/Library/Books/a.pdf", folders: ["/u/Library/Books"]))
    }

    @Test func equalDatesUsePathOrderAcrossRoots() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let date = Date(timeIntervalSinceReferenceDate: 12345)
        for name in ["z.pdf", "a.pdf"] {
            let url = root.appendingPathComponent(name)
            try Data().write(to: url)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        #expect(PDFs.list(in: [root.path, root.path]).map(\.name) == ["a", "z"])
    }
}
