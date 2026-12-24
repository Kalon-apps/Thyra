import Darwin
import Foundation
import Testing
@testable import ThyraCore

/// A made-up home folder. Everything the tests of the clean-up touch is in it. It lies three folders deep
/// in a folder of its own, so that a mistake with ".." would still end inside.
final class FakeHome {
    let path: String
    private let whole: String
    private let fm = FileManager.default

    init() throws {
        whole = fm.temporaryDirectory.appendingPathComponent("thyra-home-\(UUID().uuidString)").path
        let made = whole + "/a/b/home"
        try fm.createDirectory(atPath: made, withIntermediateDirectories: true)
        path = try #require(CleanerFiles.resolved(made))
    }
    deinit {
        // A test may have shut a folder; it is opened again, so that nothing stays behind.
        for name in shut { chmod(at(name), 0o700) }
        try? fm.removeItem(atPath: whole)
    }
    private var shut: [String] = []
    func shut(_ name: String) { shut.append(name); chmod(at(name), 0) }

    func at(_ name: String) -> String { path + "/" + name }
    func has(_ name: String) -> Bool { var st = stat(); return lstat(at(name), &st) == 0 }
    @discardableResult func file(_ name: String, _ size: Int = 10_000, daysOld: Double = 0) throws -> String {
        let full = at(name)
        try fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: size).write(to: URL(fileURLWithPath: full))
        if daysOld > 0 { try age(name, daysOld) }
        return full
    }
    func age(_ name: String, _ days: Double) throws {
        let date = Date(timeIntervalSinceNow: -days * 86_400)
        try fm.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: at(name))
        try arrive(name, days)
    }
    /// When something came to its folder, which macOS keeps apart from the file's own dates.
    func arrive(_ name: String, _ days: Double) throws {
        var wanted = attrlist(), time = timespec(tv_sec: Int(Date().timeIntervalSince1970 - days * 86_400), tv_nsec: 0)
        wanted.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_ADDEDTIME)
        try #require(setattrlist(at(name), &wanted, &time, MemoryLayout<timespec>.size, 0) == 0)
    }
    func folder(_ name: String) throws { try fm.createDirectory(atPath: at(name), withIntermediateDirectories: true) }
    func link(_ name: String, to target: String) throws { try fm.createSymbolicLink(atPath: at(name), withDestinationPath: target) }
}

@Suite struct CleanerFilesTests {
    let home: FakeHome
    init() throws { home = try FakeHome() }

    private func measure(_ parts: [String], watch: Bool = false) throws -> CleanerFiles.Measure {
        try CleanerFiles.measure(home: home.path, parts, watch: watch)
    }
    @discardableResult private func remove(_ parts: [String]) throws -> CleanerFiles.Removal {
        try CleanerFiles.remove(home: home.path, parts, expected: measure(parts))
    }

    @Test func measuresWhatIsOnTheDisk() throws {
        try home.file("c/a", 100_000)
        try home.file("c/deep/er/b", 1)
        let m = try measure(["c"])
        #expect(m.entries == 5)
        #expect(m.bytes >= 104_096 && m.bytes < 140_000)   // whole blocks, as the disk counts them
        #expect(m.isFolder && !m.unreadable && !m.otherDisk)
    }

    @Test func oddNamesAreRemovedExactly() throws {
        let odd = ["with space", "line\nbreak", "-rf", "--", "*", "~", "$HOME", "\"quote\"", "'", "\\", "🗑 é", ".hidden", "%2e%2e", "a;b", "…"]
        for name in odd {
            try home.file("c/\(name)/\(name)")
            try home.file("c/\(name)-twin")
        }
        for name in odd {
            try remove(["c", name])
            #expect(!home.has("c/" + name), "\(name)")
            #expect(home.has("c/\(name)-twin"), "\(name)")
        }
    }

    @Test func strangeNamesAreRefused() throws {
        try home.file("c/keep")
        try home.file("other/keep")
        for parts in [[], [""], ["."], [".."], ["c", ".."], ["c", "../other"], ["c/keep"], ["c", "keep\0x"], ["c", "", "keep"]] {
            #expect(throws: CleanerFiles.Trouble.other("not a plain name"), "\(parts)") { try CleanerFiles.remove(home: home.path, parts, expected: .init()) }
        }
        #expect(home.has("c/keep") && home.has("other/keep"))
    }

    @Test func aLinkOnTheWayStopsIt() throws {
        try home.file("precious/caches/app/file")
        try home.link("c", to: home.at("precious/caches"))
        #expect(throws: CleanerFiles.Trouble.link) { try measure(["c", "app"]) }
        #expect(throws: CleanerFiles.Trouble.link) { try CleanerFiles.remove(home: home.path, ["c", "app"], expected: .init()) }
        #expect(home.has("precious/caches/app/file"))
    }

    @Test func linksInsideAreRemovedNotFollowed() throws {
        try home.file("precious/file", 500_000)
        try home.file("c/app/own")
        try home.link("c/app/folder", to: home.at("precious"))
        try home.link("c/app/file", to: "../../precious/file")
        try home.link("c/app/loop", to: ".")
        #expect(try measure(["c", "app"]).bytes < 100_000)
        try remove(["c", "app"])
        #expect(!home.has("c/app"))
        #expect(home.has("precious/file"))
    }

    @Test func aFolderSwappedForALinkIsSkipped() throws {
        try home.file("precious/file")
        try home.file("c/app/file")
        let seen = try measure(["c", "app"])
        try FileManager.default.moveItem(atPath: home.at("c/app"), toPath: home.at("c/moved"))
        try home.link("c/app", to: home.at("precious"))
        #expect(throws: (any Error).self) { try CleanerFiles.remove(home: home.path, ["c", "app"], expected: seen) }
        #expect(home.has("precious/file") && home.has("c/app"))
    }

    @Test func filesWrittenDuringRemovalStay() throws {
        try home.file("c/app/old/a")
        let seen = try measure(["c", "app"])
        usleep(20_000)
        try home.file("c/app/new/b")
        let result = try CleanerFiles.remove(home: home.path, ["c", "app"], expected: seen)
        #expect(!home.has("c/app/old"))
        #expect(home.has("c/app/new/b"))
        #expect(result.leftCount == 1)
    }

    @Test func whatVanishedIsReported() throws {
        #expect(throws: CleanerFiles.Trouble.gone) { try measure(["c", "app"]) }
        try home.file("c/app/a")
        let seen = try measure(["c", "app"])
        try FileManager.default.moveItem(atPath: home.at("c/app"), toPath: home.at("moved"))
        #expect(throws: CleanerFiles.Trouble.gone) { try CleanerFiles.remove(home: home.path, ["c", "app"], expected: seen) }
    }

    @Test func foldersWithoutPermission() throws {
        try home.file("c/shut/file")
        try home.file("c/half/open")
        try home.file("c/half/shut/file")
        home.shut("c/shut")
        home.shut("c/half/shut")
        #expect(try measure(["c", "shut"]).unreadable)
        #expect(try measure(["c", "half"]).unreadable)
        let result = try remove(["c", "half"])
        #expect(result.left.first?.why == "not allowed")
        #expect(home.has("c/half/shut") && !home.has("c/half/open"))
        chmod(home.at("c"), 0)
        #expect(throws: CleanerFiles.Trouble.notAllowed) { try measure(["c", "half"]) }
        chmod(home.at("c"), 0o700)
    }

    @Test func hardLinksCountOnlyWhenFreed() throws {
        try home.file("c/app/both", 1_000_000)
        #expect(link(home.at("c/app/both"), home.at("c/app/again")) == 0)
        #expect(try measure(["c", "app"]).bytes < 1_100_000)
        try home.file("project/used", 1_000_000)
        #expect(link(home.at("project/used"), home.at("c/app/shared")) == 0)
        let seen = try measure(["c", "app"])
        #expect(seen.bytes >= 1_000_000 && seen.bytes < 1_100_000)
        let result = try remove(["c", "app"])
        #expect(result.freed == seen.bytes)
        #expect(result.leftCount == 0 && !home.has("c/app"))
        #expect(try Data(contentsOf: URL(fileURLWithPath: home.at("project/used"))).count == 1_000_000)
    }

    @Test func manyFilesAndStopping() throws {
        try home.folder("c/app")
        for i in 0..<12_000 { close(open(home.at("c/app/\(i)"), O_CREAT | O_WRONLY, 0o600)) }
        #expect(try measure(["c", "app"]).entries == 12_001)
        let stop = CleanerStop()
        stop.ask()
        let seen = try measure(["c", "app"])
        #expect(throws: CancellationError.self) { try CleanerFiles.measure(home: home.path, ["c", "app"], stop: stop) }
        let nothing = try CleanerFiles.remove(home: home.path, ["c", "app"], expected: seen, stop: stop)
        #expect(nothing.stopped)
        #expect(try measure(["c", "app"]).entries == 12_001)
        let all = try remove(["c", "app"])
        #expect(!all.stopped && all.leftCount == 0 && !home.has("c/app"))
    }

    @Test func aCacheIsLookedThroughForPreciousThings() throws {
        try home.file("c/plain/data.bin")
        try home.file("c/history/ide/LocalHistory/changes")
        try home.file("c/signin/Default/Login Data")
        try home.file("c/vault/my.kdbx")
        try home.file("c/update/New.app/Contents/Info.plist")
        #expect(try measure(["c", "plain"], watch: true).precious == nil)
        for name in ["history", "signin", "vault"] { #expect(try measure(["c", name], watch: true).precious != nil, "\(name)") }
        #expect(try measure(["c", "update"], watch: true).holdsApp)
    }

    @Test func otherDisksAreLeftAlone() throws {
        // /dev is a disk of its own on every Mac. It is only looked at.
        #expect(throws: CleanerFiles.Trouble.otherDisk) { try CleanerFiles.measure(home: "/", ["dev", "fd"]) }
    }

    @Test func openFilesKeepAFolder() throws {
        try home.file("c/app/held")
        #expect(CleanerUse.user(of: home.at("c/app")) == nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["20"]
        p.standardInput = try FileHandle(forReadingFrom: URL(fileURLWithPath: home.at("c/app/held")))
        try p.run()
        defer { p.terminate(); p.waitUntilExit() }
        #expect(CleanerUse.user(of: home.at("c/app")) == "sleep")
        #expect(CleanerUse.user(of: home.at("c/ap")) == nil)
        #expect(CleanerUse.user(of: home.at("other"), named: ["sleep"]) == "sleep")
    }

    /// Starts a copy of a small program of macOS from inside the made-up home, working in "/".
    private func start(_ name: String, _ arguments: [String]) throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: home.at(name))
        p.arguments = arguments
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        p.standardInput = FileHandle.nullDevice
        try p.run()
        // A script is only itself once macOS has started its shell with it.
        for _ in 0..<500 where CleanerUse.arguments(of: p.processIdentifier)?.dropFirst().contains(where: { $0.hasSuffix("/" + name) }) != true { usleep(10_000) }
        return p
    }
    private func script(_ name: String) throws {
        try home.file(name, 1)
        try "#!/bin/bash\nfor i in {1..200}; do sleep 0.1; done\n".write(toFile: home.at(name), atomically: true, encoding: .utf8)
        chmod(home.at(name), 0o755)
    }

    @Test func aProgramThatRunsFromAFolderUsesIt() throws {
        try script("c/target/release/daemon")
        try script("c/My.app/Contents/MacOS/tool")
        let daemon = try start("c/target/release/daemon", [])
        defer { daemon.terminate(); daemon.waitUntilExit() }
        #expect(CleanerUse.user(of: home.at("c/target")) != nil)
        #expect(CleanerUse.user(of: home.at("c/targe")) == nil)
        // The program itself, not a script: the one that runs these tests, which works elsewhere.
        var path = [CChar](repeating: 0, count: 4096)
        #expect(proc_pidpath(getpid(), &path, 4096) > 0)
        #expect(CleanerUse.user(of: (String(cString: path) as NSString).deletingLastPathComponent) != nil)
    }

    /// The way to a script can lead over a link; the folder is the same.
    @Test func aScriptStartedThroughALinkUsesItsFolder() throws {
        try script("c/target/daemon")
        try home.link("way", to: home.at("c"))
        // It has nothing open there and works elsewhere: only its arguments tell.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "for i in {1..200}; do sleep 0.1; done", home.at("way/target/daemon")]
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        p.standardInput = FileHandle.nullDevice
        try p.run()
        defer { p.terminate(); p.waitUntilExit() }
        usleep(300_000)
        #expect(CleanerUse.arguments(of: p.processIdentifier)?.last == home.at("way/target/daemon"))
        #expect(CleanerUse.user(of: home.at("c/target")) != nil)
        #expect(CleanerUse.user(of: home.at("c/other")) == nil)
    }

    @Test func aToolThatIsAScriptIsFound() throws {
        try script("bin/brew")
        #expect(CleanerUse.user(of: home.at("other"), named: ["brew-of-this-test", "brew"]) == nil)
        let brew = try start("bin/brew", ["upgrade"])
        defer { brew.terminate(); brew.waitUntilExit() }
        #expect(CleanerUse.user(of: home.at("other"), named: ["brew"]) == "brew")
        #expect(CleanerUse.user(of: home.at("other"), named: ["upgrade-of-this-test"]) == nil)
        // A script that can't be read could be the one: that counts as in use.
        #expect(CleanerUse.user(of: home.at("other"), named: ["npm"], arguments: { $0 == brew.processIdentifier ? nil : [] }) == "a script, maybe npm")
    }

    @Test func copiesThatShareTheirSpaceAreMarked() throws {
        try home.file("c/a", 50_000)
        #expect(try !measure(["c"]).shares)
        #expect(clonefile(home.at("c/a"), home.at("copy"), 0) == 0)
        #expect(try measure(["c"]).shares && measure(["copy"]).shares)
    }

    /// Opening a folder that is only in iCloud makes macOS load it. The mark itself can't be made in a test.
    @Test func whatIsOnlyInICloudIsNotOpened() {
        var st = stat()
        st.st_mode = S_IFDIR
        #expect(CleanerFiles.mayEnter(st))
        st.st_flags = UInt32(SF_DATALESS)
        #expect(!CleanerFiles.mayEnter(st))
    }
}
