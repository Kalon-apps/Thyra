import Foundation

/// Reading the output of the tailscale CLI's `file` commands.
public enum Taildrop {
    /// A device files can be sent to, from `tailscale file cp --targets`.
    public struct Target: Decodable, Equatable, Sendable {
        public let name: String
        public let address: String
        /// Why it may not receive right now, e.g. "offline; last seen 28m0s ago"; empty when online.
        public let note: String
        public let online: Bool
    }

    public static func targets(fromListing text: String) -> [Target] {
        (try? LuaPlugin.call("taildrop:send", "targets", text, as: [Target].self)) ?? []
    }

    /// The names of the tailnet's iOS and Android devices, from `tailscale status --json`.
    public static func phones(fromStatus json: String) -> Set<String> {
        struct Status: Decodable {
            struct Peer: Decodable { let DNSName: String?; let OS: String? }
            let Peer: [String: Peer]?
        }
        guard let status = try? JSONDecoder().decode(Status.self, from: Data(json.utf8)) else { return [] }
        return Set((status.Peer ?? [:]).values.compactMap { peer in
            guard ["ios", "android"].contains(peer.OS?.lowercased() ?? "") else { return nil }
            return peer.DNSName?.split(separator: ".").first.map(String.init)
        })
    }

    public static func arguments(paths: [String], name: String) -> [String] {
        let input: [String: Any] = ["paths": paths, "name": name]
        return (try? LuaPlugin.call("taildrop:send", "send", input, as: [String].self)) ?? []
    }
}
