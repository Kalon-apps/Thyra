import AppKit
import Testing
@testable import ThyraCore
@testable import Thyra

/// About Thyra: the picture, the name and whose work it is. Nothing opens a window that can be seen.
@MainActor
@Suite struct AboutTests {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private var assets: URL { root.appendingPathComponent("assets") }

    private func page(_ size: NSSize = NSSize(width: 750, height: 390)) -> AboutView {
        _ = NSApplication.shared
        return AboutView(frame: NSRect(origin: .zero, size: size), appearance: Config.standard.appearance, font: .systemFont(ofSize: 15),
                         info: ["CFBundleShortVersionString": "0.1.7", "ThyraCommit": "abc1234"], resources: assets)
    }
    private func words(in view: NSView) -> String {
        view.subviews.filter { !$0.isHidden }.compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: "\n")
    }

    @Test func itSaysWhatItIsAndWhoseWork() {
        let said = words(in: page())
        for part in ["Thyra", "Θύρα", "0.1.7 (abc1234)", "MIT", "© 2026 Sylvan Franklin", Origin.credit, Origin.note, "Kalon", "Galene", "Theke"] {
            #expect(said.contains(part), "\(part)")
        }
    }

    @Test func aSmallPanelKeepsTheTextInside() {
        for size in [NSSize(width: 750, height: 390), NSSize(width: 520, height: 260), NSSize(width: 1100, height: 700)] {
            let view = page(size)
            for part in view.subviews where !part.isHidden { #expect(view.bounds.contains(part.frame), "\(size): \(part.frame)") }
            #expect(words(in: view).contains("Sylvan Franklin"))
        }
    }

    @Test func thePictureGoesWithThePage() {
        let detail = DetailView(frame: NSRect(x: 0, y: 0, width: 750, height: 390))
        detail.style(Config.standard.appearance, font: .systemFont(ofSize: 15))
        weak var shown: AboutView?
        let about = PanelDetail(id: "about", preview: .page { frame, a, font in
            AboutView(frame: frame, appearance: a, font: font, info: [:], resources: self.assets)
        })
        autoreleasepool {
            detail.show(about)
            shown = detail.subviews.compactMap { $0 as? AboutView }.first
            #expect(shown != nil)
            detail.show(nil)
        }
        #expect(shown == nil)
        // A panel that is closed on this page lets go of it too, and draws it again when it is back.
        autoreleasepool { detail.show(about); detail.clearHidden() }
        #expect(!detail.subviews.contains { $0 is AboutView })
        detail.show(about)
        #expect(detail.subviews.contains { $0 is AboutView })
        detail.show(PanelDetail(id: "text", preview: .text("words")))
        #expect(!detail.subviews.contains { $0 is AboutView })
    }

    @Test func theAppCarriesThePictures() throws {
        let icon = try #require(NSImage(contentsOf: assets.appendingPathComponent("AppIcon.icns")))
        #expect(Set(icon.representations.map(\.pixelsWide)).isSuperset(of: [32, 64, 128, 256, 512, 1024]))
        for one in AboutView.family { #expect(NSImage(contentsOf: assets.appendingPathComponent("marks/\(one.mark).pdf")) != nil, "\(one.mark)") }
        let bundle = try String(contentsOf: root.appendingPathComponent("scripts/bundle.sh"), encoding: .utf8)
        #expect(bundle.contains("assets/AppIcon.icns") && bundle.contains("assets/marks"))
    }
}
