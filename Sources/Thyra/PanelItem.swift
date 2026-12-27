import AppKit
import ThyraCore

/// What sort of thing a result is, shown on the right of its row.
/// Each new source of results (files, snippets, extensions…) adds a constant here.
struct ItemKind: Hashable {
    let label: String
    /// A one-off message such as a brew status: sized on its own rather than widening the shared kind column.
    var standalone = false

    static let application = ItemKind(label: "Application")
    static let command = ItemKind(label: "Command")
    static let color = ItemKind(label: "Color")
    static let calculator = ItemKind(label: "Copy Answer")
    static let url = ItemKind(label: "Open URL")
    static let link = ItemKind(label: "Link")
    static let password = ItemKind(label: "Password")
}

/// Something a global hotkey can be bound to; written to [hotkeys.apps] or [hotkeys.commands].
enum HotkeyTarget: Hashable {
    case app(String)
    case command(String)
}

/// One result row: what it shows and what choosing it does.
struct PanelItem {
    let title: String
    /// A file whose Finder icon is shown.
    var iconPath: String? = nil
    /// Shown when there is no icon path: an SF Symbol name or short text.
    var symbol: String? = nil
    /// A ready-made icon, e.g. a color swatch; used when there is no icon path.
    var image: NSImage? = nil
    /// Large text in a grid cell. Defaults to the title when omitted.
    var gridText: String? = nil
    /// A second line below the selected cell's title.
    var gridDetail: String? = nil
    /// Shown on the right; nil shows nothing.
    var kind: ItemKind? = nil
    /// Aliases of an app or a command, shown in small boxes after the title.
    var aliases: [String] = []
    /// Key caps shown just left of the kind, e.g. an AeroSpace binding for an app. Display only.
    var shortcut: [String]? = nil
    /// A file whose icon goes left of the key caps: the app that defines a suggested shortcut, e.g. AeroSpace.
    var shortcutBadge: String? = nil
    /// What a hotkey set from the actions menu would open; nil means the item can't have one.
    var hotkeyTarget: HotkeyTarget? = nil
    /// Run without closing the panel, e.g. for commands whose effect you want to see in place.
    var keepsOpen = false
    /// Give focus back to the previous app on close; false for items that bring another app forward.
    var restoresFocus = true
    /// Quits, force quits or restarts the item's app and returns a message; nil for items that aren't apps.
    var quit: ((AppControl) -> String)? = nil
    /// Whether quitting applies right now (the app is running).
    var isRunning: () -> Bool = { false }
    /// Show a spinner instead of the icon.
    var busy = false
    /// A coding agent at work: the title in the working color after a turning ring, as Herdr shows it.
    var working = false
    /// A blocked agent: its title in the blocked_agent color.
    var blockedAgent = false
    /// What the detail pane shows while this is selected, in modes with one.
    var detail: (() -> PanelDetail)? = nil
    /// What the open_in_app keybind (⌘↩) does, and its name in the footer: shows the item in the app it lives in.
    var openInApp: (title: String, run: () -> Void)? = nil
    /// What the close_agent keybind (⌘W on an agent or its terminal preview) does: closes the agent's pane.
    var closeAgent: (title: String, run: () -> Void)? = nil
    /// What the save_link keybind does on a web address, and its name in the menu ("Save Link" or
    /// "Remove Link"); returns a message for the footer.
    var saveLink: (title: String, run: () -> String)? = nil
    /// What the uninstall keybind does on an app: opens the view of what uninstalling it removes.
    var uninstall: (() -> Void)? = nil
    /// What the bury keybind does on an app or a command: hides it from the root search; returns a message for the footer.
    var bury: (() -> String)? = nil
    /// What the disable_command keybind does on a command: turns it off; returns a message for the footer.
    var disable: (() -> String)? = nil
    /// What the set_alias keybind does on a saved link: opens the view that takes its alias.
    var setAlias: (() -> Void)? = nil
    /// What the copy keybind (⌘C) does, and its name in the footer: copies what Enter pastes, with no paste, or a directory's path.
    var copy: (title: String, run: () -> Void)? = nil
    /// The name of the main action in the Actions menu.
    var launchTitle = "Open"
    /// What the force_quit keybind and the Force Kill menu action do for a process.
    var forceKill: (() -> Void)? = nil
    /// Context actions offered in ⌘K and through their own shortcuts.
    var extraActions: [PanelAction] = []
    /// What dragging the row to another app hands over, asked for when the drag begins; empty when it is gone.
    /// nil means the row can't be dragged.
    var drag: (() -> [NSPasteboardWriting])? = nil
    let action: () -> Void

    /// A row that only says something, such as what to type; Enter does nothing.
    static func hint(_ text: String) -> PanelItem { PanelItem(title: text, symbol: "text.cursor", keepsOpen: true) {} }

    /// Files and folders for a drag: their places only, without those that are gone.
    static func files(_ paths: [String]) -> [NSPasteboardWriting] {
        paths.filter(FileManager.default.fileExists(atPath:)).map { NSURL(fileURLWithPath: $0) }
    }

    /// The copy action of a directory: puts its full path on the clipboard.
    static func copyPath(_ path: String) -> (title: String, run: () -> Void) {
        ("Copy Path", {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        })
    }
}

struct PanelAction {
    let title: String
    let shortcut: KeyCombo?
    let run: () -> Void
}

/// What the pane beside the list shows for the selected item, in modes that have one.
struct PanelDetail {
    enum Preview {
        case text(String)
        /// A terminal's text in a fixed-width font, its last lines showing, each cut at the pane's edge.
        case terminal(String)
        case image(URL, decrypt: (@Sendable (Data) -> Data?)? = nil)
        /// A page of its own that fills the pane; made when it is shown and let go of afterwards.
        case page(@MainActor (NSRect, Config.Appearance, NSFont) -> NSView)
    }
    /// Says when the pane shows something else, so moving to another row with the same detail does nothing.
    let id: String
    let preview: Preview
    /// Details of one group (an agent's terminal as it changes) keep the terminal preview's scroll.
    var group: String? = nil
    /// A text preview breaks its lines between words, as prose reads; false breaks them anywhere, so
    /// copied text with long unbroken runs (a path, a key) fills the lines.
    var wrapsWords = false
    /// Label and value rows under "Information"; a value may have a file whose icon goes beside it.
    var information: [(label: String, value: String, iconPath: String?)] = []
}

/// The results of a search. Rows are made only when they are shown, so a search that matches
/// hundreds of items builds the dozen on screen.
final class PanelResults {
    let count: Int
    /// Stable IDs for lists that can change order while the panel is open.
    let selectionIDs: [String]?
    /// The first row stays highlighted while rows arrive, until someone moves to another.
    var startsOnTop = false
    /// Whether someone moved the highlight since the last search.
    var moved = false
    /// What was searched when it is not everything, such as "Saved links"; shown beside the typed text.
    var scope = ""
    private let make: ((Int) -> PanelItem)?
    private let items: [PanelItem]
    private var made: [Int: PanelItem] = [:]

    init(count: Int, selectionIDs: [String]? = nil, make: @escaping (Int) -> PanelItem) {
        self.count = count
        self.selectionIDs = selectionIDs
        self.make = make
        self.items = []
    }

    init(_ items: [PanelItem], selectionIDs: [String]? = nil) {
        self.count = items.count
        self.selectionIDs = selectionIDs
        self.make = nil
        self.items = items
    }

    static var empty: PanelResults { PanelResults([]) }

    var isEmpty: Bool { count == 0 }
    var first: PanelItem? { count > 0 ? self[0] : nil }

    subscript(index: Int) -> PanelItem {
        guard let make else { return items[index] }
        if let item = made[index] { return item }
        // Typically a page is read in one go. Avoid moving the large PanelItems through
        // a succession of growing hash tables on each edit.
        if made.isEmpty { made.reserveCapacity(min(count, 12)) }
        let item = make(index)
        made[index] = item
        return item
    }
}

/// What to do to a running app.
enum AppControl { case quit, forceQuit, restart }

/// What the panel is currently searching, e.g. apps or clipboard history.
struct PanelMode {
    let name: String
    let placeholder: String
    /// Called with the query on open (empty), on every edit and on requery.
    let search: (String) -> PanelResults
    /// What the close keybind does; nil closes the panel. Sub-views use it to go back to the root.
    var onClose: (() -> Void)? = nil
    /// The list takes the left part and the selected item's detail the rest.
    var showsDetail = false
    /// With showsDetail, the detail takes the whole panel and the list is hidden; keys still act on its rows.
    var detailOnly = false
    /// The typed text is a secret, e.g. a master password: the field shows dots.
    var secret = false
    /// The panel stays open when focus moves to another window or app, whatever close_on_focus_loss
    /// says: for something to read while working elsewhere, e.g. a definition.
    var staysOpen = false
    /// Target cell size in points. Set it to show a grid instead of a list or detail pane.
    var gridCellSize: (() -> Double)? = nil
    /// Stops work when the panel is hidden or switches to another mode.
    var onLeave: (() -> Void)? = nil
    /// Requires a fresh key press for a confirmation.
    var allowsLaunchRepeat = true
    /// Its rows are on/off switches: keybinds.toggle flips the selected one instead of typing.
    var toggles = false
}
