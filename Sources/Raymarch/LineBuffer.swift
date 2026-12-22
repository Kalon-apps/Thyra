import Foundation

/// Joins the chunks of a pipe into lines. Used from one reader at a time.
final class LineBuffer: @unchecked Sendable {
    private var pending = Data()

    func add(_ chunk: Data) -> [Data] {
        pending.append(chunk)
        var lines: [Data] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            lines.append(Data(pending[pending.startIndex..<nl]))
            pending.removeSubrange(pending.startIndex...nl)
        }
        return lines
    }
}
