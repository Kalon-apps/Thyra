import AppKit
import ThyraCore

/// A config.toml that can't be used is told in the root search, until one loads again. At the start nothing
/// of it is known then: only apps can be found, and the login item is left as it is. Later the settings from
/// before the mistake stay.
extension AppDelegate {
    /// What is wrong, in a few words.
    static func problem(_ error: any Error) -> String {
        if let error = error as? ConfigError { return "config.toml has a mistake · \(error)" }
        return "config.toml can't be read · \(error.localizedDescription)"
    }

    /// `found` with the row about the config: first when nothing is typed, last behind what was typed, so that
    /// Return still opens an app then.
    func withConfigProblem(_ found: PanelResults, typed: String) -> PanelResults {
        guard let configProblem else { return found }
        let row = PanelItem(title: configProblem, symbol: "exclamationmark.triangle",
                            kind: ItemKind(label: configLoaded ? "Earlier settings in use" : "Only apps until it is fixed", standalone: true),
                            restoresFocus: false, launchTitle: "Open config.toml") { [unowned self] in
            if let url = try? configURL ?? findConfig() { openInEditor(url) }
        }
        let place = Self.isBlank(typed) ? 0 : found.count
        let all = PanelResults(count: found.count + 1) { i in i == place ? row : found[i < place ? i : i - 1] }
        all.scope = found.scope
        return all
    }

    /// Opens a text file in the app for its kind, or in TextEdit when there is none.
    static func openInEditor(_ file: URL) {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(toOpen: file) ?? workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else { return }
        workspace.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Only a config that was read says whether Thyra starts at login.
    func syncLoginItem() {
        if configLoaded { setLoginItem(config.launchAtLogin) }
    }
}
