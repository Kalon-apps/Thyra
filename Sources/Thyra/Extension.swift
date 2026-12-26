import AppKit
import ThyraCore

/// An action listed in the launcher alongside apps, built in or from an extension.
struct Command {
    /// Key under [commands.symbols] and [hotkeys.commands] in the config. An extension's commands
    /// are "<extension>:<name>", e.g. "keepassxc:search"; it gives only the name and the prefix is added.
    var id: String
    var customTitle: String? = nil
    var title: String { customTitle ?? id }
    var keepsOpen = false
    /// A symbol that replaces the configured one while it returns one, e.g. to show that the command is on.
    var stateSymbol: (() -> String?)? = nil
    /// A title that replaces `title` in the row while it returns one, e.g. "macos:decaffeinate" while on.
    var stateTitle: (() -> String?)? = nil
    /// Runs when a hotkey that ran the command is let go, for commands that act while a key is held.
    var release: (() -> Void)? = nil
    /// Run instead of `run`, with the text typed in the root search, by the command's hotkey (launcher
    /// or global). The launcher stays open for it, so it closes the launcher itself if it should.
    var withText: ((String) -> Void)? = nil
    var defaultSymbol: String? = nil
    /// A picture shown instead of the symbol, e.g. a model's logo; a symbol set in [commands.symbols] wins.
    var image: NSImage? = nil
    /// An app whose icon is shown instead of both, drawn and kept like the icon of the app's own row; a symbol
    /// set in [commands.symbols] wins.
    var iconPath: String? = nil
    /// The prefix of its id when it is not the extension's own, e.g. "ai" for thyra's agent commands.
    var scope: String? = nil
    let run: () -> Void
}

/// An optional feature configured under [extensions.<id>]. An extension only ever adds to the root
/// search: commands listed beside apps (which get hotkeys, usage ranking and the actions menu like any
/// other), and rows computed from the typed text, shown above the apps. Anything bigger, such as a list
/// of its own, is a PanelMode it presents from one of its commands.
///
/// Adding one: conform, add an instance to AppDelegate.allExtensions, and document its table with
/// `enabled = false` in Config.defaultTOML, so it stays off in everyone else's config.
@MainActor
protocol LauncherExtension: AnyObject {
    /// The name of its table, [extensions.<id>].
    static var id: String { get }
    /// Reads its settings; called on launch and whenever the config changes, only while enabled.
    /// Throwing leaves the extension off and logs why.
    func apply(_ settings: ExtensionSettings) throws
    /// Its commands, with ids that are just the name, e.g. "search"; the launcher adds "<id>:" and shows
    /// that as the default name unless the command provides a custom title.
    var commands: [Command] { get }
    /// Rows shown first for a query, e.g. a calculation's answer. Runs on every keystroke (and with an
    /// empty query when the launcher opens), so keep it cheap.
    func lead(for query: String) -> [PanelItem]
    /// Rows shown after the apps and commands, e.g. matching files. Same rules as `lead`.
    func trail(for query: String) -> [PanelItem]
    /// Rows shown after every trail, e.g. agents matching the query (search.agents_last). Same rules as `lead`.
    func last(for query: String) -> [PanelItem]
    /// Everything it has for the root search, for its prefix ([prefix]) typed alone. An extension that needs
    /// text says what to type. With a prefix, the other three get only text typed after it.
    func everything() -> [PanelItem]
    /// The launcher closed.
    func panelDidClose()
    /// It was turned off (or its settings stopped parsing): stop anything it runs in the background.
    func disable()
}

extension LauncherExtension {
    /// "<extension>:<name>", the id of one of its commands (or a row's symbol) in the config.
    static func qualified(_ name: String) -> String { "\(id):\(name)" }

    /// Its commands with their ids qualified; the qualified id is also the name shown, e.g. "spotify:play_pause".
    var qualifiedCommands: [Command] {
        commands.map { var c = $0; c.id = "\(c.scope ?? Self.id):\(c.id)"; return c }
    }
    func apply(_ settings: ExtensionSettings) throws {}
    var commands: [Command] { [] }
    func lead(for query: String) -> [PanelItem] { [] }
    func trail(for query: String) -> [PanelItem] { [] }
    func last(for query: String) -> [PanelItem] { [] }
    func everything() -> [PanelItem] { [] }
    func panelDidClose() {}
    func disable() {}
}

/// What an extension may do to the launcher, handed to it by the app delegate.
@MainActor
struct ExtensionHost {
    /// Shows a mode of the extension's own with this text typed, or closes the panel if that mode is
    /// already showing. Its close key should go back to the root search.
    let present: (PanelMode, _ query: String) -> Void
    /// Shows a mode of the extension's own with this text typed, whatever the panel is showing.
    let show: (PanelMode, _ query: String) -> Void
    /// The view the person is in; nil while the launcher is closed, or open but left for another app.
    var showing: () -> String? = { "" }
    /// For a view that follows later work: ask at once, run when ready. It shows only if the person is still
    /// in the view it was asked from, and says whether it did. A closed launcher stays closed.
    func showLater() -> (PanelMode) -> Bool {
        let from = showing()
        return { mode in
            guard from != nil, showing() == from else { return false }
            show(mode, "")
            return true
        }
    }
    /// Opens (or returns to) the root search with this text typed, the cursor at its end.
    let root: (_ query: String) -> Void
    func backToRoot() { root("") }
    /// Replaces the search text and searches again.
    let setQuery: (String) -> Void
    /// Searches again in place if the panel is showing the named mode, e.g. once data has loaded.
    let refresh: (_ mode: String) -> Void
    /// Pastes the clipboard into the frontmost app (needs Accessibility permission).
    let paste: () -> Void
    /// For a paste that follows later work: ask at once, run when ready. It pastes only if the launcher
    /// is still closed and the same app in front; else the text stays copied.
    var pasteLater: () -> () -> Void = { {} }
    /// The symbol configured under [commands.symbols] for a qualified id, or the fallback.
    let symbol: (_ id: String, _ fallback: String) -> String
    /// Edge length of a row's icon, in points, for making thumbnails.
    let iconPoints: () -> CGFloat
    /// True while the hidden panel is made ready for its next opening. A search then shows nothing to
    /// the user, so it must not start work that repeats.
    let warming: () -> Bool
    /// Everything the root search lists, in two arrays of one length: the keys ("app:<path>",
    /// "command:<id>") and the names shown. The same arrays until the apps or the config change.
    let catalog: () -> (keys: [String], names: [String], descriptions: [String: String])
    /// How many times a catalog key was run, by the launcher or a hotkey, since the counts began.
    let uses: (_ key: String) -> Int
    /// The prefix that the rows of an extension are behind, and the one a command is; empty for none.
    let prefix: (_ kind: String) -> String
    let commandPrefix: (_ id: String) -> String
    /// Every prefix with what it finds, in words.
    let scopes: () -> [(prefix: String, finds: String)]
    /// Opens the root search on a command, wherever it is listed.
    func root(command id: String, _ query: String) { root(Prefixes.typed(commandPrefix(id), query)) }
    /// What is typed in the root search when it lists everything of an extension; empty for one without a prefix.
    func alone(_ kind: String) -> String {
        let prefix = prefix(kind)
        return prefix.isEmpty ? "" : Prefixes.typed(prefix, "")
    }
    /// The root search's own rows for these keys, in this order, `limit` at most. A key that the search
    /// under way already lists by name, or that is not in the catalog, gets no row.
    let catalogRows: (_ keys: [String], _ limit: Int) -> [PanelItem]
    /// The launcher's look under [appearance], for an extension that draws outside the launcher.
    let appearance: () -> Config.Appearance
}
