import Foundation
import Testing
@testable import ThyraCore

@Suite struct LighterTests {
    @Test func unicodeCatalogRepeatedConstructionMatches() {
        let first = SymbolCatalog(.unicode)
        let second = SymbolCatalog(.unicode)
        #expect(first.search("arrow") == second.search("arrow"))
        #expect(first.search("latin small letter a with grave").first == second.search("latin small letter a with grave").first)
        #expect(first.search("U+2318").first?.glyph == "⌘")
        #expect(first.search("").count == second.search("").count)
    }

    @Test func bundleIdentifierMatchesNSBundleWithoutLeaking() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-bundle-\(UUID().uuidString)")
        let contents = tmp.appendingPathComponent("Test.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // XML plist with a nested decoy CFBundleIdentifier before the top-level one.
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Nested</key>
            <dict>
                <key>CFBundleIdentifier</key>
                <string>com.example.decoy</string>
            </dict>
            <key>CFBundleIdentifier</key>
            <string>com.example.real</string>
        </dict>
        </plist>
        """
        let appPath = tmp.appendingPathComponent("Test.app").path
        try xml.write(to: contents.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
        #expect(ShortcutImport.bundleIdentifier(at: appPath) == "com.example.real")

        // Binary plist fallback.
        let bin = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.binary"], format: .binary, options: 0)
        try bin.write(to: contents.appendingPathComponent("Info.plist"))
        #expect(ShortcutImport.bundleIdentifier(at: appPath) == "com.example.binary")

        // Real system app check.
        let calc = "/System/Applications/Calculator.app"
        if FileManager.default.fileExists(atPath: calc) {
            #expect(ShortcutImport.bundleIdentifier(at: calc) == Bundle(path: calc)?.bundleIdentifier)
        }
    }

    @Test func bundleIdentifierMatchesNSBundleForAllInstalledAndIOSApps() throws {
        // Every installed app in /Applications and /System/Applications must return the exact same
        // bundle identifier as Bundle(path:)?.bundleIdentifier.
        let installed = AppIndex.scan(paths: ["/Applications", "/System/Applications"], maxDepth: 2)
        #expect(!installed.isEmpty)
        for app in installed {
            let expected = Bundle(path: app.path)?.bundleIdentifier
            let actual = ShortcutImport.bundleIdentifier(at: app.path)
            #expect(actual == expected, "Mismatch for \(app.path): got \(String(describing: actual)), expected \(String(describing: expected))")
        }

        // Flat iOS app bundle (Info.plist at bundle root, no Contents/).
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("thyra-ios-bundle-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.ios.app"], format: .xml, options: 0)

        let flat = tmp.appendingPathComponent("Flat.app")
        try fm.createDirectory(at: flat, withIntermediateDirectories: true)
        try plist.write(to: flat.appendingPathComponent("Info.plist"))
        #expect(ShortcutImport.bundleIdentifier(at: flat.path) == "com.example.ios.app")
        #expect(ShortcutImport.bundleIdentifier(at: flat.path) == Bundle(path: flat.path)?.bundleIdentifier)

        // Wrapped iOS/iPadOS app bundle on Apple Silicon macOS (Wrapper/<Name>.app/Info.plist + WrappedBundle symlink).
        let wrapped = tmp.appendingPathComponent("Wrapped.app")
        let inner = wrapped.appendingPathComponent("Wrapper/Wrapped.app")
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        try plist.write(to: inner.appendingPathComponent("Info.plist"))
        try fm.createSymbolicLink(atPath: wrapped.appendingPathComponent("WrappedBundle").path, withDestinationPath: "Wrapper/Wrapped.app")
        #expect(ShortcutImport.bundleIdentifier(at: wrapped.path) == "com.example.ios.app")
        #expect(ShortcutImport.bundleIdentifier(at: wrapped.path) == Bundle(path: wrapped.path)?.bundleIdentifier)

        // Non-existent path returns nil.
        #expect(ShortcutImport.bundleIdentifier(at: tmp.appendingPathComponent("Missing.app").path) == nil)
    }

    @Test func namedTableRejectsDamagedFilesAndRecovers() throws {
        let hash = SymbolCatalog.NamedTable.curatedHash()

        func makeTable(starts: [Int32], nameEnds: [Int32], scalars: [UInt32], haystack: String, magic: UInt64 = 0x5448_5952_554E_4931, curatedHash: UInt64 = hash) -> Data {
            let n = starts.count
            let hay = Array(haystack.utf8)
            var out = Data(count: SymbolCatalog.NamedTable.headerSize + n * 12 + hay.count)
            out.withUnsafeMutableBytes { raw in
                let base = raw.baseAddress!
                var m = magic.littleEndian; memcpy(base, &m, 8)
                var c = UInt32(n).littleEndian; memcpy(base + 8, &c, 4)
                var hl = UInt32(hay.count).littleEndian; memcpy(base + 12, &hl, 4)
                var ch = curatedHash.littleEndian; memcpy(base + 16, &ch, 8)
                _ = starts.withUnsafeBytes { memcpy(base + 24, $0.baseAddress!, n * 4) }
                _ = nameEnds.withUnsafeBytes { memcpy(base + 24 + n * 4, $0.baseAddress!, n * 4) }
                _ = scalars.withUnsafeBytes { memcpy(base + 24 + n * 8, $0.baseAddress!, n * 4) }
                _ = hay.withUnsafeBytes { memcpy(base + 24 + n * 12, $0.baseAddress!, hay.count) }
            }
            return out
        }

        // Valid tiny table works.
        let valid = makeTable(starts: [0, 7], nameEnds: [3, 10], scalars: [0x0041, 0x0042], haystack: "aaa 41\nbbb 42\n")
        let loaded = SymbolCatalog.NamedTable(mapped: valid, curatedHash: hash)
        #expect(loaded?.count == 2)
        #expect(loaded?.entry(0).name == "aaa")
        #expect(loaded?.index(of: 0x0042) == 1)

        // Truncated file.
        #expect(SymbolCatalog.NamedTable(mapped: Data([1, 2, 3]), curatedHash: hash) == nil)
        #expect(SymbolCatalog.NamedTable(mapped: valid.dropLast(1), curatedHash: hash) == nil)

        // Bad magic & wrong curatedHash.
        #expect(SymbolCatalog.NamedTable(mapped: makeTable(starts: [0], nameEnds: [3], scalars: [0x41], haystack: "aaa 41\n", magic: 0x1234), curatedHash: hash) == nil)
        #expect(SymbolCatalog.NamedTable(mapped: makeTable(starts: [0], nameEnds: [3], scalars: [0x41], haystack: "aaa 41\n", curatedHash: hash ^ 1), curatedHash: hash) == nil)

        // Negative or out-of-bounds start/nameEnd, or start > nameEnd.
        #expect(SymbolCatalog.NamedTable(mapped: makeTable(starts: [-1], nameEnds: [3], scalars: [0x41], haystack: "aaa 41\n"), curatedHash: hash) == nil)
        #expect(SymbolCatalog.NamedTable(mapped: makeTable(starts: [0], nameEnds: [99], scalars: [0x41], haystack: "aaa 41\n"), curatedHash: hash) == nil)
        #expect(SymbolCatalog.NamedTable(mapped: makeTable(starts: [4], nameEnds: [2], scalars: [0x41], haystack: "aaa 41\n"), curatedHash: hash) == nil)

        // Non-monotonic / overlapping starts (starts[1] < nameEnds[0]).
        #expect(SymbolCatalog.NamedTable(mapped: makeTable(starts: [0, 2], nameEnds: [3, 6], scalars: [0x41, 0x42], haystack: "aaa 41\nbbb 42\n"), curatedHash: hash) == nil)

        // Unsorted or duplicate scalars (breaks binary search).
        #expect(SymbolCatalog.NamedTable(mapped: makeTable(starts: [0, 7], nameEnds: [3, 10], scalars: [0x42, 0x41], haystack: "aaa 41\nbbb 42\n"), curatedHash: hash) == nil)
        #expect(SymbolCatalog.NamedTable(mapped: makeTable(starts: [0, 7], nameEnds: [3, 10], scalars: [0x41, 0x41], haystack: "aaa 41\nbbb 42\n"), curatedHash: hash) == nil)

        // Invalid surrogate scalar (0xD800) would crash Unicode.Scalar(value)!.
        #expect(SymbolCatalog.NamedTable(mapped: makeTable(starts: [0], nameEnds: [3], scalars: [0xD800], haystack: "bad 00\n"), curatedHash: hash) == nil)

        // ensureCache creates when missing and is a no-op when valid; loadOrBuild recovers from a damaged file.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-uni-cache-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: tmp) }
        #expect(!SymbolCatalog.NamedTable.hasValidHeader(at: tmp, curatedHash: hash))
        SymbolCatalog.NamedTable.ensureCache(at: tmp)
        #expect(SymbolCatalog.NamedTable.hasValidHeader(at: tmp, curatedHash: hash))
        let mtime1 = try FileManager.default.attributesOfItem(atPath: tmp.path)[.modificationDate] as? Date
        SymbolCatalog.NamedTable.ensureCache(at: tmp)
        let mtime2 = try FileManager.default.attributesOfItem(atPath: tmp.path)[.modificationDate] as? Date
        #expect(mtime1 == mtime2)

        // Corrupt an entry inside the file while keeping the header valid: loadOrBuild must reject and rebuild.
        var damaged = try Data(contentsOf: tmp)
        var badScalar = UInt32(0xD800).littleEndian
        damaged.withUnsafeMutableBytes { raw in
            let n = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self)))
            memcpy(raw.baseAddress! + 24 + n * 8, &badScalar, 4)
        }
        try damaged.write(to: tmp)
        #expect(SymbolCatalog.NamedTable.hasValidHeader(at: tmp, curatedHash: hash))
        #expect(SymbolCatalog.NamedTable(mapped: damaged, curatedHash: hash) == nil)
        let recovered = SymbolCatalog.NamedTable.loadOrBuild(at: tmp)
        #expect(recovered.count > 100_000)
        let onDisk = try Data(contentsOf: tmp)
        #expect(SymbolCatalog.NamedTable(mapped: onDisk, curatedHash: hash)?.count == recovered.count)
    }

    @Test func systemSettingsLazyModeIndexMatchesAndRebuildsAfterRelease() {
        let installed = SystemSettings.load(languages: ["en"])
        guard !installed.isEmpty else { return }
        let index = SystemSettings.Index(installed)
        let rootBefore = index.rootSearch("display", limit: 5)
        let modeFirst = index.search("night", limit: 20)
        #expect(!modeFirst.isEmpty)
        index.releaseModeIndex()
        #expect(index.rootSearch("display", limit: 5) == rootBefore)
        #expect(index.search("night", limit: 20) == modeFirst)
    }

    @Test func systemSettingsMappedCacheMatchesDirectLoadAndRejectsCorruption() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("thyra-sys-cache-\(UUID().uuidString).bin")
        defer { try? fm.removeItem(at: tmp) }

        let langs = ["en"]
        let direct = SystemSettings.Index(SystemSettings.load(languages: langs))
        guard !direct.entries.isEmpty else { return }

        // Cold build writes cache; warm reload maps it read-only.
        let built = SystemSettings.Index.loadCached(languages: langs, cacheURL: tmp)
        #expect(fm.fileExists(atPath: tmp.path))
        let warm = SystemSettings.Index.loadCached(languages: langs, cacheURL: tmp)

        for idx in [built, warm] {
            #expect(idx.entries == direct.entries)
            #expect(idx.panes == direct.panes)
            for q in ["display", "wifi", "trackpad", "sys set", "night", "mouse", "keyboard", "zzz"] {
                #expect(idx.rootSearch(q, limit: 5) == direct.rootSearch(q, limit: 5))
                #expect(idx.search(q, limit: 20) == direct.search(q, limit: 20))
            }
            idx.releaseModeIndex()
            #expect(idx.rootSearch("display", limit: 5) == direct.rootSearch("display", limit: 5))
            #expect(idx.search("night", limit: 20) == direct.search("night", limit: 20))
        }

        // Validation rejects truncation, wrong mtime, wrong langHash, bad magic, OOB string offsets, and corrupt RootSearch.
        let raw = try Data(contentsOf: tmp)
        let mtime = SystemSettings.MappedCache.directoryMtime(of: SystemSettings.extensionsDirectory)
        let langHash = SystemSettings.MappedCache.languageHash(langs)
        #expect(SystemSettings.MappedCache(mapped: raw, expectedMtime: mtime, expectedLangHash: langHash) != nil)
        #expect(SystemSettings.MappedCache(mapped: raw.dropLast(1), expectedMtime: mtime, expectedLangHash: langHash) == nil)
        #expect(SystemSettings.MappedCache(mapped: raw, expectedMtime: mtime ^ 1, expectedLangHash: langHash) == nil)
        #expect(SystemSettings.MappedCache(mapped: raw, expectedMtime: mtime, expectedLangHash: langHash ^ 1) == nil)

        var badMagic = raw; badMagic[0] ^= 0xFF
        #expect(SystemSettings.MappedCache(mapped: badMagic, expectedMtime: mtime, expectedLangHash: langHash) == nil)

        var badOffset = raw
        var oob: UInt32 = 0x7FFF_FFFF
        _ = badOffset.withUnsafeMutableBytes { memcpy($0.baseAddress! + SystemSettings.MappedCache.headerSize, &oob, 4) }
        #expect(SystemSettings.MappedCache(mapped: badOffset, expectedMtime: mtime, expectedLangHash: langHash) == nil)

        // Writing a damaged file recovers cleanly via loadCached.
        try badOffset.write(to: tmp)
        let recovered = SystemSettings.Index.loadCached(languages: langs, cacheURL: tmp)
        #expect(recovered.entries == direct.entries)
        let rewritten = try Data(contentsOf: tmp)
        #expect(SystemSettings.MappedCache(mapped: rewritten, expectedMtime: mtime, expectedLangHash: langHash) != nil)
    }
}
