import AppKit
import RaymarchCore

/// While the panel is open, watches for presses of reminder shortcuts (which belong to another app,
/// such as AeroSpace) and reports them so the panel can get out of the way. Raymarch never handles
/// those shortcuts itself: the tap only listens, and the key still reaches its owner.
@MainActor
final class ReminderWatcher {
    var combos: Set<KeyCombo> = []
    var onHit: () -> Void = {}

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var activationObserver: NSObjectProtocol?
    private var warned = false

    func start() {
        // Without Accessibility permission the tap can't be created; switching apps still closes the panel.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { self?.onHit() }
        }
        guard tap == nil, !combos.isEmpty, CGPreflightListenEventAccess() || AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: { _, type, event, info in
            if type == .keyDown, let info {
                let watcher = Unmanaged<ReminderWatcher>.fromOpaque(info).takeUnretainedValue()
                MainActor.assumeIsolated { watcher.handle(event) }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: me) else {
            if !warned { NSLog("raymarch: grant Accessibility permission so reminder shortcuts close the panel") }
            warned = true
            return
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
    }

    func stop() {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func handle(_ event: CGEvent) {
        let flags = event.flags
        var mods: Modifiers = []
        if flags.contains(.maskCommand) { mods.insert(.command) }
        if flags.contains(.maskAlternate) { mods.insert(.option) }
        if flags.contains(.maskControl) { mods.insert(.control) }
        if flags.contains(.maskShift) { mods.insert(.shift) }
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if combos.contains(KeyCombo(keyCode: code, modifiers: mods)) { onHit() }
    }
}
