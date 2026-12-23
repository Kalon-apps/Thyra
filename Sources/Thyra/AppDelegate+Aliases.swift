import AppKit
import ThyraCore

/// Aliases for apps and commands ([aliases.apps], [aliases.commands]): set_alias on an app or a
/// command takes its aliases and writes them into the config file.
extension AppDelegate {
    /// The aliases set for an app (matched by name, ignoring case) or a command.
    func aliases(for target: HotkeyTarget) -> [String] {
        switch target {
        case .app(let name): config.appAliases.first { $0.key.lowercased() == name.lowercased() }?.value ?? []
        case .command(let id): config.commandAliases[id] ?? []
        }
    }

    func label(_ target: HotkeyTarget) -> String {
        switch target {
        case .app(let name): name
        case .command(let id): commands.first { $0.id == id }?.title ?? id
        }
    }

    /// Opens the view that takes the aliases of an app or a command, with the ones it has typed.
    func presentAliasMode(_ target: HotkeyTarget) {
        panel.present(aliasMode(target), query: aliases(for: target).joined(separator: ", "))
    }

    /// Takes aliases, separated by commas: Enter sets them, and the root search opens with the first one
    /// typed, the item first. With nothing typed, Enter removes the aliases the item has.
    private func aliasMode(_ target: HotkeyTarget) -> PanelMode {
        let name = label(target)
        return PanelMode(name: "item-alias", placeholder: "aliases for \(name), separated by commas") { [unowned self] q in
            let typed = ItemAliases.parse(q)
            let current = aliases(for: target)
            if !typed.isEmpty {
                return PanelResults([aliasRow("Set alias for \(name): " + typed.joined(separator: ", "), "checkmark", target, typed)])
            }
            if !current.isEmpty {
                return PanelResults([aliasRow("Remove alias of \(name): " + current.joined(separator: ", "), "xmark", target, [])])
            }
            return PanelResults([PanelItem(title: "Type an alias for \(name)", symbol: "tag", keepsOpen: true) {}])
        } onClose: { [unowned self] in
            panel.present(appsMode)
        }
    }

    private func aliasRow(_ title: String, _ symbol: String, _ target: HotkeyTarget, _ new: [String]) -> PanelItem {
        PanelItem(title: title, symbol: symbol, keepsOpen: true) { [unowned self] in
            let message = setAliases(new, for: target)
            let prefix = switch target { case .app: config.prefixes.prefix(of: "apps"); case .command(let id): config.prefix(ofCommand: id) }
            panel.present(appsMode, query: new.first.map { Prefixes.typed(prefix, $0) } ?? "")
            panel.statusText = message
        }
    }

    /// Writes the aliases of an item into the config file (none removes them), then reloads. Another
    /// item with one of the same aliases loses it. Returns a message for the footer.
    func setAliases(_ new: [String], for target: HotkeyTarget) -> String {
        if let error = editConfig({ text in
            for (key, list) in config.appAliases where target != .app(key) && key.lowercased() != targetAppName(target) {
                let left = ItemAliases.removing(new, from: list)
                if left.count != list.count { text = ConfigWriter.set(text, table: "aliases.apps", key: key, literal: ItemAliases.literal(left)) }
            }
            for (id, list) in config.commandAliases where target != .command(id) {
                let left = ItemAliases.removing(new, from: list)
                if left.count != list.count { text = ConfigWriter.set(text, table: "aliases.commands", key: id, literal: ItemAliases.literal(left)) }
            }
            switch target {
            case .app(let name):
                // Reuse the key as already written, so "safari" and "Safari" don't both end up in the file.
                let key = config.appAliases.keys.first { $0.lowercased() == name.lowercased() } ?? name
                text = ConfigWriter.set(text, table: "aliases.apps", key: key, literal: ItemAliases.literal(new))
            case .command(let id):
                text = ConfigWriter.set(text, table: "aliases.commands", key: id, literal: ItemAliases.literal(new))
            }
        }) { return error }
        let name = label(target)
        return new.isEmpty ? "Removed aliases of \(name)" : "\(name): " + new.joined(separator: ", ")
    }

    private func targetAppName(_ target: HotkeyTarget) -> String? {
        if case .app(let name) = target { return name.lowercased() }
        return nil
    }
}
