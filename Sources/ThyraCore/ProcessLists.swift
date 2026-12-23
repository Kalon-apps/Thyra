import Foundation

public enum ProcessLists {
    public struct RunningProcess: Decodable, Sendable {
        public let pid: Int32
        public let name: String
        public let cpu: Double
        public let residentKiB: Int64
        /// The start time and command as printed by ps. A second read can detect a reused PID.
        public let identity: String

        public func matches(_ query: String) -> Bool {
            !ProcessLists.filtered([self], query: query).isEmpty
        }
    }

    public struct ListeningPort: Decodable, Hashable, Sendable {
        public let pid: Int32
        public let name: String
        public let transport: Transport
        public let port: UInt16

        public enum Transport: String, Decodable, Sendable { case tcp = "TCP", udp = "UDP" }

        public func matches(_ query: String) -> Bool {
            !ProcessLists.filtered([self], query: query).isEmpty
        }
    }

    public static func processes(_ output: String) -> [RunningProcess] {
        let rows = (try? LuaPlugin.call("macos:procs", "parse", ["raw": output], as: [RunningProcess].self)) ?? []
        return rows.filter { $0.pid > 0 && !$0.identity.isEmpty }
    }

    public static func listeningPorts(_ output: String) -> [ListeningPort] {
        let rows = (try? LuaPlugin.call("macos:ports", "parse", ["raw": output], as: [ListeningPort].self)) ?? []
        return rows.filter { $0.pid > 0 }
    }

    public static func filtered(_ rows: [RunningProcess], query: String) -> [RunningProcess] {
        filtered(rows, query: query, plugin: "macos:procs") {
            ["pid": Int($0.pid), "name": folded($0.name)]
        }
    }

    public static func filtered(_ rows: [ListeningPort], query: String) -> [ListeningPort] {
        filtered(rows, query: query, plugin: "macos:ports") {
            ["port": Int($0.port), "name": folded($0.name), "transport": $0.transport.rawValue]
        }
    }

    // Lua's string library only folds ASCII. Normalize both sides before a literal search.
    private static func folded(_ text: String) -> String {
        text.folding(options: .caseInsensitive, locale: .current).precomposedStringWithCanonicalMapping
    }

    private static func filtered<Row>(_ rows: [Row], query: String, plugin: String,
                                      fields: (Row) -> [String: Any]) -> [Row] {
        guard !query.isEmpty else { return rows }
        let input: [String: Any] = ["query": folded(query), "rows": rows.map(fields)]
        let indices = (try? LuaPlugin.call(plugin, "filter", input, as: [Int].self)) ?? []
        return indices.compactMap { $0 > 0 && $0 <= rows.count ? rows[$0 - 1] : nil }
    }
}
