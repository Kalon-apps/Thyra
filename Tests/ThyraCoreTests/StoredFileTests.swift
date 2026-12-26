import Foundation
import Testing
@testable import ThyraCore

@Suite struct StoredFileTests {
    @Test func aFileThatCannotBeReadSurvivesTheNextSave() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-stored-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("links.json")
        func load() -> SavedLinks { StoredFile.load(url, or: SavedLinks()) { try SavedLinks.load(from: $0) } }

        for broken in [#"[{"url":"https://one.example"};]"#, "[ second"] {
            try broken.write(to: url, atomically: true, encoding: .utf8)
            try load().save(to: url)
        }
        #expect(try String(contentsOf: folder.appendingPathComponent("links.json.unreadable"), encoding: .utf8) == #"[{"url":"https://one.example"};]"#)
        #expect(try String(contentsOf: folder.appendingPathComponent("links.json.unreadable-2"), encoding: .utf8) == "[ second")

        // A good file and a missing one stay as they are.
        _ = load()
        try FileManager.default.removeItem(at: url)
        _ = load()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }
}
