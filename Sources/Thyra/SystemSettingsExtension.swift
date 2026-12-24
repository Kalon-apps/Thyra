import AppKit
import ThyraCore

/// system_settings:search searches the panes of System Settings and the options inside them (the same
/// ones System Settings' own search finds) and opens the one chosen. With in_search on, the best
/// matches also show in the main search, after apps and commands. As a fallback (search.fallbacks) or by
/// its launcher hotkey, the command searches for the text typed in the main search.
@MainActor
final class SystemSettingsExtension: LauncherExtension {
    static let id = "system_settings"
    private static let modeName = "system-settings"
    private let host: ExtensionHost
    private var inSearch = true
    private var maxResults = 3
    private var minLength = 2
    private var symbols = true
    /// Read once, off the main thread, the first time the extension is turned on.
    private var index: SystemSettings.Index?
    private var loading = false

    init(host: ExtensionHost) { self.host = host }

    func apply(_ s: ExtensionSettings) throws {
        inSearch = try s.bool("in_search")
        maxResults = max(1, try s.int("max_results"))
        minLength = max(1, try s.int("min_length"))
        symbols = try s.bool("symbols")
        load()
    }

    func panelDidClose() {
        index?.releaseModeIndex()
    }

    var commands: [Command] {
        [Command(id: "search", withText: { [unowned self] in host.show(mode, $0) }) { [unowned self] in host.present(mode, "") }]
    }

    func everything() -> [PanelItem] { inSearch ? index.map { found(in: $0, "") } ?? [] : [] }

    func trail(for query: String) -> [PanelItem] {
        // Behind a prefix there is nothing else to make room for.
        if inSearch, let index, !host.prefix(Self.id).isEmpty { return found(in: index, query) }
        guard inSearch, let index, query.trimmingCharacters(in: .whitespaces).count >= minLength else { return [] }
        return index.rootSearch(query, limit: maxResults).map { item($0, prefix: true) }
    }

    private var mode: PanelMode {
        PanelMode(name: Self.modeName, placeholder: "search system settings", search: { [unowned self] q in
            guard let index else { return PanelResults([PanelItem(title: "Reading System Settings…", busy: true) {}]) }
            return PanelResults(found(in: index, q))
        }, onClose: host.backToRoot)
    }

    /// Everything that fits. With nothing typed, the panes.
    private func found(in index: SystemSettings.Index, _ query: String) -> [PanelItem] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let shown = text.isEmpty ? index.entries.filter { $0.anchor == nil } : index.search(text, limit: 200)
        return shown.map { item($0, prefix: false) }
    }

    /// Icons that only Apple's own programs can draw, each with the public one that comes closest.
    private static let publicIcons = [
        "ISCurrentDevice": "laptopcomputer", "appearance": "circle.lefthalf.filled",
        "dots.below.lock.fill": "lock.fill", "photos": "photo",
    ]
    private static var drawable: [String: Bool] = [:]

    /// The icon a pane names, or one that can be drawn in its place.
    static func icon(named name: String?) -> String {
        guard let name else { return "gearshape" }
        let icon = publicIcons[name] ?? name
        let known = drawable[icon] ?? (NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil)
        drawable[icon] = known
        return known ? icon : "gearshape"
    }

    /// `prefix` marks the row as a setting in the main search; the command's own list has no need of it.
    private func item(_ e: SystemSettings.Entry, prefix: Bool) -> PanelItem {
        PanelItem(title: (prefix ? "system: " : "") + e.title.lowercased().replacingOccurrences(of: " ", with: "_"),
                  symbol: symbols ? Self.icon(named: e.symbol) : nil,
                  kind: ItemKind(label: e.anchor == nil ? "System Settings" : e.pane), restoresFocus: false) {
            if let url = e.url { NSWorkspace.shared.open(url) }
        }
    }

    private func load() {
        guard index == nil, !loading else { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let found = SystemSettings.Index(SystemSettings.load())
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.index = found
                    self.loading = false
                    self.host.refresh(Self.modeName)
                    self.host.refresh("apps")
                }
            }
        }
    }
}
