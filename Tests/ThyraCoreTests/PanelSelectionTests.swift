import ThyraCore
import Testing

@Suite struct PanelSelectionTests {
    @Test func emptyResultsHaveNoMovement() {
        let start = PanelSelection(selected: 0, offset: 0)
        #expect(start.moving(by: 1, resultCount: 0, visibleRows: 5) == nil)
        #expect(start.paging(direction: 1, resultCount: 0, visibleRows: 5) == nil)
        #expect(start.scrolling(by: 1, resultCount: 0, visibleRows: 5) == nil)
    }

    @Test func keyboardMovesRevealTheSelectionAndWrap() {
        let first = PanelSelection(selected: 0, offset: 0)
        let last = PanelSelection(selected: 9, offset: 7)
        #expect(first.moving(by: -1, resultCount: 10, visibleRows: 3) == last)
        #expect(last.moving(by: 1, resultCount: 10, visibleRows: 3) == first)

        let inside = PanelSelection(selected: 4, offset: 3)
        #expect(inside.moving(by: 1, resultCount: 10, visibleRows: 3) == PanelSelection(selected: 5, offset: 3))
        #expect(inside.moving(by: 2, resultCount: 10, visibleRows: 3) == PanelSelection(selected: 6, offset: 4))
        #expect(inside.moving(by: -2, resultCount: 10, visibleRows: 3) == PanelSelection(selected: 2, offset: 2))
        #expect(first.moving(by: 11, resultCount: 2, visibleRows: 5) == PanelSelection(selected: 1, offset: 0))
        #expect(first.moving(by: -1, resultCount: 1, visibleRows: 1) == first)
    }

    @Test func pagingMovesByOneThirdAndStopsAtEachEnd() {
        let middle = PanelSelection(selected: 13, offset: 10)
        #expect(middle.paging(direction: 1, resultCount: 30, visibleRows: 9) == PanelSelection(selected: 16, offset: 13))
        #expect(middle.paging(direction: -1, resultCount: 30, visibleRows: 9) == PanelSelection(selected: 10, offset: 7))
        let end = PanelSelection(selected: 28, offset: 20)
        #expect(end.paging(direction: 1, resultCount: 30, visibleRows: 9) == PanelSelection(selected: 29, offset: 21))
        let start = PanelSelection(selected: 1, offset: 1)
        #expect(start.paging(direction: -1, resultCount: 30, visibleRows: 9) == PanelSelection(selected: 0, offset: 0))
        #expect(start.paging(direction: 1, resultCount: 30, visibleRows: 2) == PanelSelection(selected: 2, offset: 2))
    }

    @Test func scrollingKeepsTheSelectionInViewAndStopsAtEachEnd() {
        let start = PanelSelection(selected: 5, offset: 3)
        #expect(start.scrolling(by: 1, resultCount: 12, visibleRows: 4) == PanelSelection(selected: 5, offset: 4))
        #expect(start.scrolling(by: 20, resultCount: 12, visibleRows: 4) == PanelSelection(selected: 8, offset: 8))
        let firstWindow = PanelSelection(selected: 3, offset: 0)
        #expect(start.scrolling(by: -20, resultCount: 12, visibleRows: 4) == firstWindow)
        #expect(firstWindow.scrolling(by: -1, resultCount: 12, visibleRows: 4) == nil)
        #expect(firstWindow.scrolling(by: 1, resultCount: 4, visibleRows: 5) == nil)
    }
}
