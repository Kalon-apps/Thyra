import AppKit

/// A drag over any display picks a rectangle. Each command gives the rectangle a border of its own, so the
/// border shows which command is active. Escape, a right click or a click with no drag cancels.
@MainActor
final class RegionSelector: NSObject {
    enum Border { case solid, dashed }

    private var windows: [NSWindow] = []
    private var previousApp: NSRunningApplication?
    private var done: ((CGRect?) -> Void)?

    /// `done` gets the rectangle in the coordinates of screencapture -R (points, origin at the top left
    /// of the main display) once the windows are gone, or nil if cancelled or replaced.
    func begin(border: Border, color: NSColor, returningTo app: NSRunningApplication? = nil,
               done: @escaping (CGRect?) -> Void) {
        let pending = self.done
        self.done = done
        previousApp = app ?? previousApp ?? (NSApp.isActive ? nil : NSWorkspace.shared.frontmostApplication)
        // macOS can refuse activation from a hotkey. Use the same fallback as the launcher.
        if !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
            if AXIsProcessTrusted() {
                let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
                AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
        }
        // Tearing down a panel can reset the system cursor to an arrow after its replacement
        // sets the crosshair. Keep the panels even if the first shortcut is still activating us.
        if windows.isEmpty { makeWindows() }
        guard !windows.isEmpty else { cancel(); return }
        for window in windows {
            guard let view = window.contentView as? RegionView else { continue }
            view.reset(border: border, color: color)
            window.orderFront(nil)
            window.makeFirstResponder(view)
        }
        let pointer = NSEvent.mouseLocation
        (windows.first { NSMouseInRect(pointer, $0.frame, false) } ?? windows.first)?.makeKey()
        NSCursor.crosshair.set()
        pending?(nil)
    }

    private func makeWindows() {
        let screens = NSScreen.screens
        guard let top = screens.first?.frame.maxY else { return }
        for screen in screens {
            let frame = screen.frame
            let view = RegionView(frame: NSRect(origin: .zero, size: frame.size))
            view.finish = { [weak self] rect in
                self?.end(rect.map {
                    CGRect(x: frame.minX + $0.minX, y: top - (frame.minY + $0.maxY), width: $0.width, height: $0.height)
                })
            }
            let window = RegionWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isOpaque = false
            // Almost clear: a fully clear window lets the clicks through to the windows below.
            window.backgroundColor = NSColor(white: 0, alpha: 0.01)
            window.hasShadow = false
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.setFrame(frame, display: true)
            window.acceptsMouseMovedEvents = true
            windows.append(window)
        }

        // AppKit can hide the panels without sending a mouse-up or Escape. End that selection
        // before it can resurface on the next activation or keep stale display coordinates.
        for name in [NSApplication.didResignActiveNotification, NSApplication.didChangeScreenParametersNotification,
                     NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(interrupted), name: name, object: nil)
        }
    }

    @objc private func interrupted(_ notification: Notification) {
        if notification.object is RegionWindow { return }
        end(nil, restoreFocus: notification.name == NSApplication.didChangeScreenParametersNotification)
    }

    func cancel() { end(nil) }

    private func end(_ rect: CGRect?, restoreFocus: Bool = true) {
        guard let done else { return }
        self.done = nil
        NotificationCenter.default.removeObserver(self)
        for window in windows {
            (window.contentView as? RegionView)?.finish = nil
            window.orderOut(nil)
        }
        windows = []
        NSCursor.arrow.set()
        if restoreFocus && NSApp.isActive { previousApp?.activate(options: []) }
        previousApp = nil
        done(rect)
    }
}

private final class RegionWindow: NSPanel {
    override var canBecomeKey: Bool { true }

    override func becomeKey() {
        super.becomeKey()
        NSCursor.crosshair.set()
        // Activation can restore the previous app's cursor after this method returns.
        // Reassert once, only if the selection still owns keyboard focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, self.isKeyWindow, self.isVisible, NSApp.isActive else { return }
            NSCursor.crosshair.set()
        }
    }
}

private final class RegionView: NSView {
    private var border = RegionSelector.Border.solid
    private var color = NSColor.white
    var finish: ((NSRect?) -> Void)?
    private var origin: NSPoint?
    private var selection = NSRect.zero

    func reset(border: RegionSelector.Border, color: NSColor) {
        self.border = border
        self.color = color
        origin = nil
        selection = .zero
        needsDisplay = true
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .cursorUpdate, .mouseMoved, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }

    override func mouseDown(with event: NSEvent) {
        origin = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        var p = convert(event.locationInWindow, from: nil)
        p.x = min(max(p.x, bounds.minX), bounds.maxX)
        p.y = min(max(p.y, bounds.minY), bounds.maxY)
        selection = NSRect(x: min(origin.x, p.x), y: min(origin.y, p.y), width: abs(p.x - origin.x), height: abs(p.y - origin.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard origin != nil else { return } // release from a drag before a shortcut switch
        let rect = selection.integral
        finish?(rect.width >= 3 && rect.height >= 3 ? rect : nil)
    }

    override func rightMouseDown(with event: NSEvent) { finish?(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish?(nil) } // Escape
    }

    override func draw(_ dirtyRect: NSRect) {
        guard selection.width > 0, selection.height > 0 else { return }
        color.withAlphaComponent(0.08).setFill()
        selection.fill()
        // A dark line below the colored one, so the border shows on light and on dark content.
        let path = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 2
        NSColor(white: 0, alpha: 0.5).setStroke()
        path.stroke()
        path.lineWidth = 1
        if border == .dashed { path.setLineDash([6, 4], count: 2, phase: 0) }
        color.withAlphaComponent(1).setStroke()
        path.stroke()
    }
}
