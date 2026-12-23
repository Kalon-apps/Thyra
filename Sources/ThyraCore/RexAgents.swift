import Foundation

/// Reading Rex's API replies to find the coding agents running in its terminals.
public enum RexAgents {
    /// A terminal in a Rex session.
    public struct Terminal: Decodable, Equatable, Sendable {
        public let sessionID: String
        public let sessionLabel: String
        public let windowID: String
        public let windowLabel: String
        public let blockID: String
    }

    public struct Agent: Equatable, Sendable {
        public let terminal: Terminal
        /// The agent's name, e.g. "claude" or "codex".
        public let app: String
        /// What it reported: "working", "blocked", "idle", "done"; "running" when it reports nothing.
        public let state: String
        /// Where it runs.
        public let cwd: String?
        /// The title it gave its terminal, cleaned for a row; nil when it gave none.
        public var title: String? = nil
        /// The last line it reported about its status (Rex's `msg`); nil when it reported none.
        public var message: String? = nil
    }

    private static func object(_ data: Data?) -> [String: Any] {
        guard let data else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    public static func terminals(view: Data) -> [Terminal] {
        (try? LuaPlugin.call("rex:agents", "terminals", object(view), as: [Terminal].self)) ?? []
    }

    public static func sessions(list: Data) -> [String] {
        (try? LuaPlugin.call("rex:agents", "sessions", object(list), as: [String].self)) ?? []
    }

    public static func appClient(_ data: Data) -> String? {
        struct Client: Decodable { let id: String }
        return (try? LuaPlugin.call("rex:agents", "client", object(data), as: Client?.self))?.id
    }

    /// The agent in a terminal, from its program_status and process replies: one that reports its
    /// status to Rex, or a program in the foreground named in `known`. nil for anything else.
    public static func agent(in terminal: Terminal, status: Data?, process: Data?, known: Set<String>, title: Data? = nil) -> Agent? {
        struct Report: Decodable {
            let app, state: String
            let cwd, message: String?
        }
        let process = object(process)
        let input: [String: Any] = ["status": object(status), "process": process, "known": Array(known)]
        guard let report = try? LuaPlugin.call("rex:agents", "agent", input, as: Report?.self) else { return nil }
        var name = AgentTitle.clean(object(title)["title"] as? String, app: report.app)
        if name == nil, report.app.lowercased().contains("claude"),
           let pid = (process["foreground"] as? [String: Any])?["pid"] as? NSNumber {
            name = ClaudeSessions.shared.title(pid: pid.int32Value)
        }
        return Agent(terminal: terminal, app: report.app, state: report.state, cwd: report.cwd, title: name, message: report.message)
    }

    /// The terminal `rex new --json` made, from its reply; nil when the reply names none.
    public static func terminal(new: Data, label: String) -> Terminal? {
        let input: [String: Any] = ["reply": object(new), "label": label]
        return try? LuaPlugin.call("rex:agents", "created", input, as: Terminal?.self)
    }

    /// An agent just asked for, as it reads until Rex reports it: at work on `task` in `cwd`. Before Rex
    /// made its terminal (nil), it has a stand-in one that no other agent has, named by `id`.
    public static func starting(app: String, task: String, cwd: String, in terminal: Terminal?, id: Int) -> Agent {
        Agent(terminal: terminal ?? Terminal(sessionID: "", sessionLabel: "", windowID: "", windowLabel: "", blockID: "starting:\(id)"),
              app: app, state: "working", cwd: cwd.isEmpty ? nil : cwd, title: task)
    }

    /// Ones that need you first, then busy ones, then the rest.
    public static func rank(_ state: String) -> Int {
        (try? LuaPlugin.call("rex:agents", "rank", state, as: Int.self)) ?? 3
    }
}
