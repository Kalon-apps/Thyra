import CryptoKit
import Foundation
import ThyraCore
import Testing

@Suite struct ClipboardHistoryTests {
    private let date = Date(timeIntervalSince1970: 1_700_000_000)
    private let image = ClipImage(file: "abc.png", width: 12, height: 8, bytes: 1024)

    @Test func textPreviewAndInformation() {
        let entry = ClipEntry(text: "  A\t👩‍💻\r\nB\u{00a0} ", date: date, source: "Editor", sourcePath: "/Editor.app")
        #expect(entry.preview == "A 👩‍💻 B")
        #expect(entry.information.map(\.label) == ["Source", "Type", "Characters", "Words"])
        #expect(entry.information.map(\.value) == ["Editor", "Text", String(entry.text.count), "3"])
        #expect(entry.information.map(\.iconPath) == ["/Editor.app", nil, nil, nil])
        let noSource = ClipEntry(text: "A", date: date, sourcePath: "/Editor.app")
        #expect(noSource.information.allSatisfy { $0.iconPath == nil })
        #expect(ClipEntry(text: String(repeating: "é", count: 350), date: date).preview.count == 300)
        #expect(ClipEntry(text: String(repeating: " ", count: 1000) + "end", date: date).preview.isEmpty)
    }

    @Test func previewCountsFollowCharacterBoundaries() {
        for s in ["", "a", "\r\n\n a  b\r\n", "👩‍💻e\u{301} \t🇨🇭", "a\u{a0}b\u{2028}c",
                  String(decoding: Array(UInt8(0)...127), as: UTF8.self), String(repeating: "a b\r\n", count: 20_000)] {
            let values = ClipEntry(text: s, date: date).information.map(\.value)
            #expect(values == ["Text", String(s.count), String(s.split(whereSeparator: \.isWhitespace).count)])
        }
    }

    @Test func imagePreviewAndInformation() {
        let entry = ClipEntry(image: image, date: date)
        #expect(entry.preview == "Image (12×8)")
        #expect(entry.text.isEmpty)
        #expect(entry.information.map(\.label) == ["Type", "Dimensions", "Size"])
        #expect(Array(entry.information.map(\.value).prefix(2)) == ["Image", "12 × 8"])
        #expect(entry.information.last?.value == ByteCountFormatter.string(fromByteCount: 1024, countStyle: .file))
    }

    @Test func textDeduplicationAndRecopyMetadata() {
        var history = ClipboardHistory(limit: 2)
        let first = history.add("one", at: date)
        #expect(first)
        let second = history.add("two", at: date + 1)
        #expect(second)
        let recopied = history.add("one", at: date + 2, source: "Editor", sourcePath: "/Editor.app")
        #expect(recopied)
        #expect(history.entries.map(\.text) == ["one", "two"])
        let latest = history.entries.first
        #expect(latest?.date == date + 2)
        #expect(latest?.source == "Editor")
        #expect(latest?.sourcePath == "/Editor.app")
        let same = history.add("one", at: date + 3)
        #expect(!same)
        #expect(history.entries.first == latest)
        let third = history.add("three", at: date + 4)
        #expect(third)
        #expect(history.entries.map(\.text) == ["three", "one"])
    }

    @Test func imageIdentityUsesTheFileAndIsDistinctFromText() {
        let picture = ClipEntry(image: image, date: date)
        let text = ClipEntry(text: "image:abc.png", date: date + 1)
        var history = ClipboardHistory(limit: 3)
        let addedPicture = history.add(picture)
        #expect(addedPicture)
        let repeatedPicture = history.add(ClipEntry(image: image, date: date + 1))
        #expect(!repeatedPicture)
        let addedText = history.add(text)
        #expect(addedText)
        #expect(history.entries == [text, picture])
        #expect(history.imageFiles == ["abc.png"])

        let newer = ClipEntry(image: image, date: date + 2, source: "Preview")
        let addedNewer = history.add(newer)
        #expect(addedNewer)
        #expect(history.entries == [newer, text])
        history.remove(picture)
        #expect(history.entries == [text])
        #expect(history.imageFiles.isEmpty)
    }

    @Test func rejectsBlankAndOversizedTextButKeepsTheCharacterBoundary() {
        var history = ClipboardHistory(limit: 2)
        let empty = history.add("", at: date)
        #expect(!empty)
        let blank = history.add(" \t\n\u{00a0}", at: date)
        #expect(!blank)
        let ascii = String(repeating: "a", count: ClipboardHistory.maxLength)
        let asciiAtLimit = history.add(ascii, at: date)
        #expect(asciiAtLimit)
        let asciiOverLimit = history.add(ascii + "z", at: date)
        #expect(!asciiOverLimit)
        let unicode = String(repeating: "👩‍💻", count: ClipboardHistory.maxLength)
        let unicodeAtLimit = history.add(unicode, at: date)
        #expect(unicodeAtLimit)
        let unicodeOverLimit = history.add(unicode + "z", at: date)
        #expect(!unicodeOverLimit)
        #expect(history.entries.map(\.text) == [unicode, ascii])
    }

    @Test func copiedFilesKeepTheirPlaces() throws {
        let name = ClipEntry(text: "a.pdf", date: date)
        let one = ClipEntry(text: "a.pdf", date: date, files: ["/one/a.pdf"]), two = ClipEntry(text: "a.pdf", date: date, files: ["/two/a.pdf"])
        var history = ClipboardHistory(limit: 5)
        // Files of one name in two folders are two copies, and the name as text is a third.
        for entry in [name, one, two, one] { history.add(entry) }
        #expect(history.entries == [one, two, name])
        let saved = try JSONEncoder().encode(history.entries)
        #expect(try JSONDecoder().decode([ClipEntry].self, from: saved) == history.entries)
        #expect(try JSONDecoder().decode(ClipEntry.self, from: Data(#"{"text":"a.pdf","date":0}"#.utf8)).files == nil)
    }

    @Test func limitsTrimOldEntriesAndClearRemovesImageReferences() {
        let entries = [ClipEntry(image: image, date: date + 1), ClipEntry(text: "older", date: date)]
        var history = ClipboardHistory(limit: 0, entries: entries)
        #expect(history.limit == 1)
        #expect(history.entries == [entries[0]])
        history.limit = 3
        history.add(entries[1])
        history.limit = 1
        #expect(history.entries == [entries[1]])
        #expect(history.imageFiles.isEmpty)
        history.add(entries[0])
        history.clear()
        #expect(history.entries.isEmpty)
        #expect(history.imageFiles.isEmpty)
    }

    @Test func changingLimitAlsoEnforcesTheMinimum() {
        var history = ClipboardHistory(limit: 2, entries: [ClipEntry(text: "newest", date: date)])
        history.limit = 0
        #expect(history.limit == 1)
        #expect(history.entries.map(\.text) == ["newest"])
        history.limit = -1
        #expect(history.limit == 1)
        #expect(history.entries.map(\.text) == ["newest"])
    }

    @Test func mixedScriptSearchMatchesFuzzyScoresAfterEdits() {
        var history = ClipboardHistory(limit: 8)
        for text in ["a👩‍💻b", "a🇨🇭b", "a...b", "a\u{301}b", "café", "b a", "one\ntwo", "👍🏻 a:b"] {
            history.add(text, at: date)
        }
        history.add("a👩‍💻b", at: date)
        history.remove(ClipEntry(text: "a...b", date: date))
        for query in ["AB", "a b", "a", "b a", "abx", "a:b", "👩‍💻", "e\u{301}", "two one"] {
            let sorted = history.entries.compactMap { entry in
                Fuzzy.score(query, entry.preview).map { (entry, $0) }
            }.sorted { $0.1 > $1.1 }.map(\.0)
            #expect(history.search(query, limit: 3) == Array(sorted.prefix(3)))
        }
    }

    @Test func searchRanksMatchesAndKeepsRecencyForTies() {
        let entries = [
            ClipEntry(text: "x note", date: date + 4),
            ClipEntry(text: "NOTE a", date: date + 3),
            ClipEntry(text: "note b", date: date + 2),
            ClipEntry(image: image, date: date + 1),
            ClipEntry(text: "other", date: date),
        ]
        let history = ClipboardHistory(limit: 5, entries: entries)
        #expect(history.search(" \t ", limit: 2) == Array(entries.prefix(2)))
        #expect(history.search(" NoTe ", limit: 3) == [entries[1], entries[2], entries[0]])
        #expect(history.search("note", limit: 1) == [entries[1]])
        #expect(history.search("12x8", limit: 5) == [entries[3]])
        #expect(history.search("image", limit: 5) == [entries[3]])
        #expect(history.search("zz", limit: 5).isEmpty)
        #expect(history.search("note", limit: 0).isEmpty)
    }

    @Test(arguments: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                      "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"])
    func ignoresCopiesMarkedAsPrivate(_ type: String) {
        #expect(!ClipboardHistory.allowsPasteboardTypes([type]))
        #expect(!ClipboardHistory.allowsPasteboardTypes(["public.utf8-plain-text", "public.png", type]))
    }

    @Test func allowsOrdinaryPasteboardTypes() {
        #expect(ClipboardHistory.allowsPasteboardTypes([]))
        #expect(ClipboardHistory.allowsPasteboardTypes(["public.utf8-plain-text", "public.png", "public.file-url"]))
    }

    @Test func persistenceRoundTripAndLegacyText() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("nested/clipboard.json")
        #expect(try ClipboardHistory.load(from: url, limit: 2).entries.isEmpty)

        let entries = [
            ClipEntry(image: image, date: date + 1),
            ClipEntry(text: "Hello\nworld", date: date, source: "Editor", sourcePath: "/Editor.app"),
        ]
        try ClipboardHistory(limit: 2, entries: entries).save(to: url)
        #expect(try ClipboardHistory.load(from: url, limit: 2).entries == entries)
        #expect(try ClipboardHistory.load(from: url, limit: 1).entries == [entries[0]])
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)

        let legacy = #"[{"text":"old\ncopy","date":"2023-11-14T22:13:20Z"}]"#
        try Data(legacy.utf8).write(to: url)
        let restored = try ClipboardHistory.load(from: url, limit: 2)
        #expect(restored.entries == [ClipEntry(text: "old\ncopy", date: date)])
        #expect(restored.search("old copy", limit: 1) == restored.entries)

        try Data("broken".utf8).write(to: url)
        #expect(throws: DecodingError.self) { try ClipboardHistory.load(from: url, limit: 2) }
    }

    @Test func encryptedRoundTripAndWrongKey() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-enc-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let key = SymmetricKey(size: .bits256)
        let wrongKey = SymmetricKey(size: .bits256)
        var h = ClipboardHistory(limit: 5)
        h.add("super-secret-api-token")
        h.add("second-item")
        try h.save(to: url, key: key)

        let raw = try Data(contentsOf: url)
        #expect(ClipboardHistory.isEncrypted(raw))
        #expect(String(data: raw, encoding: .utf8)?.contains("super-secret-api-token") != true)

        let loaded = try ClipboardHistory.load(from: url, limit: 5, key: key)
        #expect(loaded.entries.map(\.text) == ["second-item", "super-secret-api-token"])

        #expect(throws: Error.self) { _ = try ClipboardHistory.load(from: url, limit: 5, key: nil) }
        #expect(throws: Error.self) { _ = try ClipboardHistory.load(from: url, limit: 5, key: wrongKey) }
    }

    @Test func migratesLegacyPlaintextToEncrypted() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-mig-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let key = SymmetricKey(size: .bits256)
        var h = ClipboardHistory(limit: 5)
        h.add("legacy-secret")
        try h.save(to: url)
        #expect(!ClipboardHistory.isEncrypted(try Data(contentsOf: url)))

        let loaded = try ClipboardHistory.load(from: url, limit: 5, key: key)
        #expect(loaded.entries.map(\.text) == ["legacy-secret"])
        #expect(ClipboardHistory.isEncrypted(try Data(contentsOf: url)))
        #expect(try ClipboardHistory.load(from: url, limit: 5, key: key).entries.map(\.text) == ["legacy-secret"])
    }

    @Test func encryptDecryptBinaryBlob() throws {
        let key = SymmetricKey(size: .bits256)
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02, 0x03])
        let sealed = try ClipboardHistory.encrypt(pngHeader, using: key)
        #expect(ClipboardHistory.isEncrypted(sealed))
        #expect(sealed != pngHeader)
        #expect(try ClipboardHistory.decrypt(sealed, using: key) == pngHeader)
        #expect(try ClipboardHistory.decrypt(pngHeader, using: key) == pngHeader)
    }

    @Test func failedDecryptionLeavesSavedFileIntact() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-intact-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let key = SymmetricKey(size: .bits256)
        let wrongKey = SymmetricKey(size: .bits256)
        var h = ClipboardHistory(limit: 5)
        h.add("important-history")
        try h.save(to: url, key: key)
        let originalBytes = try Data(contentsOf: url)

        #expect(throws: Error.self) { _ = try ClipboardHistory.load(from: url, limit: 5, key: nil) }
        #expect(throws: Error.self) { _ = try ClipboardHistory.load(from: url, limit: 5, key: wrongKey) }
        #expect(try Data(contentsOf: url) == originalBytes)
        #expect(try ClipboardHistory.load(from: url, limit: 5, key: key).entries.map(\.text) == ["important-history"])
    }

    @Test func encryptImagesMigratesLegacyPlaintextImages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-img-mig-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let key = SymmetricKey(size: .bits256)
        let plainPNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x42, 0x43])
        let legacyURL = dir.appendingPathComponent("legacy.png")
        let alreadyURL = dir.appendingPathComponent("already.png")
        try plainPNG.write(to: legacyURL)
        let preSealed = try ClipboardHistory.encrypt(plainPNG, using: key)
        try preSealed.write(to: alreadyURL)

        ClipboardHistory.encryptImages(in: dir, files: ["legacy.png", "already.png"], using: key)

        let migratedBytes = try Data(contentsOf: legacyURL)
        #expect(ClipboardHistory.isEncrypted(migratedBytes))
        #expect(try ClipboardHistory.decrypt(migratedBytes, using: key) == plainPNG)
        let attrs = try FileManager.default.attributesOfItem(atPath: legacyURL.path)
        #expect(attrs[.posixPermissions] as? Int == 0o600)
        // Already-encrypted image was not re-encrypted.
        #expect(try Data(contentsOf: alreadyURL) == preSealed)
    }

    @Test func moveImagesEncryptsTemporaryImages() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-img-move-\(UUID())", isDirectory: true)
        let tempDir = base.appendingPathComponent("temp", isDirectory: true)
        let persistedDir = base.appendingPathComponent("persisted", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let key = SymmetricKey(size: .bits256)
        let plainPNG = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03, 0x04])
        let src = tempDir.appendingPathComponent("shot.png")
        try plainPNG.write(to: src)

        ClipboardHistory.moveImages(["shot.png"], from: tempDir, to: persistedDir, encryptingWith: key)

        let dst = persistedDir.appendingPathComponent("shot.png")
        #expect(!FileManager.default.fileExists(atPath: src.path))
        let movedBytes = try Data(contentsOf: dst)
        #expect(ClipboardHistory.isEncrypted(movedBytes))
        #expect(try ClipboardHistory.decrypt(movedBytes, using: key) == plainPNG)
        let attrs = try FileManager.default.attributesOfItem(atPath: dst.path)
        #expect(attrs[.posixPermissions] as? Int == 0o600)
    }
}
