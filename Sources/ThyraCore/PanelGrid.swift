/// A grid of results in reading order. Scroll offsets count complete rows.
public struct PanelGrid {
    public enum Direction { case left, right, up, down }

    public let columns: Int
    public let rows: Int
    public let cellWidth: Double
    public let cellHeight: Double

    public init(width: Double, height: Double, cellSize: Double) {
        let target = min(max(1, cellSize), max(1, height))
        columns = max(1, Int(width / target))
        rows = max(1, Int(height / target))
        cellWidth = width / Double(columns)
        cellHeight = target
    }

    public var capacity: Int { columns * rows }

    public func rowCount(for count: Int) -> Int {
        count == 0 ? 0 : (count - 1) / columns + 1
    }

    public func move(from index: Int, toward direction: Direction, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let row = index / columns
        let column = index % columns
        switch direction {
        case .left: return row * columns + max(0, column - 1)
        case .right: return min(count - 1, row * columns + min(columns - 1, column + 1))
        case .up: return row > 0 ? index - columns : index
        case .down: return row + 1 < rowCount(for: count) ? min(count - 1, index + columns) : index
        }
    }

    public func reveal(_ index: Int, offset: Int, count: Int) -> Int {
        let row = index / columns
        let first = min(row, max(row - rows + 1, offset / columns))
        return scroll(from: first * columns, by: 0, count: count)
    }

    /// Moves by whole rows. The selection can move with the page or stay in place while visible.
    public func scrolling(_ selection: PanelSelection, by distance: Int, moveSelection: Bool, count: Int) -> PanelSelection {
        guard count > 0 else { return PanelSelection(selected: 0, offset: 0) }
        let offset = scroll(from: selection.offset, by: distance, count: count)
        let shift = moveSelection ? distance * columns : 0
        let index = min(count - 1, offset + capacity - 1, max(offset, selection.selected + shift))
        return PanelSelection(selected: index, offset: offset)
    }

    private func scroll(from offset: Int, by distance: Int, count: Int) -> Int {
        min(max(0, rowCount(for: count) - rows), max(0, offset / columns + distance)) * columns
    }
}
