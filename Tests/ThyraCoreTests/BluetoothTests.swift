import Foundation
import Testing
@testable import ThyraCore

@Suite struct BluetoothTests {
    @Test func connectedDevicesComeFirst() {
        let devices = [
            Bluetooth.Device(address: "01", name: "AirPods", connected: false, major: 4, minor: 6),
            Bluetooth.Device(address: "03", name: "Mouse", connected: true, major: 5, minor: 0x20),
            Bluetooth.Device(address: "02", name: "Keyboard", connected: true, major: 5, minor: 0x10),
            Bluetooth.Device(address: "04", name: "Controller", connected: false, major: 5, minor: 0x02),
            Bluetooth.Device(address: "05", name: "Unknown", connected: false, major: 0, minor: 0),
        ]
        let sorted = Bluetooth.sorted(devices)
        #expect(sorted.map(\.address) == ["02", "03", "01", "04", "05"])
        #expect(sorted.map(\.symbol) == ["keyboard", "computermouse", "headphones", "gamecontroller", Bluetooth.defaultSymbol])
    }

    @Test func readsBatteryLevelsByAddress() {
        let report = """
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {"Headphones": {"device_address": "00:11:22:33:44:55", "device_batteryLevelLeft": "63%",
                                "device_batteryLevelRight": " 58% ", "device_batteryLevelCase": 0}},
                {"Headphones": {"device_address": "AA-BB-CC-DD-EE-FF", "device_batteryLevelMain": "100%"}},
                {"Keyboard": {"device_address": "00:11:22:33:44:56", "device_batteryLevelMain": "101%",
                              "device_batteryLevelLeft": true, "device_batteryLevelRight": -1}},
                {"No address": {"device_batteryLevelMain": "83%"}},
                {"Bad address": {"device_address": "not an address", "device_batteryLevelMain": "83%"}}
              ],
              "device_not_connected": [
                {"Mouse": {"device_address": "00:11:22:33:44:57", "device_batteryLevelMain": "75%"}}
              ]
            }
          ]
        }
        """
        #expect(Bluetooth.batteryLabels(from: Data(report.utf8)) == [
            "001122334455": "L 63% · R 58% · Case 0%",
            "AABBCCDDEEFF": "100%",
        ])
        #expect(Bluetooth.addressKey("aa-bb-cc-dd-ee-ff") == "AABBCCDDEEFF")
        #expect(Bluetooth.batteryLabels(from: Data("not JSON".utf8)).isEmpty)
    }

    @Test func enabledByDefaultAndCanBeDisabled() throws {
        #expect(Config.standard.extensions["bluetooth"]?.enabled == true)
        #expect(Config.standard.commandSymbols["bluetooth:devices"] == Bluetooth.defaultSymbol)
        #expect(CommandDescriptions.all["bluetooth:devices"] != nil)
        let config = try Config.parse("[extensions.bluetooth]\nenabled = false")
        #expect(config.extensions["bluetooth"]?.enabled == false)
    }

    @Test func usesNaturalNameOrderAndAddressForTies() {
        let devices = [("BB", "Speaker 2"), ("CC", "Speaker 10"), ("AA", "Speaker 2")].map {
            Bluetooth.Device(address: $0.0, name: $0.1, connected: false, major: 4, minor: 0)
        }
        #expect(Bluetooth.sorted(devices).map(\.address) == ["AA", "BB", "CC"])
    }
}
