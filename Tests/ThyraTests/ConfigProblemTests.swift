import AppKit
import Testing
import ThyraCore
@testable import Thyra

/// A mistake in config.toml has to be seen: without a word, a start with it leaves only the apps.
@Suite(.serialized) @MainActor struct ConfigProblemTests {
    /// The app's delegate lives as long as the app, and its extensions count on that.
    private static var kept: [AppDelegate] = []
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-config-\(UUID().uuidString)")
    private var file: URL { folder.appendingPathComponent("config.toml") }
    private static let good = "launch_at_login = false\n[search]\nexpanded = true\n[extensions.clipboard]\nenabled = false\n"
    private static let broken = "launch_at_login = false\n[search\nexpanded = true\n"

    private func launcher() -> AppDelegate {
        let launcher = AppDelegate()
        Self.kept.append(launcher)
        launcher.findConfig = { [file] in file }
        launcher.panel = LauncherPanel(config: launcher.config)
        launcher.apps = [AppEntry(name: "Sample", path: "/Applications/Sample.app")]
        return launcher
    }

    /// Each save is a second later, as the launcher tells a change by the date.
    private func save(_ text: String, _ second: Double) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + second)], ofItemAtPath: file.path)
    }

    @Test func aMistakeAtTheStartIsTheFirstRowAndLeavesTheLoginItemAlone() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try save(Self.broken, 1)
        let launcher = launcher()
        var login: [Bool] = [], opened: [URL] = []
        launcher.setLoginItem = { login.append($0) }
        launcher.openInEditor = { opened.append($0) }
        #expect(!launcher.reloadConfig())
        launcher.syncLoginItem()
        #expect(login.isEmpty)

        let row = try #require(launcher.appsMode.search("").first)
        // Another row is never run here.
        try #require(row.title.hasPrefix("config.toml") && row.title.contains("line 2"), "\(row.title)")
        row.action()
        #expect(opened == [file])
        // Return still opens the app that was typed; the mistake comes last.
        let typed = launcher.appsMode.search("sample")
        #expect(typed.first?.title == "Sample")
        #expect(typed[typed.count - 1].title == row.title)

        try save(Self.good, 2)
        #expect(launcher.reloadConfig())
        launcher.syncLoginItem()
        #expect(login == [false])
        #expect(launcher.appsMode.search("").first?.title.hasPrefix("config.toml") != true)
    }

    @Test func aMistakeWhileRunningKeepsTheSettingsAndIsShown() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try save(Self.good, 1)
        let launcher = launcher()
        #expect(launcher.reloadConfig())
        try save(Self.broken, 2)
        #expect(!launcher.reloadConfig())
        #expect(!launcher.config.launchAtLogin)
        #expect(launcher.appsMode.search("").first?.title.hasPrefix("config.toml") == true)
        // Still there at the next opening, with the file as it was.
        #expect(!launcher.reloadConfig())
        #expect(launcher.appsMode.search("").first?.title.hasPrefix("config.toml") == true)
        // The list of settings would otherwise show the defaults as if they were the user's.
        #expect(launcher.thyra.settingsMode.search("").first?.title.contains("line 2") == true)
        try save(Self.good, 3)
        #expect(launcher.reloadConfig())
        #expect(launcher.appsMode.search("").first?.title.hasPrefix("config.toml") != true)
        #expect(launcher.thyra.settingsMode.search("").first?.title.contains("line 2") != true)
    }
}
