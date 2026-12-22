import AppKit
import RaymarchCore

/// The panel for raymarch-vault, a password manager that is a program of its own (VaultClient runs it).
/// It has the files, the open key, the sync and the browser socket; this has the views, the clipboard and
/// the lock policy. passwords:search lists the entries; Enter pastes the password, as keepassxc:search
/// does, and ⌘↩ (open_in_app) pastes the user name (paste_other). passwords:username pastes the user name,
/// and ⌘↩ the password.
/// A master password unlock lasts unlock_days (7 by default), across sleep, screen lock and restarts: the
/// vault's key is kept until then in a keychain item that only this app reads without a prompt, and goes
/// only to the raymarch-vault it came from, by its code signature.
/// auto_lock_after and lock_on_sleep lock it sooner; passwords:lock locks it now.
@MainActor
final class PasswordsExtension: LauncherExtension {
    typealias Entry = VaultPlugin.Entry
    typealias Finding = VaultPlugin.Finding

    static let id = "passwords"
    private static let searchName = "passwords", statusName = "passwords-status", sitesName = "passwords-sites"
    private static let keychainService = "Raymarch Vault"
    private static let missing = "raymarch-vault not found: brew install sylvanfranklin/raymarch/raymarch-vault, or set extensions.passwords.cli"
    private static let browserActions = ["next", "previous", "fill", "close", "open", "save", "dismiss"]

    private let host: ExtensionHost
    private let connect: @MainActor (String) -> VaultConnection?
    private var paste = true
    /// paste_other: ⌘↩ (keybinds.open_in_app) on an entry pastes the other field.
    private var pasteOther = true
    private var clearAfter = 30.0
    private var placeholder = ""
    private var syncs = true
    private var keepassxcDatabase = "", keepassxcKeyFile = ""
    private var browser = true
    /// audit_plaintext: passwords:audit shows the passwords, and asks for the master password each time it opens.
    private var auditPlaintext = true
    /// The master password was typed for passwords:audit since the launcher opened.
    private var auditUnlocked = false

    private var cli = ""
    private var client: VaultClient?
    /// What "configure" sends. A change of the ones in 'place' locks the vault.
    private var settings: [String: Any] = [:]
    private var place: [String] = []
    /// The id of the vault on this device; nil when there is none.
    private var vaultID: String?
    /// The program starts, or opens the vault with the kept key: what waits for the end of that.
    private var opening = false
    private var waiting: [() -> Void] = []
    private var launched = Date.distantPast
    /// Why raymarch-vault does not run.
    private var problem: String?

    /// The open vault; nil while it is locked.
    private var vault: VaultPlugin.State?
    /// The state that came before the reply that says the vault is open.
    private var arrived: VaultPlugin.State?
    /// auto_lock_after: seconds of inactivity until the vault locks; 0 = never.
    private var autoLockAfter = 0.0
    /// unlock_days: how long a master password unlock lasts; 0 = until Raymarch quits, with no key kept.
    private var unlockDays = 7.0
    /// lock_on_sleep: sleep, screen lock and a switch of user lock the vault.
    private var lockOnSleep = false
    /// When the current unlock ends.
    private var unlockedUntil = Date.distantFuture
    private var lastActivity = Date.distantPast
    private var lockTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var sessionGeneration = UUID()
    /// The vault's entries, by title.
    private var entries: [Entry] { vault?.entries ?? [] }

    /// 'connect' gives the program for the configured path; nil when it is not installed.
    init(host: ExtensionHost, connect: @escaping @MainActor (String) -> VaultConnection? = { VaultProcess.find($0).map { VaultProcess(path: $0) } }) {
        self.host = host
        self.connect = connect
    }

    private func observeSession() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleepLock() }
            })
        }
        screenObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.sleepLock() } }
    }

    private func sleepLock() {
        guard lockOnSleep else { return }
        forget()
        automaticLock()
    }

    /// The time the vault may stay open with no activity, the browser's too.
    private var sessionTimeout: TimeInterval {
        let left = max(1, unlockedUntil.timeIntervalSinceNow)
        return autoLockAfter > 0 ? min(autoLockAfter, left) : left
    }

    private func activity() {
        guard vault != nil else { return }
        lastActivity = Date()
        client?.ask("touch", ["timeout": sessionTimeout])
    }

    /// The key that an unlock keeps in the keychain, when that unlock was made, and the code signature of
    /// the raymarch-vault that gave it.
    private struct SavedKey: Codable {
        var key: Data
        var unlocked: Date
        var program: String?
    }

    /// Removes the kept key: the next use asks for the master password.
    private func forget() {
        if let vaultID { Keychain.delete(service: Self.keychainService, account: vaultID) }
    }

    // MARK: The program

    /// Starts raymarch-vault when it does not run, and opens the vault with the kept key.
    private func launch() {
        guard client == nil else { return }
        guard let connection = connect(cli) else { problem = Self.missing; return }
        let new = VaultClient(connection, event: { [weak self] in self?.handle($0) }, ended: { [weak self] in self?.stopped($0) })
        do { try new.start() } catch {
            problem = "raymarch-vault did not start: \(error.localizedDescription)"
            return
        }
        problem = nil
        launched = Date()
        client = new
        configure()
    }

    private func configure() {
        guard let client else { return }
        opening = true
        let generation = sessionGeneration
        client.ask("configure", settings) { [weak self] reply in
            guard let self, self.client === client else { return }
            switch reply {
            case .success(let line):
                vaultID = line.vault
                if unlockDays == 0 { forget() }
                // Locked in the meantime: it stays locked.
                if vault != nil || generation != sessionGeneration || !restore() { opened() }
            case .failure: opened()
            }
        }
    }

    private func opened() {
        opening = false
        let due = waiting
        waiting = []
        for then in due { then() }
    }

    /// It stopped by itself.
    private func stopped(_ why: VaultClient.Problem) {
        NSLog("raymarch: passwords: \(why)")
        let wasOpen = vault != nil
        client = nil
        problem = why.description
        let due = waiting
        close()
        if wasOpen { host.clearSecrets() }
        // Once a minute at most, so one that always stops is not started forever.
        if wasOpen, Date().timeIntervalSince(launched) > 60 { launch() }
        for then in due { then() }
    }

    /// An update replaced the program: run the new one, so a browser's host is the same build.
    private func relaunchIfOutdated() {
        guard let client, client.outdated else { return }
        client.stop()
        self.client = nil
        close()
        launch()
    }

    private func handle(_ line: VaultPlugin.Line) {
        switch line.event {
        case "state":
            guard let state = line.state else { return }
            if vault == nil { arrived = state } else { vault = state; host.refresh(Self.searchName) }
        case "sync":
            syncing = line.syncing == true
            if !syncing {
                syncProblem = line.problem
                results = line.devices ?? []
                lastSync = Date()
            }
            host.refresh(Self.statusName)
        case "activity": activity()
        case "log": NSLog("raymarch: passwords: \(line.text ?? "")")
        default: break
        }
    }

    /// Opens the vault with the kept key while its unlock lasts; false when there is none to try. A key
    /// that is out of date, or came from another program than the one that runs, is removed.
    private func restore() -> Bool {
        guard unlockDays > 0, let vaultID, let client else { return false }
        guard let data = Keychain.readData(service: Self.keychainService, account: vaultID) else { return false }
        guard let saved = try? JSONDecoder().decode(SavedKey.self, from: data),
              saved.unlocked <= Date(), Date() < saved.unlocked.addingTimeInterval(unlockDays * 86400),
              let program = client.identity, saved.program == program else {
            forget()
            return false
        }
        unlockedUntil = saved.unlocked.addingTimeInterval(unlockDays * 86400)
        lastActivity = Date()
        let generation = sessionGeneration
        client.ask("open", ["key": saved.key.base64EncodedString(), "timeout": sessionTimeout]) { [weak self] reply in
            guard let self, self.client === client, generation == sessionGeneration else { return }
            switch reply {
            case .success(let line): use(line, unlocked: saved.unlocked, keep: false)
            case .failure(let why):
                if why.wrongPassword { forget() }
            }
            opened()
        }
        return true
    }

    private func automaticLock() {
        sessionGeneration = UUID() // cancels pending unlock/setup callbacks as well
        close()
        SecretClipboard.clearOwned()
        host.clearSecrets()
    }

    func apply(_ s: ExtensionSettings) throws {
        let dir = try s.path("dir")
        let port = try s.int("port")
        guard (1024...65535).contains(port) else { throw ConfigError("'extensions.passwords.port' must be from 1024 to 65535") }
        syncs = try s.bool("sync")
        let every = try s.double("sync_interval")
        let program = try s.path("cli")
        paste = try s.bool("paste")
        pasteOther = try s.bool("paste_other")
        clearAfter = try s.double("clear_after")
        autoLockAfter = try s.double("auto_lock_after")
        guard autoLockAfter == 0 || (30...86400).contains(autoLockAfter) else {
            throw ConfigError("'extensions.passwords.auto_lock_after' must be 0 or from 30 to 86400 seconds")
        }
        let days = try s.double("unlock_days")
        guard (0...365).contains(days) else { throw ConfigError("'extensions.passwords.unlock_days' must be from 0 to 365") }
        unlockDays = days
        lockOnSleep = try s.bool("lock_on_sleep")
        let confirm = try s.bool("browser_confirm")
        observeSession()
        placeholder = try s.string("placeholder")
        keepassxcDatabase = try s.path("keepassxc_database")
        keepassxcKeyFile = try s.path("keepassxc_key_file")
        browser = try s.bool("browser")
        auditPlaintext = try s.bool("audit_plaintext")
        var keys: [String: [String]] = [:]
        for action in Self.browserActions {
            keys[action] = try s.strings("browser_" + action).map { text in
                guard let combo = try KeyCombo(parsing: text).configString else { throw ConfigError("'\(text)' can't be a key of 'extensions.passwords.browser_\(action)'") }
                return combo
            }
        }
        var theme: [String: String] = [:]
        if try s.bool("browser_theme") {
            let a = host.appearance()
            theme = a.browserTheme(family: a.font.isEmpty ? "" : NSFont(name: a.font, size: a.fontSize)?.familyName ?? "")
        }
        settings = ["dir": dir, "port": port, "sync": syncs, "sync_interval": every, "browser": browser, "browser_confirm": confirm,
                    "keys": keys, "theme": theme]
        // The program locks the vault when one of these changes.
        let here = [dir, "\(port)", "\(syncs)", "\(every)"]
        if here != place { close() }
        place = here
        if program != cli { client?.stop(); client = nil; close() }
        cli = program
        if unlockDays == 0 { forget() }
        // An unlock that lasts opens the vault at once, so the browser and the sync work from the start.
        if client == nil { launch() } else { configure() }
    }

    func panelDidClose() {
        auditUnlocked = false
        waiting = []
        if vault == nil, !opening { sessionGeneration = UUID() }
    }

    func disable() {
        forget()
        automaticLock()
        client?.stop()
        client = nil
        vaultID = nil
        opening = false
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        if let screenObserver { DistributedNotificationCenter.default().removeObserver(screenObserver) }
        screenObserver = nil
    }

    var commands: [Command] {
        [Command(id: "search") { [unowned self] in open(.password) },
         Command(id: "username") { [unowned self] in open(.username) },
         Command(id: "add", keepsOpen: true) { [unowned self] in add() },
         Command(id: "sync", keepsOpen: true) { [unowned self] in showSync() },
         Command(id: "import", keepsOpen: true) { [unowned self] in chooseImport() },
         Command(id: "browser_setup", keepsOpen: true) { [unowned self] in browserSetup() },
         Command(id: "sites", keepsOpen: true) { [unowned self] in showSites() },
         Command(id: "audit", keepsOpen: true) { [unowned self] in openAudit() },
         Command(id: "lock", keepsOpen: true) { [unowned self] in lock() }]
    }

    // MARK: Search

    private enum Field { case password, username }
    private var field = Field.password

    private func open(_ f: Field) {
        guard unlockSaved() else {
            ready { [unowned self] in
                field = f
                host.show(searchMode, "")
            }
            return
        }
        field = f
        host.present(searchMode, "")
        if syncs, Date().timeIntervalSince(lastSync ?? .distantPast) >= 30 { client?.ask("sync") }
    }

    private var searchMode: PanelMode {
        PanelMode(name: Self.searchName, placeholder: placeholder, search: { [unowned self] q in
            guard vault != nil else {
                return PanelResults([PanelItem(title: "The vault is locked", symbol: "lock",
                                               kind: ItemKind(label: "Unlock", standalone: true), keepsOpen: true) { [unowned self] in
                    ready { [unowned self] in host.show(searchMode, "") }
                }])
            }
            if entries.isEmpty {
                return PanelResults([
                    PanelItem(title: "The vault is empty", symbol: "tray", keepsOpen: true) {},
                    PanelItem(title: "Import from KeePassXC", symbol: "square.and.arrow.down", keepsOpen: true) { [unowned self] in importKeePassXC() },
                    PanelItem(title: "Import from Proton Pass", symbol: "square.and.arrow.down.on.square", keepsOpen: true) { [unowned self] in importProtonPass() },
                    PanelItem(title: "Import from Apple Passwords", symbol: "apple.logo", keepsOpen: true) { [unowned self] in importApplePasswords() },
                ])
            }
            let shown = PasswordList.search(q, entries: entries, title: \.title, username: \.username)
            let wanted = field
            // A row shows what Enter pastes.
            let symbol = wanted == .password ? "key" : "person"
            return PanelResults(count: shown.count) { [unowned self] i in
                let e = shown[i]
                let title = PasswordList.entryTitle(e.title, url: e.url, username: e.username)
                let text = wanted == .password ? e.password : e.username
                var item = PanelItem(title: title, symbol: symbol,
                                     kind: e.username.isEmpty || e.username == title ? .password : ItemKind(label: e.username, standalone: true)) { [unowned self] in
                    fill(text, paste: paste)
                }
                // The copy keybind (⌘C) copies the same text and does not paste it.
                if !text.isEmpty {
                    item.copy = (wanted == .password ? "Copy Password" : "Copy User Name", { [unowned self] in fill(text, paste: false) })
                }
                // ⌘↩ (open_in_app) pastes the other field: the user name from passwords:search.
                let other = wanted == .password ? e.username : e.password
                if pasteOther, !other.isEmpty {
                    let verb = paste ? "Paste" : "Copy"
                    item.openInApp = (wanted == .password ? "\(verb) User Name" : "\(verb) Password", { [unowned self] in fill(other, paste: paste) })
                }
                item.extraActions = auditActions(e) { [unowned self] in host.refresh(Self.searchName) }
                return item
            }
        }, onClose: host.backToRoot)
    }

    private func fill(_ text: String, paste: Bool) {
        guard !text.isEmpty, unlockSaved() else { return }
        SecretClipboard.copy(text, clearAfter: clearAfter)
        if paste { host.paste() }
    }

    // MARK: Unlocking

    private var prompt: PanelPrompt { PanelPrompt(host: host, namespace: "passwords") }

    /// Runs 'then' with the vault open. A locked one asks for the master password first, in the
    /// launcher; with no vault on this device, the setup starts and 'then' does not run.
    private func ready(launching: Bool = true, _ then: @escaping () -> Void) {
        if unlockSaved() { then(); return }
        if launching, client == nil { launch() }
        if opening {
            show([Row(title: "Opening the vault…", busy: true)])
            // One that stopped in the meantime is not started again by itself.
            waiting.append { [unowned self] in ready(launching: false, then) }
            return
        }
        if client == nil {
            failed(problem ?? Self.missing) { [unowned self] in ready(then) }
            return
        }
        if vaultID == nil { setUp(); return }
        askUnlock(unlockInfo, then)
    }

    private var unlockInfo: String {
        guard unlockDays > 0 else { return "Unlock until Raymarch quits. The key is kept in memory only." }
        let span = unlockDays == 1 ? "1 day" : unlockDays < 1 ? "\(Int(unlockDays * 24)) hours" : "\(Int(unlockDays)) days"
        return "Unlock for \(span), also across sleep and restarts. The key is kept in this app's keychain item until then."
    }

    /// Whether the vault is open and its unlock still lasts.
    private func unlockSaved() -> Bool {
        relaunchIfOutdated()
        guard vault != nil else { return false }
        let idle = autoLockAfter > 0 && Date().timeIntervalSince(lastActivity) >= autoLockAfter
        guard Date() < unlockedUntil, !idle else { forget(); automaticLock(); return false }
        activity()
        return true
    }

    /// The timeout of an unlock made now.
    private var newTimeout: TimeInterval {
        let whole = unlockDays > 0 ? unlockDays * 86400 : 365 * 86400
        return autoLockAfter > 0 ? min(autoLockAfter, whole) : whole
    }

    /// Asks raymarch-vault, and gives the reply only while the session is the one that asked.
    private func ask(_ op: String, _ fields: [String: Any] = [:], _ done: @escaping (Result<VaultPlugin.Line, VaultClient.Problem>) -> Void = { _ in }) {
        guard let client else {
            done(.failure(.init(code: "ended", description: problem ?? Self.missing)))
            return
        }
        let generation = sessionGeneration
        client.ask(op, fields) { [weak self] reply in
            guard let self, generation == sessionGeneration else { return }
            done(reply)
        }
    }

    private func askUnlock(_ info: String, _ then: @escaping () -> Void) {
        prompt.ask("Unlock the vault", info, [.secret("Master password")], button: "Unlock") { [unowned self] typed in
            show([Row(title: "Unlocking…", busy: true)])
            ask("unlock", ["password": typed[0], "timeout": newTimeout]) { [unowned self] reply in
                switch reply {
                case .success(let line): use(line); then()
                case .failure(let why) where why.wrongPassword: askUnlock("Wrong master password. Try again.", then)
                case .failure(let why): failed("The vault did not open: \(why)") { [unowned self] in askUnlock("Type the master password again.", then) }
                }
            }
        }
    }

    /// 'unlocked': when the master password was typed. 'keep': keep the key in the keychain until the
    /// unlock ends.
    private func use(_ line: VaultPlugin.Line, unlocked: Date = Date(), keep: Bool = true) {
        unlockedUntil = unlockDays > 0 ? unlocked.addingTimeInterval(unlockDays * 86400) : .distantFuture
        vaultID = line.vault ?? vaultID
        if keep, let vaultID {
            if unlockDays > 0, let key = line.key, let program = client?.identity,
               let data = try? JSONEncoder().encode(SavedKey(key: key, unlocked: unlocked, program: program)) {
                Keychain.saveData(data, service: Self.keychainService, account: vaultID)
            } else { forget() }
        }
        if let damaged = line.damaged, damaged > 0 { NSLog("raymarch: passwords: \(damaged) entry files did not open") }
        vault = arrived ?? VaultPlugin.State()
        arrived = nil
        activity()
        lockTimer?.invalidate()
        let timer = Timer(timeInterval: autoLockAfter > 0 ? 1 : 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.vault != nil else { return }
                self.relaunchIfOutdated()
                guard self.vault != nil else { return }
                let idle = self.autoLockAfter > 0 && Date().timeIntervalSince(self.lastActivity) >= self.autoLockAfter
                if idle || Date() >= self.unlockedUntil { self.forget(); self.automaticLock() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        lockTimer = timer
    }

    /// Locks the vault and forgets what came from it.
    private func close() {
        sessionGeneration = UUID()
        lockTimer?.invalidate()
        lockTimer = nil
        // Nothing that was sent before the lock may stay.
        client?.ask("lock") { [weak self] _ in if self?.vault == nil { self?.arrived = nil } }
        opening = false
        waiting = []
        auditUnlocked = false
        settingUp = false
        vault = nil
        arrived = nil
        lastSync = nil
        results = []
        syncing = false
    }

    private func lock() {
        forget()
        automaticLock()
        show([Row(title: "The vault is locked: the next use asks for the master password", symbol: "lock")])
    }

    private var settingUp = false

    /// No vault on this device: joins the one another device has, or makes a new one.
    private func setUp() {
        guard !settingUp else { return }
        settingUp = true
        show([Row(title: "Looking for a vault on your other devices…", busy: true)])
        ask("find") { [unowned self] reply in
            settingUp = false
            guard vault == nil, vaultID == nil else { return }
            switch reply {
            case .success(let line): if let device = line.device { join(device) } else { create() }
            case .failure(let why): failed("\(why)") { [unowned self] in setUp() }
            }
        }
    }

    private func noVault() {
        show([Row(title: "No vault on this device", symbol: "lock", label: "Set up") { [unowned self] in setUp() }])
    }

    private func join(_ device: String, _ info: String? = nil) {
        prompt.ask("Join the vault of \(device)", info ?? "\(device) has a vault. Type its master password to use it on this device too.",
                   [.secret("Master password")], button: "Join", cancel: { [unowned self] in noVault() }) { [unowned self] typed in
            show([Row(title: "Joining the vault…", busy: true)])
            ask("join", ["password": typed[0], "timeout": newTimeout]) { [unowned self] reply in
                switch reply {
                case .success(let line): use(line); host.show(searchMode, "")
                case .failure(let why) where why.wrongPassword: join(device, "Wrong master password. Try again.")
                case .failure(let why): failed("\(why)", more: [Row(title: "Look for a vault again", symbol: "arrow.clockwise") { [unowned self] in setUp() }])
                }
            }
        }
    }

    private func create(_ info: String? = nil) {
        let first = "None of your other devices that are on has a vault. This makes a new one. If another device has one, close this and wake that device. Choose a master password. It can't be recovered."
        prompt.ask("Make a new vault", info ?? first, [.secret("Master password"), .secret("Master password again")], button: "Make",
                   cancel: { [unowned self] in noVault() }) { [unowned self] typed in
            guard typed[0] == typed[1] else { create("The two did not match. Try again."); return }
            show([Row(title: "Making the vault…", busy: true)])
            ask("create", ["password": typed[0], "timeout": newTimeout]) { [unowned self] reply in
                switch reply {
                case .success(let line): use(line); host.show(searchMode, "")
                case .failure(let why):
                    failed("\(why)", more: [Row(title: "Look for a vault again", symbol: "arrow.clockwise") { [unowned self] in
                        // A vault may have shown up in the meantime: read its id again.
                        configure()
                        ready { [unowned self] in host.show(searchMode, "") }
                    }]) { [unowned self] in create() }
                }
            }
        }
    }

    // MARK: Adding

    private func add() {
        ready { [unowned self] in
            ask("generate") { [unowned self] reply in
                switch reply {
                case .success(let line): add(password: line.password ?? "")
                case .failure(let why): failed("\(why)")
                }
            }
        }
    }

    private func add(password: String) {
        prompt.ask("New vault entry", "The password is a new random one. Type over it to use another.",
                   [.text("Title"), .text("User name"), .text("Address (optional)"), .masked("Password", password)],
                   button: "Add", symbol: "plus.rectangle.on.rectangle") { [unowned self] typed in
            guard !typed[0].isEmpty || !typed[1].isEmpty else {
                show([Row(title: "Not added: an entry needs a title or a user name", symbol: "xmark.octagon")])
                return
            }
            ask("save", ["title": typed[0], "username": typed[1], "password": typed[3], "url": typed[2]]) { [unowned self] reply in
                switch reply {
                case .success:
                    SecretClipboard.copy(typed[3], clearAfter: clearAfter)
                    show([Row(title: "Added \(typed[0]); its password is on the clipboard", symbol: "checkmark.circle")])
                case .failure(let why): failed("\(why)")
                }
            }
        }
    }

    // MARK: Importing

    /// The password managers an import can read; Enter on one starts its import.
    private func chooseImport() {
        ready { [unowned self] in
            show([Row(title: "KeePassXC", symbol: "square.and.arrow.down", label: "A .kdbx database") { [unowned self] in importKeePassXC() },
                  Row(title: "Proton Pass", symbol: "square.and.arrow.down.on.square", label: "Settings › Export, no passphrase") { [unowned self] in importProtonPass() },
                  Row(title: "Apple Passwords", symbol: "apple.logo", label: "File › Export All Passwords to File") { [unowned self] in importApplePasswords() }],
                 placeholder: "import passwords from")
        }
    }

    private func importKeePassXC() {
        ready { [unowned self] in
            if !keepassxcDatabase.isEmpty { importKeePassXC(keepassxcDatabase, keyFile: keepassxcKeyFile) } else { chooseKeePassXC() }
        }
    }

    private func chooseKeePassXC() {
        prompt.file("Choose the KeePassXC database", types: ["kdbx"], button: "Import") { [unowned self] in
            importKeePassXC($0.path, keyFile: keepassxcKeyFile)
        }
    }

    /// Copies the database in. 'password': nil takes the one keepassxc:search saved, else asks.
    /// A failure shows the ways on: the password again, another key file, another database.
    private func importKeePassXC(_ database: String, keyFile: String, password: String? = nil) {
        let name = (database as NSString).lastPathComponent
        let saved = password == nil ? Keychain.read(service: KeePassXCExtension.keychainService, account: database) : nil
        guard let used = password ?? saved else {
            askKeePassXC(database, keyFile: keyFile, "Its entries are copied into the vault. The database stays as it is.")
            return
        }
        take("Reading \(name)…", from: name, ["source": "keepassxc", "path": database, "key_file": keyFile, "password": used]) { [unowned self] error in
            if error.wrongPassword {
                let key = keyFile.isEmpty ? "" : " The key file is \((keyFile as NSString).lastPathComponent); close this to choose another."
                askKeePassXC(database, keyFile: keyFile, (saved != nil ? "The master password that keepassxc:search saved did not open \(name). Type it." : "Wrong master password. Try again.") + key)
                return
            }
            keepassxcWays(database, keyFile: keyFile, "\(error)") { [unowned self] in importKeePassXC(database, keyFile: keyFile, password: used) }
        }
    }

    private func askKeePassXC(_ database: String, keyFile: String, _ info: String) {
        let name = (database as NSString).lastPathComponent
        prompt.ask("Unlock \(name)", info, [.secret("Master password of \(name)")], button: "Import",
                   cancel: { [unowned self] in keepassxcWays(database, keyFile: keyFile, "\(name) was not imported") }) { [unowned self] typed in
            importKeePassXC(database, keyFile: keyFile, password: typed[0])
        }
    }

    /// What went wrong with the database, then each way to go on with it.
    private func keepassxcWays(_ database: String, keyFile: String, _ problem: String, retry: (() -> Void)? = nil) {
        let name = (database as NSString).lastPathComponent
        var ways = [Row(title: "Type the master password of \(name)", symbol: "key") { [unowned self] in
            askKeePassXC(database, keyFile: keyFile, "Its entries are copied into the vault. The database stays as it is.")
        }, Row(title: "Choose a key file for \(name)", symbol: "doc",
               label: keyFile.isEmpty ? "None now" : (keyFile as NSString).lastPathComponent) { [unowned self] in
            prompt.file("Choose the key file of \(name)", types: [], button: "Use",
                        cancel: { [unowned self] in keepassxcWays(database, keyFile: keyFile, problem, retry: retry) }) { [unowned self] in
                importKeePassXC(database, keyFile: $0.path)
            }
        }]
        if !keyFile.isEmpty {
            ways.append(Row(title: "Try with no key file", symbol: "doc.badge.minus") { [unowned self] in importKeePassXC(database, keyFile: "") })
        }
        ways.append(Row(title: "Choose another database", symbol: "folder") { [unowned self] in chooseKeePassXC() })
        failed(problem, more: ways, retry: retry)
    }

    private func importProtonPass() {
        ready { [unowned self] in
            prompt.file("Choose the Proton Pass export", "In Proton Pass: Settings › Export, with no passphrase.",
                        types: ["zip", "json", "csv"], button: "Import") { [unowned self] url in
                take("Reading \(url.lastPathComponent)…", from: "Proton Pass", plainFile: url, ["source": "protonpass", "path": url.path]) { [unowned self] error in
                    failed("\(error)", more: [Row(title: "Choose another file", symbol: "folder") { [unowned self] in importProtonPass() }])
                }
            }
        }
    }

    private func importApplePasswords() {
        ready { [unowned self] in
            prompt.file("Choose the Passwords export", "In Passwords: File › Export All Passwords to File.", types: ["csv"], button: "Import") { [unowned self] url in
                take("Reading \(url.lastPathComponent)…", from: "Apple Passwords", plainFile: url, ["source": "apple", "path": url.path]) { [unowned self] error in
                    failed("\(error)", more: [Row(title: "Choose another file", symbol: "folder") { [unowned self] in importApplePasswords() }])
                }
            }
        }
    }

    /// Has raymarch-vault read another password manager and add what the vault does not have.
    /// 'failed' gets the error, to show the ways on from it.
    private func take(_ doing: String, from source: String, plainFile: URL? = nil, _ fields: [String: Any],
                      failed: @escaping (VaultClient.Problem) -> Void) {
        show([Row(title: doing, busy: true)])
        ask("import", fields) { [unowned self] reply in
            switch reply {
            case .success(let r):
                var rows = [Row(title: "Imported \(r.added ?? 0) from \(source)", symbol: "checkmark.circle",
                                label: Self.counts(present: r.present ?? 0, skipped: r.skipped ?? 0))]
                if let plainFile {
                    rows.append(Row(title: "\(plainFile.lastPathComponent) holds your passwords in the clear", symbol: "exclamationmark.triangle",
                                    label: "Move to Trash") { [unowned self] in
                        try? FileManager.default.trashItem(at: plainFile, resultingItemURL: nil)
                        show([rows[0], Row(title: "Moved to the Trash; empty it to finish", symbol: "trash")])
                    })
                }
                show(rows)
            case .failure(let why):
                NSLog("raymarch: passwords: import from \(source): \(why)")
                failed(why)
            }
        }
    }

    private static func counts(present: Int, skipped: Int) -> String {
        var parts: [String] = []
        if present > 0 { parts.append("\(present) were here already") }
        if skipped > 0 { parts.append("\(skipped) left out") }
        return parts.joined(separator: ", ")
    }

    // MARK: Audit

    private static let auditName = "passwords-audit", findingName = "passwords-finding"

    private static func symbol(_ kind: String) -> String {
        switch kind {
        case "duplicate": return "doc.on.doc"
        case "outdated": return "clock.arrow.circlepath"
        case "reused": return "arrow.triangle.branch"
        case "empty": return "circle.dashed"
        case "weak": return "exclamationmark.shield"
        default: return "moon.zzz"
        }
    }

    /// passwords:audit. With audit_plaintext it shows the passwords, so the master password is asked
    /// for first, each time the launcher opens it, even with a live unlock session.
    private func openAudit() {
        guard auditPlaintext else { showAudit(); return }
        // A locked vault asks for the master password to open, which is enough.
        guard unlockSaved() else { ready { [unowned self] in auditUnlocked = true; showAudit() }; return }
        askAuditPassword("passwords:audit shows the passwords in plain text.")
    }

    private func askAuditPassword(_ info: String) {
        prompt.ask("Unlock the audit", info, [.secret("Master password")], button: "Unlock", symbol: "checklist",
                   cancel: { [unowned self] in host.root("") }) { [unowned self] typed in
            show([Row(title: "Checking the master password…", busy: true)])
            ask("verify", ["password": typed[0]]) { [unowned self] reply in
                guard vault != nil else { return }
                switch reply {
                case .success: auditUnlocked = true; activity(); showAudit()
                case .failure(let why) where why.wrongPassword: askAuditPassword("Wrong master password. Try again.")
                case .failure(let why): failed("The vault did not open: \(why)") { [unowned self] in askAuditPassword("Type the master password again.") }
                }
            }
        }
    }

    /// Whether the audit shows passwords in plain text now.
    private var showsPlaintext: Bool { auditPlaintext && auditUnlocked }

    /// Lists what to clean up: copies, old passwords of a login, reused, empty, weak and unused entries.
    /// Enter on one shows its entries.
    private func showAudit(_ query: String = "") {
        guard unlockSaved(), let vault else { ready { [unowned self] in showAudit() }; return }
        let found = vault.findings
        host.show(PanelMode(name: Self.auditName, placeholder: "passwords to clean up", search: { [unowned self] q in
            let shown = q.trimmingCharacters(in: .whitespaces).isEmpty ? found
                : Fuzzy.rank(q, found, limit: .max, name: { "\($0.title) \($0.subject) " + $0.entries.compactMap(vault.entry).map { $0.title + " " + $0.username }.joined(separator: " ") })
            if shown.isEmpty {
                return PanelResults([PanelItem(title: found.isEmpty ? "Nothing to clean up" : "Nothing matches",
                                               symbol: "checkmark.circle", keepsOpen: true) {}])
            }
            return PanelResults(count: shown.count) { [unowned self] i in
                let f = shown[i]
                let label = f.entries.count > 1 ? "\(f.title) · \(f.entries.count)" : f.title
                var item = PanelItem(title: f.subject, symbol: Self.symbol(f.kind),
                                     kind: ItemKind(label: label, standalone: true), keepsOpen: true) { [unowned self] in
                    showFinding(f, back: q)
                }
                item.launchTitle = "Review Passwords"
                if f.entries.count == 1, let e = f.entries.first.flatMap(vault.entry) {
                    item.extraActions = auditActions(e) { [unowned self] in showAudit(q) }
                }
                return item
            }
        }, onClose: host.backToRoot), query)
    }

    /// The entries of one finding beside their details, the one filled or changed last first. Enter shows
    /// what can be done with one; ⌘C copies its password and ⌘↩ opens its site, to try it there.
    private func showFinding(_ f: Finding, back: String) {
        guard let vault else { showAudit(); return }
        // The entries still here; one deleted from another view or device is gone.
        let list = VaultPlugin.ranked(f.entries.compactMap(vault.entry).filter { !$0.dismissed })
        guard !list.isEmpty, list.count > 1 || !["duplicate", "outdated", "reused"].contains(f.kind) else { showAudit(back); return }
        // Each distinct password gets a letter, so the details say which entries have the same one.
        let letters = PasswordList.auditLetters(list.map(\.password))
        let dates = RelativeDateTimeFormatter()
        func when(_ ms: Int64) -> String { dates.localizedString(for: Date(timeIntervalSince1970: Double(ms) / 1000), relativeTo: Date()) }
        host.show(PanelMode(name: Self.findingName, placeholder: "\(f.title): \(f.subject)", search: { [unowned self] _ in
            PanelResults(count: list.count) { [unowned self] i in
                let e = list[i]
                let name = PasswordList.entryTitle(e.title, url: e.url, username: e.username)
                var label = e.lastUse.map { "filled " + when($0) } ?? "changed " + when(e.modified)
                if e.confirmed { label = "guaranteed current · " + label }
                else if list.count > 1, f.kind != "reused" { label = (i == 0 ? "likely current · " : "likely old · ") + label }
                var title = e.username.isEmpty || e.username == name ? name : "\(name) · \(e.username)"
                if showsPlaintext { title += "  ⟶  " + (e.password.isEmpty ? "(no password)" : e.password) }
                var item = PanelItem(title: title,
                                     symbol: i == 0 && list.count > 1 && f.kind != "reused" ? "checkmark.seal" : "key",
                                     kind: ItemKind(label: label, standalone: true), keepsOpen: true,
                                     detail: { [unowned self] in auditDetail(e, letter: letters[e.password] ?? "", when: when) }) { [unowned self] in
                    entryActions(e, in: f, others: list.filter { $0.id != e.id }, back: back)
                }
                if !e.password.isEmpty { item.copy = ("Copy Password", { [unowned self] in fill(e.password, paste: false) }) }
                if let url = Self.siteURL(e) { item.openInApp = ("Open Site", { NSWorkspace.shared.open(url) }) }
                item.launchTitle = "Password Actions"
                item.extraActions = auditActions(e) { [unowned self] in showFinding(f, back: back) }
                return item
            }
        }, onClose: { [unowned self] in
            showAudit(back)
        }, showsDetail: true), "")
    }

    /// These actions never delete a password. The credential-bound review is encrypted and synced.
    private func auditActions(_ entry: Entry, after: @escaping () -> Void) -> [PanelAction] {
        func review(_ op: String, _ fields: [String: Any]) {
            guard unlockSaved() else { return }
            ask(op, fields) { [unowned self] reply in
                switch reply {
                case .success: after()
                case .failure(let why): failed("The audit review was not saved: \(why)")
                }
            }
        }
        let ids = [entry.id.uuidString]
        return [
            PanelAction(title: entry.dismissed ? "Restore to Audit" : "Dismiss from Audit", shortcut: try? KeyCombo(parsing: "cmd+shift+d")) {
                review("dismiss", ["ids": ids, "dismissed": !entry.dismissed])
            },
            PanelAction(title: "Set as Guaranteed Current", shortcut: try? KeyCombo(parsing: "cmd+shift+g")) {
                review("confirm", ["ids": ids])
            }
        ]
    }

    /// The address to try an entry on: its own, else its title when that is a domain.
    private static func siteURL(_ e: Entry) -> URL? {
        if !e.url.isEmpty, let u = URL(string: e.url.contains("://") ? e.url : "https://" + e.url), u.host != nil { return u }
        return e.host.flatMap { URL(string: "https://" + $0) }
    }

    private func auditDetail(_ e: Entry, letter: String, when: (Int64) -> String) -> PanelDetail {
        let dates = DateFormatter()
        dates.dateStyle = .medium
        dates.timeStyle = .short
        func date(_ ms: Int64) -> String { dates.string(from: Date(timeIntervalSince1970: Double(ms) / 1000)) }
        var info: [(label: String, value: String, iconPath: String?)] = []
        info.append(("Title", e.title, nil))
        if !e.username.isEmpty { info.append(("User name", e.username, nil)) }
        if !e.url.isEmpty { info.append(("Address", e.url, nil)) }
        let strength = e.password.isEmpty ? "none" : e.weak ? "weak" : "ok"
        info.append(("Password", e.password.isEmpty ? "none" : "\(letter) · \(e.password.count) characters · \(strength)", nil))
        if showsPlaintext, !e.password.isEmpty { info.append(("Plain text", e.password, nil)) }
        if e.totp { info.append(("One-time codes", "yes", nil)) }
        if e.confirmed { info.append(("Review", "Guaranteed current (marked by you)", nil)) }
        info.append(("Changed", date(e.modified), nil))
        info.append(("Made", date(e.created), nil))
        info.append(("Filled", e.lastUse.map { "\(when($0)), \(e.uses) times" } ?? "never in the browser", nil))
        if !e.source.isEmpty { info.append(("From", e.group.isEmpty ? e.source : "\(e.source) · \(e.group)", nil)) }
        for v in e.visits.prefix(3) { info.append(("Page", v.url, nil)) }
        var text = e.notes.isEmpty ? "Same letter, same password. ⌘C copies the password; ⌘↩ opens the site to try it." : e.notes
        if showsPlaintext { text = (e.password.isEmpty ? "(no password)" : e.password) + "\n\n" + text }
        return PanelDetail(id: "audit-" + e.id.uuidString + (showsPlaintext ? "-plain" : ""), preview: .text(text), wrapsWords: true, information: info)
    }

    /// What can be done with one entry of a finding. Deleting asks again, since it reaches every device.
    private func entryActions(_ e: Entry, in f: Finding, others: [Entry], back: String) {
        let name = e.title.isEmpty ? e.username : e.username.isEmpty ? e.title : "\(e.title) · \(e.username)"
        let reopen = { [unowned self] in showFinding(f, back: back) }
        var rows = auditActions(e, after: reopen).map { action in
            Row(title: action.title, symbol: "checkmark.shield", label: action.shortcut?.symbols.joined() ?? "", action: action.run)
        }
        if !others.isEmpty, f.kind != "reused" {
            rows.append(Row(title: "Keep this one, delete the other \(others.count)", symbol: "checkmark.seal") { [unowned self] in
                confirmDelete(others, "Delete the other \(others.count) of \(f.subject) on all your devices", then: reopen)
            })
        }
        rows.append(Row(title: "Delete \(name)", symbol: "trash") { [unowned self] in
            confirmDelete([e], "Delete \(name) on all your devices", then: reopen)
        })
        if let url = Self.siteURL(e) {
            rows.append(Row(title: "Open \(url.host ?? url.absoluteString)", symbol: "safari", label: "Try the password there") {
                NSWorkspace.shared.open(url)
            })
        }
        if !e.password.isEmpty {
            rows.append(Row(title: "Copy the password", symbol: "key", label: "Cleared after \(Int(clearAfter)) s") { [unowned self] in fill(e.password, paste: false) })
        }
        if !e.username.isEmpty {
            rows.append(Row(title: "Copy the user name", symbol: "person") { [unowned self] in fill(e.username, paste: false) })
        }
        rows.append(Row(title: "Back", symbol: "chevron.left", action: reopen))
        host.show(PanelMode(name: Self.statusName, placeholder: name) { _ in
            PanelResults(rows.map { r in
                PanelItem(title: r.title, symbol: r.symbol,
                          kind: r.label.isEmpty ? nil : ItemKind(label: r.label, standalone: true), keepsOpen: true) { r.action?() }
            })
        } onClose: { reopen() }, "")
    }

    private func confirmDelete(_ list: [Entry], _ question: String, then: @escaping () -> Void) {
        host.show(PanelMode(name: Self.statusName, placeholder: question) { [unowned self] _ in
            PanelResults([PanelItem(title: "No, keep \(list.count == 1 ? "it" : "them")", symbol: "xmark", keepsOpen: true) { then() },
                          PanelItem(title: question, symbol: "trash", kind: ItemKind(label: "Delete", standalone: true), keepsOpen: true) { [unowned self] in
                ask("delete", ["ids": list.map(\.id.uuidString)]) { [unowned self] reply in
                    switch reply {
                    case .success: then()
                    case .failure(let why): failed("Not deleted: \(why)")
                    }
                }
            }])
        } onClose: { then() }, "")
    }

    // MARK: Browser

    private func browserSetup() {
        guard browser else { show([Row(title: "The browser extension is off (extensions.passwords.browser)", symbol: "xmark.octagon")]); return }
        if client == nil { launch() }
        ask("browser_setup") { [unowned self] reply in
            guard case .success(let line) = reply, let folder = line.directory else {
                if case .failure(let why) = reply { failed("\(why)") { [unowned self] in browserSetup() } }
                return
            }
            let reveal = { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)]) }
            reveal()
            show([Row(title: "1. In the browser, open chrome://extensions and turn on Developer mode", symbol: "1.circle", label: "Copy address") {
                      NSPasteboard.general.clearContents()
                      NSPasteboard.general.setString("chrome://extensions", forType: .string)
                  },
                  Row(title: "2. Click Load unpacked and choose the chrome-extension folder that Finder shows", symbol: "2.circle", label: "Show folder", action: reveal),
                  Row(title: "raymarch-vault answers the extension in \((line.browsers ?? []).joined(separator: ", "))", symbol: "checkmark.circle")])
        }
    }

    /// The pages where the extension filled a login, the last used first. Enter opens the page.
    private func showSites() {
        guard unlockSaved() else { ready { [unowned self] in showSites() }; return }
        var rows: [(visit: VaultPlugin.Visit, entry: Entry)] = entries.flatMap { e in e.visits.map { ($0, e) } }
        rows.sort { a, b in a.visit.last != b.visit.last ? a.visit.last > b.visit.last : a.visit.url < b.visit.url }
        let dates = RelativeDateTimeFormatter()
        host.show(PanelMode(name: Self.sitesName, placeholder: "sites where a password was filled", search: { q in
            var shown = rows
            if !q.trimmingCharacters(in: .whitespaces).isEmpty {
                shown = Fuzzy.rank(q, rows, limit: .max, name: { "\($0.visit.url) \($0.entry.title) \($0.entry.username)" })
            }
            if shown.isEmpty {
                return PanelResults([PanelItem(title: rows.isEmpty ? "The browser extension filled no login yet" : "No site matches",
                                               symbol: "link", keepsOpen: true) {}])
            }
            return PanelResults(count: shown.count) { i in
                let (v, e) = shown[i]
                let name = !e.title.isEmpty ? e.title : e.username
                let when = dates.localizedString(for: Date(timeIntervalSince1970: Double(v.last) / 1000), relativeTo: Date())
                let title = PasswordList.siteTitle(v.url)
                return PanelItem(title: title, symbol: "link", kind: ItemKind(label: "\(name) · \(when)", standalone: true),
                                 restoresFocus: false) {
                    if let url = URL(string: v.url) { NSWorkspace.shared.open(url) }
                }
            }
        }, onClose: host.backToRoot), "")
    }

    // MARK: Sync

    private var syncing = false
    private var lastSync: Date?
    /// What the last sync did with each device.
    private var results: [VaultPlugin.Device] = []
    private var syncProblem: String?

    private func showSync() {
        guard unlockSaved() else { ready { [unowned self] in showSync() }; return }
        guard syncs else { show([Row(title: "Sync is off (extensions.passwords.sync)", symbol: "xmark.octagon")]); return }
        results = []
        syncing = true
        ask("sync")
        host.show(PanelMode(name: Self.statusName, placeholder: "passwords sync", search: { [unowned self] _ in
            if let syncProblem { return PanelResults([PanelItem(title: syncProblem, symbol: "xmark.octagon", keepsOpen: true) {}]) }
            if syncing && results.isEmpty {
                return PanelResults([PanelItem(title: "Syncing…", keepsOpen: true, busy: true) {}])
            }
            if results.isEmpty {
                return PanelResults([PanelItem(title: "No other device of yours is in the tailnet", symbol: "xmark.octagon", keepsOpen: true) {}])
            }
            return PanelResults(results.map { r in
                PanelItem(title: r.name, symbol: r.ok ? "checkmark.circle" : r.online ? "xmark.circle" : "moon.zzz",
                          kind: ItemKind(label: r.outcome, standalone: true), keepsOpen: true) { [unowned self] in ask("sync") }
            })
        }, onClose: host.backToRoot), "")
    }

    // MARK: Messages

    private struct Row {
        var title: String
        var symbol: String? = nil
        var label = ""
        var busy = false
        var action: (() -> Void)? = nil
    }

    /// Shows what went wrong and the ways on from it, so an error is not the end. Enter on the problem
    /// tries the same again, when that can help.
    private func failed(_ problem: String, more: [Row] = [], retry: (() -> Void)? = nil) {
        show([Row(title: problem, symbol: "xmark.octagon", label: retry == nil ? "" : "Try again", action: retry)] + more)
    }

    /// Shows rows that say what happened; Enter on one with an action runs it.
    private func show(_ rows: [Row], placeholder: String = "passwords") {
        host.show(PanelMode(name: Self.statusName, placeholder: placeholder, search: { _ in
            PanelResults(rows.map { r in
                PanelItem(title: r.title, symbol: r.symbol,
                          kind: r.label.isEmpty ? nil : ItemKind(label: r.label, standalone: true), keepsOpen: true, busy: r.busy) { r.action?() }
            })
        }, onClose: host.backToRoot), "")
    }
}
