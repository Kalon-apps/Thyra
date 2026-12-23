import AppKit
import ThyraCore
import IOKit.pwr_mgt

/// Keeps the Mac and its display awake, as `caffeinate -di` does, until turned off or Thyra quits.
/// While on, a cup shows in the menu bar; a click on it turns it off.
@MainActor
enum Caffeinate {
    private static var assertion: IOPMAssertionID = 0
    private static var statusItem: NSStatusItem?
    private static let target = Target()

    static var isOn: Bool { assertion != 0 }

    struct Active: Decodable {
        let title, symbol, menuSymbol, tooltip: String
    }
    static let active = try? LuaPlugin.call("macos:caffeinate", "active", true, as: Active.self)

    static func on() {
        guard !isOn, let active else { return }
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Thyra: macos:caffeinate" as CFString, &id)
        guard result == kIOReturnSuccess else {
            NSLog("thyra: caffeinate failed: \(result)")
            return
        }
        assertion = id
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: active.menuSymbol, accessibilityDescription: "Caffeinate on")
        item.button?.toolTip = active.tooltip
        item.button?.target = target
        item.button?.action = #selector(Target.clicked)
        statusItem = item
    }

    static func off() {
        guard isOn else { return }
        IOPMAssertionRelease(assertion)
        assertion = 0
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    private final class Target: NSObject {
        @MainActor @objc func clicked() { Caffeinate.off() }
    }
}
