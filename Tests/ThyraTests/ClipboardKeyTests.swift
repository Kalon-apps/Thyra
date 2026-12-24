import CryptoKit
import Foundation
import Testing
import ThyraCore
@testable import Thyra

/// macOS asks its owner before it gives a newly built Thyra the key of the clipboard history, and the answer can
/// take minutes. The launcher once waited for it: no shortcut worked until the question was answered.
@MainActor
@Suite struct ClipboardKeyTests {
    @Test func theLauncherDoesNotWaitForTheKey() async throws {
        let config = try Config.parse("[extensions.clipboard]\nenabled = true\npersist = true\n")
        let settings = try ClipboardSettings(#require(config.extensions["clipboard"]))
        let answered = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var asked = 0
        // No key is given in the end, so the history on this Mac is never read.
        let monitor = ClipboardMonitor(loadKey: { asked += 1; _ = answered.wait(timeout: .now() + 2); return nil },
                                       imageFolder: FileManager.default.temporaryDirectory)
        let start = Date()
        monitor.apply(settings)
        monitor.retryPersistenceIfNeeded()
        #expect(monitor.imageDecryptor() == nil)
        #expect(Date().timeIntervalSince(start) < 0.5)
        for _ in 0..<100 where asked == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(asked == 1)      // one question, however often the key is wanted meanwhile
        answered.signal()
        monitor.apply(nil)
    }
}
