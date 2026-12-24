import AppKit
import ThyraCore

/// Burying: keybinds.bury (or Actions > Bury) on an app or a command writes it under [buried], and the
/// root search leaves it out; its hotkeys still work. thyra:dredge lists what is buried, and Enter
/// on a row puts it back.
extension AppDelegate {
    /// Adds an app (by name) or a command (by id) to [buried] and reloads. Returns a message for the footer.
    func bury(_ target: HotkeyTarget) -> String {
        switch target {
        case .app(let name): return writeBuried(apps: config.buriedApps + [name], commands: config.buriedCommands, done: "Buried \(name)")
        case .command(let id): return writeBuried(apps: config.buriedApps, commands: config.buriedCommands + [id], done: "Buried \(id)")
        }
    }

    /// Takes an app or a command out of [buried], so the root search lists it again.
    func unbury(_ target: HotkeyTarget) -> String {
        switch target {
        case .app(let name):
            return writeBuried(apps: config.buriedApps.filter { $0.lowercased() != name.lowercased() },
                               commands: config.buriedCommands, done: "Put back \(name)")
        case .command(let id):
            return writeBuried(apps: config.buriedApps, commands: config.buriedCommands.filter { $0 != id }, done: "Put back \(id)")
        }
    }

    private func writeBuried(apps: [String], commands: [String], done: String) -> String {
        if let error = editConfig({ text in
            func literal(_ list: [String]) -> String {
                var seen = Set<String>()
                let unique = list.filter { seen.insert($0.lowercased()).inserted }
                return "[" + unique.map(ConfigWriter.quote).joined(separator: ", ") + "]"
            }
            text = ConfigWriter.set(text, table: "buried", key: "apps", literal: literal(apps))
            text = ConfigWriter.set(text, table: "buried", key: "commands", literal: literal(commands))
        }) { return error }
        return done
    }

    /// thyra:dredge: every buried app and command, found by name; Enter puts one back.
    var dredgeMode: PanelMode {
        PanelMode(name: "dredge", placeholder: "search buried apps and commands", search: { [unowned self] q in
            let text = q.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            func matches(_ name: String) -> Bool { text.isEmpty || name.lowercased().contains(text) }
            var rows: [PanelItem] = []
            for name in config.buriedApps.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) where matches(name) {
                let entry = apps.first { $0.name.lowercased() == name.lowercased() }
                rows.append(PanelItem(title: entry?.name ?? name, iconPath: entry?.path, symbol: "app.dashed", kind: .application,
                                      keepsOpen: true, launchTitle: "Put Back") { [unowned self] in
                    panel.showStatus(unbury(.app(name)))
                })
            }
            let known = Swift.Dictionary(commands.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for id in config.buriedCommands.sorted() where matches(id) {
                let c = known[id]
                let symbol = config.commandSymbols[id] ?? c?.defaultSymbol ?? "?"
                rows.append(PanelItem(title: id, iconPath: config.commandSymbols[id] == nil ? c?.iconPath : nil, symbol: symbol,
                                      image: config.commandSymbols[id] == nil ? c?.image : nil, kind: .command,
                                      keepsOpen: true, launchTitle: "Put Back") { [unowned self] in
                    panel.showStatus(unbury(.command(id)))
                })
            }
            if rows.isEmpty {
                let message = text.isEmpty ? "Nothing is buried" : "No buried app or command matches"
                rows.append(PanelItem(title: message, symbol: "tray", keepsOpen: true) {})
            }
            return PanelResults(rows)
        }, onClose: { [unowned self] in extensionHost.root("") })
    }
}
