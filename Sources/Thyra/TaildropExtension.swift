import AppKit
import ThyraCore

/// Taildrop through the tailscale CLI. taildrop:send sends the files selected in Finder (or file URLs on
/// the clipboard, or ones picked in an open panel) to a device chosen from a list; taildrop:receive moves
/// files waiting in the Taildrop inbox into the download folder and lists them. taildrop:clipboard sends
/// what is on the clipboard, ignoring Finder: copied files as they are, text or an image as a new file.
/// Files and PDFs in the launcher get a Send to Phone action (⌘D).
@MainActor
final class TaildropExtension: LauncherExtension {
    static let id = "taildrop"
    private let host: ExtensionHost
    private var cli = "", downloads = "", phone = ""
    private var active = false
    /// Shows a message in the launcher's footer; one about work under way stays until the next.
    private let status: (_ message: String, _ working: Bool) -> Void
    /// Writes the chosen phone to the config; returns an error for the footer on failure.
    private let savePhone: (String) -> String?

    init(host: ExtensionHost, status: @escaping (String, Bool) -> Void, savePhone: @escaping (String) -> String?) {
        self.host = host
        self.status = status
        self.savePhone = savePhone
    }

    func apply(_ s: ExtensionSettings) throws {
        cli = try s.path("cli")
        downloads = try s.path("download_dir")
        phone = try s.string("phone").trimmingCharacters(in: .whitespaces)
        active = true
    }

    var commands: [Command] {
        [Command(id: "send", keepsOpen: true) { [unowned self] in send() },
         Command(id: "clipboard", keepsOpen: true) { [unowned self] in sendClipboard() },
         Command(id: "receive", keepsOpen: true) { [unowned self] in receive() }]
    }

    // MARK: Sending

    private enum Targets {
        case loading
        case loaded([Taildrop.Target])
        case failed(String)
    }
    private enum Transfer: Equatable {
        case sending
        case sent
        case failed(String)
    }
    private var files: [URL] = []
    private var targets = Targets.loading
    /// The state of each send in this session, by device address.
    private var transfers: [String: Transfer] = [:]

    private func send() {
        let picked = Outgoing.finderSelection() ?? Outgoing.clipboardFiles()
        if let picked, !picked.isEmpty { start(picked) } else { pickFiles() }
    }

    /// `again` here and below is a retry from the view itself, which stays; the command's hotkey closes it.
    private func sendClipboard(again: Bool = false) {
        if let urls = Outgoing.clipboardFiles() ?? Outgoing.clipboardContentFile(folder: "thyra-taildrop") { start(urls, again: again); return }
        files = []
        targets = .failed("The clipboard has nothing to send")
        (again ? host.show : host.present)(sendMode, "")
    }

    func panelDidClose() {
        Outgoing.release(files)
        files = []
    }

    func disable() {
        active = false
        panelDidClose()
    }

    func start(_ urls: [URL], again: Bool = false) {
        if urls != files { Outgoing.release(files) }
        files = urls
        transfers = [:]
        targets = .loading
        (again ? host.show : host.present)(sendMode, "")
        Task {
            let args = try? LuaPlugin.call("taildrop:send", "listing", "", as: [String].self)
            let out = await run(args ?? [])
            if out.code == 0 { targets = .loaded(Taildrop.targets(fromListing: out.stdout)) }
            else { targets = .failed(Self.reason(out)) }
            host.refresh(Self.sendModeName)
        }
    }

    private static let sendModeName = "taildrop-send"

    private var sendMode: PanelMode {
        let what = files.count == 1 ? files[0].lastPathComponent : files.isEmpty ? "the clipboard" : "\(files.count) files"
        return PanelMode(name: Self.sendModeName, placeholder: "send \(what) to…") { [unowned self] q in
            switch targets {
            case .loading:
                return PanelResults([PanelItem(title: "Finding devices…", keepsOpen: true, busy: true) {}])
            case .failed(let message):
                return PanelResults([PanelItem(title: message, symbol: "xmark.octagon",
                                               kind: ItemKind(label: "Retry", standalone: true), keepsOpen: true) { [unowned self] in
                    if files.isEmpty { sendClipboard(again: true) } else { start(files, again: true) }
                }])
            case .loaded(let list):
                if list.isEmpty {
                    return PanelResults([PanelItem(title: "No devices can receive files", symbol: "xmark.octagon", keepsOpen: true) {}])
                }
                let shown = q.trimmingCharacters(in: .whitespaces).isEmpty ? list : Fuzzy.rank(q, list, limit: .max, name: \.name)
                return PanelResults(count: shown.count, selectionIDs: shown.map(\.address)) { [unowned self] i in row(shown[i]) }
            }
        } onClose: { [unowned self] in
            panelDidClose()
            host.root("")
        }
    }

    private func row(_ t: Taildrop.Target) -> PanelItem {
        let symbol = host.symbol(Self.qualified("send"), "paperplane")
        switch transfers[t.address] {
        case .sending:
            return PanelItem(title: "Sending to \(t.name)", kind: ItemKind(label: "Sending", standalone: true),
                             keepsOpen: true, busy: true) {}
        case .sent:
            return PanelItem(title: "Sent to \(t.name)", symbol: "checkmark.circle",
                             kind: ItemKind(label: "Send again", standalone: true), keepsOpen: true) { [unowned self] in transfer(to: t) }
        case .failed(let message):
            return PanelItem(title: "Couldn't send to \(t.name)", symbol: "xmark.octagon",
                             kind: ItemKind(label: message, standalone: true), keepsOpen: true) { [unowned self] in transfer(to: t) }
        case nil:
            return PanelItem(title: t.name, symbol: t.online ? symbol : "moon.zzz",
                             kind: ItemKind(label: t.online ? t.address : t.note, standalone: true), keepsOpen: true) { [unowned self] in
                transfer(to: t)
            }
        }
    }

    private func transfer(to t: Taildrop.Target) {
        guard transfers[t.address] != .sending else { return }
        transfers[t.address] = .sending
        host.refresh(Self.sendModeName)
        let sending = files
        Outgoing.retain(sending)
        let paths = sending.map(\.path)
        Task {
            defer { Outgoing.release(sending) }
            let out = await run(Taildrop.arguments(paths: paths, name: t.name))
            transfers[t.address] = out.code == 0 ? .sent : .failed(Self.reason(out))
            host.refresh(Self.sendModeName)
        }
    }

    /// A file to send, chosen in the launcher, when nothing is selected in Finder or copied.
    private func pickFiles() {
        PanelPrompt(host: host).file("Choose a file to send with Taildrop", "To send more than one, select them in Finder first.",
                                     types: [], button: "Send") { [unowned self] in start([$0]) }
    }

    // MARK: Send to Phone

    /// The ⌘K action of a file's row; none while the extension is off.
    func actions(for path: String) -> [PanelAction] {
        guard active else { return [] }
        return [PanelAction(title: "Send to Phone", shortcut: try? KeyCombo(parsing: "cmd+d")) { [unowned self] in
            sendToPhone(path)
        }]
    }

    private var phones: [Taildrop.Target] = []
    private var phoneFile = ""

    /// Sends to the configured phone, else to the only one in the tailnet. With several, asks once.
    private func sendToPhone(_ path: String) {
        if !phone.isEmpty { send(path, toPhone: phone); return }
        status("Finding your phone…", true)
        let showNext = host.showLater()
        Task {
            async let listing = run((try? LuaPlugin.call(Self.qualified("send"), "listing", "", as: [String].self)) ?? [])
            async let devices = run(["status", "--json"])
            let (targets, state) = await (listing, devices)
            guard targets.code == 0 else { status(Self.reason(targets), false); return }
            guard state.code == 0 else { status(Self.reason(state), false); return }
            let names = Taildrop.phones(fromStatus: state.stdout)
            let found = Taildrop.targets(fromListing: targets.stdout).filter { names.contains($0.name) }
            if found.count > 1 {
                phones = found
                phoneFile = path
                status(showNext(phoneMode) ? "" : "Not sent: you have more than one phone. Send it again and choose", false)
            } else if let only = found.first {
                send(path, toPhone: only.name)
            } else {
                status("No phone in your tailnet can receive files", false)
            }
        }
    }

    private var phoneMode: PanelMode {
        PanelMode(name: "taildrop-phone", placeholder: "which phone is yours?", search: { [unowned self] q in
            let shown = q.trimmingCharacters(in: .whitespaces).isEmpty ? phones : Fuzzy.rank(q, phones, limit: .max, name: \.name)
            return PanelResults(count: shown.count) { [unowned self] i in
                let t = shown[i]
                return PanelItem(title: t.name, symbol: "iphone",
                                 kind: ItemKind(label: t.online ? t.address : t.note, standalone: true), keepsOpen: true) { [unowned self] in
                    let problem = savePhone(t.name)
                    if let problem { NSLog("thyra: could not save the phone: \(problem)") }
                    host.backToRoot()
                    send(phoneFile, toPhone: t.name)
                }
            }
        }, onClose: host.backToRoot)
    }

    private func send(_ path: String, toPhone name: String) {
        let file = (path as NSString).lastPathComponent
        status("Sending \(file) to \(name)…", true)
        Task {
            let out = await run(Taildrop.arguments(paths: [path], name: name))
            status(out.code == 0 ? "Sent \(file) to \(name)" : "Couldn't send \(file): \(Self.reason(out))", false)
        }
    }

    // MARK: Receiving

    private enum Inbox {
        case receiving
        case received([URL])
        case failed(String)
    }
    private var inbox = Inbox.receiving
    private static let receiveModeName = "taildrop-receive"

    private func receive(again: Bool = false) {
        inbox = .receiving
        (again ? host.show : host.present)(receiveMode, "")
        let dir = downloads
        Task {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let before = Self.contents(of: dir)
            let out = await run(["file", "get", "--conflict=rename", dir])
            let new = Self.contents(of: dir).subtracting(before).sorted().map { URL(fileURLWithPath: dir).appendingPathComponent($0) }
            inbox = out.code == 0 || !new.isEmpty ? .received(new) : .failed(Self.reason(out))
            host.refresh(Self.receiveModeName)
        }
    }

    private static func contents(of dir: String) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
    }

    private var receiveMode: PanelMode {
        PanelMode(name: Self.receiveModeName, placeholder: "taildrop inbox", search: { [unowned self] _ in
            switch inbox {
            case .receiving:
                return PanelResults([PanelItem(title: "Receiving…", keepsOpen: true, busy: true) {}])
            case .failed(let message):
                return PanelResults([PanelItem(title: message, symbol: "xmark.octagon",
                                               kind: ItemKind(label: "Retry", standalone: true), keepsOpen: true) { [unowned self] in
                    receive(again: true)
                }])
            case .received(let urls):
                if urls.isEmpty {
                    return PanelResults([PanelItem(title: "No files waiting", symbol: "tray",
                                                   kind: ItemKind(label: "Check again", standalone: true), keepsOpen: true) { [unowned self] in
                        receive(again: true)
                    }])
                }
                return PanelResults(urls.map { url in
                    PanelItem(title: url.lastPathComponent, iconPath: url.path, kind: ItemKind(label: "Show in Finder"),
                              restoresFocus: false, drag: { PanelItem.files([url.path]) }) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                })
            }
        }, onClose: host.backToRoot)
    }

    // MARK: tailscale

    private var executable: String? {
        if !cli.isEmpty { return FileManager.default.isExecutableFile(atPath: cli) ? cli : nil }
        return ["/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale",
                "/Applications/Tailscale.app/Contents/MacOS/Tailscale"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The last line of what went wrong, short enough for a row.
    private static func reason(_ out: Subprocess.Output) -> String {
        let input = ["stderr": out.stderr, "stdout": out.stdout, "code": String(out.code)]
        return (try? LuaPlugin.call("taildrop:send", "reason", input, as: String.self)) ?? "Taildrop failed"
    }

    /// Runs the tailscale CLI off the main thread.
    private func run(_ args: [String]) async -> Subprocess.Output {
        guard !args.isEmpty else { return Subprocess.Output(code: -1, stdout: "", stderr: "Taildrop unavailable") }
        guard let exe = executable else {
            return Subprocess.Output(code: -1, stdout: "", stderr: "tailscale CLI not found: brew install tailscale, or set extensions.taildrop.cli")
        }
        return await Subprocess.capture(exe, args)
    }
}
