import Foundation
import Testing
import ThyraCore
@testable import Thyra

/// Lists that are read again while open sort themselves anew; the highlight has to stay with what it was on.
@Suite @MainActor struct LiveListSelectionTests {
    private static var kept: [AppDelegate] = []

    @Test func agentRowsAreKnownByTheirTerminalNotTheirPlace() async throws {
        let launcher = AppDelegate()
        Self.kept.append(launcher)
        launcher.panel = LauncherPanel(config: launcher.config)
        let list = AgentList<String>(host: launcher.extensionHost, source: .init(
            name: "Test", id: "test", missing: "", stopped: "", key: { $0 },
            label: { AgentLabel(title: $0, dir: "", app: "claude", status: "working", place: $0) },
            fetch: { { ["one", "two"] } }, send: { _, _ in }, show: { _ in }, read: { _ in nil }))
        defer { list.stop() }
        for _ in 0..<100 where list.mode.search("").selectionIDs?.count != 2 {
            _ = list.everything()
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(list.mode.search("").selectionIDs == ["one", "two"])
        #expect(list.mode.search("two").selectionIDs == ["two"])
    }
}
