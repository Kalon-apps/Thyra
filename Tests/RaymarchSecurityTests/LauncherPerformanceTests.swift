import AppKit
import RaymarchCore
import Testing
@testable import Raymarch

@MainActor
@Suite struct LauncherPerformanceTests {
    @Test func resultsMaterializeOnlyRequestedRows() {
        var made: [Int] = []
        let results = PanelResults(count: 150_000) { i in
            made.append(i)
            return PanelItem(title: String(i)) {}
        }
        #expect(results.first?.title == "0")
        #expect(results[149_999].title == "149999")
        #expect(results[0].title == "0")
        #expect(made == [0, 149_999])
        let eager = PanelResults([results[0], results[149_999]])
        #expect(eager[1].title == "149999")
        #expect(made == [0, 149_999])
    }

    @Test func catalogPixelsFollowContentAndDisplay() throws {
        let style = RowStyle(Config.standard.appearance, font: .systemFont(ofSize: 14), titleHeight: 18)
        let title = style.lines.line("Safari", style: style.title).line
        let space = CGColorSpaceCreateDeviceRGB()
        let pixels = try #require(IconCache.bitmap(px: 2, space: space) { _ in })
        var row = RowContent(title: "Safari")
        var draws = 0
        func render(_ scale: CGFloat = 2) {
            _ = style.leftImage(row, title: title, size: CGSize(width: 150, height: 32), scale: scale) {
                draws += 1
                return pixels
            }
        }
        // No retention of text pixels from clipboard, passwords or other non-catalog rows.
        render()
        render()
        #expect(draws == 2)
        row.catalogItem = true
        render()
        row.kindAccent = true
        render()
        #expect(draws == 3)
        row.aliases = ["web"]
        render()
        row.image = pixels
        render()
        render(1)
        render(1)
        #expect(draws == 6)
        style.clearImages()
        render(1)
        #expect(draws == 7)
        style.cacheTitles = false
        render(1)
        render(1)
        #expect(draws == 9)
        style.cacheTitles = true
        render(1)
        #expect(draws == 9)
    }

    @Test func selectionUpdatesBothHighlightAndReusedActions() throws {
        _ = NSApplication.shared
        var config = Config.standard
        config.appearance.footer = true
        let panel = LauncherPanel(config: config)
        var invoked = -1
        let mode = PanelMode(name: "test", placeholder: "") { _ in
            PanelResults(count: 3) { i in
                var item = PanelItem(title: String(i)) {}
                if i < 2 { item.setAlias = { invoked = i } }
                return item
            }
        }
        panel.prewarm(mode)
        let label = try #require(panel.footerHints.first?.label)
        panel.moveSelection(1)
        #expect(panel.selectionView.frame == panel.rows[1].frame)
        #expect(panel.footerHints.first?.label === label)
        panel.footerHints.first?.run()
        #expect(invoked == 1)
        panel.moveSelection(1)
        #expect(panel.footerHints.isEmpty)
        #expect(label.isHidden)
        panel.moveSelection(-1)
        #expect(!label.isHidden)
        panel.openActions()
        #expect(panel.shownEntries.map(\.title) == ["Open", "Set Alias"])
        panel.moveMenuSelection(-1)
        #expect(panel.menuSelected == 1)
        panel.moveMenuSelection(1)
        #expect(panel.menuSelected == 0)
        #expect(panel.selected == 1)
        panel.menuQuery = "no such action"
        panel.layoutMenu(height: panel.frame.height)
        panel.moveMenuSelection(-1)
        #expect(panel.menuSelected == 0)
    }

    @Test func compactPanelGrowsToFitTheActionsMenu() {
        _ = NSApplication.shared
        var config = Config.standard
        config.search.expanded = false
        config.appearance.actionsSearch = true
        let panel = LauncherPanel(config: config)
        panel.prewarm(PanelMode(name: "test", placeholder: "") { _ in
            var item = PanelItem(title: "Only") {}
            item.setAlias = {}
            item.bury = { "" }
            item.forceKill = {}
            item.uninstall = {}
            return PanelResults([item])
        })
        let compact = panel.frame.height
        func menuFits() -> Bool {
            let menu = panel.actionsMenuView.frame
            return !panel.actionsMenuView.isHidden && menu.minY >= panel.headerHeight && menu.maxY <= panel.frame.height
        }
        panel.openActions()
        #expect(panel.shownEntries.count > 2)
        #expect(panel.frame.height > compact)
        #expect(menuFits())
        let open = panel.frame.height
        // A refresh while the menu is filtered fits the panel to the short list; clearing the filter needs the room again.
        panel.menuQuery = "alias"
        panel.relayoutMenu()
        panel.refresh()
        #expect(panel.frame.height < open)
        panel.menuQuery = ""
        panel.relayoutMenu()
        #expect(menuFits())
        #expect(panel.frame.height == open)
        panel.overlay = .none
        panel.refresh()
        #expect(panel.frame.height == compact)
    }
}
