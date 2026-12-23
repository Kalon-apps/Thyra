import Foundation

/// Reading herdr-core's terminal list (`hc ls --json`) to find the coding agents running in Herdr.
public enum HerdrAgents {
    public struct Agent: Decodable, Equatable, Sendable {
        /// The terminal's address, e.g. "t1hh", or "mac-mini/t14" on another machine.
        public let address: String
        /// The agent's name, e.g. "claude-code".
        public let app: String
        /// What it reported: "working", "blocked", "idle", "done".
        public let status: String
        /// Where Herdr shows it, "<space> / <tab>".
        public let place: String
        public let cwd: String?
        /// The title it gave its terminal, cleaned for a row; nil until read with `title(get:)`.
        public var title: String? = nil

        /// The machine it runs on, or nil for this Mac.
        public var machine: String? {
            address.firstIndex(of: "/").map { String(address[..<$0]) }
        }
    }

    /// The live terminals that report an agent status, the ones that need you first.
    public static func agents(listing: Data) -> [Agent] {
        guard let v = try? JSONSerialization.jsonObject(with: listing) as? [String: Any] else { return [] }
        return (try? LuaPlugin.call("herdr:agents", "agents", v, as: [Agent].self)) ?? []
    }

    /// The terminal title in an `hc get --json` reply, cleaned for a row.
    /// For Claude Code with no useful title, its last prompt from the session files.
    public static func title(get: Data, app: String, sessions: ClaudeSessions = .shared) -> String? {
        let v = try? JSONSerialization.jsonObject(with: get) as? [String: Any]
        if let title = AgentTitle.clean(v?["title"] as? String, app: app) { return title }
        guard app.lowercased().contains("claude"),
              let pid = ((v?["foreground"] as? [String: Any])?["pid"] as? NSNumber)?.int32Value else { return nil }
        return sessions.title(pid: pid)
    }

    /// Ones that need you first, then finished ones, then busy ones, then the rest.
    public static func rank(_ status: String) -> Int {
        (try? LuaPlugin.call("herdr:agents", "rank", status, as: Int.self)) ?? 3
    }
}
