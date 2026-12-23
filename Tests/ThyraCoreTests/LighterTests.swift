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
}
