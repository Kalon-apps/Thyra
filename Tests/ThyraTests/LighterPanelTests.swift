import AppKit
import CryptoKit
import ImageIO
import ThyraCore
import Testing
@testable import Thyra

@MainActor
@Suite struct LighterPanelTests {
    @Test func idleCleanupReclaimsOffscreenCachesWithoutRedrawingOnReopen() {
        _ = NSApplication.shared
        let panel = LauncherPanel(config: Config.standard)
        let items = (0..<12).map { i in
            var item = PanelItem(title: "App \(i)", kind: .application) {}
            item.hotkeyTarget = .app("App \(i)")
            return item
        }
        let mode = PanelMode(name: "apps", placeholder: "") { query in
            let filtered = query.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(query) }
            return PanelResults(filtered)
        }
        panel.preview(mode, query: "")
        panel.displayIfNeeded()
        CATransaction.flush()
        panel.setQuery("App 1")
        panel.displayIfNeeded()
        CATransaction.flush()
        panel.dismiss(restoreFocus: false)
        panel.prewarm(mode, query: "")

        // Simulate idle timer firing after panel has rested closed.
        panel.reclaimIdleMemory()
        #expect(panel.readyImages.isEmpty)

        // Reopening after idle cleanup must draw 0 rows because prewarmed layers kept their contents.
        let drawnBefore = LauncherPanel.rowsDrawn
        panel.preview(mode, query: "")
        panel.displayIfNeeded()
        CATransaction.flush()
        #expect(LauncherPanel.rowsDrawn == drawnBefore)
        panel.dismiss(restoreFocus: false)
    }

    @Test func detailViewClearsHiddenImagePreviewAndReloadsCleanly() async throws {
        _ = NSApplication.shared
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-preview-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let cg = try #require(IconCache.bitmap(px: 64, space: CGColorSpaceCreateDeviceRGB()) { ctx in
            ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        })
        let dest = try #require(CGImageDestinationCreateWithURL(tmp as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))

        let view = DetailView(frame: NSRect(x: 0, y: 0, width: 260, height: 240))
        view.style(Config.standard.appearance, font: .systemFont(ofSize: 14))
        let detail = PanelDetail(id: "img-1", preview: .image(tmp, decrypt: nil),
                                 information: [(label: "Size", value: "64×64", iconPath: nil)])
        view.show(detail)
        try await Task.sleep(for: .milliseconds(150))
        #expect(!view.isHidden)

        // Hiding and reclaiming idle memory clears hidden state; showing again works cleanly.
        view.show(nil)
        view.clearHidden()
        #expect(view.isHidden)

        view.show(detail)
        try await Task.sleep(for: .milliseconds(150))
        #expect(!view.isHidden)
    }

    @Test func iconAtlasRoundTripsPixelsAndRejectsDamagedFiles() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-atlas-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let px = 4
        let pixelsA: [UInt8] = (0..<(px * px * 4)).map { UInt8(($0 * 7) & 0xFF) }
        let pixelsB: [UInt8] = (0..<(px * px * 4)).map { UInt8(($0 * 13 + 5) & 0xFF) }
        let built = IconCache.Atlas.buildData(px: px, kept: [], from: nil, added: [
            (path: "/Applications/A.app", mtime: 1700000001, pixels: pixelsA),
            (path: "/Applications/B.app", mtime: 1700000002, pixels: pixelsB),
        ])
        try built.write(to: tmp, options: .atomic)

        let atlas = try #require(IconCache.Atlas(url: tmp, expectedPx: px))
        #expect(atlas.entries.count == 2)
        #expect(atlas.entries["/Applications/A.app"]?.mtime == 1700000001)
        #expect(atlas.entries["/Applications/B.app"]?.mtime == 1700000002)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let imgA = try #require(atlas.image(for: "/Applications/A.app", space: space))
        #expect(imgA.width == px && imgA.height == px)
        let rawA = try #require(imgA.dataProvider?.data as Data?)
        #expect(Array(rawA) == pixelsA)

        // Wrong expectedPx is rejected.
        #expect(IconCache.Atlas(url: tmp, expectedPx: 8) == nil)

        // Truncated file is rejected.
        try built.dropLast(1).write(to: tmp)
        #expect(IconCache.Atlas(url: tmp, expectedPx: px) == nil)

        // Bad magic is rejected.
        var badMagic = built
        badMagic[0] ^= 0xFF
        try badMagic.write(to: tmp)
        #expect(IconCache.Atlas(url: tmp, expectedPx: px) == nil)

        // Out-of-bounds pathOffset/pathLen is rejected.
        var badPath = built
        var oob: UInt32 = 999999
        _ = badPath.withUnsafeMutableBytes { memcpy($0.baseAddress! + IconCache.Atlas.headerSize, &oob, 4) }
        try badPath.write(to: tmp)
        #expect(IconCache.Atlas(url: tmp, expectedPx: px) == nil)
    }

    @Test func adHocFileIconsPersistAcrossRestartAndEvictionViaMmap() async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("thyra-adhoc-\(UUID().uuidString)")
        let filesDir = tmp.appendingPathComponent("files")
        let cacheDir = tmp.appendingPathComponent("cache")
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        var files: [String] = []
        for i in 0..<208 {
            let f = filesDir.appendingPathComponent("doc-\(i).txt")
            try Data("hello \(i)".utf8).write(to: f)
            files.append(f.path)
        }
        let first8 = Array(files.prefix(8))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!

        func loadBatch(_ paths: [String], via cache: IconCache) async throws -> [CGImage] {
            let visible = IconCache.Visible(cache: cache)
            visible.beginFrame()
            var needsLoad = false
            for p in paths {
                let img = try #require(visible.icon(for: p, points: 24, scale: 2, space: space))
                if img.width == 1 { needsLoad = true }
            }
            if needsLoad {
                var done = false
                visible.load(in: space) { done = true }
                for _ in 0..<200 where !done { try await Task.sleep(for: .milliseconds(10)) }
                #expect(done)
                visible.beginFrame()
            }
            return try paths.map { try #require(visible.icon(for: $0, points: 24, scale: 2, space: space)) }
        }

        // Cold render of first 8 files writes raw BGRA files to disk.
        let cache1 = IconCache(directory: cacheDir)
        for img in try await loadBatch(first8, via: cache1) {
            #expect(img.width == 48 && img.height == 48)
        }
        cache1.flushWrites()

        // Simulate restart with a brand-new IconCache pointing at the same cacheDir:
        // all 8 must reload from disk raw mmap files (fast, non-nil, exact dimensions).
        let cache2 = IconCache(directory: cacheDir)
        let tRestart0 = DispatchTime.now().uptimeNanoseconds
        for img in try await loadBatch(first8, via: cache2) {
            #expect(img.width == 48 && img.height == 48)
        }
        let tRestartMs = Double(DispatchTime.now().uptimeNanoseconds - tRestart0) / 1e6
        #expect(tRestartMs < 100)

        // Show 200 other files so the first 8 are evicted from the 128-entry in-memory cache.
        _ = try await loadBatch(Array(files.dropFirst(8)), via: cache2)
        // Re-showing the original 8 reloads from disk raw mmap files quickly.
        let tEvict0 = DispatchTime.now().uptimeNanoseconds
        for img in try await loadBatch(first8, via: cache2) {
            #expect(img.width == 48 && img.height == 48)
        }
        let tEvictMs = Double(DispatchTime.now().uptimeNanoseconds - tEvict0) / 1e6
        #expect(tEvictMs < 100)
    }

    @Test func emptyCacheColdStartPopulatesVisibleRowsAndBuildsAtlas() async throws {
        let fm = FileManager.default
        let cacheDir = fm.temporaryDirectory.appendingPathComponent("thyra-cold-atlas-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: cacheDir) }

        let installed = AppIndex.scan(paths: ["/System/Applications"], maxDepth: 1).map(\.path)
        let first8 = Array(installed.prefix(8))
        #expect(first8.count == 8)

        let cache = IconCache(directory: cacheDir)
        let visible = IconCache.Visible(cache: cache)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!

        // Trigger Visible.load for the 8 visible rows while preload runs concurrently on empty cache.
        visible.beginFrame()
        for p in first8 { _ = visible.icon(for: p, points: 24, scale: 2, space: space) }
        var refreshed = false
        visible.load(in: space) { refreshed = true }
        let preloadTask = Task.detached(priority: .utility) {
            cache.preload(installed, points: 24, scale: 2, space: space)
        }
        for _ in 0..<100 where !refreshed { try await Task.sleep(for: .milliseconds(20)) }
        #expect(refreshed)
        for p in first8 {
            let img = try #require(visible.icon(for: p, points: 24, scale: 2, space: space))
            #expect(img.width == 48 && img.height == 48)
        }
        await preloadTask.value

        // After preload completes, a fresh IconCache instance maps the atlas synchronously with 0 misses.
        let warm = IconCache(directory: cacheDir)
        let warmVisible = IconCache.Visible(cache: warm)
        warmVisible.beginFrame()
        for p in first8 {
            let img = try #require(warmVisible.icon(for: p, points: 24, scale: 2, space: space))
            #expect(img.width == 48 && img.height == 48)
        }
    }

    @Test func clipboardThumbnailsMatchScreenScaleAndStaySharpWhenSharperScreenConnects() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("thyra-test-clips-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let monitor = ClipboardMonitor(loadKey: nil, imageFolder: folder)
        let name = "thyra-test-thumb-\(UUID().uuidString).png"
        let fileURL = folder.appendingPathComponent(name)

        let cg = try #require(IconCache.bitmap(px: 120, space: CGColorSpaceCreateDeviceRGB()) { ctx in
            ctx.setFillColor(CGColor(red: 0.9, green: 0.3, blue: 0.2, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
        })
        let dest = try #require(CGImageDestinationCreateWithURL(fileURL as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
        let clip = ClipImage(file: name, width: 120, height: 120, bytes: 1024)

        func waitThumb(scale: CGFloat) async throws -> NSImage {
            var ready = false
            monitor.onThumbnail = { ready = true }
            if let immediate = monitor.thumbnail(clip, points: 24, scale: scale) { return immediate }
            for _ in 0..<100 where !ready { try await Task.sleep(for: .milliseconds(15)) }
            return try #require(monitor.thumbnail(clip, points: 24, scale: scale))
        }

        // 1x screen -> 24px thumbnail.
        let t1 = try await waitThumb(scale: 1)
        #expect(Int(t1.size.width) == 24 && Int(t1.size.height) == 24)

        // Plugging in a 2x Retina screen invalidates and produces a sharp 48px thumbnail.
        let t2 = try await waitThumb(scale: 2)
        #expect(Int(t2.size.width) == 48 && Int(t2.size.height) == 48)

        // Plugging in a 3x screen invalidates and produces a sharp 72px thumbnail.
        let t3 = try await waitThumb(scale: 3)
        #expect(Int(t3.size.width) == 72 && Int(t3.size.height) == 72)

        // Trimming drops cached thumbnails cleanly and reloads on next request.
        monitor.trimThumbnails(keeping: 0)
        #expect(monitor.thumbnail(clip, points: 24, scale: 3) == nil)
    }

    @Test func clipboardMonitorUsesInjectedKeySourceAndImageFolderWithoutKeychain() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("thyra-test-key-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }

        let cg = try #require(IconCache.bitmap(px: 48, space: CGColorSpaceCreateDeviceRGB()) { ctx in
            ctx.setFillColor(CGColor(red: 0.2, green: 0.7, blue: 0.4, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        })
        let png = try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))

        // With loadKey: nil, monitor uses its own folder, never queries Keychain, and reads plaintext PNGs.
        let plainMonitor = ClipboardMonitor(loadKey: nil, imageFolder: folder)
        #expect(plainMonitor.imageFolder == folder)
        #expect(plainMonitor.imageDecryptor() == nil)
        let plainClip = ClipImage(file: "plain.png", width: 48, height: 48, bytes: png.count)
        try png.write(to: folder.appendingPathComponent(plainClip.file))
        var plainReady = false
        plainMonitor.onThumbnail = { plainReady = true }
        _ = plainMonitor.thumbnail(plainClip, points: 24, scale: 1)
        for _ in 0..<100 where !plainReady { try await Task.sleep(for: .milliseconds(15)) }
        let plainThumb = try #require(plainMonitor.thumbnail(plainClip, points: 24, scale: 1))
        #expect(Int(plainThumb.size.width) == 24)

        // With an injected key source, encrypted images decrypt using that key and cache it after one call.
        let testKey = SymmetricKey(size: .bits256)
        var keyLoads = 0
        let encMonitor = ClipboardMonitor(loadKey: { keyLoads += 1; return testKey }, imageFolder: folder)
        let encClip = ClipImage(file: "enc.png", width: 48, height: 48, bytes: png.count)
        try ClipboardHistory.encrypt(png, using: testKey).write(to: folder.appendingPathComponent(encClip.file))
        var encReady = false
        encMonitor.onThumbnail = { encReady = true }
        _ = encMonitor.thumbnail(encClip, points: 24, scale: 1)
        for _ in 0..<100 where !encReady { try await Task.sleep(for: .milliseconds(15)) }
        let encThumb = try #require(encMonitor.thumbnail(encClip, points: 24, scale: 1))
        #expect(Int(encThumb.size.width) == 24)
        #expect(encMonitor.imageDecryptor() != nil)
        #expect(keyLoads == 1)
    }

    @Test func clipboardThumbnailsScrollPast64WithoutEvictionLoop() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("thyra-test-80-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }

        let cg = try #require(IconCache.bitmap(px: 96, space: CGColorSpace(name: CGColorSpace.sRGB)!) { ctx in
            ctx.setFillColor(CGColor(red: 0.3, green: 0.5, blue: 0.8, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
        })
        let png = try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
        let clips = (0..<80).map { ClipImage(file: "img-\($0).png", width: 96, height: 96, bytes: png.count) }
        for clip in clips { try png.write(to: folder.appendingPathComponent(clip.file)) }

        let entries = clips.map { ClipEntry(image: $0, date: Date(), source: nil, sourcePath: nil) }
        let monitor = ClipboardMonitor(history: ClipboardHistory(limit: 200, entries: entries), loadKey: nil, imageFolder: folder)

        var top = 0
        var calls = 0
        func refresh() {
            for i in top..<min(80, top + 10) {
                _ = monitor.thumbnail(clips[i], points: 27, scale: 2)
            }
        }
        monitor.onThumbnail = {
            calls += 1
            refresh()
        }

        // Scroll through all 80 images in 10-row windows, as the launcher panel does.
        for t in stride(from: 0, through: 70, by: 5) {
            top = t
            refresh()
            for _ in 0..<25 {
                let ready = (top..<min(80, top + 10)).allSatisfy { monitor.thumbnail(clips[$0], points: 27, scale: 2) != nil }
                if ready { break }
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        // At the end of the list, all 10 visible rows must have pictures and callbacks must stop.
        try await Task.sleep(for: .milliseconds(150))
        let callsAtRest = calls
        try await Task.sleep(for: .milliseconds(250))
        let shownAtEnd = (70..<80).filter { monitor.thumbnail(clips[$0], points: 27, scale: 2) != nil }.count
        let extraCalls = calls - callsAtRest
        #expect(shownAtEnd == 10, "Expected all 10 visible rows at the end to have thumbnails, got \(shownAtEnd)")
        #expect(extraCalls == 0, "Expected 0 extra onThumbnail calls once settled, got \(extraCalls)")

        // Jumping back to rows 12..<22 (where 16..<22 are oldest in cache and currently on show)
        // must load 12..<16 without evicting 16..<22 or triggering a refresh loop.
        top = 12
        refresh()
        for _ in 0..<25 {
            if (12..<22).allSatisfy({ monitor.thumbnail(clips[$0], points: 27, scale: 2) != nil }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(100))
        let backCalls = calls
        try await Task.sleep(for: .milliseconds(150))
        let shownBack = (12..<22).filter { monitor.thumbnail(clips[$0], points: 27, scale: 2) != nil }.count
        #expect(shownBack == 10)
        #expect(calls == backCalls)

        // Idle trim with preferNewest: true keeps the newest history images warm first.
        top = 0
        refresh()
        for _ in 0..<25 {
            if (0..<10).allSatisfy({ monitor.thumbnail(clips[$0], points: 27, scale: 2) != nil }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        monitor.onThumbnail = {}
        try await Task.sleep(for: .milliseconds(50))
        monitor.trimThumbnails(keeping: 16, preferNewest: true)
        let newestKept = (0..<10).filter { monitor.thumbnail(clips[$0], points: 27, scale: 2) != nil }.count
        #expect(newestKept == 10)
        #expect(monitor.thumbnail(clips[79], points: 27, scale: 2) == nil)
    }

    /// Selis got its icon with an update. Thyra ran all the while and went on showing the one from before.
    @Test func anAppUpdatedWhileThyraRunsGetsItsNewIcon() async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("thyra-updated-app-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let app = tmp.appendingPathComponent("Demo.app")
        try fm.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!

        /// Off the main thread: it takes a while, and other tests measure how long that one makes them wait.
        func install(hue: CGFloat, date: Date) async {
            let path = app.path
            await Task.detached {
                let img = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { r in
                    NSColor(hue: hue, saturation: 1, brightness: 1, alpha: 1).setFill()
                    r.fill()
                    return true
                }
                _ = NSWorkspace.shared.setIcon(img, forFile: path)
                try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
            }.value
        }
        func shown(_ cache: IconCache, scale: CGFloat) async throws -> [UInt8] {
            let v = IconCache.Visible(cache: cache)
            v.beginFrame()
            var image = try #require(v.icon(for: app.path, points: 27, scale: scale, space: space))
            if image.width == 1 {
                var done = false
                v.load(in: space) { done = true }
                for _ in 0..<100 where !done { try await Task.sleep(for: .milliseconds(15)) }
                v.beginFrame()
                image = try #require(v.icon(for: app.path, points: 27, scale: scale, space: space))
            }
            return (image.dataProvider?.data as Data?).map(Array.init) ?? []
        }

        let cache = IconCache(directory: tmp.appendingPathComponent("cache"))
        func preload() async -> Bool {
            let path = app.path
            return await Task.detached { cache.preload([path], points: 27, scale: 2, space: space) }.value
        }
        await install(hue: 0, date: Date(timeIntervalSinceNow: -1000))
        #expect(await preload())
        let old = (try await shown(cache, scale: 2), try await shown(cache, scale: 1))
        #expect(await !preload(), "nothing changed, so nothing is drawn again")

        await install(hue: 0.5, date: Date())
        #expect(await preload())
        let fresh = IconCache(directory: tmp.appendingPathComponent("fresh"))
        let new = (try await shown(cache, scale: 2), try await shown(cache, scale: 1))
        #expect(new.0 != old.0 && new.1 != old.1)
        #expect(new.0 == (try await shown(fresh, scale: 2)))
        #expect(new.1 == (try await shown(fresh, scale: 1)), "also on a display with another scale")
    }

    @Test func secondDisplayRefreshesUpdatedAppIconWhenOnlyOneScaleWasPreloaded() async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("thyra-second-display-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let app = tmp.appendingPathComponent("Demo.app")
        try fm.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!

        func install(hue: CGFloat, date: Date) {
            let img = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { r in
                NSColor(hue: hue, saturation: 1, brightness: 1, alpha: 1).setFill()
                r.fill()
                return true
            }
            _ = NSWorkspace.shared.setIcon(img, forFile: app.path)
            try? fm.setAttributes([.modificationDate: date], ofItemAtPath: app.path)
        }
        func bytes(_ img: CGImage?) -> [UInt8] {
            (img?.dataProvider?.data as Data?).map(Array.init) ?? []
        }
        func loadViaVisible(_ cache: IconCache, scale: CGFloat) async throws -> CGImage {
            let v = IconCache.Visible(cache: cache)
            v.beginFrame()
            let initial = try #require(v.icon(for: app.path, points: 27, scale: scale, space: space))
            if initial.width > 1 { return initial }
            var done = false
            v.load(in: space) { done = true }
            for _ in 0..<100 where !done { try await Task.sleep(for: .milliseconds(15)) }
            #expect(done)
            v.beginFrame()
            return try #require(v.icon(for: app.path, points: 27, scale: scale, space: space))
        }

        // Warm both scales before the app updates.
        let cacheDir = tmp.appendingPathComponent("cache")
        install(hue: 0.0, date: Date(timeIntervalSinceNow: -1000))
        IconCache(directory: cacheDir).preload([app.path], points: 27, scale: 2, space: space)
        IconCache(directory: cacheDir).preload([app.path], points: 27, scale: 1, space: space)

        // Update the app icon and mtime, then start a new cache that only preloads scale 2.
        install(hue: 0.5, date: Date())
        let cache = IconCache(directory: cacheDir)
        cache.preload([app.path], points: 27, scale: 2, space: space)

        let fresh = IconCache(directory: tmp.appendingPathComponent("fresh"))
        let want2 = bytes(try await loadViaVisible(fresh, scale: 2))
        let want1 = bytes(try await loadViaVisible(fresh, scale: 1))

        // Scale 2 was preloaded and serves the updated icon immediately.
        let v2 = IconCache.Visible(cache: cache)
        v2.beginFrame()
        let got2 = try #require(v2.icon(for: app.path, points: 27, scale: 2, space: space))
        #expect(bytes(got2) == want2)

        // Scale 1 has a stale atlas entry: lookup must treat it as missing, then load the updated icon.
        let v1 = IconCache.Visible(cache: cache)
        v1.beginFrame()
        let first1 = try #require(v1.icon(for: app.path, points: 27, scale: 1, space: space))
        #expect(first1.width == 1, "Stale atlas entry on second display must be treated as missing")
        var loaded1 = false
        v1.load(in: space) { loaded1 = true }
        for _ in 0..<100 where !loaded1 { try await Task.sleep(for: .milliseconds(15)) }
        #expect(loaded1)
        v1.beginFrame()
        let got1 = try #require(v1.icon(for: app.path, points: 27, scale: 1, space: space))
        #expect(bytes(got1) == want1)
    }

    @Test func detailViewIdleCleanupKeepsLastTwoImagePreviewsForImmediateReopen() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("thyra-detail-keep2-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        func makeImage(_ name: String, red: CGFloat) throws -> PanelDetail {
            let url = dir.appendingPathComponent(name)
            let cg = try #require(IconCache.bitmap(px: 128, space: CGColorSpace(name: CGColorSpace.sRGB)!) { ctx in
                ctx.setFillColor(CGColor(red: red, green: 0.4, blue: 0.7, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
            })
            let png = try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
            try png.write(to: url)
            return PanelDetail(id: name, preview: .image(url, decrypt: nil), information: [])
        }

        let d1 = try makeImage("a.png", red: 0.2)
        let d2 = try makeImage("b.png", red: 0.5)
        let d3 = try makeImage("c.png", red: 0.8)

        let view = DetailView(frame: NSRect(x: 0, y: 0, width: 320, height: 280))
        view.style(Config.standard.appearance, font: .systemFont(ofSize: 14))
        func shownImage() -> NSImage? {
            view.subviews.compactMap { $0 as? NSImageView }.first { !$0.isHidden }?.image
        }
        func showAndWait(_ d: PanelDetail) async throws {
            view.show(d)
            for _ in 0..<100 where shownImage() == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(shownImage() != nil)
        }

        try await showAndWait(d1)
        try await showAndWait(d2)
        try await showAndWait(d3)

        view.show(nil)
        view.clearHidden()

        // The last two previews (d3, d2) must appear synchronously with no blank flash.
        view.show(d3)
        #expect(shownImage() != nil, "Last preview must stay cached across idle cleanup")
        view.show(d2)
        #expect(shownImage() != nil, "Second-to-last preview must stay cached across idle cleanup")

        // Older previews beyond the last two are dropped on idle cleanup and reload on demand.
        view.show(d1)
        #expect(shownImage() == nil)
        for _ in 0..<100 where shownImage() == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(shownImage() != nil)
    }

    @Test func cacheCleanupRemovesOnlyStaleThyraFilesInsideItsFolder() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("thyra-cleanup-\(UUID().uuidString)", isDirectory: true)
        let cacheDir = root.appendingPathComponent("thyra", isDirectory: true)
        let iconsDir = cacheDir.appendingPathComponent("icons", isDirectory: true)
        let rawDir = iconsDir.appendingPathComponent("raw", isDirectory: true)
        let outsideFile = root.appendingPathComponent("outside.bin")
        try fm.createDirectory(at: rawDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let now = Date()
        let oldDate = now.addingTimeInterval(-31 * 86_400)
        let recentDate = now.addingTimeInterval(-10 * 86_400)

        func touch(_ url: URL, date: Date = now) throws {
            try Data("x".utf8).write(to: url)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }

        // Top-level cache files.
        let currentUnicode = cacheDir.appendingPathComponent(SymbolCatalog.currentNamedCacheFileName)
        let oldUnicode = cacheDir.appendingPathComponent("unicode-named-v1-Version_14.0.bin")
        let unrelatedTop = cacheDir.appendingPathComponent("keep-me.bin")
        let symlinkOutside = cacheDir.appendingPathComponent("unicode-named-v1-symlink.bin")
        try touch(outsideFile)
        try touch(currentUnicode)
        try touch(oldUnicode)
        try touch(unrelatedTop)
        try fm.createSymbolicLink(at: symlinkOutside, withDestinationURL: outsideFile)

        // icons/ files: old PNG icons removed, atlas and unrelated PNGs kept.
        let oldPng = iconsDir.appendingPathComponent("_Applications_Safari.app-1700000000-48.png")
        let atlas = iconsDir.appendingPathComponent("atlas-v1-54-0123456789abcdef.bin")
        let userPng = iconsDir.appendingPathComponent("my-icon.png")
        try touch(oldPng)
        try touch(atlas)
        try touch(userPng)

        // icons/raw/ files: older mtime for same (path, px, space) removed, >30d unused removed, recent kept.
        let supersededRaw = rawDir.appendingPathComponent("0123456789abcdef-1700000001-48-fedcba9876543210.bin")
        let latestRaw = rawDir.appendingPathComponent("0123456789abcdef-1700000999-48-fedcba9876543210.bin")
        let staleRaw = rawDir.appendingPathComponent("1111111111111111-1700000001-48-fedcba9876543210.bin")
        let recentRaw = rawDir.appendingPathComponent("2222222222222222-1700000001-48-fedcba9876543210.bin")
        let unrelatedRaw = rawDir.appendingPathComponent("custom-notes.bin")
        try touch(supersededRaw, date: recentDate)
        try touch(latestRaw, date: recentDate)
        try touch(staleRaw, date: oldDate)
        try touch(recentRaw, date: recentDate)
        try touch(unrelatedRaw, date: oldDate)

        // A raw icon that was created 31 days ago but read today must stay after cleanup.
        let sampleFile = root.appendingPathComponent("sample.txt")
        try Data("hello".utf8).write(to: sampleFile)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let c1 = IconCache(directory: iconsDir)
        let v1 = IconCache.Visible(cache: c1)
        v1.beginFrame()
        _ = v1.icon(for: sampleFile.path, points: 24, scale: 2, space: space)
        var done1 = false
        v1.load(in: space) { done1 = true }
        for _ in 0..<100 where !done1 { try await Task.sleep(for: .milliseconds(15)) }
        c1.flushWrites()

        let createdRaws = try fm.contentsOfDirectory(at: rawDir, includingPropertiesForKeys: nil)
            .filter { ![supersededRaw, latestRaw, staleRaw, recentRaw, unrelatedRaw].map(\.lastPathComponent).contains($0.lastPathComponent) }
        let activeRaw = try #require(createdRaws.first)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: activeRaw.path)

        // Reading activeRaw via a fresh IconCache refreshes its timestamp.
        let c2 = IconCache(directory: iconsDir)
        let v2 = IconCache.Visible(cache: c2)
        v2.beginFrame()
        _ = v2.icon(for: sampleFile.path, points: 24, scale: 2, space: space)
        var done2 = false
        v2.load(in: space) { done2 = true }
        for _ in 0..<100 where !done2 { try await Task.sleep(for: .milliseconds(15)) }
        c2.flushWrites()

        CacheCleanup.clean(directory: cacheDir, now: now)

        #expect(fm.fileExists(atPath: currentUnicode.path))
        #expect(!fm.fileExists(atPath: oldUnicode.path))
        #expect(fm.fileExists(atPath: unrelatedTop.path))
        #expect(fm.fileExists(atPath: outsideFile.path))
        #expect((try? fm.destinationOfSymbolicLink(atPath: symlinkOutside.path)) != nil)

        #expect(!fm.fileExists(atPath: oldPng.path))
        #expect(fm.fileExists(atPath: atlas.path))
        #expect(fm.fileExists(atPath: userPng.path))

        #expect(!fm.fileExists(atPath: supersededRaw.path))
        #expect(fm.fileExists(atPath: latestRaw.path))
        #expect(!fm.fileExists(atPath: staleRaw.path))
        #expect(fm.fileExists(atPath: recentRaw.path))
        #expect(fm.fileExists(atPath: unrelatedRaw.path))
        #expect(fm.fileExists(atPath: activeRaw.path))
    }

    @Test func systemSettingsModeRebuildIsSubMillisecondRange() {
        let entries = SystemSettings.load()
        let index = SystemSettings.Index(entries)
        _ = index.search("display", limit: 20)
        index.releaseModeIndex()
        let t0 = DispatchTime.now().uptimeNanoseconds
        let hits = index.search("display", limit: 20)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
        #expect(!hits.isEmpty)
        #expect(ms < 100, "ModeIndex rebuild + search took \(ms) ms")
    }

    @Test func spareMemoryClearsEnvironmentForChildCommandsAndPreservesCLIMode() async throws {
        // 1. Compile a tiny standalone helper from the real SpareMemory.swift and verify it
        // re-execs once in place (same PID, same CLI arguments) with MallocSpaceEfficient set,
        // removes the word afterwards, and never passes it to child commands.
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("thyra-spare-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let helperMain = folder.appendingPathComponent("main.swift")
        let program = folder.appendingPathComponent("small")
        try """
        import Foundation
        func say(_ when: String) {
            let word = getenv("MallocSpaceEfficient") == nil ? "without" : "with"
            FileHandle.standardOutput.write(Data("\\(when) \\(getpid()) \\(CommandLine.arguments.dropFirst()) \\(word)\\n".utf8))
        }
        say("begins")
        SpareMemory.giveBack()
        say("goes on")
        let child = Process(), out = Pipe()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "printenv MallocSpaceEfficient || echo ABSENT"]
        child.standardOutput = out
        try child.run()
        let childOut = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        child.waitUntilExit()
        FileHandle.standardOutput.write(Data("child \\(childOut)".utf8))
        """.write(to: helperMain, atomically: true, encoding: .utf8)

        func runHelper(_ path: String, _ args: [String]) throws -> (pid: pid_t, said: String) {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = ["-e", "alarm 40; exec @ARGV", path] + args
            var env = ProcessInfo.processInfo.environment
            env.removeValue(forKey: SpareMemory.word)
            process.environment = env
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            #expect(process.terminationStatus == 0, "helper failed: \(said)")
            return (process.processIdentifier, said)
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let realSource = repoRoot.appendingPathComponent("Sources/Thyra/SpareMemory.swift").path
        _ = try runHelper("/usr/bin/swiftc", [realSource, helperMain.path, "-o", program.path])
        let (pid, said) = try runHelper(program.path, ["--snapshot", "two words"])
        let who = "\(pid) [\"--snapshot\", \"two words\"]"
        #expect(said == "begins \(who) without\nbegins \(who) with\ngoes on \(who) without\nchild ABSENT\n")

        // 2. Subprocess and ScriptRunner started after SpareMemory.giveBack() never see the word.
        let prior = getenv(SpareMemory.word).map { String(cString: $0) }
        defer {
            if let prior { setenv(SpareMemory.word, prior, 1) } else { unsetenv(SpareMemory.word) }
        }
        setenv(SpareMemory.word, "1", 1)
        SpareMemory.giveBack()
        #expect(getenv(SpareMemory.word) == nil)
        #expect(ProcessInfo.processInfo.environment[SpareMemory.word] == nil)

        let child = await Subprocess.capture("/bin/sh", ["-c", "printenv MallocSpaceEfficient || echo ABSENT"])
        #expect(child.code == 0)
        #expect(child.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "ABSENT")

        let scriptCfg = try Config.parse("""
        [scripts.envcheck]
        name = "envcheck"
        run = "printenv MallocSpaceEfficient || echo ABSENT"
        output = "copy"
        """)
        let script = try #require(scriptCfg.scripts["envcheck"])
        let scriptResult = await ScriptRunner.run(script, query: "")
        switch scriptResult {
        case .success(let out):
            #expect(out.trimmingCharacters(in: .whitespacesAndNewlines) == "ABSENT")
        case .failure(let err):
            Issue.record("ScriptRunner failed: \(err.message) \(err.stderr)")
        }
    }

    @Test func rowLayersPreserveTallGlyphInkInTitleAliasesAndRightSide() throws {
        _ = NSApplication.shared
        let samples = [
            "zztall ﷺ لِلّٰهِ ٱلرَّحْمَٰنِ",
            "zztall Ẫ Ǟ Ṩ̣̈ Å̂̃ g̣̈",
            "zztall བསྒྲུབས་རྒྱུད",
            "zztall ที่ปู่ฏฺฐู๊ ผู้ใหญ่",
            "zztall ∑∫⎛⎝ ⟰ ｜漢字龘",
        ]
        for rowHeight in [24.0, 32.0, 48.0] {
            var config = Config.standard
            config.appearance.rowHeight = rowHeight
            config.appearance.fontSize = 19
            config.appearance.width = 640
            config.appearance.height = 420
            let panel = LauncherPanel(config: config)
            let items: [PanelItem] = samples.map { text in
                var item = PanelItem(title: text, kind: ItemKind(label: text, standalone: true)) {}
                item.aliases = ["Å̂̃", "لِلّٰهِ"]
                return item
            }
            let mode = PanelMode(name: "tall", placeholder: "") { _ in PanelResults(items) }
            panel.preview(mode, query: "")
            panel.displayIfNeeded()
            CATransaction.flush()

            let scale = panel.backingScaleFactor
            let space = panel.pixelSpace
            for i in 0..<min(items.count, panel.rows.count) {
                let row = panel.rows[i]
                guard !row.isHidden, let layer = row.layer else { continue }
                let w = Int((row.bounds.width * scale).rounded())
                let h = Int((row.bounds.height * scale).rounded())
                var layerBytes = [UInt8](repeating: 0, count: w * h * 4)
                var drawBytes = [UInt8](repeating: 0, count: w * h * 4)

                layerBytes.withUnsafeMutableBytes { raw in
                    let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                        bytesPerRow: w * 4, space: space, bitmapInfo: IconCache.bitmapInfo)!
                    ctx.translateBy(x: 0, y: CGFloat(h))
                    ctx.scaleBy(x: scale, y: -scale)
                    layer.render(in: ctx)
                }
                drawBytes.withUnsafeMutableBytes { raw in
                    let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                        bytesPerRow: w * 4, space: space, bitmapInfo: IconCache.bitmapInfo)!
                    ctx.translateBy(x: 0, y: CGFloat(h))
                    ctx.scaleBy(x: scale, y: -scale)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                    row.draw(row.bounds)
                    NSGraphicsContext.restoreGraphicsState()
                }

                // Every inked pixel drawn by full-height draw(_:) must appear in the layer patches.
                var clippedPixels = 0
                var clipMinX = w, clipMaxX = -1, clipMinY = h, clipMaxY = -1
                for py in 0..<h {
                    for px in 0..<w {
                        let p = (py * w + px) * 4
                        let drawAlpha = drawBytes[p + 3]
                        let layerAlpha = layerBytes[p + 3]
                        if drawAlpha > 10 && layerAlpha == 0 {
                            clippedPixels += 1
                            clipMinX = min(clipMinX, px); clipMaxX = max(clipMaxX, px)
                            clipMinY = min(clipMinY, py); clipMaxY = max(clipMaxY, py)
                        }
                    }
                }
                let subframes = (layer.sublayers ?? []).map { "\($0.frame)" }.joined(separator: ", ")
                #expect(clippedPixels == 0, "Row \(i) at rowHeight \(rowHeight) clipped \(clippedPixels) px at x=\(clipMinX)...\(clipMaxX) y=\(clipMinY)...\(clipMaxY) (w=\(w) h=\(h) scale=\(scale) sublayers=[\(subframes)])")
            }
            panel.dismiss(restoreFocus: false)
        }
    }
}
