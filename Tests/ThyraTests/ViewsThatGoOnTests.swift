import AppKit
import Testing
import ThyraCore
@testable import Thyra

/// Stands in for the launcher, without a window. As there, `present` closes it when that view is already showing.
@MainActor final class ToldLauncher {
    private(set) var mode: PanelMode?
    var showing: String? { mode?.name }
    /// Called when it closes, as an extension's `panelDidClose` is.
    var closed: () -> Void = {}

    func close() { mode = nil; closed() }
    func show(_ mode: PanelMode) { self.mode = mode }
    func titles(_ query: String = "") -> [String] { rows(query).map(\.title) }
    func rows(_ query: String = "") -> [PanelItem] {
        guard let results = mode?.search(query) else { return [] }
        return (0..<results.count).map { results[$0] }
    }
    func wait(_ what: () -> Bool) async throws {
        for _ in 0..<300 where !what() { try await Task.sleep(nanoseconds: 20_000_000) }
        try #require(what(), "\(showing ?? "closed"): \(titles())")
    }

    /// It keeps this alive: an answer can come after the test that asked for it ended.
    lazy var host = ExtensionHost(
        present: { [self] mode, _ in showing == mode.name ? close() : show(mode) },
        show: { [self] mode, _ in show(mode) }, showing: { [self] in showing },
        root: { [self] _ in show(PanelMode(name: "apps", placeholder: "") { _ in .empty }) },
        setQuery: { _ in }, refresh: { _ in }, paste: {}, symbol: { _, fallback in fallback }, iconPoints: { 24 },
        warming: { false }, catalog: { ([], [], [:]) }, uses: { _ in 0 }, prefix: { _ in "" }, commandPrefix: { _ in "" },
        scopes: { [] }, catalogRows: { _, _ in [] }, appearance: { Config.standard.appearance })
}

/// A folder of its own for one test, with a stand-in for a command-line tool.
struct TestFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-views-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    func remove() { try? FileManager.default.removeItem(at: url) }

    func tool(_ script: String) throws -> String {
        let file = url.appendingPathComponent("tool")
        try ("#!/bin/sh\n" + script + "\n").write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        return file.path
    }
}

/// A row that goes on in the view it is in does not close the launcher.
@Suite @MainActor struct ViewsThatGoOnTests {
    @Test func aListSettingStaysOpenForTheNextEntry() throws {
        let folder = try TestFolder(), launcher = ToldLauncher()
        defer { folder.remove() }
        let file = folder.url.appendingPathComponent("config.toml")
        try "[search]\npaths = [\"/one\"]\n".write(to: file, atomically: true, encoding: .utf8)
        let settings = ThyraExtension(host: launcher.host) {}
        settings.findConfig = { file }
        launcher.show(settings.settingsMode)
        try #require(launcher.rows("search.paths").first { $0.title == "search.paths" }).action()
        #expect(launcher.showing == "settings-edit")
        try #require(launcher.rows("/two").first { $0.title.hasPrefix("Add") }).action()
        #expect(launcher.showing == "settings-edit")
        #expect(launcher.titles().starts(with: ["/one", "/two"]))
        try #require(launcher.rows().first { $0.title == "/one" }).action()
        #expect(launcher.titles().first == "/two" && !launcher.titles().contains("/one"))
        // Why a value could not be saved is seen too.
        let remove = try #require(launcher.rows().first { $0.title == "/two" })
        try "[search\n".write(to: file, atomically: true, encoding: .utf8)
        remove.action()
        #expect(launcher.titles().first?.hasPrefix("Couldn't set search.paths") == true)
    }

    @Test func lookingForTaildropFilesAgainStaysInView() async throws {
        let folder = try TestFolder(), launcher = ToldLauncher()
        defer { folder.remove() }
        let taildrop = TaildropExtension(host: launcher.host, status: { _, _ in }, savePhone: { _ in nil })
        launcher.closed = { taildrop.panelDidClose() }
        func use(_ cli: String) throws {
            try taildrop.apply(ExtensionSettings(id: "taildrop", table: [
                "cli": .string(cli), "download_dir": .string(folder.url.appendingPathComponent("in").path), "phone": .string("")]))
        }
        let receive = try #require(taildrop.commands.first { $0.id == "receive" })
        try use(folder.tool("exit 0"))
        receive.run()
        try await launcher.wait { launcher.titles() == ["No files waiting"] }
        launcher.rows()[0].action()
        #expect(launcher.showing == "taildrop-receive")
        try await launcher.wait { launcher.titles() == ["No files waiting"] }
        try use(folder.url.appendingPathComponent("none").path)
        launcher.rows()[0].action()
        try await launcher.wait { launcher.rows().first?.kind?.label == "Retry" }
        launcher.rows()[0].action()
        #expect(launcher.showing == "taildrop-receive")
        // The hotkey pressed twice still closes it.
        receive.run()
        #expect(launcher.showing == nil)

        taildrop.start([folder.url.appendingPathComponent("a.txt")])
        try await launcher.wait { launcher.rows().first?.kind?.label == "Retry" }
        launcher.rows()[0].action()
        #expect(launcher.showing == "taildrop-send")
        #expect(launcher.mode?.placeholder == "send a.txt to…")
    }

    @Test func passwordsAreTriedAgainInView() throws {
        let launcher = ToldLauncher()
        let passwords = KeePassXCExtension(host: launcher.host)
        passwords.findCLI = { nil }
        let search = try #require(passwords.commands.first { $0.id == "search" })
        search.run()
        try #require(launcher.rows().first?.kind?.label == "Retry")
        launcher.rows()[0].action()
        #expect(launcher.showing == "keepassxc")
        search.run()
        #expect(launcher.showing == nil)
    }

    @Test func closingAnAgentGoesBackToTheList() async throws {
        let launcher = ToldLauncher()
        var closed: [String] = []
        let agents = AgentList<String>(host: launcher.host, source: .init(
            name: "Test", id: "test", missing: "", stopped: "", key: { $0 },
            label: { AgentLabel(title: $0, dir: "", app: "sample", status: "working", place: $0) },
            fetch: { { ["one", "two"] } }, send: { _, _ in }, show: { _ in }, read: { _ in nil }, close: { closed.append($0) }))
        agents.inRoot = false
        launcher.closed = { agents.stop() }
        defer { agents.stop() }
        let list = try #require(agents.commands.first)
        list.run()
        try await launcher.wait { launcher.titles() == ["one", "two"] }
        try #require(launcher.rows()[0].closeAgent).run()
        #expect(closed == ["one"])
        #expect(launcher.showing == "test-agents")
        list.run()
        #expect(launcher.showing == nil)
    }
}
