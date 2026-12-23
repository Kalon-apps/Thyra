import AppKit
import ThyraCore

/// symbols:emoji and symbols:unicode: grids of emoji, and of every named Unicode character.
@MainActor
final class SymbolsExtension: LauncherExtension {
    static let id = "symbols"
    private let host: ExtensionHost
    private var settings: SymbolPickerSettings?
    private var catalogs: [SymbolKind: SymbolCatalog] = [:]

    init(host: ExtensionHost) { self.host = host }

    func apply(_ settings: ExtensionSettings) throws {
        let next = try SymbolPickerSettings(settings)
        if self.settings?.skinTone != next.skinTone { catalogs[.emoji] = nil }
        self.settings = next
        // The Unicode catalog takes a moment to make; make it before symbols:unicode first opens.
        if catalogs[.unicode] == nil {
            Task.detached(priority: .utility) {
                let catalog = SymbolCatalog(.unicode)
                await MainActor.run { [weak self] in
                    if let self, catalogs[.unicode] == nil { catalogs[.unicode] = catalog }
                }
            }
        }
    }

    var commands: [Command] {
        SymbolKind.allCases.map { kind in
            Command(id: kind.rawValue, keepsOpen: true,
                    withText: { [unowned self] in host.show(mode(kind), $0) }) { [unowned self] in
                host.present(mode(kind), "")
            }
        }
    }

    private static func recentKey(_ kind: SymbolKind) -> String { kind == .emoji ? "recentSymbols" : "recentUnicode" }

    private func recent(_ kind: SymbolKind) -> [String] {
        UserDefaults.standard.stringArray(forKey: Self.recentKey(kind)) ?? []
    }

    private func catalog(_ kind: SymbolKind) -> SymbolCatalog {
        if let catalog = catalogs[kind] { return catalog }
        let catalog = SymbolCatalog(kind, skinTone: settings?.skinTone ?? .none)
        catalogs[kind] = catalog
        return catalog
    }

    func mode(_ kind: SymbolKind) -> PanelMode {
        let placeholder = kind == .emoji ? settings?.emojiPlaceholder : settings?.unicodePlaceholder
        return PanelMode(name: "\(Self.id):\(kind.rawValue)", placeholder: placeholder ?? "search \(kind.rawValue)", search: { [unowned self] query in
            let found = catalog(kind).search(query, recent: recent(kind))
            return PanelResults(count: found.count) { [unowned self] index in
                let entry = found[index]
                return PanelItem(title: entry.name, gridText: entry.glyph, gridDetail: entry.codePoints,
                                 copy: ("Copy Symbol", { [unowned self] in copy(entry.glyph, kind) }), launchTitle: "Paste Symbol") { [unowned self] in
                    copy(entry.glyph, kind)
                    if AXIsProcessTrusted() { host.paste() }
                }
            }
        }, onClose: host.backToRoot, gridCellSize: { [unowned self] in Double(settings?.cellSize ?? 52) })
    }

    private func copy(_ glyph: String, _ kind: SymbolKind) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(glyph, forType: .string)
        UserDefaults.standard.set(SymbolCatalog.recording(glyph, in: recent(kind)), forKey: Self.recentKey(kind))
    }
}
