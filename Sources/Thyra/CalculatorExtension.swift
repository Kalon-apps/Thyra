import AppKit
import ThyraCore

/// Typed arithmetic answered in the root search; choosing the answer copies it.
@MainActor
final class CalculatorExtension: LauncherExtension {
    static let id = "calculator"
    private let host: ExtensionHost

    init(host: ExtensionHost) { self.host = host }

    func everything() -> [PanelItem] { [.hint("Type a sum, such as 2 * 3")] }

    func lead(for query: String) -> [PanelItem] {
        guard let value = Calculator.evaluate(query) else { return [] }
        let text = Calculator.format(value)
        return [PanelItem(title: text, symbol: host.symbol(Self.qualified("answer"), "equal"), kind: .calculator) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }]
    }
}
