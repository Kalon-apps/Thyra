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
}
