import AppKit
import Testing
@testable import ThyraCore
@testable import Thyra

/// Clean Up Storage from the command to the result, in a made-up home folder. Nothing opens a window that can be seen.
@MainActor
@Suite(.serialized) final class CleanerPanelTests {
    private let whole = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-home-\(UUID().uuidString)").path
    private var home: String { whole + "/a/b/home" }
    private var mode: PanelMode?
    private var refreshed = 0
    private var emptied = 0
    private var running: [Cleaner.App] = []
    private var delay: useconds_t = 0

    init() throws {
        CleanerExtension.pause = 0
        try FileManager.default.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(atPath: whole) }

    private func file(_ name: String, _ size: Int, daysOld: Double = 0) throws {
        let url = URL(fileURLWithPath: home + "/" + name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: size).write(to: url)
        // Only its size on disk counts, so large ones are made without writing them.
        if size > 1_000_000 { #expect(truncate(url.path, off_t(size)) == 0) }
        let date = Date(timeIntervalSinceNow: -daysOld * 86_400)
        try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
    }
    private func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: home + "/" + name) }

    private func make(_ toml: String = "") throws -> CleanerExtension {
        let host = ExtensionHost(
            present: { [unowned self] m, _ in mode = m }, show: { [unowned self] m, _ in mode?.onLeave?(); mode = m },
            root: { [unowned self] _ in mode = nil }, setQuery: { _ in }, refresh: { [unowned self] name in if mode?.name == name { refreshed += 1 } }, paste: {},
            symbol: { _, fallback in fallback }, iconPoints: { 24 }, warming: { false }, catalog: { ([], [], [:]) },
            uses: { _ in 0 }, prefix: { _ in "" }, commandPrefix: { _ in "" }, scopes: { [] }, catalogRows: { _, _ in [] },
            appearance: { Config.standard.appearance })
        let made = CleanerExtension(host: host, emptyTrash: { [unowned self] in emptied += 1 }) { [unowned self] in
            var world = Cleaner.World(home: home, log: URL(fileURLWithPath: home + "/log/cleaner.log"))
            let running = running, delay = delay, bin = world.home + "/.Trash"
            world.installed = [.init(id: "us.zoom.xos", name: "Zoom"), .init(id: "org.mozilla.firefox", name: "Firefox"), .init(id: "org.example.draw", name: "Draw")]
            world.running = { running }
            world.user = { _, _ in usleep(delay); return nil }
            world.mayRead = { $0 != .all }
            world.toolFolders = []
            world.dockerSockets = []
            world.run = { _, _ in (false, "no tools in tests") }
            world.trash = { try FileManager.default.moveItem(atPath: $0.path, toPath: bin + "/" + UUID().uuidString) }
            return world
        }
        let config = try Config.parse("[extensions.cleaner]\nsmallest_mb = 0\nprojects = [\"\(try #require(CleanerFiles.resolved(home)))/Code\"]\n" + toml)
        try made.apply(#require(config.extensions["cleaner"]))
        return made
    }
    private func rows(_ query: String = "") -> [PanelItem] {
        guard let results = mode?.search(query) else { return [] }
        return (0..<results.count).map { results[$0] }
    }
    private func titles(_ query: String = "") -> [String] { rows(query).map(\.title) }
    private func label(_ title: String) -> String? { rows().first { $0.title.hasPrefix(title) }?.kind?.label }
    private func press(_ title: String) throws { try #require(rows().first { $0.title.hasPrefix(title) }, "\(title) in \(titles())").action() }
    private func wait(_ what: () -> Bool) async throws {
        for _ in 0..<300 where !what() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(what(), "\(titles())")
    }
    private func open(_ ext: CleanerExtension) async throws {
        try #require(ext.qualifiedCommands.first { $0.id == "cleaner:storage" }).run()
        try await wait { !rows().contains(where: \.busy) }
    }
    private func fill() throws {
        try file("Library/Caches/us.zoom.xos/data", 900_000)
        try file("Library/Caches/org.mozilla.firefox/data", 500_000)
        try file("Library/Caches/org.example.draw/data", 300_000)
        try file("Library/Logs/Draw/a.log", 40_000)
        try file("Downloads/old.dmg", 700_000, daysOld: 100)
    }

    @Test func fromTheListToTheResult() async throws {
        try fill()
        let ext = try make()
        #expect(ext.commands.first?.title == "Clean Up Storage")
        try await open(ext)
        #expect(titles() == ["App caches", "Old downloads", "Logs", "Trash", "Not allowed to look: iPhone backups"])
        #expect(label("App caches")?.contains("MB") == true && label("App caches")?.contains("again") == true)

        try press("App caches")
        #expect(titles() == ["Remove 3 things", "Zoom", "Firefox", "Draw"])
        #expect(label("Draw")?.contains("to the Trash") == true && label("Zoom")?.contains("Trash") == false)
        #expect(rows("fire").map(\.title) == ["Firefox"])      // no button for all of them while a part is shown
        try press("Firefox")                                      // taken out
        #expect(titles().first == "Remove 2 things")
        try press("Remove 2 things")
        #expect(has("Library/Caches/us.zoom.xos") && mode?.allowsLaunchRepeat == false)
        #expect(titles().first?.hasPrefix("Remove 2 things, 1.2 MB?") == true)
        #expect(titles().contains { $0.hasPrefix("1 is deleted for good") } && titles().contains { $0.hasPrefix("1 goes to the Trash") })

        try press("Remove 2 things")
        try await wait { !rows().contains(where: \.busy) }
        #expect(!has("Library/Caches/us.zoom.xos") && !has("Library/Caches/org.example.draw") && has("Library/Caches/org.mozilla.firefox"))
        #expect(titles().first?.hasPrefix("Freed 9") == true)
        #expect(titles().contains { $0.contains("is in the Trash") } && titles().contains { $0.hasPrefix("Free on this Mac") })
        try press("What was removed")
        #expect(titles() == ["~/Library/Caches/org.example.draw", "~/Library/Caches/us.zoom.xos"])
        #expect(rows().first?.kind?.label.contains("now in the Trash") == true)
    }

    @Test func escapeGoesBackAndRemovesNothing() async throws {
        try fill()
        let ext = try make()
        try await open(ext)
        try press("App caches")
        try press("Remove 3 things")
        mode?.onClose?()
        #expect(titles().first == "Remove 3 things")
        mode?.onClose?()
        #expect(titles().first == "App caches")
        mode?.onClose?()
        #expect(mode == nil && ext.isIdle)
        #expect(has("Library/Caches/us.zoom.xos/data") && has("Library/Caches/org.example.draw/data"))
    }

    /// A double Return, or a click too many on the same spot, must not answer the question.
    @Test func aHurriedReturnDoesNotAnswer() async throws {
        try fill()
        let ext = try make()
        try await open(ext)
        try press("App caches")
        CleanerExtension.pause = 0.3
        try press("Remove 3 things")
        try press("Remove 3 things")
        #expect(titles().first?.hasSuffix("?") == true)
        try await Task.sleep(for: .milliseconds(400))
        #expect(has("Library/Caches/us.zoom.xos/data"))
        try press("Remove 3 things")
        #expect(rows().first?.busy == true)
        try await wait { !rows().contains(where: \.busy) }
        #expect(!has("Library/Caches/us.zoom.xos/data"))
    }

    /// Someone who types "no" and Return means no.
    @Test func typedTextNeverAnswers() async throws {
        try fill()
        let ext = try make()
        try await open(ext)
        try press("App caches")
        try press("Remove 3 things")
        for row in rows("no") { row.action() }
        #expect(titles().first?.hasSuffix("?") == true && has("Library/Caches/us.zoom.xos/data"))
        mode?.onClose?()
        mode?.onClose?()
        try press("Trash")
        for row in rows("no") { row.action() }
        #expect(emptied == 0)
    }

    @Test func theListSaysWhatIsInUse() async throws {
        try fill()
        running = [.init(id: "org.mozilla.firefox", name: "Firefox")]
        let ext = try make()
        try await open(ext)
        #expect(label("App caches") == "Apps make them again · 1.2 MB, 504 KB in use")
    }

    @Test func nothingIsChosenAmongDownloads() async throws {
        try fill()
        let ext = try make()
        try await open(ext)
        try press("Old downloads")
        #expect(titles() == ["Nothing chosen yet", "old.dmg"])
        try press("Nothing chosen yet")
        #expect(titles().first == "Nothing chosen yet" && has("Downloads/old.dmg"))
        try press("old.dmg")
        #expect(titles().first == "Remove 1 thing")
    }

    @Test func aRunningAppSaysSo() async throws {
        try fill()
        running = [.init(id: "org.mozilla.firefox", name: "Firefox")]
        let ext = try make()
        try await open(ext)
        try press("App caches")
        #expect(titles() == ["Remove 2 things", "Zoom", "Draw", "Firefox"])
        #expect(label("Firefox")?.hasPrefix("Quit Firefox first") == true)
        try press("Firefox")   // can't be chosen
        #expect(titles().first == "Remove 2 things")
    }

    @Test func closingWhileItRemovesStopsAndTellsLater() async throws {
        for i in 0..<8 { try file("Library/Caches/org.unknown.\(i)/data", 100_000) }
        delay = 60_000
        let ext = try make()
        try await open(ext)
        try press("App caches")
        try press("Remove 8 things")
        try press("Remove 8 things")
        #expect(rows().first?.busy == true && mode?.staysOpen == true)
        mode = nil
        ext.panelDidClose()
        for _ in 0..<200 where !ext.isIdle && !ext.isDone { try await Task.sleep(for: .milliseconds(20)) }
        let stayed = (0..<8).filter { has("Library/Caches/org.unknown.\($0)/data") }.count
        #expect(stayed > 0)
        try #require(ext.commands.first).run()
        #expect(titles().contains("Stopped: \(stayed) \(stayed == 1 ? "thing was" : "things were") not touched"))
        ext.panelDidClose()
        #expect(ext.isIdle)
    }

    @Test func escapeStopsARemoval() async throws {
        for i in 0..<8 { try file("Library/Caches/org.unknown.\(i)/data", 100_000) }
        delay = 60_000
        let ext = try make()
        try await open(ext)
        try press("App caches")
        try press("Remove 8 things")
        try press("Remove 8 things")
        mode?.onClose?()
        #expect(titles().first == "Stopping…")
        try await wait { !rows().contains(where: \.busy) }
        #expect(titles().contains { $0.hasPrefix("Stopped: ") })
    }

    @Test func nothingStaysAfterClosing() async throws {
        try fill()
        delay = 100_000
        let ext = try make()
        try #require(ext.commands.first).run()
        #expect(!ext.isIdle && rows().last?.busy == true)
        mode = nil
        ext.panelDidClose()
        #expect(ext.isIdle)
        let before = refreshed
        try await Task.sleep(for: .milliseconds(300))
        #expect(refreshed == before)
    }

    @Test func theTrashAsksToo() async throws {
        try fill()
        let ext = try make()
        try await open(ext)
        try press("Trash")
        #expect(emptied == 0 && titles().first == "Empty the Trash?")
        mode?.onClose?()
        #expect(emptied == 0 && titles().first == "App caches")
        try press("Trash")
        try press("Empty the Trash?")
        #expect(emptied == 1)
        #expect(try String(contentsOfFile: home + "/log/cleaner.log", encoding: .utf8).contains("asked Finder to empty the Trash"))
    }

    @Test func kindsCanBeSwitchedOff() async throws {
        try fill()
        let ext = try make("app_caches = false\ntrash = false\niphone_backups = false\nleave_alone = [\"\(try #require(CleanerFiles.resolved(home)))/Library/Logs\"]")
        try await open(ext)
        #expect(titles() == ["Old downloads"])
    }

    @Test func nothingToCleanUp() async throws {
        let ext = try make("trash = false\niphone_backups = false")
        try await open(ext)
        #expect(titles() == ["Nothing to clean up"])
    }

    // MARK: Pictures

    /// Draws each state to a file: THYRA_PICTURES=<folder> make test.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THYRA_PICTURES"] != nil)) func pictures() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["THYRA_PICTURES"]))
        _ = NSApplication.shared
        let light = "background = \"#ffffff\"\nforeground = \"#24292f\"\ndimmed = \"#6e7781\"\naccent = \"#1a7f37\"\nselection = \"#e4e8ec\"\nborder = \"#d0d7de\"\n"
        let panels = try [("dark", ""), ("light", light)].map { ($0.0, LauncherPanel(config: try Config.parse("[appearance]\n" + $0.1))) }
        func draw(_ name: String) throws {
            for (look, panel) in panels {
                panel.preview(try #require(mode))
                panel.displayIfNeeded()
                let view = try #require(panel.contentView), rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(name)-\(look).png"))
                panel.dismiss(restoreFocus: false)
            }
        }
        try file("Library/Caches/us.zoom.xos/data", 900_000)
        try file("Library/Caches/com.spotify.client/Data/0", 990_000)
        try file("Library/Caches/org.mozilla.firefox/data", 500_000)
        try file("Library/Caches/org.example.draw/data", 300_000)
        try file("Library/Caches/com.example.a-program-with-a-very-long-name.helper/data", 200_000)
        try file("Library/Logs/DiagnosticReports/a.ips", 40_000)
        try file("Library/Caches/Homebrew/x", 950_000)
        try file(".npm/_cacache/x", 600_000)
        try file("Downloads/old installer.dmg", 700_000, daysOld: 100)
        try file("Code/website/package.json", 10, daysOld: 300)
        try file("Code/website/node_modules/x", 800_000, daysOld: 300)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -300 * 86_400)], ofItemAtPath: home + "/Code/website/node_modules")
        try file("Library/Application Support/org.gone.tool/x", 90_000)
        running = [.init(id: "org.mozilla.firefox", name: "Firefox")]
        delay = 30_000
        let ext = try make()
        try #require(ext.commands.first).run()
        try await wait { rows().count > 1 }
        try draw("1-measuring")
        try await wait { !rows().contains(where: \.busy) }
        try draw("2-list")
        try press("Old builds")
        try draw("3-old-builds")
        mode?.onClose?()
        try press("Left by old apps")
        try draw("4-only-shown")
        mode?.onClose?()
        try press("App caches")
        try draw("5-app-caches")
        try press("Remove ")
        try draw("6-question")
        try file("Library/Caches/us.zoom.xos/new", 10)
        try press("Remove ")
        try draw("7-removing")
        try await wait { !rows().contains(where: \.busy) }
        try draw("8-result")
        try press("What was removed")
        try draw("9-log")
    }
}
