import Foundation

/// Sorting what a Wi-Fi scan finds into the list wifi:join shows.
public enum WiFi {
    public struct Network: Equatable, Sendable {
        public let ssid: String
        /// Signal strength in dBm, e.g. -50 (strong) to -90 (weak).
        public let rssi: Int
        /// It takes a password.
        public let secure: Bool
        /// It takes a user name too (802.1X), which only System Settings asks for.
        public let enterprise: Bool
        /// macOS has joined it before and kept its password.
        public var known = false
        public var current = false

        public init(ssid: String, rssi: Int, secure: Bool, enterprise: Bool = false, known: Bool = false, current: Bool = false) {
            self.ssid = ssid
            self.rssi = rssi
            self.secure = secure
            self.enterprise = enterprise
            self.known = known
            self.current = current
        }

        /// Signal as 0 to 100: -100 dBm and below is 0, -50 dBm and above is 100.
        public var strength: Int { min(100, max(0, (rssi + 100) * 2)) }

        /// Shown on the right of its row, e.g. "Saved · 72%".
        public var label: String {
            if current { return "Connected · \(strength)%" }
            let what = known ? "Saved" : enterprise ? "Enterprise" : secure ? "Password" : "Open"
            return "\(what) · \(strength)%"
        }
    }

    /// One network for each name, its strongest access point; those with no name are dropped. The
    /// connected one comes first, then saved ones, then the rest. Each group is in order of signal in
    /// steps of 10 dBm, then of name, so the rows hold still from one scan to the next.
    public static func list(_ seen: [Network], known: Set<String>, current: String?) -> [Network] {
        // Compute localized collation keys here and keep the original SSIDs for CoreWLAN.
        let names = Set(seen.map(\.ssid)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let ranks = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0) })
        var networks = seen
        let input: [[String: Any]] = seen.enumerated().map { i, network in
            networks[i].known = known.contains(network.ssid)
            networks[i].current = network.ssid == current
            return ["ssid": network.ssid.precomposedStringWithCanonicalMapping, "rssi": network.rssi,
                    "known": networks[i].known, "current": networks[i].current, "nameOrder": ranks[network.ssid] ?? i]
        }
        guard let order = try? LuaPlugin.call("wifi:join", "list", input, as: [Int].self) else { return [] }
        return order.compactMap { $0 > 0 && $0 <= networks.count ? networks[$0 - 1] : nil }
    }
}
