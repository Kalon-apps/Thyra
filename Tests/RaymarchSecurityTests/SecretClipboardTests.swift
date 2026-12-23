import AppKit
import Testing
@testable import Raymarch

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
