import AppKit
import ThyraCore

/// steam:games lists the installed Steam games; Enter starts one through Steam. With root_search on,
/// games matching the root search are listed after the apps too.
@MainActor
final class SteamExtension: LauncherExtension {
    static let id = "steam"
    private static let modeName = "steam"
    private let host: ExtensionHost
    private var root = "", placeholder = ""
    private var rootSearch = true, minLength = 2
    private var games: [Steam.Game] = []
    private var index = RootSearch(shown: [], hidden: [])
    private var icons: [String: String] = [:]
    private var loaded = false
    /// Counts listings, so an old one that ends late is dropped.
    private var listing = 0

    init(host: ExtensionHost) { self.host = host }

    func apply(_ s: ExtensionSettings) throws {
        let path = try s.path("path")
        if path != root { games = []; index = RootSearch(shown: [], hidden: []); loaded = false }
        root = path
        placeholder = try s.string("placeholder")
        rootSearch = try s.bool("root_search")
        minLength = try s.int("min_length")
        load()
    }

    var commands: [Command] {
        [Command(id: "games") { [unowned self] in
            load()
            host.present(mode, "")
        }]
    }

    func everything() -> [PanelItem] { rootSearch ? games.map(item) : [] }

    func trail(for query: String) -> [PanelItem] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard rootSearch else { return [] }
        // Behind a prefix there is nothing else to make room for.
        if !host.prefix(Self.id).isEmpty { return Steam.search(games, text).map(item) }
        guard text.count >= minLength else { return [] }
        return index.rank(text).prefix(5).map { item(games[$0]) }
    }

    /// Lists again on close, so a game installed meanwhile shows next time.
    func panelDidClose() { load() }

    private func load() {
        listing += 1
        let root = root, generation = listing
        Task.detached(priority: .utility) {
            let found = Steam.games(root: root)
            let icons = Swift.Dictionary(found.compactMap { g in Steam.app(in: g.folder).map { (g.appID, $0) } }, uniquingKeysWith: { a, _ in a })
            await MainActor.run { [weak self] in
                guard let self, self.listing == generation else { return }
                let first = !self.loaded
                self.loaded = true
                if first || found != self.games {
                    self.games = found
                    self.index = RootSearch(shown: found.map(\.name), hidden: found.map { _ in "" })
                    self.icons = icons
                    self.host.refresh(Self.modeName)
                    if !self.host.prefix(Self.id).isEmpty { self.host.refresh("apps") }
                }
            }
        }
    }

    private func item(_ g: Steam.Game) -> PanelItem {
        PanelItem(title: g.name, iconPath: icons[g.appID] ?? Self.steamApp, symbol: "gamecontroller",
                  kind: ItemKind(label: "Steam Game"), restoresFocus: false) {
            if let url = g.launchURL { NSWorkspace.shared.open(url) }
        }
    }

    private static var steamApp: String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam")?.path
    }

    private var mode: PanelMode {
        PanelMode(name: Self.modeName, placeholder: placeholder, search: { [unowned self] q in
            if !loaded {
                return PanelResults([PanelItem(title: "Listing Steam games…", keepsOpen: true, busy: true) {}])
            }
            if games.isEmpty {
                return PanelResults([PanelItem(title: "No Steam games installed", symbol: "gamecontroller", keepsOpen: true) {}])
            }
            let shown = Steam.search(games, q)
            return PanelResults(count: shown.count) { [unowned self] i in item(shown[i]) }
        }, onClose: host.backToRoot)
    }
}
