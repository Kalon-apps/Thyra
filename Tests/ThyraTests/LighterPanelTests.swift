import AppKit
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
}
