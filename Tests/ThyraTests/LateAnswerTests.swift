import AppKit
import Testing
import ThyraCore
@testable import Thyra

/// An answer that comes after the launcher was closed, or another view opened, leaves things as they are.
/// Else it would take the keyboard from whatever is being typed by then.
@Suite @MainActor struct LateAnswerTests {
    private let cafe = WiFi.Network(ssid: "Cafe", rssi: -50, secure: true, known: true)
    private static let two = "case \"$1\" in file) printf '100.0.0.1\\tone\\t\\n100.0.0.2\\ttwo\\t\\n';; "
        + "*) echo '{\"Peer\":{\"a\":{\"DNSName\":\"one.example.\",\"OS\":\"iOS\"},\"b\":{\"DNSName\":\"two.example.\",\"OS\":\"android\"}}}';; esac"

    /// Holds the join until the test lets it go on.
    private func wifi(_ launcher: ToldLauncher, _ answer: String?) -> (WiFiExtension, DispatchSemaphore) {
        let wifi = WiFiExtension(host: launcher.host), gate = DispatchSemaphore(value: 0)
        wifi.associate = { _, _ in gate.wait(); return answer }
        wifi.scan = { WiFiExtension.Scan(seen: [WiFi.Network(ssid: "Cafe", rssi: -50, secure: true)], found: 1, known: ["Cafe"]) }
        launcher.closed = { wifi.panelDidClose() }
        return (wifi, gate)
    }
    private func settle() async throws { try await Task.sleep(nanoseconds: 500_000_000) }

    @Test(arguments: [nil, "wrong password"]) func aJoinLeavesAClosedLauncherClosed(_ answer: String?) async throws {
        let launcher = ToldLauncher(), (wifi, gate) = wifi(launcher, answer)
        launcher.show(wifi.listMode)
        wifi.join(cafe, password: nil)
        launcher.close()
        gate.signal()
        try await settle()
        #expect(launcher.showing == nil)
        // Nor does it replace another view.
        launcher.show(wifi.listMode)
        wifi.join(cafe, password: nil)
        launcher.show(PanelMode(name: "clipboard", placeholder: "") { _ in .empty })
        gate.signal()
        try await settle()
        #expect(launcher.showing == "clipboard")
    }

    @Test func aJoinStillInViewGoesOn() async throws {
        var launcher = ToldLauncher(), (joins, gate) = wifi(launcher, nil)
        launcher.show(joins.passwordMode(cafe))
        joins.join(cafe, password: "secret")
        gate.signal()
        try await launcher.wait { launcher.showing == "wifi-join" }
        joins.panelDidClose()
        launcher = ToldLauncher()
        (joins, gate) = wifi(launcher, "wrong password")
        launcher.show(joins.listMode)
        joins.join(cafe, password: nil)
        gate.signal()
        try await launcher.wait { launcher.showing == "wifi-password" }
    }

    @Test func theChoiceOfAPhoneDoesNotOpenTheLauncherAgain() async throws {
        let folder = try TestFolder(), launcher = ToldLauncher()
        defer { folder.remove() }
        var said: [String] = []
        let taildrop = TaildropExtension(host: launcher.host, status: { message, _ in said.append(message) }, savePhone: { _ in nil })
        try taildrop.apply(ExtensionSettings(id: "taildrop", table: [
            "cli": .string(folder.tool(Self.two)), "download_dir": .string(folder.url.path), "phone": .string("")]))
        let send = try #require(taildrop.actions(for: "/a.txt").first)
        launcher.show(PanelMode(name: "files", placeholder: "") { _ in .empty })
        send.run()
        try await launcher.wait { launcher.showing == "taildrop-phone" }
        #expect(launcher.titles() == ["one", "two"])

        said = []
        launcher.show(PanelMode(name: "files", placeholder: "") { _ in .empty })
        send.run()
        launcher.close()
        try await launcher.wait { said.count > 1 }
        #expect(launcher.showing == nil)
        // It is said instead, and never that something was sent.
        #expect(said.last?.contains("more than one phone") == true, "\(said)")
    }

    @Test func aWrongMasterPasswordDoesNotOpenTheLauncherAgain() async throws {
        let folder = try TestFolder(), launcher = ToldLauncher()
        defer { folder.remove() }
        let tool = try folder.tool("sleep 0.2; echo 'Error: Invalid credentials' >&2; exit 1")
        let passwords = KeePassXCExtension(host: launcher.host)
        passwords.findCLI = { tool }
        let search = try #require(passwords.commands.first)
        for closes in [false, true] {
            search.run()
            #expect(launcher.showing == "prompt")
            try #require(launcher.rows("secret").first).action()
            #expect(launcher.showing == "keepassxc")
            if closes {
                launcher.close()
                try await Task.sleep(nanoseconds: 1_000_000_000)
                #expect(launcher.showing == nil)
            } else {
                try await launcher.wait { launcher.showing == "prompt" }
                launcher.close()
            }
        }
    }

    @Test func aScriptThatFailsAfterItsOutputWasClosedStaysAway() async throws {
        let launcher = ToldLauncher()
        let script = try #require(Config.parse("[scripts.slow]\nrun = \"sleep 0.3; echo no >&2; exit 1\"\noutput = \"show\"\n").scripts["slow"])
        let scripts = ScriptCommands(host: launcher.host, current: { _ in script }, dismiss: {}, paste: { nil })
        scripts.command("slow", script).run()
        try await launcher.wait { launcher.showing == "script-error" }
        scripts.command("slow", script).run()
        #expect(launcher.showing?.hasPrefix("script-error") == false)
        launcher.close()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(launcher.showing == nil)
    }
}
