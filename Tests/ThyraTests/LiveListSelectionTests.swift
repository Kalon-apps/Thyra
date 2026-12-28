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

/// A scan of the apps ends a moment after the launcher opens, when someone may already have gone to another row.
@Suite @MainActor struct RescanSelectionTests {
    @Test func aChosenRowAndAnOpenMenuStayWithTheirApp() {
        var names = ["Mail", "Safari"]
        let panel = LauncherPanel(config: Config.standard)
        panel.prewarm(PanelMode(name: "apps", placeholder: "", search: { _ in PanelResults(names.map { PanelItem(title: $0, action: {}) }) }))
        panel.selected = 1
        names = ["Calendar", "Mail", "Safari"]
        panel.listChanged()
        #expect(panel.results[panel.selected].title == "Safari")
        panel.overlay = .actions
        names = ["Calendar", "Notes", "Safari"]
        panel.listChanged()
        #expect(panel.results[panel.selected].title == "Safari")
        // Nothing was chosen: the first row is the best match of the new list.
        panel.overlay = .none
        panel.selected = 0
        names = ["Books", "Safari"]
        panel.listChanged()
        #expect(panel.results[panel.selected].title == "Books")
    }
}

/// Rows such as working agents and file results arrive above the chosen one while the launcher is open.
@Suite @MainActor struct ArrivingRowsSelectionTests {
    @Test func theChosenRowStaysChosenWhenRowsComeAndGoAboveIt() {
        var names = ["Mail", "Safari", "Notes"]
        let panel = LauncherPanel(config: Config.standard)
        panel.prewarm(PanelMode(name: "apps", placeholder: "", search: { _ in PanelResults(names.map { PanelItem(title: $0, action: {}) }) }))
        panel.selected = 1
        names = ["agent", "Mail", "Safari", "Notes"]
        panel.reloadResults()
        #expect(panel.results[panel.selected].title == "Safari")
        names = ["Safari", "Notes"]
        panel.reloadResults()
        #expect(panel.results[panel.selected].title == "Safari")
        // A row that renames itself, such as Start turning into Stop, keeps its place.
        panel.selected = 0
        names = ["Mail", "Stop", "Notes"]
        panel.reloadResults()
        panel.selected = 1
        names = ["Mail", "Start", "Notes"]
        panel.reloadResults()
        #expect(panel.results[panel.selected].title == "Start")
    }
}
