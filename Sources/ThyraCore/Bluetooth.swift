import Foundation

public enum Bluetooth {
    public struct Device: Sendable {
        public let address: String
        public let name: String
        public let connected: Bool
        public let symbol: String

        public init(address: String, name: String, connected: Bool, major: Int, minor: Int) {
            self.address = address
            self.name = name
            self.connected = connected
            self.symbol = Bluetooth.symbol(major: major, minor: minor)
        }
    }

    public static let defaultSymbol = "antenna.radiowaves.left.and.right"

    /// Class of Device values from the Bluetooth Assigned Numbers.
    private static func symbol(major: Int, minor: Int) -> String {
        switch major {
        case 0x01: return minor == 0x03 ? "laptopcomputer" : "desktopcomputer"
        case 0x02: return "iphone"
        case 0x04:
            switch minor {
            case 0x01, 0x02, 0x06: return "headphones"
            case 0x04: return "mic"
            case 0x0C, 0x0D: return "camera"
            default: return "speaker.wave.2"
            }
        case 0x05:
            switch minor & 0x30 {
            case 0x10, 0x30: return "keyboard"
            case 0x20: return "computermouse"
            default: return [0x01, 0x02].contains(minor & 0x0F) ? "gamecontroller" : defaultSymbol
            }
        case 0x06:
            if minor & 0x20 != 0 { return "printer" }
            if minor & 0x08 != 0 { return "camera" }
            if minor & 0x04 != 0 { return "display" }
            return defaultSymbol
        case 0x07 where minor == 0x01: return "applewatch"
        default: return defaultSymbol
        }
    }

    public static func sorted(_ devices: [Device]) -> [Device] {
        // Cocoa supplies natural, localized name ordering, including ties.
        var ranks = Array(repeating: 0, count: devices.count)
        var previous: String?
        var rank = 0
        for i in devices.indices.sorted(by: { devices[$0].name.localizedStandardCompare(devices[$1].name) == .orderedAscending }) {
            let name = devices[i].name
            if previous?.localizedStandardCompare(name) != .orderedSame { rank += 1 }
            ranks[i] = rank
            previous = name
        }
        let input: [[String: Any]] = devices.enumerated().map { i, device in
            ["nameOrder": ranks[i], "address": device.address, "connected": device.connected]
        }
        guard let order = try? LuaPlugin.call("bluetooth:devices", "list", input, as: [Int].self) else { return [] }
        return order.compactMap { $0 > 0 && $0 <= devices.count ? devices[$0 - 1] : nil }
    }

    public static func addressKey(_ address: String) -> String? {
        let key = address.filter { $0 != ":" && $0 != "-" }.uppercased()
        guard key.utf8.count == 12, UInt64(key, radix: 16) != nil else { return nil }
        return key
    }

    /// Battery readings from `system_profiler -json SPBluetoothDataType`, keyed by device address.
    public static func batteryLabels(from data: Data) -> [String: String] {
        guard let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = report["SPBluetoothDataType"] as? [[String: Any]] else { return [:] }
        struct Reading: Decodable {
            let address: String
            let label: String
        }
        guard let readings = try? LuaPlugin.call("bluetooth:devices", "batteries", controllers, as: [Reading].self) else { return [:] }
        var labels: [String: String] = [:]
        for reading in readings {
            if let key = addressKey(reading.address) { labels[key] = reading.label }
        }
        return labels
    }
}
