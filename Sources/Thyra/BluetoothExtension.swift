import AppKit
import IOBluetooth
import ThyraCore

@MainActor
final class BluetoothExtension: LauncherExtension {
    static let id = "bluetooth"
    private static let listName = "bluetooth-devices"
    private let host: ExtensionHost
    private var enabled = false
    private var showing = false
    private var snapshot: Snapshot?
    private var loading = false
    private var changing: Bluetooth.Device?
    private var problem: (device: Bluetooth.Device, message: String)?
    private var batteries: [String: String] = [:]
    private var batteryTask: Task<Void, Never>?

    private struct Snapshot: Sendable {
        var powerOff: Bool
        var devices: [Bluetooth.Device]
    }

    init(host: ExtensionHost) { self.host = host }

    func apply(_ settings: ExtensionSettings) throws { enabled = true }

    func disable() {
        enabled = false
        panelDidClose()
    }

    func panelDidClose() {
        showing = false
        batteryTask?.cancel()
    }

    var commands: [Command] {
        [Command(id: "devices", keepsOpen: true) { [unowned self] in open() }]
    }

    private func open() {
        showing = true
        host.present(listMode, "")
        if showing { load() }
    }

    private var listMode: PanelMode {
        PanelMode(name: Self.listName, placeholder: "find a Bluetooth device") { [unowned self] query in
            guard enabled else { return PanelResults([message("Bluetooth devices are disabled", symbol: "xmark.circle")]) }
            var rows: [PanelItem] = []
            guard let snapshot else {
                rows.append(message("Loading Bluetooth devices…", busy: true))
                return PanelResults(rows)
            }
            if let problem, !snapshot.devices.contains(where: { $0.address == problem.device.address }) {
                rows.append(message("\(problem.message) · \(problem.device.name)", symbol: "xmark.octagon"))
            }
            if snapshot.powerOff {
                rows.append(message("Bluetooth is off", symbol: "antenna.radiowaves.left.and.right.slash"))
            }
            if snapshot.devices.isEmpty, !snapshot.powerOff {
                rows.append(message("No paired Bluetooth devices", symbol: Bluetooth.defaultSymbol))
            }
            if !snapshot.devices.isEmpty {
                let devices = query.trimmingCharacters(in: .whitespaces).isEmpty
                    ? snapshot.devices : Fuzzy.rank(query, snapshot.devices, limit: .max, name: \.name)
                // Connected ones first; a device is known by its address wherever it moves.
                let shown = devices.filter(\.connected) + devices.filter { !$0.connected }
                return PanelResults(rows + shown.map(row), selectionIDs: rows.map(\.title) + shown.map(\.address))
            }
            return PanelResults(rows)
        } onClose: { [unowned self] in
            panelDidClose()
            host.root("")
        }
    }

    private func message(_ title: String, symbol: String? = nil, busy: Bool = false) -> PanelItem {
        PanelItem(title: title, symbol: symbol, keepsOpen: true, busy: busy) {}
    }

    private func row(_ device: Bluetooth.Device) -> PanelItem {
        let busy = changing?.address == device.address
        let failure = problem?.device.address == device.address ? problem?.message : nil
        var label = device.connected ? "Connected" : "Disconnected"
        if busy { label = device.connected ? "Disconnecting…" : "Connecting…" }
        if device.connected, let key = Bluetooth.addressKey(device.address), let battery = batteries[key] {
            label += " · \(battery)"
        }
        if let failure { label = "\(failure) · \(label)" }
        return PanelItem(title: device.name, symbol: failure == nil ? device.symbol : "xmark.octagon",
                         kind: ItemKind(label: label, standalone: true), keepsOpen: true, busy: busy) { [unowned self] in
            load(changing: device)
        }
    }

    /// Serialize scans and changes. The Bluetooth calls can block, so keep them off the panel's thread.
    private func load(changing device: Bluetooth.Device? = nil) {
        guard enabled, !loading else { return }
        loading = true
        changing = device
        problem = nil
        batteryTask?.cancel()
        if let device {
            if let key = Bluetooth.addressKey(device.address) { batteries[key] = nil }
        } else {
            snapshot = nil
            batteries = [:]
        }
        host.refresh(Self.listName)
        Task {
            let (result, failure) = await Task.detached(priority: .userInitiated) {
                let failure = device.flatMap { Self.setConnection($0) }
                return (Self.scan(), failure)
            }.value
            loading = false
            changing = nil
            snapshot = result
            if let device, let failure { problem = (device, failure) }
            host.refresh(Self.listName)
            if enabled, showing, !result.powerOff, result.devices.contains(where: \.connected) {
                loadBatteries()
            }
        }
    }

    private func loadBatteries() {
        batteryTask = Task {
            let result = await Task.detached(priority: .utility) { Self.readBatteries() }.value
            guard !Task.isCancelled else { return }
            batteries = result
            host.refresh(Self.listName)
        }
    }

    private nonisolated static func scan() -> Snapshot {
        let powerOff = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateOFF
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        let devices = paired.compactMap { device -> Bluetooth.Device? in
            guard let address = device.addressString else { return nil }
            let name = device.name.flatMap { $0.isEmpty ? nil : $0 } ?? address
            return Bluetooth.Device(address: address, name: name, connected: !powerOff && device.isConnected(),
                                    major: Int(device.deviceClassMajor), minor: Int(device.deviceClassMinor))
        }
        return Snapshot(powerOff: powerOff, devices: Bluetooth.sorted(devices))
    }

    private nonisolated static func setConnection(_ device: Bluetooth.Device) -> String? {
        let connect = !device.connected
        let failure = connect ? "Could not connect" : "Could not disconnect"
        guard let paired = IOBluetoothDevice(addressString: device.address), paired.isPaired() else { return failure }
        if paired.isConnected() == connect { return nil }
        let status = connect ? paired.openConnection() : paired.closeConnection()
        if status == kIOReturnSuccess || paired.isConnected() == connect { return nil }
        NSLog("thyra: Bluetooth %@ returned 0x%08x", connect ? "connect" : "disconnect", UInt32(bitPattern: status))
        return failure
    }

    private nonisolated static func readBatteries() -> [String: String] {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["-json", "-timeout", "5", "SPBluetoothDataType"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? Bluetooth.batteryLabels(from: data) : [:]
        } catch {
            return [:]
        }
    }
}
