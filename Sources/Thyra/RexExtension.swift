import AppKit
import ThyraCore

/// The coding agents running in Rex's terminals, listed and messaged as `AgentList` describes. Agents
/// are found by what they report to Rex (working, blocked, idle) or, for ones that report nothing, by
/// the program's name.
@MainActor
final class RexExtension: LauncherExtension {
    static let id = "rex"
    private let host: ExtensionHost
    private var known: Set<String> = []
    private var cliSetting = ""
    private var colors = true
    private let home = NSHomeDirectory()

    private lazy var list = AgentList<RexAgents.Agent>(host: host, source: .init(
        name: "Rex", id: Self.id,
        missing: "Rex's command-line tool wasn't found; set extensions.rex.cli", stopped: "Rex isn't running",
        // What the agent is doing, from the title it gave its terminal, and where.
        key: { "\($0.terminal.sessionID) \($0.terminal.blockID)" },
        label: { a in
            AgentLabel(title: a.title ?? a.app, dir: a.cwd.map { AgentRows.folder($0) } ?? a.terminal.sessionLabel, app: a.app, status: a.state, place: a.terminal.sessionLabel)
        },
        fetch: { [unowned self] in
            guard let cli else { return nil }
            let known = known
            return { await Self.agents(cli, known: known) }
        },
        send: { [unowned self] in send($0, to: $1.terminal) },
        show: { [unowned self] in show($0.terminal) },
        read: { [unowned self] a in
            guard let cli else { return nil }
            let colors = colors
            return { await Self.output(cli, a.terminal, colors: colors) }
        },
        close: { [unowned self] in close($0.terminal) }))

    init(host: ExtensionHost) { self.host = host }

    func apply(_ s: ExtensionSettings) throws {
        known = Set(try s.strings("agents").map { $0.lowercased() })
        cliSetting = try s.path("cli")
        list.interval = max(0.5, try s.double("refresh"))
        list.inRoot = try s.bool("in_root")
        colors = try s.bool("colors")
    }

    func panelDidClose() { list.stop() }
    func disable() { list.stop() }
    var commands: [Command] { list.commands }
    func lead(for query: String) -> [PanelItem] { list.lead(for: query) }
    func last(for query: String) -> [PanelItem] { list.last(for: query) }
    func everything() -> [PanelItem] { list.everything() }

    private var cli: String? { Self.findCLI(cliSetting) }

    /// The rex command: the configured one, one on the PATH, or the one inside Rex.app.
    static func findCLI(_ setting: String) -> String? {
        if !setting.isEmpty { return FileManager.default.isExecutableFile(atPath: setting) ? setting : nil }
        let home = NSHomeDirectory()
        let candidates = ["/opt/homebrew/bin/rex", "/usr/local/bin/rex", home + "/.local/bin/rex"]
        if let found = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) { return found }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex") else { return nil }
        let bundled = app.appendingPathComponent("Contents/Helpers/Rex Server.rex/Contents/MacOS/rex").path
        return FileManager.default.isExecutableFile(atPath: bundled) ? bundled : nil
    }

    /// Runs the rex command; never starts a Rex server that isn't running.
    nonisolated private static func rex(_ cli: String, _ method: String, _ input: [String: String] = [:]) async -> Subprocess.Reply {
        guard let args = try? LuaPlugin.call("rex:agents", method, input, as: [String].self), !args.isEmpty else {
            return Subprocess.Reply(ok: false, data: Data())
        }
        return await Subprocess.run(cli, ["--autostart=false", "--timeout", "3s"] + args)
    }

    nonisolated private static func block(_ cli: String, _ t: RexAgents.Terminal, _ method: String,
                                          args: [String: Any]? = nil) async -> Data? {
        var payload: [String: Any] = ["block_id": t.blockID, "method": method]
        payload["args"] = args
        guard let json = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        let reply = await rex(cli, "method", ["session": t.sessionID, "payload": String(decoding: json, as: UTF8.self)])
        return reply.ok ? reply.data : nil
    }

    /// Types the message into the agent's terminal, then presses Enter to submit it.
    private func send(_ text: String, to t: RexAgents.Terminal) {
        guard let cli else { return }
        Task {
            let typed = await Self.rex(cli, "send", ["session": t.sessionID, "block": t.blockID, "text": text])
            guard typed.ok else { NSLog("thyra: rex send failed"); return }
            // A moment for the agent's input box to take the text before Enter submits it.
            try? await Task.sleep(for: .milliseconds(80))
            _ = await Self.rex(cli, "enter", ["session": t.sessionID, "block": t.blockID])
        }
    }

    /// Closes the agent's pane, which ends the agent.
    private func close(_ t: RexAgents.Terminal) {
        guard let cli else { return }
        Task {
            let r = await Self.rex(cli, "close", ["session": t.sessionID, "block": t.blockID])
            if !r.ok { NSLog("thyra: rex block close failed") }
        }
    }

    // MARK: Talking to Rex

    /// Every session's terminals, then each terminal's status and processes, all at once.
    nonisolated private static func agents(_ cli: String, known: Set<String>) async -> [RexAgents.Agent]? {
        let list = await rex(cli, "list")
        guard list.ok else { return nil }
        let sessions = RexAgents.sessions(list: list.data)
        let terminals = await withTaskGroup(of: [RexAgents.Terminal].self) { group in
            for s in sessions { group.addTask { RexAgents.terminals(view: await rex(cli, "view", ["session": s]).data) } }
            return await group.reduce(into: []) { $0 += $1 }
        }
        let found = await withTaskGroup(of: RexAgents.Agent?.self) { group in
            for t in terminals {
                group.addTask {
                    async let status = block(cli, t, "program_status")
                    async let process = block(cli, t, "process")
                    async let title = block(cli, t, "title")
                    return RexAgents.agent(in: t, status: await status, process: await process, known: known, title: await title)
                }
            }
            return await group.reduce(into: [RexAgents.Agent]()) { if let a = $1 { $0.append(a) } }
        }
        let ranks = Swift.Dictionary(uniqueKeysWithValues: Set(found.map(\.state)).map { ($0, RexAgents.rank($0)) })
        return found.sorted {
            (ranks[$0.state] ?? 3, $0.terminal.sessionLabel, $0.terminal.blockID)
                < (ranks[$1.state] ?? 3, $1.terminal.sessionLabel, $1.terminal.blockID)
        }
    }

    /// The end of the terminal's screen and scrollback as text: the whole of it when short, otherwise
    /// its last part, read from where Rex keeps the long result. With colors, the text keeps its
    /// escape sequences, for `TerminalText`.
    nonisolated private static func output(_ cli: String, _ t: RexAgents.Terminal, colors: Bool) async -> String? {
        func call(_ method: String, _ args: [String: Any]) async -> [String: Any]? {
            guard let data = await block(cli, t, method, args: args) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        // Escape sequences take many bytes per line, so read more of them.
        let tail = colors ? 120_000 : 24_000
        let format = colors ? "vt" : "text"
        guard let first = await call("format", ["trim": true, "format": format, "max_bytes": tail]) else { return nil }
        guard let id = first["id"] as? Int, let total = first["total"] as? Int, total > tail else { return first["content"] as? String }
        // A part can come back shorter than asked, so read on until the end.
        var offset = total - tail, text = ""
        while offset < total {
            guard let part = await call("blob_read", ["id": id, "offset": offset, "max_bytes": 65536]),
                  let data = part["data"] as? String, !data.isEmpty else { return nil }
            text += data
            offset += data.utf8.count
            if part["eof"] as? Bool == true { break }
        }
        // Starting partway through, the first line is cut: leave it out.
        return String(text.drop { $0 != "\n" }.dropFirst())
    }

    /// The Mac app's client, which shows sessions; -C needs it by ID.
    nonisolated private static func appClient(_ cli: String) async -> String? {
        let clients = await rex(cli, "clients")
        return RexAgents.appClient(clients.data)
    }

    /// Brings Rex forward on the agent's session, tab and pane.
    private func show(_ t: RexAgents.Terminal) {
        guard let cli else { return }
        Task {
            if let app = await Self.appClient(cli) {
                _ = await Self.rex(cli, "select", ["app": app, "session": t.sessionID, "window": t.windowID])
            }
            _ = await Self.rex(cli, "focus", ["session": t.sessionID, "block": t.blockID])
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex") {
                _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }
}
