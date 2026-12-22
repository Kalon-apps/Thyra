import Foundation

/// What raymarch-vault, a separate program, says to Raymarch: one JSON object on each line. Raymarch
/// links none of its code. The protocol is in PLUGIN.md of raymarch-vault.
public enum VaultPlugin {
    public static let version = 1

    public struct Visit: Codable, Equatable, Sendable {
        public var url: String
        /// Milliseconds since 1970.
        public var last: Int64
        public var count: Int
    }

    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public var title: String
        public var username: String
        public var password: String
        public var url: String
        public var notes: String
        /// Whether it has a one-time-code secret.
        public var totp: Bool
        public var group: String
        public var source: String
        /// Milliseconds since 1970.
        public var created: Int64
        public var modified: Int64
        public var weak: Bool
        /// Dismissed from the audit.
        public var dismissed: Bool
        /// Marked by the user as the current password of its login.
        public var confirmed: Bool
        /// The host the entry is for.
        public var host: String?
        /// The pages where the browser extension filled it, the last used first.
        public var visits: [Visit]

        public var lastUse: Int64? { visits.map(\.last).max() }
        public var uses: Int { visits.reduce(0) { $0 + $1.count } }
    }

    /// One problem that the audit found; the entry most likely in use is first.
    public struct Finding: Codable, Equatable, Sendable {
        /// duplicate, outdated, reused, empty, weak or unused.
        public var kind: String
        public var title: String
        public var subject: String
        public var entries: [UUID]
    }

    public struct Device: Codable, Equatable, Sendable {
        public var name: String
        public var online: Bool
        public var ok: Bool
        public var outcome: String
    }

    /// The open vault.
    public struct State: Equatable, Sendable {
        public var entries: [Entry]
        public var findings: [Finding]

        public init(entries: [Entry] = [], findings: [Finding] = []) {
            self.entries = entries
            self.findings = findings
        }

        public func entry(_ id: UUID) -> Entry? { entries.first { $0.id == id } }
    }

    /// One line: a reply when it has an id, else an event.
    public struct Line: Codable, Sendable {
        public var id: Int?
        public var ok: Bool?
        public var code: String?
        public var error: String?
        public var event: String?
        public var text: String?
        // hello
        public var `protocol`: Int?
        // state
        public var entries: [Entry]?
        public var findings: [Finding]?
        // sync
        public var syncing: Bool?
        public var problem: String?
        public var devices: [Device]?
        // replies
        public var vault: String?
        public var key: Data?
        public var damaged: Int?
        public var device: String?
        public var password: String?
        public var added: Int?
        public var present: Int?
        public var skipped: Int?
        public var directory: String?
        public var browsers: [String]?

        public init() {}

        public var state: State? {
            guard event == "state", let entries, let findings else { return nil }
            return State(entries: entries, findings: findings)
        }
    }

    public static func line(_ data: Data) -> Line? { try? JSONDecoder().decode(Line.self, from: data) }

    /// The entries most likely in use first: the confirmed one, the last filled, the last changed.
    public static func ranked(_ list: [Entry]) -> [Entry] {
        list.sorted { a, b in
            if a.confirmed != b.confirmed { return a.confirmed }
            let ua = a.lastUse ?? 0, ub = b.lastUse ?? 0
            if ua != ub { return ua > ub }
            if a.modified != b.modified { return a.modified > b.modified }
            return a.id.uuidString < b.id.uuidString
        }
    }
}
