import Foundation
import Testing
@testable import ThyraCore

@Suite struct AppUninstallTests {
    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uninstall-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func make(_ root: URL, _ paths: [String]) throws {
        for p in paths {
            let url = root.appendingPathComponent(p)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
    }

    @Test func findsOnlyTheAppsOwnFiles() throws {
        let lib = try temp()
        let mine = ["Application Support/org.example.Draw/data", "Application Support/Draw/db", "Caches/org.example.Draw/c",
                    "Caches/org.example.Draw.ShipIt/c", "Preferences/org.example.Draw.plist", "Preferences/org.example.Draw.helper.plist",
                    "Preferences/ByHost/org.example.Draw.ABCD.plist", "Saved Application State/org.example.Draw.savedState/w",
                    "Containers/org.example.Draw/Data/f", "Group Containers/group.org.example.Draw/f", "Group Containers/TEAM123.org.example.Draw/f",
                    "HTTPStorages/org.example.Draw.binarycookies", "LaunchAgents/org.example.Draw.agent.plist", "Logs/Draw/l"]
        let theirs = ["Application Support/org.example.DrawPro/data", "Preferences/org.example.Draw.Pro.plist", "Caches/org.example/c",
                      "Application Support/Drawing/db", "Preferences/com.other.app.plist", "Containers/org.example.Draw.Pro/f",
                      "Group Containers/group.org.example.Draw.Pro/f", "Documents/Draw/keep"]
        try make(lib, mine + theirs)
        let found = AppUninstall.leftovers(bundleID: "org.example.Draw", name: "Draw", library: lib, others: ["org.example.draw.pro", "com.other.app"])
        let top = Set(mine.map { $0.split(separator: "/").prefix($0.hasPrefix("Preferences/ByHost") ? 3 : 2).joined(separator: "/") })
        #expect(Set(found.map { String($0.path.dropFirst(lib.path.count + 1)) }) == top)
        // With no other app of that id, the longer names are helpers of this one.
        let alone = AppUninstall.leftovers(bundleID: "org.example.Draw", name: "Draw", library: lib)
        #expect(alone.contains { $0.lastPathComponent == "org.example.Draw.Pro.plist" })
        #expect(!alone.contains { $0.lastPathComponent == "org.example.DrawPro" })
    }

    @Test func leavesAppleAndOddIdsAlone() throws {
        let lib = try temp()
        try make(lib, ["Preferences/com.apple.Safari.plist", "Caches/com.apple.Safari/c", "Preferences/app.plist", "Caches/Go/c"])
        #expect(AppUninstall.leftovers(bundleID: "com.apple.Safari", name: "Safari", library: lib).isEmpty)
        // An id with no dot would match too much, and so would a very short name.
        #expect(AppUninstall.leftovers(bundleID: "app", name: "Go", library: lib).isEmpty)
        #expect(AppUninstall.refusal(appPath: "/System/Applications/Mail.app", bundleID: "com.apple.mail") != nil)
        #expect(AppUninstall.refusal(appPath: "/Applications/Safari.app", bundleID: "com.apple.Safari") != nil)
        #expect(AppUninstall.refusal(appPath: "/Applications/Firefox.app", bundleID: "org.mozilla.firefox") == nil)
    }

    @Test func findsTheCaskOfAnApp() throws {
        let room = try temp()
        try make(room, ["firefox/161.0/Firefox.app", "firefox/.metadata/config.json", "karabiner-elements/17.0/Karabiner-Elements.pkg",
                        "karabiner-elements/.metadata/config.json", "font-iosevka/1.0/.keep"])
        let receipt = #"{"uninstall_artifacts":[{"uninstall":[{"quit":"org.pqrs.Karabiner-Elements.Settings","pkgutil":"x"}]},{"app":["A.app",{"target":"Renamed.app"}]}]}"#
        try Data(receipt.utf8).write(to: room.appendingPathComponent("karabiner-elements/.metadata/INSTALL_RECEIPT.json"), options: [])
        let casks = AppUninstall.casks(in: [room.path, "/nonexistent"])
        #expect(casks.token(appPath: "/Applications/Firefox.app", bundleID: "org.mozilla.firefox") == "firefox")
        #expect(casks.token(appPath: "/Applications/Karabiner-Elements.app", bundleID: "org.pqrs.Karabiner-Elements.Settings") == "karabiner-elements")
        #expect(casks.token(appPath: "/Applications/Renamed.app", bundleID: nil) == "karabiner-elements")
        #expect(casks.token(appPath: "/Applications/Other.app", bundleID: "com.other") == nil)
    }

    @Test func aSecondCopyIsNotTheCasks() throws {
        let room = try temp(), apps = try temp(), own = try temp()
        try make(apps, ["Firefox.app/x"])
        try make(own, ["Firefox.app/x"])
        try make(room, ["firefox/161.0/.keep"])
        let brews = apps.appendingPathComponent("Firefox.app").path
        try FileManager.default.createSymbolicLink(atPath: room.appendingPathComponent("firefox/161.0/Firefox.app").path, withDestinationPath: brews)
        let casks = AppUninstall.casks(in: [room.path])
        #expect(casks.token(appPath: brews, bundleID: nil) == "firefox")
        #expect(casks.token(appPath: own.appendingPathComponent("Firefox.app").path, bundleID: "org.mozilla.firefox") == nil)
    }

    @Test func onlyTheCopyThatGoesIsQuit() {
        func quits(_ path: String?, _ id: String?, others: Set<String> = []) -> Bool {
            AppUninstall.isRunning(path: path, bundleID: id, of: "/Users/x/Applications/A.app", id: "org.a", others: others)
        }
        #expect(quits("/Users/x/Applications/A.app", "org.a", others: ["org.a"]))
        #expect(!quits("/Applications/A.app", "org.a", others: ["org.a"]))
        // With no other copy installed, the id finds it wherever it runs from.
        #expect(quits("/private/var/T/A.app", "org.a", others: ["org.b"]))
        #expect(!quits("/Applications/B.app", "org.b"))
        #expect(!AppUninstall.isRunning(path: nil, bundleID: nil, of: "/Applications/A.app", id: nil, others: []))
    }

    @Test func brewForgetsACaskWhoseAppIsGone() {
        #expect(AppUninstall.brewArguments(cask: "firefox", zap: true) == ["uninstall", "--cask", "--force", "--zap", "firefox"])
        #expect(AppUninstall.brewArguments(cask: "firefox", zap: false) == ["uninstall", "--cask", "--force", "firefox"])
    }
}
