import Foundation
import Testing
@testable import Raymarch

@MainActor
@Suite struct DirectoryWatcherTests {
    @Test func callsBackOnlyForRelevantFiles() async throws {
        let fm = FileManager.default
        let made = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: made, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: made) }
        var calls = 0
        let watcher = DirectoryWatcher(paths: [made.path], latency: 0.05, relevant: { path, _ in path.hasSuffix(".pdf") }) { calls += 1 }
        #expect(watcher != nil)
        try Data().write(to: made.appendingPathComponent("a.txt"))
        try await Task.sleep(for: .milliseconds(500))
        #expect(calls == 0)
        try Data().write(to: made.appendingPathComponent("a.pdf"))
        for _ in 0..<50 where calls == 0 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(calls > 0)
        withExtendedLifetime(watcher) {}
    }
}
