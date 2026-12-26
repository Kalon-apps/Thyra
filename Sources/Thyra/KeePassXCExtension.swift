import AppKit
import ThyraCore

/// "Search Passwords": the entries of a KeePassXC database, read with keepassxc-cli. Choosing one
/// copies its password (marked concealed, so clipboard history skips it), pastes it and clears it later.
/// The copy keybind (⌘C) copies it and does not paste. ⌘↩ (open_in_app) pastes the user name (paste_other).
/// The master password lives in the keychain (see TypedPasswords) and reaches keepassxc-cli on stdin, never in its arguments.
@MainActor
final class KeePassXCExtension: LauncherExtension {
    static let id = "keepassxc"
    private static let modeName = "keepassxc"
    private let passwords = TypedPasswords(service: "Thyra KeePassXC")

    private let host: ExtensionHost
    private var database = "", keyFile = "", placeholder = ""
    private var paste = true
    private var pasteOther = true
    private var clearAfter = 30.0

    private enum State {
        case idle
        case loading
        case loaded([String])
        case failed(String)
    }
    private var state = State.idle
    /// The database file's modification date when the list was read; a newer file is read again.
    private var listedAt: Date?

    init(host: ExtensionHost) { self.host = host }

    func apply(_ s: ExtensionSettings) throws {
        let db = try s.path("database")
        guard !db.isEmpty else { throw ConfigError("set extensions.keepassxc.database to your .kdbx file") }
        if db != database { state = .idle; listedAt = nil }
        database = db
        keyFile = try s.path("key_file")
        paste = try s.bool("paste")
        pasteOther = try s.bool("paste_other")
        clearAfter = try s.double("clear_after")
        placeholder = try s.string("placeholder")
    }

    var commands: [Command] {
        [Command(id: "search") { [unowned self] in open() }]
    }

    private var name: String { (database as NSString).lastPathComponent }

    /// `again` is a retry from the view itself, which stays; the command's hotkey closes it.
    private func open(again: Bool = false) {
        let show = again ? host.show : host.present
        guard findCLI() != nil else { state = .failed("keepassxc-cli not found: brew install --cask keepassxc"); show(mode, ""); return }
        guard saved != nil else { askForPassword(); return }
        if case .loading = state {} else if stale { load() }
        show(mode, "")
    }

    private var stale: Bool {
        if case .loaded = state { return modified != listedAt }
        return true
    }

    private var modified: Date? {
        try? FileManager.default.attributesOfItem(atPath: database)[.modificationDate] as? Date
    }

    private var mode: PanelMode {
        PanelMode(name: Self.modeName, placeholder: placeholder, search: { [unowned self] q in
            switch state {
            case .idle, .loading:
                return PanelResults([PanelItem(title: "Unlocking \(name)…", keepsOpen: true, busy: true) {}])
            case .failed(let message):
                return PanelResults([PanelItem(title: message, symbol: "xmark.octagon",
                                               kind: ItemKind(label: "Retry", standalone: true), keepsOpen: true) { [unowned self] in
                    state = .idle
                    open(again: true)
                }])
            case .loaded(let entries):
                let shown = q.trimmingCharacters(in: .whitespaces).isEmpty ? entries : Fuzzy.rank(q, entries, limit: .max, name: { $0 })
                let symbol = host.symbol(Self.qualified("search"), "key")
                return PanelResults(count: shown.count) { [unowned self] i in
                    let entry = shown[i]
                    var item = PanelItem(title: entry, symbol: symbol, kind: .password) { [unowned self] in fill(entry, paste: paste) }
                    item.copy = ("Copy Password", { [unowned self] in fill(entry, paste: false) })
                    if pasteOther {
                        item.openInApp = (paste ? "Paste User Name" : "Copy User Name", { [unowned self] in fill(entry, paste: paste, attribute: "UserName") })
                    }
                    return item
                }
            }
        }, onClose: host.backToRoot)
    }

    // MARK: keepassxc-cli

    /// Where keepassxc-cli is; nil when it isn't installed.
    var findCLI: () -> String? = {
        ["/opt/homebrew/bin/keepassxc-cli", "/usr/local/bin/keepassxc-cli",
         "/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs keepassxc-cli off the main thread, the master password on stdin.
    private func run(_ command: String, _ args: [String], password: String) async -> Subprocess.Output {
        guard let cli = findCLI() else { return Subprocess.Output(code: -1, stdout: "", stderr: "keepassxc-cli not found") }
        let key = keyFile.isEmpty ? [] : ["-k", keyFile]
        return await Subprocess.capture(cli, [command] + key + args, input: Data((password + "\n").utf8))
    }

    private func load() {
        guard let password = saved else { state = .idle; return }
        state = .loading
        let stamp = modified
        Task { [weak self] in
            guard let self else { return }
            let r = await run("ls", ["-R", "-f", database], password: password)
            if r.code == 0 {
                state = .loaded(KeePassXC.entries(fromListing: r.stdout))
                listedAt = stamp
            } else {
                state = .failed(failure(r))
                // A wrong master password asks again at once, so the next typing goes into the password field.
                // Not when the launcher was closed meanwhile: the next search asks then.
                if KeePassXC.isWrongPassword(r.stderr), host.showing() == Self.modeName { askForPassword("Wrong master password. Try again."); return }
            }
            host.refresh(Self.modeName)
        }
    }

    private func fill(_ entry: String, paste: Bool, attribute: String = "Password") {
        guard let password = saved else { return }
        let pasteNow = paste ? host.pasteLater() : nil
        Task { [weak self] in
            guard let self else { return }
            let r = await run("show", ["-s", "-a", attribute, database, entry], password: password)
            guard r.code == 0 else { NSLog("thyra: keepassxc: \(failure(r))"); return }
            let text = KeePassXC.attribute(fromShow: r.stdout)
            guard !text.isEmpty else { return }
            SecretClipboard.copy(text, clearAfter: clearAfter)
            pasteNow?()
        }
    }

    /// The message for a failed command; a wrong master password is forgotten so the next try asks again.
    private func failure(_ r: Subprocess.Output) -> String {
        if KeePassXC.isWrongPassword(r.stderr) {
            passwords.delete(database)
            return "Wrong master password for \(name)"
        }
        let line = r.stderr.split(separator: "\n").first { !$0.hasPrefix("Enter password") }
        return line.map(String.init) ?? "keepassxc-cli exited with status \(r.code)"
    }

    // MARK: Master password

    private var saved: String? { passwords.read(database) }

    /// Asks for the master password in the launcher, saves it and lists the database.
    private func askForPassword(_ info: String? = nil) {
        let kept = Keychain.isOpen ? "Thyra keeps the master password in your keychain." : "This copy of Thyra forgets the master password when it ends."
        PanelPrompt(host: host).ask("Unlock \(name)", info ?? kept,
                                    [.secret("Master password")], button: "Unlock") { [unowned self] typed in
            passwords.save(typed[0], database)
            state = .idle
            load()
            host.show(mode, "")
        }
    }
}
