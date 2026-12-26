import Foundation
import Testing
@testable import ThyraCore

@Suite struct StoredFileTests {
    @Test func aLinkedFileStaysALink() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("thyra-stored-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let saves: [(String, (URL) throws -> Void)] = [
            ("config.toml", { try StoredFile.write("x = 1\n", to: $0) }),
            ("links.json", { try SavedLinks(entries: ["https://one.example"]).save(to: $0) }),
            ("usage.json", { try UsageStats().save(to: $0) }),
            ("colors.json", { try ColorHistory(limit: 1).save(to: $0) }),
        ]
        for (name, save) in saves {
            let real = folder.appendingPathComponent("real-" + name), link = folder.appendingPathComponent(name)
            try Data("old".utf8).write(to: real)
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: real.path)
            try save(link)
            #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == real.path, "\(name)")
            #expect(try String(contentsOf: real, encoding: .utf8) != "old", "\(name)")
        }
    }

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
