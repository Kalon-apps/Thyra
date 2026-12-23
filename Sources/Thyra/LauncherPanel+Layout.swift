import AppKit
import ThyraCore

extension LauncherPanel {
    // MARK: Building

    func apply(config: Config) {
        baseConfig = config
        build(Self.zoomed(config, by: zoom))
        if isVisible { refocusAfterBuild() }
    }

    /// Rebuilding swaps the content view, which drops keyboard focus from the search field.
    private func refocusAfterBuild() {
        if mode.gridCellSize == nil, selected >= offset + rows.count { offset = selected - rows.count + 1; refresh() }
        makeFirstResponder(input)
        if let editor = input.currentEditor() as? NSTextView {
            editor.insertionPointColor = NSColor(config.appearance.foreground)
            editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
        }
        if overlay == .actions { focusMenu(clear: false) }
    }

    /// The actions menu opened: its search field takes the typing.
    func focusMenu(clear: Bool) {
        if clear {
            menuField.stringValue = ""
            menuQuery = ""
            menuSelected = 0
        }
        guard config.appearance.actionsSearch else { return }
        // A hidden field does not take focus; layoutMenu gives the menu its place.
        actionsMenuView.isHidden = false
        makeFirstResponder(menuField)
        if let editor = menuField.currentEditor() as? NSTextView {
            editor.insertionPointColor = NSColor(config.appearance.foreground)
            editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
        }
    }

    /// The actions menu closed: typing goes to the search bar again, the cursor after its text.
    func leaveMenu() {
        menuQuery = ""
        guard menuField.currentEditor() != nil else { return }
        makeFirstResponder(input)
        if let editor = input.currentEditor() as? NSTextView {
            editor.insertionPointColor = NSColor(config.appearance.foreground)
            editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
        }
    }

    /// Sizes scaled by the zoom; the window keeps its configured width and height, so more or fewer rows fit.
    private static func zoomed(_ config: Config, by zoom: Double) -> Config {
        var c = config
        c.appearance.fontSize = (c.appearance.fontSize * zoom).rounded()
        c.appearance.rowHeight = (c.appearance.rowHeight * zoom).rounded()
        c.appearance.padding = (c.appearance.padding * zoom).rounded()
        return c
    }

    /// Changes the zoom by steps of 10% (0 resets it), rebuilding the panel in place.
    func setZoom(_ step: Int) {
        let z = step == 0 ? 1 : min(2.5, max(0.5, ((zoom + Double(step) * 0.1) * 10).rounded() / 10))
        guard z != zoom else { return }
        zoom = z
        UserDefaults.standard.set(z, forKey: "zoom")
        build(Self.zoomed(baseConfig, by: zoom))
        refocusAfterBuild()
        showStatus("Zoom \(Int((z * 100).rounded()))%")
    }

    private func build(_ config: Config) {
        self.config = config
        symbolCache = [:]
        readyImages = [:]
        let a = config.appearance
        font = a.font.isEmpty ? NSFont.systemFont(ofSize: a.fontSize)
            : NSFont(name: a.font, size: a.fontSize) ?? NSFont.systemFont(ofSize: a.fontSize)

        let root = FlippedView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(a.background).cgColor
        root.layer?.cornerRadius = a.cornerRadius
        root.layer?.masksToBounds = true
        root.layer?.borderWidth = a.borderWidth
        root.layer?.borderColor = NSColor(a.border).cgColor
        if a.glass { addGlass(to: root, a) }

        field.removeFromSuperview()
        field.isBordered = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.focusRingType = .none
        field.allowsEditingTextAttributes = false
        field.isAutomaticTextCompletionEnabled = false
        field.contentType = nil
        field.wantsLayer = true
        field.layer?.contentsFormat = .RGBA8Uint
        if #available(macOS 15.2, *) { field.allowsWritingTools = false }
        let searchFont = NSFont(descriptor: font.fontDescriptor, size: (a.fontSize * 1.15).rounded()) ?? font
        field.font = searchFont
        placeholder.removeFromSuperview()
        placeholder.font = searchFont
        placeholder.textColor = NSColor(a.dimmed)
        placeholder.lineBreakMode = .byTruncatingTail
        placeholder.wantsLayer = true
        placeholder.layer?.contentsFormat = .RGBA8Uint
        root.addSubview(placeholder)
        scopeLabel.removeFromSuperview()
        scopeLabel.font = smallFont(0.8)
        scopeLabel.textColor = NSColor(a.dimmed)
        scopeLabel.lineBreakMode = .byTruncatingTail
        scopeLabel.stringValue = ""
        scopeLabel.wantsLayer = true
        scopeLabel.layer?.contentsFormat = .RGBA8Uint
        root.addSubview(scopeLabel)
        field.textColor = NSColor(a.foreground)
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        fieldHeight = ceil(field.intrinsicContentSize.height)
        rowLabelHeight = Self.lineHeight(font)
        setPlaceholder()
        root.addSubview(field)
        secretField.removeFromSuperview()
        secretField.isBordered = false
        secretField.drawsBackground = false
        secretField.focusRingType = .none
        secretField.font = searchFont
        secretField.textColor = NSColor(a.foreground)
        secretField.isHidden = !mode.secret
        field.isHidden = mode.secret
        root.addSubview(secretField)
        let pad = a.padding
        field.frame = NSRect(x: pad * 1.5, y: headerInset, width: a.width - pad * 3, height: fieldHeight)
        secretField.frame = field.frame
        placeholder.frame = field.frame.insetBy(dx: 2, dy: 0)

        // The footer's height decides how many rows fit, so it is measured first.
        buildFooter(in: root, font: font)

        selectionView.removeFromSuperview()
        selectionView.wantsLayer = true
        selectionView.layer?.backgroundColor = NSColor(a.selection).cgColor
        selectionView.layer?.cornerRadius = min(8, a.cornerRadius)
        selectionView.isHidden = true
        root.addSubview(selectionView)

        // One view per row that fits. They are shuffled between these slots as the list changes (see place).
        let style = RowStyle(a, font: font, titleHeight: rowLabelHeight)
        self.style = style
        rows = (0..<rowCapacity).map { i in
            let row = RowView(style: style)
            row.frame = NSRect(x: pad, y: headerHeight + Double(i) * a.rowHeight, width: a.width - pad * 2, height: a.rowHeight)
            row.isHidden = true
            root.addSubview(row)
            return row
        }
        detailView.removeFromSuperview()
        detailView.style(a, font: font)
        detailView.isHidden = true
        root.addSubview(detailView)
        gridView.removeFromSuperview()
        gridView.style(a, font: smallFont(0.8))
        gridView.isHidden = true
        root.addSubview(gridView)
        buildMenu(in: root, font: font)
        contentView = root
        refresh()
    }

    /// Puts liquid glass (an NSVisualEffectView blur before macOS 26) behind every other view of `root`,
    /// tinted with background at half its alpha, in place of the flat background.
    private func addGlass(to root: NSView, _ a: Config.Appearance) {
        let bg = a.background
        root.layer?.backgroundColor = NSColor.clear.cgColor
        root.appearance = NSAppearance(named: 0.299 * bg.r + 0.587 * bg.g + 0.114 * bg.b < 0.5 ? .darkAqua : .aqua)
        let glass: NSView
        if #available(macOS 26, *) {
            let g = NSGlassEffectView()
            g.cornerRadius = a.cornerRadius
            g.tintColor = NSColor(bg).withAlphaComponent(bg.a * 0.5)
            glass = g
        } else {
            let v = NSVisualEffectView()
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            glass = v
        }
        glass.frame = root.bounds
        glass.autoresizingMask = [.width, .height]
        root.addSubview(glass, positioned: .below, relativeTo: nil)
    }

    /// Height of one line of text in `font`, as a label lays it out.
    static func lineHeight(_ font: NSFont) -> CGFloat {
        let probe = NSTextField(labelWithString: "Ag")
        probe.font = font
        return ceil(probe.intrinsicContentSize.height)
    }

    /// Shows what was searched when a prefix is typed, and keeps the typed text clear of it.
    func layoutScope() {
        guard scopeLabel.stringValue != results.scope else { return }
        scopeLabel.stringValue = results.scope
        let left = config.appearance.padding * 1.5, width = config.appearance.width - left * 2
        scopeLabel.sizeToFit()
        let taken = results.scope.isEmpty ? 0 : min(ceil(scopeLabel.frame.width) + 2, (width / 2).rounded())
        // On one line with the typed text, which is larger.
        let y = placeholder.frame.minY + placeholder.firstBaselineOffsetFromTop - scopeLabel.firstBaselineOffsetFromTop
        scopeLabel.frame = NSRect(x: left + width - taken, y: y.rounded(), width: taken, height: scopeLabel.frame.height)
        field.setFrameSize(NSSize(width: width - (taken > 0 ? taken + left : 0), height: fieldHeight))
    }

    private func smallFont(_ scale: CGFloat) -> NSFont {
        NSFont(descriptor: font.fontDescriptor, size: config.appearance.fontSize * scale) ?? font
    }

    private func buildFooter(in root: NSView, font: NSFont) {
        let a = config.appearance
        footer.subviews.forEach { $0.removeFromSuperview() }
        footerHints = []
        hintViews = [:]
        footerState = nil
        footerLine.wantsLayer = true
        footerLine.layer?.backgroundColor = NSColor(a.border).cgColor
        status.font = smallFont(0.8)
        status.textColor = NSColor(a.dimmed)
        status.lineBreakMode = .byTruncatingTail
        status.wantsLayer = true
        status.layer?.contentsFormat = .RGBA8Uint
        actionsLabel.font = smallFont(0.8)
        actionsLabel.textColor = NSColor(a.foreground)
        actionsLabel.wantsLayer = true
        actionsLabel.layer?.contentsFormat = .RGBA8Uint
        actionsKeys.font = smallFont(0.7)
        actionsKeys.textColor = NSColor(a.foreground)
        actionsKeys.borderColor = NSColor(a.dimmed)
        actionsKeys.keys = config.keybinds.actions.first?.symbols ?? []
        backLabel.font = smallFont(0.8)
        backLabel.textColor = NSColor(a.dimmed)
        backLabel.wantsLayer = true
        backLabel.layer?.contentsFormat = .RGBA8Uint
        backKeys.font = smallFont(0.7)
        backKeys.textColor = NSColor(a.dimmed)
        backKeys.borderColor = NSColor(a.dimmed)
        backKeys.keys = config.keybinds.close.first?.symbols ?? ["esc"]
        for v in [footerLine, status, actionsLabel, actionsKeys, backKeys, backLabel] { footer.addSubview(v) }
        footer.isHidden = !a.footer
        root.addSubview(footer)
        footerHeight = !a.footer ? 0
            : max(ceil(actionsKeys.intrinsicContentSize.height), ceil(actionsLabel.intrinsicContentSize.height)) + headerInset * 2
    }

    private func buildMenu(in root: NSView, font: NSFont) {
        let a = config.appearance
        actionsMenuView.subviews.forEach { $0.removeFromSuperview() }
        actionsMenuView.wantsLayer = true
        actionsMenuView.layer?.backgroundColor = NSColor(a.background).cgColor
        actionsMenuView.layer?.borderColor = NSColor(a.border).cgColor
        actionsMenuView.layer?.borderWidth = max(1, a.borderWidth)
        actionsMenuView.layer?.cornerRadius = min(10, a.cornerRadius)
        menuRows = (0..<7).map { _ in
            let row = MenuRow()
            row.wantsLayer = true
            row.layer?.cornerRadius = min(6, a.cornerRadius)
            row.label.font = smallFont(0.9)
            row.label.textColor = NSColor(a.foreground)
            row.shortcut.font = smallFont(0.7)
            row.shortcut.textColor = NSColor(a.foreground)
            row.shortcut.borderColor = NSColor(a.dimmed)
            row.addSubview(row.label)
            row.addSubview(row.shortcut)
            actionsMenuView.addSubview(row)
            return row
        }
        menuField.isBordered = false
        menuField.drawsBackground = false
        menuField.focusRingType = .none
        menuField.isAutomaticTextCompletionEnabled = false
        menuField.contentType = nil
        if #available(macOS 15.2, *) { menuField.allowsWritingTools = false }
        menuField.font = smallFont(0.9)
        menuField.textColor = NSColor(a.foreground)
        menuField.cell?.usesSingleLineMode = true
        menuField.cell?.wraps = false
        menuField.cell?.isScrollable = true
        menuField.placeholderAttributedString = NSAttributedString(string: "Search actions", attributes: [
            .font: smallFont(0.9), .foregroundColor: NSColor(a.dimmed)])
        menuFieldHeight = ceil(menuField.intrinsicContentSize.height)
        menuFieldLine.wantsLayer = true
        menuFieldLine.layer?.backgroundColor = NSColor(a.border).cgColor
        actionsMenuView.addSubview(menuFieldLine)
        actionsMenuView.addSubview(menuField)
        actionsMenuView.isHidden = true
        root.addSubview(actionsMenuView)
    }

    /// Space above and below the search field; the footer uses the same around its contents.
    private var headerInset: CGFloat {
        ((headerHeight - fieldHeight) / 2).rounded()
    }

    /// The search field's band: at least a row tall, with a padding's worth of room above and below.
    var headerHeight: CGFloat {
        let a = config.appearance
        return max(a.rowHeight, fieldHeight) + a.padding * 2
    }
}
