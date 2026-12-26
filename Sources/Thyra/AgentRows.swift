import AppKit
import ThyraCore

/// How a coding agent from Rex or Herdr is shown as a row: what it is doing as the title, its harness's
/// logo as the icon, and Herdr's working look while it works.
@MainActor
enum AgentRows {
    static let herdrID = "dev.herdr.app"
    /// The mode name of the root search, refreshed when agents change while it shows them.
    static let rootMode = "apps"
    /// Agents are left out of the root search, by the toggle_agents keybind; remembered across launches.
    static var hidden = UserDefaults.standard.bool(forKey: "agentsHidden") {
        didSet { UserDefaults.standard.set(hidden, forKey: "agentsHidden") }
    }
    /// With text typed, agents follow the other results (search.agents_last).
    static var typedLast = true
    /// The most characters of an agent's folder on its row (search.agent_folder); 0 = all of it.
    static var folderLimit = 12

    /// `dir`, where the agent runs, is on the right of the row, short (search.agent_folder); the row's color tells its status.
    static func item(title: String, harness: String, status: String, dir: String,
                     openInApp: (title: String, run: () -> Void), action: @escaping () -> Void) -> PanelItem {
        var item = PanelItem(title: title,
                             symbol: symbol(status), image: HarnessLogo.image(for: harness),
                             kind: dir.isEmpty ? nil : ItemKind(label: AgentTitle.shortFolder(dir, limit: folderLimit)), keepsOpen: true, action: action)
        item.working = isWorking(status)
        item.blockedAgent = status == "blocked"
        item.openInApp = openInApp
        return item
    }

    /// A folder as a row shows it, with the home folder as "~".
    static func folder(_ path: String, home: String = NSHomeDirectory()) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static func isWorking(_ status: String) -> Bool { status == "working" || status == "running" }

    private static func symbol(_ status: String) -> String {
        switch status {
        case "blocked": "exclamationmark.bubble"
        case "working", "running": "ellipsis.circle"
        case "done": "checkmark.circle"
        default: "pause.circle"
        }
    }
}

/// How one agent reads in the launcher, whichever app runs it.
struct AgentLabel: Equatable {
    /// What it is doing: its row's title. A search matches it and `dir`.
    let title: String
    /// The folder it runs in, shown on the right of its row; another name for the place when the folder is not known.
    let dir: String
    /// Its harness, e.g. "claude-code": named in the rows about it, and its logo is the row's icon.
    let app: String
    /// "working", "blocked", "idle", …
    let status: String
    /// Where it runs, for the message prompt: "message claude in <place>".
    let place: String
}

/// The agents running in one app (Rex, Herdr) as the launcher shows them: rows of the root search or a
/// list behind "<id>:agents", the ones that need you first, kept current while the launcher is open.
/// Enter on an agent opens a prompt over the agent's terminal as it is now, which fills the panel: type a message and Enter
/// sends it to the agent, or with nothing typed, shows the agent in its app. ⌘↩ shows it in its app
/// from either place; it is in the actions menu, not the footer. close_agent (⌘W), on an agent's row or over
/// its terminal preview, closes the agent's pane, when the app can. An extension supplies only what differs, as a `Source`.
@MainActor
final class AgentList<Agent: Sendable & Equatable> {
    struct Source {
        /// The app the agents run in, as rows name it: "Rex".
        let name: String
        /// The extension's id, which starts its mode names: "<id>-agents" and "<id>-message".
        let id: String
        /// Shown when the app's command-line tool can't be found, and when the app isn't running.
        let missing: String, stopped: String
        /// Tells one agent from another, so that the highlight follows it when the list is sorted anew.
        var key: ((Agent) -> String)? = nil
        let label: (Agent) -> AgentLabel
        /// The work of fetching the agents, run off the main thread and giving nil when the app isn't
        /// running; nil itself when the command-line tool can't be found.
        let fetch: () -> (@Sendable () async -> [Agent]?)?
        let send: (_ text: String, Agent) -> Void
        /// Brings the app forward on the agent.
        let show: (Agent) -> Void
        /// The work of reading the agent's terminal as text, run off the main thread; nil when it can't be read.
        let read: (Agent) -> (@Sendable () async -> String?)?
        /// Closes the agent's pane in its app; nil when the app can't.
        var close: ((Agent) -> Void)? = nil
    }

    /// Seconds between fetches while the launcher shows the agents.
    var interval = 2.0
    /// Agents are rows of the root search instead of a list behind "<id>:agents".
    var inRoot = true

    private let host: ExtensionHost
    private let source: Source

    /// The agents as of the last fetch, with their labels and a search index made once for it.
    private struct Loaded {
        let agents: [Agent]
        let labels: [AgentLabel]
        let index: RootSearch

        init(_ agents: [Agent], labels: [AgentLabel]) {
            self.agents = agents
            self.labels = labels
            index = RootSearch(shown: labels.map { $0.dir.isEmpty ? $0.title : $0.title + " " + $0.dir }, hidden: labels.map { _ in "" })
        }
    }
    private enum State {
        case loading
        case loaded(Loaded)
        case failed(String)
    }
    private var state = State.loading
    /// What the last fetch gave; nil before one and after one that failed.
    private var fetched: [Agent]?
    private var polling = false {
        didSet {
            if !polling { nextPoll?.cancel(); nextPoll = nil }
        }
    }
    private var nextPoll: Task<Void, Never>?
    private var loading = false
    private var modeName: String { source.id + "-agents" }

    init(host: ExtensionHost, source: Source) {
        self.host = host
        self.source = source
    }

    /// The task or its status can change independently of the terminal. When neither
    /// changed, keep the index and leave the current search and its rows alone.
    private func update(_ agents: [Agent]?) {
        if let agents {
            let labels = agents.map(source.label)
            if case .loaded(let current) = state, current.agents == agents, current.labels == labels { return }
            state = .loaded(Loaded(agents, labels: labels))
        } else {
            if case .failed(let message) = state, message == source.stopped { return }
            state = .failed(source.stopped)
        }
        host.refresh(modeName)
        if inRoot { host.refresh(AgentRows.rootMode) }
    }

    /// Stops fetching: the launcher closed, or the extension was turned off.
    func stop() {
        polling = false
        stopOutput()
    }

    /// The terminal text of the agent whose prompt is open, as last read; nil until the first read.
    private var output: String?
    /// Counts the prompts opened; a reading loop ends once it is no longer the newest.
    private var watching = 0
    private var messageModeName: String { source.id + "-message" }

    /// Reads the agent's terminal every second while its prompt is open, showing each change.
    private func watchOutput(_ agent: Agent) {
        watching += 1
        let mine = watching
        output = nil
        guard let read = source.read(agent) else { output = "This terminal can't be read"; return }
        Task { [weak self] in
            while true {
                let text = await read()
                guard let self, watching == mine else { return }
                let shown = text ?? "This terminal can't be read"
                if shown != output { output = shown; host.refresh(messageModeName) }
                try? await Task.sleep(for: .seconds(1))
                guard watching == mine else { return }
            }
        }
    }

    private func stopOutput() { watching += 1 }

    private func outputDetail() -> PanelDetail {
        let text = output ?? "Reading the terminal…"
        return PanelDetail(id: "agent-output \(watching) \(text.hashValue)", preview: .terminal(text),
                           group: "agent-output \(watching)")
    }

    /// The open_in_app keybind's action for an agent.
    private func openInApp(_ agent: Agent) -> (title: String, run: () -> Void) {
        ("Show in \(source.name)", { [unowned self] in
            polling = false
            stopOutput()
            source.show(agent)
        })
    }

    var commands: [Command] {
        inRoot ? [] : [Command(id: "agents", keepsOpen: true) { [unowned self] in
            if case .failed = state { state = .loading }
            openList(host.present)
        }]
    }

    /// Agents in the root search, kept current while the launcher is open: the ones matching what is
    /// typed, and before anything is typed, the working ones.
    func lead(for query: String) -> [PanelItem] {
        guard inRoot, !AgentRows.hidden else { return [] }
        let typed = !query.trimmingCharacters(in: .whitespaces).isEmpty
        if typed && AgentRows.typedLast { return [] }
        return rows(for: query)
    }

    /// Agents matching typed text, after everything else in the root search (search.agents_last).
    func last(for query: String) -> [PanelItem] {
        guard inRoot, !AgentRows.hidden, AgentRows.typedLast,
              !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return rows(for: query)
    }

    /// All agents, also those that wait, for the prefix alone.
    func everything() -> [PanelItem] { inRoot && !AgentRows.hidden ? rows(for: "", all: true) : [] }

    private func rows(for query: String, all: Bool = false) -> [PanelItem] {
        // A search for the hidden panel does not start the repeated fetches, which go on only while the
        // launcher is open. It fetches one time when there is nothing yet, so the first opening has rows.
        if host.warming() { if fetched == nil, !polling { load() } }
        else if !polling { polling = true; load() }
        guard case .loaded(let found) = state else { return [] }
        let shown = query.trimmingCharacters(in: .whitespaces).isEmpty
            ? found.labels.indices.filter { all || AgentRows.isWorking(found.labels[$0].status) }
            : found.index.rank(query)
        return shown.map { item(found, $0) }
    }

    var mode: PanelMode {
        PanelMode(name: modeName, placeholder: "search agents", search: { [unowned self] q in
            switch state {
            case .loading:
                return PanelResults([PanelItem(title: "Looking for agents…", keepsOpen: true, busy: true) {}])
            case .failed(let message):
                return PanelResults([PanelItem(title: message, symbol: "xmark.octagon", keepsOpen: true) {}])
            case .loaded(let found):
                guard !found.agents.isEmpty else {
                    return PanelResults([PanelItem(title: "No agents running in \(source.name)", symbol: "moon.zzz", keepsOpen: true) {}])
                }
                let shown = q.trimmingCharacters(in: .whitespaces).isEmpty ? Array(found.agents.indices) : found.index.rank(q)
                return PanelResults(count: shown.count, selectionIDs: source.key.map { key in shown.map { key(found.agents[$0]) } }) { [unowned self] i in item(found, shown[i]) }
            }
        }, onClose: { [unowned self] in
            polling = false
            host.root("")
        })
    }

    private func item(_ found: Loaded, _ i: Int) -> PanelItem {
        let agent = found.agents[i], label = found.labels[i]
        var row = AgentRows.item(title: label.title, harness: label.app, status: label.status, dir: label.dir,
                                 openInApp: openInApp(agent)) { [unowned self] in
            polling = false
            host.present(messageMode(agent, label), "")
            watchOutput(agent)
        }
        row.closeAgent = closeAgent(agent)
        return row
    }

    /// Type a message for one agent: the first row sends it, the other shows the agent in its app.
    private func messageMode(_ agent: Agent, _ label: AgentLabel) -> PanelMode {
        PanelMode(name: messageModeName, placeholder: "message \(label.app) in \(label.place)", search: { [unowned self] q in
            let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
            let open = openInApp(agent)
            var showRow = PanelItem(title: "Show \(label.app) in \(source.name)", symbol: "macwindow",
                                    kind: ItemKind(label: label.status), restoresFocus: false,
                                    detail: { [unowned self] in outputDetail() }, action: open.run)
            showRow.openInApp = open
            showRow.closeAgent = closeAgent(agent)
            guard !text.isEmpty else { return PanelResults([showRow]) }
            var sendRow = PanelItem(title: "Send to \(label.app): \(text)", symbol: "paperplane", keepsOpen: true,
                                    detail: { [unowned self] in outputDetail() }) { [unowned self] in
                source.send(text, agent)
                back()
            }
            sendRow.openInApp = open
            sendRow.closeAgent = closeAgent(agent)
            return PanelResults([sendRow, showRow])
        }, onClose: { [unowned self] in back() }, showsDetail: true, detailOnly: true)
    }

    /// The close_agent keybind's action on an agent's row or terminal preview: closes its pane, then goes back.
    private func closeAgent(_ agent: Agent) -> (title: String, run: () -> Void)? {
        guard let close = source.close else { return nil }
        return ("Close in \(source.name)", { [unowned self] in
            close(agent)
            back()
        })
    }

    /// Back to where the agent was chosen: the root search, or the list.
    private func back() {
        stopOutput()
        if inRoot { host.root(host.alone(source.id)) } else { openList(host.show) }
    }

    private func openList(_ show: (PanelMode, String) -> Void) {
        polling = true
        load()
        show(mode, "")
    }

    private func load() {
        guard !loading else { return }
        nextPoll?.cancel()
        nextPoll = nil
        guard let fetch = source.fetch() else { state = .failed(source.missing); return }
        loading = true
        Task { [weak self] in
            let agents = await fetch()
            guard let self else { return }
            loading = false
            fetched = agents
            update(agents)
            schedulePoll()
        }
    }

    /// Only one wakeup per poll, even after a quick close and reopen.
    private func schedulePoll() {
        guard polling else { return }
        nextPoll?.cancel()
        nextPoll = Task { [weak self, interval] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled, let self, polling else { return }
            nextPoll = nil
            load()
        }
    }
}
