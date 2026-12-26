import Foundation
import Testing
@testable import ThyraCore

@Suite struct LinkedFolderTests {
    @Test func aFolderThatIsALinkIsListed() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("thyra-linked-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: folder) }
        let real = folder.appendingPathComponent("real"), link = folder.appendingPathComponent("link").path
        try fm.createDirectory(at: real.appendingPathComponent("Foo.app"), withIntermediateDirectories: true)
        for name in ["a.pdf", "b.png"] { try Data("%PDF-1.4".utf8).write(to: real.appendingPathComponent(name)) }
        try fm.createSymbolicLink(atPath: link, withDestinationPath: real.path)
        #expect(AppIndex.scan(paths: [link], maxDepth: 1).map(\.path) == [link + "/Foo.app"])
        #expect(Downloads.entries(in: link).count == 3)
        #expect(Downloads.media(in: [link]).count == 1)
        #expect(PDFs.list(in: [link]).count == 1)
    }
}
