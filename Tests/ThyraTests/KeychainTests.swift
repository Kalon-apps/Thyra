import CryptoKit
import Foundation
import Security
import Testing
import ThyraCore
@testable import Thyra

/// A copy of Thyra that was only drawn into a picture once asked for the key of the owner's clipboard history,
/// and macOS put its question on the screen. Everything here talks to a stand-in, never to the real keychain.
@MainActor
@Suite struct KeychainTests {
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var made: [String] = []
        func add(_ call: String) { lock.withLock { made.append(call) } }
        var all: [String] { lock.withLock { made } }
    }
    private func standIn(_ calls: Calls) -> Keychain.System {
        Keychain.System(read: { _, _ in calls.add("read"); return errSecItemNotFound },
                        add: { _ in calls.add("add"); return errSecSuccess },
                        delete: { _ in calls.add("delete"); return errSecSuccess })
    }
    private func everything() {
        _ = Keychain.read(service: "Test", account: "test")
        _ = Keychain.save("secret", service: "Test", account: "test")
        _ = Keychain.symmetricKey(service: "Test", account: "test")
        Keychain.delete(service: "Test", account: "test")
    }

    @Test func onlyThyraItselfWithItsUsualFoldersGetsIn() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let config = home.appendingPathComponent(".config/thyra/config.toml"), data = home.appendingPathComponent(".local/share/thyra/clipboard.json")
        let copy = URL(fileURLWithPath: "/tmp/copy/thyra/clipboard.json")
        let installed = URL(fileURLWithPath: "/Applications/Thyra.app"), built = URL(fileURLWithPath: "/Users/someone/Thyra/.build/Thyra.app")
        func opens(_ arguments: [String] = [], bundle: String? = "dev.thyra.Thyra", place: URL? = nil, config: URL? = nil, data: URL? = nil) -> Bool {
            Keychain.opens(bundle: bundle, place: place ?? installed, arguments: ["thyra"] + arguments, config: config ?? home.appendingPathComponent(".config/thyra/config.toml"),
                           data: data ?? home.appendingPathComponent(".local/share/thyra/clipboard.json"), home: home)
        }
        #expect(opens() && opens(["--show"]) && opens(config: config, data: data))
        #expect(!opens(data: copy) && !opens(config: copy) && !opens(config: copy, data: copy))
        for quiet in ["--snapshot", "--bench", "--measure"] { #expect(!opens([quiet, "/tmp/x.png"]), "\(quiet)") }
        #expect(!opens(place: built) && !opens(["--show"], place: built) && opens(place: URL(fileURLWithPath: "/Users/someone/Applications/Thyra.app")))
        #expect(!opens(bundle: nil) && !opens(bundle: "com.apple.dt.xctest.tool"))
    }

    @Test func aClosedKeychainIsNeverTouched() {
        let calls = Calls()
        Keychain.$system.withValue(standIn(calls)) {
            Keychain.$isOpen.withValue(false) {
                everything()
                #expect(ClipboardMonitor.takeKey(from: "Another App") != nil)
            }
            #expect(calls.all.isEmpty)
            Keychain.$isOpen.withValue(true) { everything() }
            #expect(Set(calls.all) == ["read", "add", "delete"])
        }
    }

    /// The master password of a database has to work all the same, or its list would say "Unlocking" for ever.
    @Test func aTypedPasswordIsHeldInMemoryWhereTheKeychainIsClosed() {
        let calls = Calls()
        Keychain.$system.withValue(standIn(calls)) {
            let passwords = TypedPasswords(service: "Test")
            Keychain.$isOpen.withValue(false) {
                passwords.save("secret", "one.kdbx")
                #expect(passwords.read("one.kdbx") == "secret" && passwords.read("other.kdbx") == nil)
                passwords.delete("one.kdbx")
                #expect(passwords.read("one.kdbx") == nil && calls.all.isEmpty)
            }
            Keychain.$isOpen.withValue(true) {
                passwords.save("secret", "one.kdbx")
                #expect(passwords.read("one.kdbx") == nil)      // the stand-in keeps nothing, and so does Thyra
                #expect(calls.all == ["delete", "add", "read"])
            }
        }
    }

    @Test func theTestsThemselvesStayOut() { #expect(!Keychain.isOpen) }

    /// Whoever asks macOS directly would get past the closed door.
    @Test func nobodyElseAsksMacOS() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        #expect(files.count > 50)
        func using(_ pattern: String) throws -> [String] {
            try files.filter { try String(contentsOf: $0, encoding: .utf8).range(of: pattern, options: .regularExpression) != nil }
                .map(\.lastPathComponent).sorted()
        }
        #expect(try using(#"\b(SecItem|SecKeychain)"#) == ["Keychain.swift"])
        // The password of a network comes through the framework for Wi-Fi, behind the same door.
        #expect(try using(#"\bCWKeychain"#) == ["WiFiExtension.swift"])
        #expect(try using(#"guard Keychain\.isOpen"#) == ["ClipboardMonitor.swift", "WiFiExtension.swift"])
    }
}
