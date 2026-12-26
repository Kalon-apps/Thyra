import Foundation
import Testing
import ThyraCore
@testable import Thyra

@Suite @MainActor struct BrewJobTests {
    /// What an install step leaves running keeps brew's output open.
    @Test func aJobEndsWithBrewNotWithWhatItLeftRunning() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-brew-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = folder.appendingPathComponent("fake-homebrew")
        try "#!/bin/sh\necho working\nsleep 6 &\nexit 0\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        let installer = BrewInstaller()
        installer.brewPath = fake.path
        installer.run(.install, ["example"])
        for _ in 0..<80 {
            if case .running = installer.state(for: .install, ["example"]) { try await Task.sleep(nanoseconds: 50_000_000) } else { break }
        }
        guard case .done = installer.state(for: .install, ["example"]) else {
            Issue.record("still \(String(describing: installer.state(for: .install, ["example"])))")
            return
        }
        #expect(installer.log(for: .install, ["example"]).contains("working"))
    }
}
