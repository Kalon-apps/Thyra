import Foundation
import os
import Testing
@testable import ThyraCore

/// Something that stand-ins write down, from any thread.
final class Notes<T: Sendable>: Sendable {
    private let lock = OSAllocatedUnfairLock<[T]>(initialState: [])
    var all: [T] { lock.withLock { $0 } }
    func add(_ value: T) { lock.withLock { $0.append(value) } }
}

@Suite struct CleanerTests {
    let home: FakeHome
    let calls = Notes<CleanerTools.Call>()
    let binned = Notes<String>()
    var world: Cleaner.World
    var settings = Cleaner.Settings()

    init() throws {
        home = try FakeHome()
        world = Cleaner.World(home: home.path, log: URL(fileURLWithPath: home.at("log/cleaner.log")))
        settings.smallest = 1000
        settings.large = 50_000
        settings.projects = [home.at("Code")]
        // Stand-ins: a Trash inside the made-up home, no programs, no permissions asked, no real tools.
        try home.folder(".Trash")
        try home.folder("Code")
        let bin = home.at(".Trash"), binned = binned, calls = calls
        world.trash = { url in
            binned.add(url.path)
            let place = bin + "/" + UUID().uuidString
            try FileManager.default.moveItem(atPath: url.path, toPath: place)
            return URL(fileURLWithPath: place)
        }
        world.user = { _, _ in nil }
        world.mayRead = { _ in true }
        world.toolFolders = [home.at("bin")]
        world.run = { call, _ in calls.add(call); return (true, "") }
        world.installed = [.init(id: "us.zoom.xos", name: "Zoom"), .init(id: "org.example.draw", name: "Draw")]
    }

    private func scan(_ kind: Cleaner.Kind) -> [Cleaner.Item] {
        var out: [Cleaner.Item] = []
        _ = Cleaner.scan(kind, world, settings, stop: CleanerStop()) { out.append($0) }
        return out.sorted { $0.id < $1.id }
    }
    private func clean(_ items: [Cleaner.Item], stop: CleanerStop = CleanerStop()) throws -> [Cleaner.Outcome] {
        try Cleaner.clean(items, world, settings, stop: stop)
    }
    private func allows(_ path: String, _ way: Cleaner.Way) -> Bool {
        Cleaner.refusal(path.split(separator: "/", omittingEmptySubsequences: false).map(String.init), way, settings, home: home.path) == nil
    }
    private func log() -> String { (try? String(contentsOf: world.log, encoding: .utf8)) ?? "" }

    // MARK: What may go

    @Test func onlyTheFixedPlacesMayGo() {
        #expect(allows("Library/Caches/us.zoom.xos", .delete))
        #expect(allows("Library/Caches/Google/Chrome", .delete))
        #expect(allows("Library/Caches/org.unknown.app", .trash))
        #expect(allows("Library/Logs/Draw", .trash))
        #expect(allows("Library/Caches/Homebrew", .delete) && !allows("Library/Caches/Homebrew", .trash))
        #expect(allows("Code/app/node_modules", .trash))
        #expect(allows("Downloads/old.dmg", .trash))
        // An unknown cache only goes to the Trash.
        #expect(!allows("Library/Caches/org.unknown.app", .delete))
        for way in [Cleaner.Way.delete, .trash, .tool("brew"), .tool("npm"), .tool("nothing"), .shown] {
            for path in ["", "Library", "Library/Caches", "Library/Logs", "Library/Caches/us.zoom.xos/Data", "Library/Application Support/Draw",
                         "Library/Application Support/MobileSync/Backup", "Library/Keychains", "Library/Mail", "Library/Messages", "Library/Cookies",
                         "Library/Preferences/org.example.draw.plist", "Library/Containers/org.example.draw", "Library/Developer/Xcode/Archives",
                         "Documents/a", "Documents/node_modules", "Pictures/a", "Desktop/a.dmg", "Downloads", "Downloads/folder/old.dmg",
                         ".ssh", ".ssh/id_ed25519", ".cargo", ".cargo/credentials.toml", ".npmrc", ".npm", ".gradle", ".cache", ".config/thyra",
                         ".Trash", ".Trash/a", "node_modules", "Code", "Code/app", "Code/app/src", "Code/.git/node_modules", "Code/node_modules/a"] {
                #expect(!allows(path, way), "\(way) \(path)")
            }
        }
        for path in ["Library/Caches/Homebrew", "Library/Caches/us.zoom.xos"] { #expect(!allows(path, .tool("npm")), "\(path)") }
        #expect(!allows("Library/caches/us.zoom.xos", .delete) && !allows("library/Caches/us.zoom.xos", .delete))
    }

    @Test func strangeNamesNeverPass() {
        for name in ["", ".", "..", "a/b", "a\0b", "../../Documents"] {
            #expect(Cleaner.refusal(["Library", "Caches", name], .trash, settings, home: home.path) != nil)
            #expect(Cleaner.refusal(["Downloads", name], .trash, settings, home: home.path) != nil)
            #expect(Cleaner.refusal(["Code", name, "node_modules"], .trash, settings, home: home.path) != nil)
        }
    }

    @Test func namesThatStay() {
        for name in ["com.apple.Safari", "COM.APPLE.x", "CloudKit", "GeoServices", "JetBrains", "Google", "deno", "pypoetry", "com.1password.1password",
                     "com.bitwarden.desktop", "org.keepassxc.keepassxc", "thyra", "dev.thyra.Thyra", "Kalon", "dev.galene.Galene", ".hidden"] {
            #expect(!allows("Library/Caches/" + name, .trash) && !allows("Library/Caches/" + name, .delete), "\(name)")
        }
        for name in ["Kalon", "Galene", "thyra", "com.apple.x"] { #expect(!allows("Library/Logs/" + name, .trash), "\(name)") }
    }

    @Test mutating func settingsCannotWidenTheList() throws {
        try home.file("Documents/app/package.json", daysOld: 400)
        try home.file("Library/app/node_modules/a", daysOld: 400)
        try home.file("Library/app/package.json", daysOld: 400)
        try home.file(".hidden/app/node_modules/a", daysOld: 400)
        try home.link("Linked", to: "/usr/local")
        settings.projects = [home.path, home.at("Library"), home.at(".hidden"), "/", "/usr", "/Users", home.at(".."), home.at("Linked"), home.at("Pictures"),
                             home.at("Downloads"), "relative", ""]
        settings.smallest = 0
        #expect(scan(.builds).isEmpty)
        for path in ["Library/app/node_modules", ".hidden/app/node_modules", "Linked/app/node_modules", "Pictures/app/node_modules", "app/node_modules",
                     "Library/Application Support/x/node_modules"] {
            #expect(!allows(path, .trash), "\(path)")
        }
    }

    @Test mutating func leaveAloneIsRespected() throws {
        try home.file("Library/Caches/us.zoom.xos/a")
        try home.folder("elsewhere")
        try home.link("elsewhere/link", to: home.at("Library/Caches/us.zoom.xos"))
        #expect(allows("Library/Caches/us.zoom.xos", .delete))
        for path in ["Library/Caches/us.zoom.xos", "Library/Caches/us.zoom.xos/a", "Library/Caches", "library/caches/US.zoom.xos/", "elsewhere/link"] {
            settings.leaveAlone = [home.at(path)]
            #expect(!allows("Library/Caches/us.zoom.xos", .delete), "\(path)")
            #expect(scan(.apps).isEmpty, "\(path)")
        }
        settings.leaveAlone = [home.at("Library/Caches/us.zoom")]
        #expect(allows("Library/Caches/us.zoom.xos", .delete))
    }

    @Test func aFolderToLeaveAloneThatIsNoFullPathIsAnError() throws {
        func read(_ entry: String) throws -> Cleaner.Settings {
            try Cleaner.settings(in: "live_reload = true\n\n[extensions.cleaner]\nleave_alone = [\n  \"/a\",\n  \"\(entry)\",\n]\n")
        }
        for entry in ["Library/Caches/org.a.b", "$HOME/Library/Caches/org.a.b", "org.a.b", "", "~/a/../b", "/a/./b"] {
            let said = #expect(throws: ConfigError.self, "\(entry)") { try read(entry) }?.description ?? ""
            #expect(said.hasPrefix("line 6: ") && said.contains("“\(entry)”"), "\(said)")
        }
        #expect(try read("~/Downloads").leaveAlone == ["/a", NSHomeDirectory() + "/Downloads"])
    }

    @Test mutating func leavingTheWholeDiskAloneLeavesEverythingAlone() {
        settings.leaveAlone = ["/"]
        #expect(!allows("Library/Caches/us.zoom.xos", .delete))
    }

    @Test func absurdSizesDoNoHarm() throws {
        let made = try Cleaner.settings(in: "[extensions.cleaner]\nsmallest_mb = \(Int.max)\nlarge_mb = \(Int.max)\ndays = \(Int.max)\n")
        #expect(made.smallest > 1_000_000_000_000 && made.large > 1_000_000_000_000)
        #expect(try Cleaner.settings(in: "[extensions.cleaner]\nsmallest_mb = -5\nlarge_mb = -5\ndays = -5\n").days == 1)
    }

    // MARK: Finding

    @Test func appCaches() throws {
        try home.file("Library/Caches/us.zoom.xos/Data/1", 80_000)
        try home.file("Library/Caches/org.example.draw/x", 20_000)
        try home.file("Library/Caches/tiny/x", 10)
        try home.file("Library/Caches/com.apple.Safari/x", 90_000)
        try home.file("Library/Caches/go-build/x", 90_000)
        try home.file("Library/Caches/JetBrains/IntelliJ/LocalHistory/x", 90_000)
        try home.file("Library/Caches/loose file", 90_000)
        try home.file("precious/x", 90_000)
        try home.link("Library/Caches/org.link.app", to: home.at("precious"))
        do {
            let items = scan(.apps)
            #expect(Set(items.map(\.title)).subtracting(["tiny"]) == ["Zoom", "Draw"])
            let zoom = try #require(items.first { $0.title == "Zoom" })
            #expect(zoom.way == .delete && zoom.chosen && zoom.held == nil && zoom.note == "us.zoom.xos")
            #expect(try #require(items.first { $0.title == "Draw" }).way == .trash)
        }
        let done = try clean(scan(.apps))
        #expect(!home.has("Library/Caches/us.zoom.xos") && !home.has("Library/Caches/org.example.draw"))
        #expect(binned.all.contains(world.path(["Library", "Caches", "org.example.draw"])) && !binned.all.contains { $0.contains("zoom") })
        #expect(done.allSatisfy { $0.left == nil })
        for name in ["com.apple.Safari/x", "go-build/x", "JetBrains/IntelliJ/LocalHistory/x", "loose file", "org.link.app"] {
            #expect(home.has("Library/Caches/" + name), "\(name)")
        }
        #expect(home.has("precious/x"))
    }

    @Test func aCacheWithPreciousThingsStays() throws {
        try home.file("Library/Caches/org.example.draw/Default/Cookies", 90_000)
        try home.file("Library/Caches/us.zoom.xos/Local Storage/x", 90_000)
        #expect(scan(.apps).isEmpty)
    }

    /// Its folder also has its sign-in and its cookies.
    @Test mutating func onlyTheSongsOfSpotifyGo() throws {
        try home.file("Library/Caches/com.spotify.client/Data/00/song", 90_000)
        try home.file("Library/Caches/com.spotify.client/Default/Login Data", 90_000)
        world.installed.append(.init(id: "com.spotify.client", name: "Spotify"))
        let items = scan(.apps)
        #expect(items.map(\.id) == ["Library/Caches/com.spotify.client/Data"] && items.first?.title == "Spotify" && items.first?.way == .trash)
        // Nobody is sure whether downloaded songs lie there too.
        #expect(items.first?.chosen == false && items.first?.note == "may hold downloaded songs")
        #expect(!allows("Library/Caches/com.spotify.client/Data", .delete) && !allows("Library/Caches/com.spotify.client", .trash) && !allows("Library/Caches/com.spotify.client", .delete))
        world.running = { [.init(id: "com.spotify.client", name: "Spotify")] }
        #expect(try clean(items).first?.left == "Quit Spotify first")
        world.running = { [] }
        #expect(try clean(items).first?.left == nil)
        #expect(!home.has("Library/Caches/com.spotify.client/Data") && home.has("Library/Caches/com.spotify.client/Default/Login Data"))
    }

    @Test func aCacheWithAnAppGoesToTheTrash() throws {
        try home.file("Library/Caches/us.zoom.xos/New.app/x", 90_000)
        #expect(scan(.apps).map(\.way) == [.trash])
    }

    @Test mutating func runningAppsKeepTheirCaches() throws {
        try home.file("Library/Caches/us.zoom.xos/x", 90_000)
        try home.file("Library/Caches/org.example.draw.ShipIt/x", 90_000)
        world.running = { [.init(id: "us.zoom.xos", name: "Zoom"), .init(id: "org.example.draw", name: "Draw")] }
        let items = scan(.apps)
        #expect(items.map(\.held) == ["Quit Draw first", "Quit Zoom first"])
        #expect(items.allSatisfy { !$0.chosen })
        #expect(try clean(items).map(\.left) == ["Quit Draw first", "Quit Zoom first"])
        #expect(home.has("Library/Caches/us.zoom.xos/x") && home.has("Library/Caches/org.example.draw.ShipIt/x"))
    }

    /// Their folders have neither their id nor all of their name.
    @Test func appsWithAnotherFolderName() {
        let apps = [Cleaner.App(id: "app.zen-browser.zen", name: "Zen Browser"), .init(id: "com.operasoftware.Opera", name: "Opera")]
        #expect(Cleaner.apps(of: "zen", among: apps).map(\.name) == ["Zen Browser"])
        #expect(Cleaner.apps(of: "com.operasoftware.Opera", among: apps).map(\.name) == ["Opera"])
    }

    @Test mutating func anAppStartedAfterTheLookIsRespected() throws {
        try home.file("Library/Caches/us.zoom.xos/x", 90_000)
        let items = scan(.apps)
        #expect(items.first?.held == nil)
        world.running = { [.init(id: "us.zoom.xos", name: "Zoom")] }
        #expect(try clean(items).map(\.left) == ["Quit Zoom first"])
        world.running = { [] }
        world.user = { _, _ in "helper" }
        #expect(try clean(items).map(\.left) == ["In use by helper"])
        #expect(home.has("Library/Caches/us.zoom.xos/x"))
    }

    @Test func whatChangedIsSkipped() throws {
        try home.file("Library/Caches/us.zoom.xos/x", 90_000)
        try home.file("Library/Caches/org.example.draw/x", 90_000)
        let items = scan(.apps)
        try home.file("Library/Caches/us.zoom.xos/new", 1)
        try FileManager.default.moveItem(atPath: home.at("Library/Caches/org.example.draw"), toPath: home.at("moved"))
        #expect(try clean(items).map(\.left) == ["it is gone already", "it changed since you looked"])
        #expect(home.has("Library/Caches/us.zoom.xos/x") && home.has("moved/x"))
    }

    @Test func anItemThatNeverCameFromTheListIsRefused() throws {
        try home.file("Documents/letter", 90_000)
        let size = try CleanerFiles.measure(home: home.path, ["Documents", "letter"])
        for way in [Cleaner.Way.delete, .trash, .tool("npm"), .shown] {
            let item = Cleaner.Item(kind: .apps, parts: ["Documents", "letter"], title: "x", way: way, chosen: true, size: size)
            #expect(try clean([item]).first?.left != nil)
        }
        #expect(home.has("Documents/letter") && binned.all.isEmpty && calls.all.isEmpty)
    }

    @Test func logsKeepTheirFolder() throws {
        try home.file("Library/Logs/Draw/a.log", 20_000)
        try home.file("Library/Logs/DiagnosticReports/a.ips", 20_000)
        try home.file("Library/Logs/one.log", 20_000)
        try home.file("Library/Logs/Kalon/a.log", 20_000)
        let items = scan(.logs)
        #expect(items.map(\.title) == ["Crash reports", "Draw", "one.log"])
        _ = try clean(items)
        #expect(binned.all.count == 3)
        // A program that writes its log again finds its folder.
        #expect(home.has("Library/Logs/Draw") && !home.has("Library/Logs/Draw/a.log") && home.has("Library/Logs/DiagnosticReports"))
        #expect(!home.has("Library/Logs/one.log") && home.has("Library/Logs/Kalon/a.log"))
    }

    @Test func theFoldersInsideALogComeBackToo() throws {
        try home.file("Library/Logs/Tool/server/deep/out.log", 20_000)
        try home.folder("Library/Logs/Tool/empty")
        try home.link("Library/Logs/Tool/link", to: home.at("Code"))
        chmod(home.at("Library/Logs/Tool/server"), 0o750)
        #expect(try clean(scan(.logs)).first?.left == nil)
        #expect(home.has("Library/Logs/Tool/server/deep") && home.has("Library/Logs/Tool/empty"))
        #expect(!home.has("Library/Logs/Tool/server/deep/out.log") && !home.has("Library/Logs/Tool/link"))
        var st = stat()
        #expect(lstat(home.at("Library/Logs/Tool/server"), &st) == 0 && st.st_mode & 0o777 == 0o750)
    }

    @Test func buildFoldersNeedAProject() throws {
        func project(_ name: String, _ folder: String, _ marker: String?, days: Double) throws {
            try home.file("Code/\(name)/\(folder)/deep/x", 20_000, daysOld: days)
            if let marker { try home.file("Code/\(name)/\(marker)", daysOld: days) }
            try home.file("Code/\(name)/src/main", daysOld: days)
            try home.age("Code/\(name)/\(folder)", days)
        }
        try project("old", "node_modules", "package.json", days: 200)
        try project("swift app", ".build", "Package.swift", days: 200)
        try project("group/rust", "target", "Cargo.toml", days: 200)
        try project("fresh", "node_modules", "package.json", days: 2)
        try project("worked on", "node_modules", "package.json", days: 200)
        try home.file("Code/worked on/src/new", daysOld: 3)
        try project("built lately", "node_modules", "package.json", days: 200)
        try home.age("Code/built lately/node_modules", 1)
        try project("no project", "target", nil, days: 200)
        try project("old/node_modules/inner", "node_modules", "package.json", days: 200)
        try home.age("Code/old/node_modules", 200)
        try home.file("elsewhere/node_modules/x", 20_000, daysOld: 200)
        try home.folder("Code/linked")
        try home.file("Code/linked/package.json", daysOld: 200)
        try home.link("Code/linked/node_modules", to: home.at("elsewhere/node_modules"))
        let items = scan(.builds)
        #expect(items.map(\.id) == ["Code/group/rust/target", "Code/old/node_modules", "Code/swift app/.build"])
        #expect(items.allSatisfy { !$0.chosen && $0.way == .trash })
        #expect(items.first?.note == "untouched for 200 days")
        #expect(try clean(items).allSatisfy { $0.left == nil && $0.trashed > 0 && $0.freed == 0 })
        #expect(home.has("Code/old/package.json") && !home.has("Code/old/node_modules") && home.has("elsewhere/node_modules/x"))
    }

    @Test mutating func aProjectSomeoneWorksInKeepsItsBuild() throws {
        try home.file("Code/a/target/x", 20_000, daysOld: 200)
        try home.file("Code/a/Cargo.toml", daysOld: 200)
        try home.age("Code/a/target", 200)
        let project = home.at("Code/a")
        world.user = { path, _ in path == project ? "zsh" : nil }
        let items = scan(.builds)
        #expect(items.first?.held == "In use by zsh")
        #expect(try clean(items).first?.left == "In use by zsh" && home.has("Code/a/target/x"))
    }

    /// One package of a project may be old while the project is in daily use.
    @Test mutating func anOldPartOfAProjectInUseStays() throws {
        for name in ["Code/big", "Code/quiet"] {
            try home.file(name + "/package.json", daysOld: 200)
            try home.file(name + "/packages/a/package.json", daysOld: 200)
            try home.file(name + "/packages/a/node_modules/x", 20_000, daysOld: 200)
            try home.age(name + "/packages/a/node_modules", 200)
        }
        try home.file("Code/big/src/today")
        let items = scan(.builds)
        #expect(items.map(\.id) == ["Code/quiet/packages/a/node_modules"] && items.first?.held == nil)
        let quiet = home.at("Code/quiet")
        world.user = { path, _ in path == quiet ? "zsh" : nil }
        #expect(scan(.builds).first?.held == "In use by zsh")
        #expect(try clean(items).first?.left == "In use by zsh" && home.has("Code/quiet/packages/a/node_modules/x"))
    }

    @Test mutating func projectFoldersInsideEachOtherCountOnce() throws {
        try home.file("Code/g/a/package.json", daysOld: 200)
        try home.file("Code/g/a/node_modules/x", 20_000, daysOld: 200)
        try home.age("Code/g/a/node_modules", 200)
        try home.link("Other", to: home.at("Code"))
        settings.projects = [home.at("Code/g"), home.at("Code"), home.at("Other"), home.at("code"), home.at("Code/g/a")]
        #expect(scan(.builds).map(\.id) == ["Code/g/a/node_modules"])
    }

    @Test func aBuildFolderThatLostItsProjectStays() throws {
        try home.file("Code/a/target/x", 20_000, daysOld: 200)
        try home.file("Code/a/Cargo.toml", daysOld: 200)
        try home.age("Code/a/target", 200)
        let items = scan(.builds)
        #expect(items.count == 1)
        try FileManager.default.moveItem(atPath: home.at("Code/a/Cargo.toml"), toPath: home.at("moved"))
        #expect(try clean(items).first?.left != nil)
        #expect(home.has("Code/a/target/x"))
    }

    @Test func oldDownloads() throws {
        try home.file("Downloads/old.dmg", 20_000, daysOld: 90)
        try home.file("Downloads/-rf old.PKG", 20_000, daysOld: 90)
        try home.file("Downloads/new.dmg", 20_000, daysOld: 3)
        try home.file("Downloads/film.mov", 90_000, daysOld: 90)
        try home.file("Downloads/letter.pdf", 20_000, daysOld: 90)
        try home.file("Downloads/half.dmg.crdownload", 90_000, daysOld: 90)
        try home.file("Downloads/folder/old.dmg", 90_000, daysOld: 90)
        let items = scan(.downloads)
        #expect(items.map(\.title) == ["-rf old.PKG", "film.mov", "old.dmg"])
        #expect(items.allSatisfy { !$0.chosen && $0.way == .trash })
        #expect(items.map(\.note) == ["installer, 90 days old", "large file, 90 days old", "installer, 90 days old"])
    }

    /// A file keeps its own dates when it is moved or unpacked.
    @Test func anOldFileThatJustCameIsNew() throws {
        try home.file("Downloads/old.iso", 20_000, daysOld: 900)
        try home.arrive("Downloads/old.iso", 1)
        #expect(scan(.downloads).isEmpty)
        try home.arrive("Downloads/old.iso", 70)
        #expect(scan(.downloads).map(\.note) == ["installer, 70 days old"])
    }

    @Test mutating func whatPeopleMissGoesToTheTrash() throws {
        try home.file("Downloads/old.dmg", 20_000, daysOld: 90)
        let items = scan(.downloads)
        world.trash = { _ in throw CocoaError(.fileWriteNoPermission) }
        let done = try clean(items)
        #expect(done.first?.left != nil && done.first?.trashed == 0)
        #expect(home.has("Downloads/old.dmg"))   // never deleted instead
        world.trash = { _ in nil }                   // says yes and does nothing
        #expect(try clean(items).first?.left == "it is still there")
    }

    @Test mutating func protectedFoldersAreNotTouched() throws {
        try home.file("Downloads/old.dmg", 20_000, daysOld: 90)
        try home.file(".Trash/x", 20_000)
        try home.file("Library/Application Support/MobileSync/Backup/phone/x", 20_000)
        let asked = Notes<String>()
        world.mayRead = { asked.add($0.rawValue); return false }
        for (kind, name) in [(Cleaner.Kind.downloads, "Downloads"), (.trash, "Trash"), (.backups, "iPhone backups")] {
            var items: [Cleaner.Item] = []
            #expect(Cleaner.scan(kind, world, settings, stop: CleanerStop()) { items.append($0) } == [name])
            #expect(items.isEmpty)
        }
        #expect(Set(asked.all) == ["AllFiles", "DownloadsFolder"])
        settings.projects = [home.at("Documents/Code")]
        try home.folder("Documents/Code")
        #expect(Cleaner.scan(.builds, world, settings, stop: CleanerStop()) { _ in } == ["Documents"])
        home.shut("Downloads")
        world.mayRead = { _ in true }
        #expect(Cleaner.scan(.downloads, world, settings, stop: CleanerStop()) { _ in } == ["Downloads"])
    }

    @Test func onlyShown() throws {
        try home.file("Library/Application Support/org.gone.tool/x", 20_000)
        try home.file("Library/Application Support/org.example.draw/x", 20_000)
        try home.file("Library/Application Support/org.example.other/x", 20_000)   // same maker as an installed app
        try home.file("Library/Application Support/com.apple.thing/x", 20_000)
        try home.file("Library/Application Support/Plain Name/x", 20_000)
        try home.file("Library/Application Support/MobileSync/Backup/phone/x", 20_000)
        #expect(scan(.leftovers).map(\.title) == ["org.gone.tool"])
        #expect(scan(.backups).count == 1)
        let items = scan(.leftovers) + scan(.backups)
        #expect(items.allSatisfy { $0.way == .shown && !$0.chosen })
        #expect(try clean(items).allSatisfy { $0.left != nil })
        #expect(home.has("Library/Application Support/org.gone.tool/x") && home.has("Library/Application Support/MobileSync/Backup/phone/x"))
    }

    // MARK: Tools

    private func tool(_ name: String) throws {
        try home.file("bin/" + name, 10)
        chmod(home.at("bin/" + name), 0o755)
    }

    @Test func toolsGetOnlyOurFolder() throws {
        for name in ["npm", "pnpm", "bun", "pip3", "uv", "go"] { try tool(name) }
        let folders = ["Library/Caches/Homebrew", ".npm/_cacache", "Library/pnpm/store", ".bun/install/cache", "Library/Caches/pip", ".cache/uv",
                       "Library/Caches/go-build", "go/pkg/mod", ".cargo/registry/cache", ".gradle/caches", "Library/Developer/Xcode/DerivedData"]
        for folder in folders { try home.file(folder + "/x", 20_000) }
        try home.file(".cargo/credentials.toml", 20_000)
        try home.file(".npm/_logs/x", 20_000)
        let items = scan(.developer)
        #expect(Set(items.map(\.id)) == Set(folders))
        #expect(items.allSatisfy { $0.chosen })
        _ = try clean(items)
        #expect(calls.all.count == 7)
        for call in calls.all {
            #expect(call.program.hasPrefix(home.at("bin/")))
            // Every path that a tool is given is one of the folders of the list, or npm's folder around it.
            for text in call.arguments + call.environment.filter({ $0.key != "HOME" && $0.key != "PATH" }).values where text.hasPrefix("/") && !["/dev/null", "/usr/bin/false"].contains(text) {
                #expect(folders.contains { home.at($0) == text } || text == home.at(".npm"), "\(text)")
            }
            #expect(call.environment["HOME"] == home.path)
        }
        // Without a command of its own, the folder is deleted; nothing beside it.
        #expect(!home.has(".cargo/registry/cache") && !home.has(".gradle/caches") && home.has(".cargo/credentials.toml") && home.has(".npm/_logs/x"))
        #expect(binned.all.isEmpty)
    }

    /// Homebrew's own clean-up also removes replaced versions, so it is a line of its own that nobody chose for you.
    @Test mutating func replacedVersionsOfHomebrewAreALineOfTheirOwn() throws {
        try tool("brew")
        try home.file("Library/Caches/Homebrew/x", 20_000)
        try home.file("Cellar/one/1.0/x", 50_000)
        try home.file("Cellar/one/1.1/x", 60_000)
        try home.file("Cellar/two/2.0/x", 70_000)
        let items = scan(.developer)
        #expect(items.map(\.title) == ["Homebrew, replaced versions", "Homebrew downloads"])
        let downloads = try #require(items.last), versions = try #require(items.first)
        #expect(downloads.chosen && downloads.way == .delete && !versions.chosen)
        #expect(versions.size.bytes >= 60_000 && versions.size.bytes < 80_000 && versions.size.shares)   // the most that can go
        let old = home.at("Cellar/one/1.0")
        world.run = { [calls] call, _ in calls.add(call); try? FileManager.default.removeItem(atPath: old); return (true, "") }
        let done = try #require(try clean([versions]).first)
        #expect(done.left == nil && done.freed >= 50_000 && done.freed < 60_000)
        #expect(calls.all.map(\.arguments) == [["cleanup"]] && calls.all.first?.environment["HOMEBREW_NO_AUTOREMOVE"] == "1")
        #expect(home.has("Library/Caches/Homebrew/x"))
        // Its folders can be left alone like all others.
        try home.file("Cellar/one/1.0/x", 50_000)
        for path in ["Cellar/one", "Cellar", "Library/Caches/Homebrew", "Library/Logs/Homebrew"] {
            settings.leaveAlone = [home.at(path)]
            #expect(!scan(.developer).contains { $0.title.contains("versions") }, "\(path)")
            #expect(try clean([versions]).first?.left == "your settings leave it alone", "\(path)")
        }
        #expect(calls.all.count == 1)
    }

    @Test mutating func aRunningHomebrewIsLeftAlone() throws {
        try tool("brew")
        try home.file("Library/Caches/Homebrew/x", 20_000)
        try home.file("Cellar/one/1.0/x", 50_000)
        try home.file("Cellar/one/1.1/x", 60_000)
        let items = scan(.developer)
        #expect(items.count == 2 && items.allSatisfy { $0.held == nil })
        // By its name, or because something holds one of its locks.
        let locks = home.at("var/homebrew/locks")
        for user in [{ @Sendable (_: String, names: [String]) in names.contains("brew") ? "brew" : nil }, { path, _ in path == locks ? "ruby" : nil }] {
            world.user = user
            #expect(scan(.developer).allSatisfy { $0.held?.hasPrefix("In use by") == true && !$0.chosen })
            #expect(try clean(items).allSatisfy { $0.left?.hasPrefix("In use by") == true })
        }
        #expect(calls.all.isEmpty && home.has("Library/Caches/Homebrew/x"))
    }

    @Test func toolsThatAreGone() throws {
        try home.file("Library/Caches/pip/x", 20_000)
        try home.file(".cache/uv/x", 20_000)
        // uv's own guide forbids touching its cache by hand, so without uv it isn't offered.
        #expect(scan(.developer).map(\.id) == ["Library/Caches/pip"] && scan(.developer).map(\.way) == [.delete])
    }

    @Test func testBrowsersAreNotChosen() throws {
        try home.file("Library/Caches/ms-playwright/x", 20_000)
        #expect(scan(.apps).isEmpty)   // listed once
        let item = try #require(scan(.developer).first)
        #expect(!item.chosen && item.way == .trash)
    }

    @Test mutating func aFailedToolIsReported() throws {
        try tool("npm")
        try home.file(".npm/_cacache/x", 20_000)
        let items = scan(.developer)
        world.run = { _, _ in (false, "npm: something\nnpm: no space\n\n") }
        #expect(try clean(items).first?.left == "npm: no space")
        let whole = home.at(".npm/_cacache/x")
        world.run = { _, _ in try? FileManager.default.removeItem(atPath: whole); return (true, "") }
        let done = try clean(items)
        #expect(done.first?.left == nil && (done.first?.freed ?? 0) >= 20_000)
    }

    @Test func runsAToolForReal() throws {
        let script = home.at("bin/tool")
        try home.file("bin/tool", 1)
        try "#!/bin/sh\necho \"$1|$THING|$HOMEBREW_CACHE|$(pwd)\"\n[ \"$1\" = slow ] && sleep 20\n[ \"$1\" = bad ] && exit 3\nexit 0\n".write(toFile: script, atomically: true, encoding: .utf8)
        chmod(script, 0o755)
        func run(_ word: String, _ stop: CleanerStop = CleanerStop()) -> (ok: Bool, output: String) {
            CleanerTools.run(.init(program: script, arguments: [word], environment: ["THING": "a b", "PATH": "/usr/bin:/bin"]), stop: stop)
        }
        #expect(run("; rm x").output == "; rm x|a b||/\n" && run("fine").ok && !run("bad").ok)
        let stop = CleanerStop(), start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { stop.ask() }
        #expect(!run("slow", stop).ok && Date().timeIntervalSince(start) < 5)
    }

    // MARK: The log, stopping

    @Test mutating func noLogNoRemoval() throws {
        try home.file("Library/Caches/us.zoom.xos/x", 90_000)
        let items = scan(.apps)
        try home.folder("shut")
        home.shut("shut")
        world.log = URL(fileURLWithPath: home.at("shut/cleaner.log"))
        #expect(throws: (any Error).self) { try clean(items) }
        #expect(home.has("Library/Caches/us.zoom.xos/x"))
    }

    @Test func theLogSaysWhatHappened() throws {
        try home.file("Library/Caches/us.zoom.xos/x", 90_000)
        try home.file("Downloads/two\nlines.dmg", 20_000, daysOld: 90)
        _ = try clean(scan(.apps) + scan(.downloads))
        let lines = log().split(separator: "\n").map(String.init)
        #expect(lines.count == 4)
        #expect(lines[0].contains("deleting") && lines[0].contains(home.at("Library/Caches/us.zoom.xos")))
        #expect(lines[1].contains("deleted") && lines[3].contains("in the Trash") && lines[3].contains("two\\nlines.dmg"))
        var st = stat()
        #expect(lstat(world.log.path, &st) == 0 && st.st_mode & 0o077 == 0)   // for the owner's eyes only
    }

    /// Ten folders called node_modules in the Trash: the log says which is which.
    @Test func theLogNamesTheNewPlaceInTheTrash() throws {
        for name in ["Library/Logs/a/x", "Library/Caches/org.example.draw/x"] { try home.file(name, 20_000) }
        let done = try clean(scan(.logs) + scan(.apps)), lines = log().split(separator: "\n").map(String.init)
        #expect(done.count == 2)
        for path in ["Library/Logs/a", "Library/Caches/org.example.draw"] {
            let line = try #require(lines.first { $0.contains("now in the Trash") && $0.contains(home.at(path)) })
            let place = try #require(line.split(separator: "\t").last.map(String.init))
            #expect(place.hasPrefix(home.at(".Trash/")) && FileManager.default.fileExists(atPath: place + "/x"))
        }
    }

    @Test func stoppedBeforeItStarts() throws {
        try home.file("Library/Caches/us.zoom.xos/x", 90_000)
        let items = scan(.apps), stop = CleanerStop()
        stop.ask()
        #expect(try clean(items, stop: stop).map(\.left) == ["you stopped before it"])
        #expect(home.has("Library/Caches/us.zoom.xos/x"))
    }

    // MARK: Docker

    @Test mutating func dockerOnlyClearsItsBuildCache() throws {
        try tool("docker")
        world.run = { [calls] call, _ in calls.add(call); return (true, #"{"Type":"Images","Reclaimable":"9GB (50%)"}"# + "\n" + #"{"Type":"Build Cache","Reclaimable":"1.5GB"}"# + "\n") }
        #expect(Cleaner.dockerBytes("1.5GB") == 1_500_000_000 && Cleaner.dockerBytes("12.3kB (4%)") == 12_300 && Cleaner.dockerBytes("0B") == 0 && Cleaner.dockerBytes("x") == nil)
        // A socket's path has room for 104 bytes, so it lies beside the made-up home.
        let path = NSTemporaryDirectory() + "thyra-\(UInt32.random(in: 0...UInt32.max)).sock"
        world.dockerSockets = [path]
        #expect(scan(.developer).isEmpty && calls.all.isEmpty)   // not running: it isn't started
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd); unlink(path) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { room in room.copyBytes(from: Array(path.utf8).prefix(103)) }
        let bound = withUnsafePointer(to: &address) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        try #require(bound == 0)
        let item = try #require(scan(.developer).first)
        #expect(item.title == "Docker build cache" && item.size.bytes == 1_500_000_000)
        _ = try clean([item])
        let call = try #require(calls.all.first { $0.arguments.contains("prune") })
        #expect(call.arguments == ["--host", "unix://" + path, "builder", "prune", "--all", "--force"])
        #expect(!calls.all.contains { $0.arguments.contains("system") && $0.arguments.contains("prune") })
    }
}
