import AppKit
import Foundation
import Testing
@testable import RaymarchCore
@testable import Raymarch

/// Stands in for raymarch-vault: the parts of its plugin protocol that these tests use.
@MainActor
private final class FakeVault: VaultConnection {
    var identity: String? = "fake"
    var outdated = false
    var entries: [VaultPlugin.Entry]
    var version = VaultPlugin.version
    private(set) var ops: [String] = []
    private var open = false
    private var received: (@MainActor (Data) -> Void)?
    private var ended: (@MainActor () -> Void)?

    init(_ entries: [VaultPlugin.Entry] = []) { self.entries = entries }

    static func entry(_ title: String, _ password: String, modified: Int64) -> VaultPlugin.Entry {
        VaultPlugin.Entry(id: UUID(), title: title, username: "me", password: password, url: "https://example.com", notes: "", totp: false,
                          group: "", source: "", created: 1, modified: modified, weak: false, dismissed: false, confirmed: false,
                          host: "example.com", visits: [])
    }

    func start(received: @escaping @MainActor (Data) -> Void, ended: @escaping @MainActor () -> Void) throws {
        self.received = received
        self.ended = ended
        var hello = VaultPlugin.Line()
        hello.event = "hello"
        hello.protocol = version
        emit(hello)
    }

    func stop() { received = nil; ended = nil; open = false }

    func crash() { let e = ended; stop(); e?() }

    private func emit(_ line: VaultPlugin.Line) {
        guard let data = try? JSONEncoder().encode(line) else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.received?(data) } }
    }

    private func emitState() {
        var state = VaultPlugin.Line()
        state.event = "state"
        state.entries = entries
        let live = entries.filter { !$0.dismissed }
        state.findings = live.count > 1 ? [.init(kind: "outdated", title: "Different passwords", subject: "example · me", entries: live.map(\.id))] : []
        emit(state)
    }

    func send(_ line: Data) {
        guard let r = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let op = r["op"] as? String else { return }
        ops.append(op)
        var reply = VaultPlugin.Line()
        reply.id = r["id"] as? Int
        reply.ok = true
        let ids = r["ids"] as? [String] ?? []
        func change(_ edit: (inout VaultPlugin.Entry) -> Void) {
            for i in entries.indices where ids.contains(entries[i].id.uuidString) { edit(&entries[i]) }
            emitState()
        }
        switch op {
        case "configure": reply.vault = "synthetic-vault"
        case "unlock", "verify":
            guard r["password"] as? String == "test" else { reply.ok = false; reply.code = "wrong_password"; break }
            reply.vault = "synthetic-vault"
            if op == "unlock" { open = true; emitState() }
        case "lock": open = false
        case "confirm": change { $0.confirmed = true; $0.dismissed = false }
        case "dismiss": change { $0.dismissed = r["dismissed"] as? Bool == true }
        default: break
        }
        emit(reply)
    }
}

@MainActor
private final class PasswordHarness {
    var mode: PanelMode?
    let fake: FakeVault
    var program: String?
    lazy var host = ExtensionHost(
        present: { [unowned self] mode, _ in self.mode = mode },
        show: { [unowned self] mode, _ in self.mode = mode },
        root: { [unowned self] _ in self.mode = nil },
        setQuery: { _ in }, refresh: { _ in }, paste: {}, symbol: { _, fallback in fallback },
        iconPoints: { 24 }, warming: { false }, catalog: { ([], [], [:]) }, uses: { _ in 0 },
        catalogRows: { _, _ in [] }, clearSecrets: { [unowned self] in self.mode = nil },
        appearance: { Config.standard.appearance })
    lazy var passwords = PasswordsExtension(host: host, connect: { [unowned self] _ in program.map { VaultProcess(path: $0) } ?? fake })

    init(_ entries: [VaultPlugin.Entry] = []) { fake = FakeVault(entries) }

    /// unlock_days = 0 keeps the tests out of the keychain.
    func configure(plaintext: Bool = false) throws {
        let config = try Config.parse("""
        [extensions.passwords]
        enabled = true
        unlock_days = 0
        audit_plaintext = \(plaintext)
        """)
        try passwords.apply(try #require(config.extensions["passwords"]))
    }

    func configure(real program: String, _ directory: URL) throws {
        self.program = program
        let config = try Config.parse("""
        [extensions.passwords]
        enabled = true
        dir = "\(directory.path)"
        browser = false
        sync = false
        """)
        try passwords.apply(try #require(config.extensions["passwords"]))
    }

    func run(_ command: String) throws { try #require(passwords.commands.first { $0.id == command }).run() }

    func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<200 {
            if done() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        Issue.record("No \(what)")
    }

    func rows(_ query: String = "") -> [PanelItem] {
        guard let r = mode?.search(query) else { return [] }
        return (0..<r.count).map { r[$0] }
    }

    func type(_ text: String) throws { try #require(mode?.search(text).first).action() }

    func openAudit() async throws {
        try run("audit")
        try await wait("prompt") { mode?.secret == true }
        try type("test")
        try await wait("audit") { mode?.name == "passwords-audit" }
    }
}

@Suite @MainActor
struct PasswordsSecurityTests {
    @Test func auditContextActionsConfirmDismissAndRestoreWithoutDeletingPasswords() async throws {
        let h = PasswordHarness([FakeVault.entry("Old Bank", "old-password-12!", modified: 1), FakeVault.entry("New Bank", "new-password-34!", modified: 2)])
        try h.configure()
        defer { h.passwords.disable() }
        try await h.openAudit()
        try #require(h.rows().first).action() // finding -> individual passwords
        #expect(h.rows().first?.title.hasPrefix("New Bank") == true)
        let old = try #require(h.rows().first { $0.title.hasPrefix("Old Bank") })
        let confirm = try #require(old.extraActions.first { $0.title == "Set as Guaranteed Current" })
        #expect(confirm.shortcut == (try KeyCombo(parsing: "cmd+shift+g")))
        confirm.run()
        try await h.wait("confirmation") { h.rows().first?.title.hasPrefix("Old Bank") == true }
        let confirmed = try #require(h.rows().first)
        #expect(confirmed.kind?.label.contains("guaranteed current") == true)
        let dismiss = try #require(confirmed.extraActions.first { $0.title == "Dismiss from Audit" })
        #expect(dismiss.shortcut == (try KeyCombo(parsing: "cmd+shift+d")))
        dismiss.run()
        try await h.wait("empty audit") { h.rows().first?.title == "Nothing to clean up" }
        #expect(h.fake.entries.count == 2)
        #expect(!h.fake.ops.contains("delete"))
        try h.run("search")
        let saved = try #require(h.rows("Old Bank").first { $0.title.hasPrefix("Old Bank") })
        try #require(saved.extraActions.first { $0.title == "Restore to Audit" }).run()
        try await h.wait("restore") { h.fake.entries.allSatisfy { !$0.dismissed } }
    }

    @Test func plaintextAuditRevealsPasswordsOnlyAfterTheMasterPassword() async throws {
        #expect(try Config.standard.extensions["passwords"]?.bool("audit_plaintext") == true)
        let h = PasswordHarness([FakeVault.entry("Bank", "synthetic-old-12!", modified: 1), FakeVault.entry("Bank", "synthetic-new-34!", modified: 2)])
        try h.configure(plaintext: true)
        defer { h.passwords.disable() }
        try h.run("search")
        try await h.wait("prompt") { h.mode?.secret == true }
        try h.type("test")
        try await h.wait("search") { h.mode?.name == "passwords" }
        // Open already: the audit still asks.
        try h.run("audit")
        #expect(h.mode?.secret == true)
        try h.type("wrong")
        try await h.wait("second prompt") { h.mode?.secret == true }
        #expect(h.mode?.name != "passwords-audit")
        try h.type("test")
        try await h.wait("audit") { h.mode?.name == "passwords-audit" }
        try #require(h.rows().first).action()
        #expect(h.rows().contains { $0.title.contains("synthetic-old-12!") })
        #expect(h.rows().contains { $0.title.contains("synthetic-new-34!") })
    }

    @Test func lockCancelsPendingUnlockInsteadOfReopeningTheVault() async throws {
        let h = PasswordHarness([FakeVault.entry("Bank", "synthetic", modified: 1)])
        try h.configure()
        defer { h.passwords.disable() }
        try h.run("search")
        try await h.wait("prompt") { h.mode?.secret == true }
        try h.type("test")
        try h.run("lock")
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(h.mode?.name == "passwords-status")
        try h.run("search")
        #expect(h.mode?.name == "passwords-prompt")
        #expect(h.mode?.secret == true)
    }

    @Test func aStoppedVaultLocksAndClearsItsViews() async throws {
        let h = PasswordHarness([FakeVault.entry("Bank", "synthetic", modified: 1)])
        try h.configure()
        defer { h.passwords.disable() }
        try h.run("search")
        try await h.wait("prompt") { h.mode?.secret == true }
        try h.type("test")
        try await h.wait("search") { h.rows().first?.title == "Bank" }
        h.fake.crash()
        #expect(h.mode == nil)
        try h.run("search")
        try await h.wait("prompt") { h.mode?.secret == true }
    }

    @Test func aMissingOrOtherVersionOfTheVaultSaysSo() async throws {
        let h = PasswordHarness()
        h.fake.version = VaultPlugin.version + 1
        try h.configure()
        defer { h.passwords.disable() }
        try h.run("search")
        try await h.wait("problem") { h.rows().first?.title.contains("too new") == true }

        var shown: PanelMode?
        let host = ExtensionHost(
            present: { mode, _ in shown = mode }, show: { mode, _ in shown = mode }, root: { _ in }, setQuery: { _ in }, refresh: { _ in },
            paste: {}, symbol: { _, fallback in fallback }, iconPoints: { 24 }, warming: { false }, catalog: { ([], [], [:]) }, uses: { _ in 0 },
            catalogRows: { _, _ in [] }, clearSecrets: {}, appearance: { Config.standard.appearance })
        let none = PasswordsExtension(host: host, connect: { _ in nil })
        try none.apply(try #require(try Config.parse("[extensions.passwords]\nenabled = true\nunlock_days = 0").extensions["passwords"]))
        try #require(none.commands.first { $0.id == "search" }).run()
        #expect(shown?.search("").first?.title.contains("brew install sylvanfranklin/raymarch/raymarch-vault") == true)
    }
}

/// With the real program: RAYMARCH_VAULT_CLI=~/.local/bin/raymarch-vault make test
@Suite @MainActor
struct VaultProgramTests {
    nonisolated static let program = ProcessInfo.processInfo.environment["RAYMARCH_VAULT_CLI"]

    @Test(.enabled(if: program != nil)) func makesAVaultAndOpensItAgainWithTheKeptKey() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let init_ = Process(), input = Pipe()
        init_.executableURL = URL(fileURLWithPath: Self.program!)
        init_.arguments = ["--dir", dir.path, "init"]
        init_.standardInput = input
        init_.standardOutput = FileHandle.nullDevice
        try init_.run()
        try input.fileHandleForWriting.write(contentsOf: Data("test\n".utf8))
        try input.fileHandleForWriting.close()
        init_.waitUntilExit()

        let h = PasswordHarness()
        try h.configure(real: Self.program!, dir)
        try h.run("add")
        try await h.wait("prompt") { h.mode?.secret == true }
        try h.type("test")
        try await h.wait("title") { h.rows().first?.title.hasPrefix("New vault entry: Title") == true }
        for text in ["Bank", "me", "https://example.com", "synthetic-password-12!"] { try h.type(text) }
        try await h.wait("entry") { h.rows().first?.title.hasPrefix("Added Bank") == true }
        SecretClipboard.clearOwned()

        // Another launcher: the same signed program gets the kept key, so nothing is asked.
        let again = PasswordHarness()
        try again.configure(real: Self.program!, dir)
        try again.run("search")
        try await again.wait("search") { again.mode?.name == "passwords" }
        #expect(again.rows().first?.title == "Bank")
        again.passwords.disable()
        h.passwords.disable()
    }
}

@Suite(.serialized) @MainActor
struct SecretClipboardSecurityTests {
    @Test func restoringOurSecretCannotDefeatItsOriginalExpiry() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        SecretClipboard.copy("synthetic-secret", clearAfter: 0.05, pasteboard: pasteboard)
        let saved = try #require(pasteboard.pasteboardItems?.first)
        let restore = NSPasteboardItem()
        for type in saved.types { if let data = saved.data(forType: type) { restore.setData(data, forType: type) } }
        pasteboard.clearContents()
        pasteboard.setString("temporary selection", forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([restore])
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(pasteboard.string(forType: .string) == nil)
    }

    @Test func expiryAndLockLeaveUnrelatedClipboardContentsAlone() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        SecretClipboard.copy("synthetic-secret", clearAfter: 0.02, pasteboard: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("ordinary replacement", forType: .string)
        try await Task.sleep(nanoseconds: 100_000_000)
        SecretClipboard.clearOwned()
        #expect(pasteboard.string(forType: .string) == "ordinary replacement")
        SecretClipboard.copy("synthetic-secret", clearAfter: 30, pasteboard: pasteboard)
        SecretClipboard.clearOwned()
        #expect(pasteboard.string(forType: .string) == nil)
    }
}
