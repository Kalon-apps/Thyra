import Foundation

extension Config {
    /// [show]: which kinds of rows the root search has.
    public struct Show: Equatable {
        public var apps: Bool
        /// Commands that do something on this Mac: everything that isn't the launcher's own or yours.
        public var macCommands: Bool
        /// The launcher's own commands, thyra:*.
        public var launcherCommands: Bool
        /// Commands from [scripts], [link_groups] and the commands folder.
        public var ownCommands: Bool
        public var links: Bool
        public var webAddresses: Bool
        public var fallbacks: Bool
        /// What a row is, on its right: Application, Command, Link…
        public var labels: Bool
        /// Beginnings of command ids; the commands with such an id are left out.
        public var hide: [String]
    }

    /// Whether the root search lists a command. One it leaves out keeps its hotkeys.
    public func listsCommand(_ id: String) -> Bool {
        if show.hide.contains(where: { !$0.isEmpty && id.hasPrefix($0) }) { return false }
        switch kind(ofCommand: id) {
        case "launcher_commands": return show.launcherCommands
        case "own_commands": return show.ownCommands
        default: return show.macCommands
        }
    }

    /// The kind of row a command is, by its name under [show] and [prefix].
    private func kind(ofCommand id: String) -> String {
        if id.hasPrefix("thyra:") { return "launcher_commands" }
        let own = id.hasPrefix("script:") || (id.hasSuffix(":search") && linkGroups[String(id.dropLast(":search".count))] != nil)
        return own ? "own_commands" : "mac_commands"
    }

    /// The prefix that a command is listed behind; empty for one in the normal list.
    public func prefix(ofCommand id: String) -> String { prefixes.prefix(ofCommand: id, kind: kind(ofCommand: id)) }

    public struct Search {
        public var paths: [String]
        public var maxDepth: Int
        /// Show the app list before anything is typed.
        public var expanded: Bool
        /// Order results by how often and recently they were launched.
        public var rankByUsage: Bool
        /// With text typed, matching agents come after apps, commands, settings and files.
        public var agentsLast: Bool
        /// The most characters of an agent's folder on the right of its row; 0 = all of it.
        public var agentFolder: Int
        /// The root search opens with the text it had when the launcher closed.
        public var keepQuery: Bool
        /// Saved links can have aliases: `alias address` saves one, and the alias finds the link.
        public var linkAliases: Bool
        /// Saved links show the icon of their site (its favicon), fetched when the link is saved.
        public var linkFavicons: Bool
        /// Typed words that don't match in their order match in any order.
        public var anyWordOrder: Bool
        /// Command ids listed last in the root search for any typed text, also text that matches nothing.
        public var fallbacks: [String]
    }

    public struct Appearance {
        public var width: Double
        /// Full height when expanded; the most it grows to otherwise.
        public var height: Double
        public var topOffset: Double
        public var rowHeight: Double
        public var padding: Double
        public var font: String
        public var fontSize: Double
        public var background: RGBA
        public var foreground: RGBA
        public var dimmed: RGBA
        /// Color of UI accents: running apps' kind, highlighted messages.
        public var accent: RGBA
        /// Color of the command symbols; accent unless set.
        public var symbols: RGBA
        /// Title and spinner of an agent that is working, as Herdr shows one.
        public var working: RGBA
        /// Title of an agent that is blocked: it waits for you.
        public var blockedAgent: RGBA
        public var selection: RGBA
        public var border: RGBA
        public var borderWidth: Double
        public var cornerRadius: Double
        /// Liquid glass behind the window, tinted with background; NSVisualEffectView blur before macOS 26.
        public var glass: Bool
        public var showIcons: Bool
        /// The bar along the bottom showing the actions shortcut and messages.
        public var footer: Bool
        /// An agent's terminal preview scales its text so the widest line fills the preview, up to fontSize.
        public var terminalFit: Bool
        /// Which bottom corner the actions menu opens in: "left" or "right".
        public var actionsMenu: String
        /// The actions menu has a search field that takes the typing while the menu is open.
        public var actionsSearch: Bool
        public var placeholder: String
    }

    public struct Keybinds {
        public var next: [KeyCombo]
        public var previous: [KeyCombo]
        public var launch: [KeyCombo]
        public var close: [KeyCombo]
        /// Clear the search text; with none, the key does its other action.
        public var clear: [KeyCombo]
        /// In a submenu: go up one level with the search text cleared, before clear and close.
        public var back: [KeyCombo]
        /// Open the actions menu for the selected item.
        public var actions: [KeyCombo]
        /// Skip the menu and record a hotkey for the selected item.
        public var setHotkey: [KeyCombo]
        /// Quit the selected app if it is running.
        public var quit: [KeyCombo]
        /// Force quit the selected running app or ask before sending SIGKILL to a process.
        public var forceQuit: [KeyCombo]
        /// Quit the selected app and open it again once it has exited.
        public var restart: [KeyCombo]
        /// Make the text and rows bigger (fewer rows fit) or smaller (more fit), or go back to the configured size.
        public var zoomIn: [KeyCombo]
        public var zoomOut: [KeyCombo]
        public var zoomReset: [KeyCombo]
        /// Move the list and the selection up or down by a third of the rows on screen.
        public var scrollUp: [KeyCombo]
        public var scrollDown: [KeyCombo]
        /// Show or hide coding agents (Rex, Herdr) in the root search.
        public var toggleAgents: [KeyCombo]
        /// Show the selected item in the app it lives in, e.g. a coding agent in Rex or Herdr.
        public var openInApp: [KeyCombo]
        /// In a list of on/off rows (thyra:extensions): flip the selected one, like launch.
        public var toggle: [KeyCombo]
        /// In an agent's terminal preview, close the agent's pane in the app it runs in (Rex).
        public var closeAgent: [KeyCombo]
        /// Save the selected web address, or remove a saved one; saved links show in the root search.
        public var saveLink: [KeyCombo]
        /// On a saved link: open a view that takes the link's alias.
        public var setAlias: [KeyCombo]
        /// On a password: copy it and do not paste it.
        public var copy: [KeyCombo]
        /// On an app, with the uninstall extension on: show what uninstalling it removes.
        public var uninstall: [KeyCombo]
        /// On a command: add it to commands.disabled, so it is not listed and its hotkeys do nothing.
        public var disableCommand: [KeyCombo]
        /// On an app or a command: add it to [buried], so the root search leaves it out.
        public var bury: [KeyCombo]
    }

    public struct ColorPicker {
        /// nil when no global shortcut is set.
        public var hotkey: KeyCombo?
        public var format: ColorFormat
        public var maxItems: Int
        public var placeholder: String
    }
}
