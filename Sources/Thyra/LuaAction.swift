import AppKit
import ThyraCore

/// Privileged AppKit effects are only available to modules in the signed bundle.
/// User scripts, including command overrides, never pass through this adapter.
struct LuaAction: Decodable {
    let event: String?
    let releaseTimeout: Double?
    let settleMilliseconds: Int?
    let appleScript: String?
    let awake: Bool?

    @MainActor static func command(_ id: String, plugin: String? = nil) -> Command {
        Command(id: id) { run(plugin ?? id) }
    }

    @MainActor static func run(_ id: String) {
        guard let action = try? LuaPlugin.call(id, "run", Caffeinate.isOn, as: Self.self) else { return }
        if let awake = action.awake {
            awake ? Caffeinate.on() : Caffeinate.off()
            return
        }
        Task { @MainActor in
            if let timeout = action.releaseTimeout { await HotKey.keysReleased(within: timeout) }
            if let delay = action.settleMilliseconds { try? await Task.sleep(for: .milliseconds(delay)) }
            DispatchQueue.global(qos: .userInitiated).async {
                if let source = action.appleScript {
                    var error: NSDictionary?
                    NSAppleScript(source: source)?.executeAndReturnError(&error)
                    if let error { NSLog("thyra: \(id): \(error)") }
                } else if let code = action.event {
                    let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
                    let event = NSAppleEventDescriptor(eventClass: fourCC("aevt"), eventID: fourCC(code),
                        targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
                        transactionID: AETransactionID(kAnyTransactionID))
                    do { _ = try event.sendEvent(options: [.noReply], timeout: 10) }
                    catch { NSLog("thyra: \(id) failed: \(error)") }
                }
            }
        }
    }

    private static func fourCC(_ s: String) -> FourCharCode {
        s.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}
