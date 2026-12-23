import Foundation
import Testing
@testable import ThyraCore

@Suite struct DownloadsTests {
    @Test func locatorRevealPreservesFileName() throws {
        let path = "/Users/test/Downloads/a #1 & b+100%?.zip"
        let url = try #require(Downloads.locatorURL(for: path))
        #expect(url.scheme == "locator")
        #expect(url.host == "reveal")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "path", value: path)])
        #expect(try Config.standard.extensions["downloads"]?.bool("use_locator") == false)
    }

    @Test func lastIsTheOneAddedLast() {
        let now = Date()
        let entries = [Downloads.Entry(path: "/d/b.zip", added: now), Downloads.Entry(path: "/d/old.pdf", added: now - 60),
                       Downloads.Entry(path: "/d/a.zip", added: now)]
        #expect(Downloads.last(entries)?.path == "/d/a.zip")
        #expect(Downloads.last([]) == nil)
    }

    @Test func mediaIsMoviesAndPicturesUnderTheFolders() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("thyra-media-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        for dir in ["movies/sub", "movies/.hidden", "pictures/Lib.photoslibrary"] {
            try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        for name in ["movies/a.MOV", "movies/sub/b.mp4", "movies/notes.txt", "movies/.hidden/c.mov", "movies/d.mp4.crdownload",
                     "pictures/e.png", "pictures/f.heic", "pictures/Lib.photoslibrary/g.jpg"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let folders = ["movies", "pictures", "movies/sub", "none"].map { root.appendingPathComponent($0).path }
        let names = Downloads.media(in: folders).map { ($0.path as NSString).lastPathComponent }.sorted()
        #expect(names == ["a.MOV", "b.mp4", "e.png", "f.heic"])
        #expect(try Config.standard.extensions["downloads"]?.strings("media_paths") == ["~/Movies", "~/Pictures"])
        #expect(Config.standard.commandHotkeys["downloads:show_last_media"] == (try KeyCombo(parsing: "alt+shift+f")))
    }

    @Test func downloadAndMediaTypes() {
        for ext in ["crdownload", "DOWNLOAD", "Part", "partial", "opdownload"] {
            #expect(Downloads.isPartial("/d/photo.jpg." + ext))
        }
        #expect(!Downloads.isPartial("/d/part"))
        #expect(!Downloads.isPartial("/d/file.part.zip"))
        #expect(Downloads.isMedia("/d/movie.MOV"))
        #expect(Downloads.isMedia("/d/image.png"))
        #expect(!Downloads.isMedia("/d/file.txt"))
    }

    @Test func entriesSkipHiddenAndPartial() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("thyra-downloads-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("folder/inner"), withIntermediateDirectories: true)
        for name in ["a.zip", ".DS_Store", "b.zip.crdownload", "c.DOWNLOAD", "folder/inner/deep.txt"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let names = Downloads.entries(in: root.path).map { ($0.path as NSString).lastPathComponent }.sorted()
        #expect(names == ["a.zip", "folder"])
        #expect(Downloads.entries(in: root.path + "/none").isEmpty)
        #expect(Config.standard.extensions["downloads"]?.enabled == false)
        #expect(try Config.standard.extensions["downloads"]?.string("path") == "~/Downloads")
    }
}
