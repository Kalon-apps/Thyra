import CryptoKit
import Foundation
import Security
import ThyraCore

/// Generic passwords and keys in the login keychain, readable without a prompt by this app only.
///
/// The names of the entries are the same for every copy of Thyra on a Mac, and macOS asks the owner of the Mac
/// before it gives an entry to another build. So only Thyra itself gets here: a copy that is tried out, drawn
/// or measured finds the keychain closed, and never reads, writes or deletes anything in it.
enum Keychain {
    /// What macOS offers. Tests put a stand-in here.
    struct System: Sendable {
        var read: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = { SecItemCopyMatching($0, $1) }
        var add: @Sendable (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }
        var delete: @Sendable (CFDictionary) -> OSStatus = { SecItemDelete($0) }
    }
    @TaskLocal static var system = System()

    @TaskLocal static var isOpen = opens(bundle: Bundle.main.bundleIdentifier, place: Bundle.main.bundleURL, arguments: CommandLine.arguments,
                                         config: ConfigLocation.url, data: ClipboardHistory.storeURL)

    /// Open for the installed app with the folders everybody has. A copy that still lies where it was built, that is
    /// given folders of its own, that only draws or measures itself, or that runs inside another program such as
    /// the tests, stays out.
    static func opens(bundle: String?, place: URL, arguments: [String], config: URL, data: URL,
                      home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        func same(_ one: URL, _ usual: String) -> Bool {
            one.resolvingSymlinksInPath().path == home.appendingPathComponent(usual).resolvingSymlinksInPath().path
        }
        return bundle == "dev.thyra.Thyra" && !place.pathComponents.contains(".build") && !arguments.contains { ["--snapshot", "--bench", "--measure"].contains($0) }
            && same(config, ".config/thyra/config.toml") && same(data, ".local/share/thyra/clipboard.json")
    }

    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func readData(service: String, account: String) -> Data? {
        guard isOpen else { return nil }
        var q = query(service, account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard system.read(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return data
    }

    static func read(service: String, account: String) -> String? {
        readData(service: service, account: account).flatMap { String(data: $0, encoding: .utf8) }
    }

    @discardableResult
    static func saveData(_ data: Data, service: String, account: String) -> Bool {
        guard isOpen else { return false }
        delete(service: service, account: account)
        var q = query(service, account)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return system.add(q as CFDictionary) == errSecSuccess
    }

    @discardableResult
    static func save(_ secret: String, service: String, account: String) -> Bool {
        saveData(Data(secret.utf8), service: service, account: account)
    }

    /// Reads an existing 256-bit key from the keychain, or creates and stores a new one only when absent.
    /// Returns nil without modifying the keychain if access is locked, denied, or otherwise unavailable.
    static func symmetricKey(service: String, account: String) -> SymmetricKey? {
        guard isOpen else { return nil }
        var q = query(service, account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = system.read(q as CFDictionary, &out)
        if status == errSecSuccess, let data = out as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else { return nil }
        let key = SymmetricKey(size: .bits256)
        let raw = key.withUnsafeBytes { Data($0) }
        guard saveData(raw, service: service, account: account) else { return nil }
        return key
    }

    static func delete(service: String, account: String) {
        guard isOpen else { return }
        _ = system.delete(query(service, account) as CFDictionary)
    }
}

/// Passwords the person typed: kept in the keychain, or where that is closed, in memory until Thyra ends.
@MainActor
final class TypedPasswords {
    private let service: String
    private var held: [String: String] = [:]
    init(service: String) { self.service = service }

    func read(_ account: String) -> String? { held[account] ?? Keychain.read(service: service, account: account) }
    func save(_ password: String, _ account: String) {
        held[account] = Keychain.save(password, service: service, account: account) ? nil : password
    }
    func delete(_ account: String) {
        held[account] = nil
        Keychain.delete(service: service, account: account)
    }
}
