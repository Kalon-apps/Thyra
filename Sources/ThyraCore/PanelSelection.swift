/// The selected result and the index at the top of the launcher's visible list.
public struct PanelSelection: Equatable {
    public let selected: Int
    public let offset: Int

    public init(selected: Int, offset: Int) {
        self.selected = selected
        self.offset = offset
    }

    /// Moves by the keyboard step, wrapping at the ends and keeping the selected row visible.
    public func moving(by step: Int, resultCount: Int, visibleRows: Int) -> Self? {
        guard resultCount > 0 else { return nil }
        let selected = (selected + step + resultCount) % resultCount
        return Self(selected: selected, offset: Self.reveal(selected, from: offset, visibleRows: visibleRows))
    }

    /// Moves the selection and viewport by a third of the visible rows, stopping at the ends.
    public func paging(direction: Int, resultCount: Int, visibleRows: Int) -> Self? {
        guard resultCount > 0 else { return nil }
        let step = max(1, visibleRows / 3) * direction
        let offset = clampedOffset(after: step, resultCount: resultCount, visibleRows: visibleRows)
        let selected = min(resultCount - 1, max(0, selected + step))
        return Self(selected: selected, offset: Self.reveal(selected, from: offset, visibleRows: visibleRows))
    }

    /// Scrolls the viewport, moving the selection only when it would leave the viewport.
    public func scrolling(by step: Int, resultCount: Int, visibleRows: Int) -> Self? {
        let next = clampedOffset(after: step, resultCount: resultCount, visibleRows: visibleRows)
        guard next != offset else { return nil }
        return Self(selected: min(max(selected, next), next + visibleRows - 1), offset: next)
    }

    private static func reveal(_ selected: Int, from offset: Int, visibleRows: Int) -> Int {
        min(selected, max(offset, selected - visibleRows + 1))
    }

    private func clampedOffset(after step: Int, resultCount: Int, visibleRows: Int) -> Int {
        min(max(0, resultCount - visibleRows), max(0, offset + step))
    }
}
