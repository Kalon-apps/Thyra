import AppKit
import ThyraCore

extension LauncherPanel {
    func layoutFooter(height: CGFloat) {
        let a = config.appearance, pad = a.padding, fh = footerHeight
        guard a.footer else { return }
        // Menu commands are offered right to left before "Actions" in menu order, while they fit. Moving
        // the selection mostly leaves the same ones: then the footer stays as it is and takes the new actions.
        let shownEntries = overlay == .none ? menuEntries(footerOnly: true) : []
        let state = FooterState(height: height, status: statusText,
                                hints: shownEntries.map { FooterState.Hint(title: $0.title, keys: $0.keys) },
                                back: mode.onClose != nil)
        if state == footerState {
            for i in footerHints.indices { footerHints[i].run = shownEntries[i].run }
            return
        }
        footerState = state
        let footerFrame = NSRect(x: 0, y: height - fh, width: a.width, height: fh)
        if footer.frame != footerFrame { footer.frame = footerFrame }
        let lineFrame = NSRect(x: 0, y: 0, width: a.width, height: 1)
        if footerLine.frame != lineFrame { footerLine.frame = lineFrame }
        let keys = footerMetrics.actionsKeys
        let actionsKeysFrame = NSRect(x: a.width - pad * 1.5 - ceil(keys.width), y: ((fh - keys.height) / 2).rounded(),
                                      width: ceil(keys.width), height: ceil(keys.height))
        if actionsKeys.frame != actionsKeysFrame { actionsKeys.frame = actionsKeysFrame }
        let label = footerMetrics.actionsLabel
        let actionsLabelFrame = NSRect(x: actionsKeysFrame.minX - pad - ceil(label.width), y: ((fh - label.height) / 2).rounded(),
                                       width: ceil(label.width), height: ceil(label.height))
        if actionsLabel.frame != actionsLabelFrame { actionsLabel.frame = actionsLabelFrame }
        // In a sub-view the close key's caps and "Back" lead on the left.
        var left = pad * 1.5
        if backKeys.isHidden != !state.back { backKeys.isHidden = !state.back }
        if backLabel.isHidden != !state.back { backLabel.isHidden = !state.back }
        if state.back {
            let ks = footerMetrics.backKeys ?? {
                let s = backKeys.intrinsicContentSize
                footerMetrics.backKeys = s
                return s
            }()
            let ls = footerMetrics.backLabel ?? {
                let s = backLabel.intrinsicContentSize
                footerMetrics.backLabel = s
                return s
            }()
            let backKeysFrame = NSRect(x: left, y: ((fh - ks.height) / 2).rounded(), width: ceil(ks.width), height: ceil(ks.height))
            if backKeys.frame != backKeysFrame { backKeys.frame = backKeysFrame }
            let backLabelFrame = NSRect(x: backKeysFrame.maxX + pad, y: ((fh - ls.height) / 2).rounded(),
                                        width: ceil(ls.width) + 2, height: ceil(ls.height))
            if backLabel.frame != backLabelFrame { backLabel.frame = backLabelFrame }
            left = backLabelFrame.maxX + pad * 2
        }
        // A status message keeps the room it needs (up to half the footer); it truncates past that.
        let statusWidth = statusText.isEmpty ? 0 : min(ceil(status.intrinsicContentSize.width), a.width / 2)
        let leftLimit = left + (statusWidth > 0 ? statusWidth + pad * 2 : 0)
        let available = actionsLabelFrame.minX - pad * 2 - leftLimit
        var groups: [(NSTextField, KeycapsView, NSSize, CGFloat, () -> Void)] = []
        var used: CGFloat = 0
        for entry in shownEntries {
            // A hint's views are made once and kept in the footer, hidden while it isn't offered.
            let name = entry.title + "\u{1}" + entry.keys.joined(separator: "\u{1}")
            let (label, caps, capsSize) = hintViews[name] ?? {
                let label = NSTextField(labelWithString: entry.title)
                label.font = actionsLabel.font
                label.textColor = NSColor(a.foreground)
                label.sizeToFit()
                label.frame.size.width = ceil(label.frame.width) + 2 // labels clip their last glyph at the exact width
                let caps = KeycapsView()
                caps.font = actionsKeys.font
                caps.textColor = actionsKeys.textColor
                caps.borderColor = actionsKeys.borderColor
                caps.keys = entry.keys
                let capsSize = caps.intrinsicContentSize
                label.isHidden = true
                caps.isHidden = true
                footer.addSubview(label)
                footer.addSubview(caps)
                hintViews[name] = (label, caps, capsSize)
                return (label, caps, capsSize)
            }()
            let w = label.frame.width + (entry.keys.isEmpty ? 0 : pad + ceil(capsSize.width))
            guard used + w + (groups.isEmpty ? 0 : pad * 2) <= available else { break }
            used += w + (groups.isEmpty ? 0 : pad * 2)
            groups.append((label, caps, capsSize, w, entry.run))
        }
        // Hiding and immediately showing a shared hint invalidates AppKit's display cycle
        // twice. Keep it in place and replace only its action when the selection changes.
        for hint in footerHints where !groups.contains(where: { $0.0 === hint.label }) {
            hint.label.isHidden = true
            hint.keys.isHidden = true
        }
        footerHints.removeAll(keepingCapacity: true)
        var right = actionsLabelFrame.minX - pad * 2
        for (label, caps, ks, w, run) in groups.reversed() {
            let x = right - w
            let ls = label.frame.size
            let labelFrame = NSRect(x: x, y: ((fh - ls.height) / 2).rounded(), width: ls.width, height: ceil(ls.height))
            if label.frame != labelFrame { label.frame = labelFrame }
            let capsFrame = NSRect(x: labelFrame.maxX + pad, y: ((fh - ks.height) / 2).rounded(),
                                   width: ceil(ks.width), height: ceil(ks.height))
            if caps.frame != capsFrame { caps.frame = capsFrame }
            if caps.isHidden != caps.keys.isEmpty { caps.isHidden = caps.keys.isEmpty }
            if label.isHidden { label.isHidden = false }
            footerHints.insert((label, caps, run), at: 0)
            right = x - pad * 2
        }
        if statusText.isEmpty {
            if !status.isHidden { status.isHidden = true }
        } else {
            let sh = footerMetrics.statusHeight ?? {
                let h = ceil(status.intrinsicContentSize.height)
                footerMetrics.statusHeight = h
                return h
            }()
            let statusFrame = NSRect(x: left, y: ((fh - sh) / 2).rounded(), width: max(0, right - left), height: sh)
            if status.frame != statusFrame { status.frame = statusFrame }
            if status.isHidden { status.isHidden = false }
        }
    }

    /// Arrow keys only change the two highlights. Filtering or changing the item
    /// still lays out the menu and all its shortcuts.
    func moveMenuSelection(_ delta: Int) {
        let count = shownEntries.count
        guard count > 1 else { return }
        if menuRows.indices.contains(menuSelected) { menuRows[menuSelected].layer?.backgroundColor = NSColor.clear.cgColor }
        menuSelected = (menuSelected + delta + count) % count
        if menuRows.indices.contains(menuSelected) {
            menuRows[menuSelected].layer?.backgroundColor = NSColor(config.appearance.selection).cgColor
        }
    }

    /// The menu's search text changed: only the menu moves, unless a compact panel is now too short for it.
    func relayoutMenu() {
        layoutMenu(height: frame.height)
        if !config.search.expanded, !actionsMenuView.isHidden,
           actionsMenuView.frame.minY < headerHeight + config.appearance.padding / 2 { refresh() }
    }

    func layoutMenu(height: CGFloat) {
        if overlay == .none {
            if !actionsMenuView.isHidden { actionsMenuView.isHidden = true }
            return
        }
        let a = config.appearance, pad = a.padding
        // The same popup shows the actions, or the recorder while a hotkey is being set.
        var entries: [MenuEntry]
        var recording = false
        let searching = overlay == .actions && a.actionsSearch
        switch overlay {
        case .actions: entries = shownEntries
        case .recording(_, let title):
            recording = true
            entries = [MenuEntry(title: "Hotkey for \(title)", keys: []) {},
                       MenuEntry(title: recordingHint, keys: config.keybinds.close.first?.symbols ?? []) {}]
        case .none: entries = []
        }
        // The search text matches no action: one dimmed row says so.
        let noMatch = searching && entries.isEmpty && selected < results.count
        if noMatch { entries = [MenuEntry(title: "No actions", keys: []) {}] }
        actionsMenuView.isHidden = entries.isEmpty
        guard !entries.isEmpty else { return }
        menuSelected = min(menuSelected, entries.count - 1)
        let rowH = a.rowHeight, width = min(320, a.width - pad * 2)
        // The search field is under the rows, so it stays in its place while the list changes.
        let rowsH = CGFloat(min(entries.count, menuRows.count)) * rowH + pad
        let searchH = searching ? max(rowH, menuFieldHeight + pad) : 0
        let menuH = rowsH + searchH
        menuField.isHidden = !searching
        menuFieldLine.isHidden = !searching
        if searching {
            menuFieldLine.frame = NSRect(x: 0, y: rowsH, width: width, height: 1)
            menuField.frame = NSRect(x: pad * 1.5 - 2, y: rowsH + ((searchH - menuFieldHeight) / 2).rounded(),
                                     width: width - pad * 3 + 4, height: menuFieldHeight)
        }
        let x = a.actionsMenu == "right" ? a.width - pad - width : pad
        actionsMenuView.frame = NSRect(x: x, y: height - footerHeight - pad / 2 - menuH, width: width, height: menuH)
        for (i, row) in menuRows.enumerated() {
            row.isHidden = i >= entries.count
            guard i < entries.count else { continue }
            row.frame = NSRect(x: pad / 2, y: pad / 2 + CGFloat(i) * rowH, width: width - pad, height: rowH)
            if row.label.stringValue != entries[i].title { row.label.stringValue = entries[i].title }
            row.label.textColor = NSColor(recording && i == 1 ? a.accent : noMatch ? a.dimmed : a.foreground)
            row.shortcut.keys = entries[i].keys
            row.shortcut.isHidden = entries[i].keys.isEmpty
            let keys = row.shortcut.intrinsicContentSize
            row.shortcut.frame = NSRect(x: row.frame.width - pad - ceil(keys.width), y: ((rowH - keys.height) / 2).rounded(),
                                        width: ceil(keys.width), height: ceil(keys.height))
            let lh = ceil(row.label.intrinsicContentSize.height)
            row.label.frame = NSRect(x: pad, y: ((rowH - lh) / 2).rounded(),
                                     width: max(0, row.shortcut.frame.minX - pad * 2), height: lh)
            row.layer?.backgroundColor = !recording && !noMatch && i == menuSelected ? NSColor(a.selection).cgColor : NSColor.clear.cgColor
        }
    }

    /// The actions the menu shows: all of them, or those its search text matches, best match first.
    var shownEntries: [MenuEntry] {
        let all = menuEntries()
        guard config.appearance.actionsSearch, !menuQuery.isEmpty else { return all }
        return ActionSearch.matching(menuQuery, in: all.map(\.title)).map { all[$0] }
    }

    /// The footer changes on every selection. Skip building shortcuts and actions that
    /// are only used when the menu itself opens.
    private func menuEntries(footerOnly: Bool = false) -> [MenuEntry] {
        guard selected < results.count else { return [] }
        let item = results[selected]
        var entries: [MenuEntry] = []
        if !footerOnly {
            entries.append(MenuEntry(title: item.launchTitle, keys: config.keybinds.launch.first?.symbols ?? []) {
                [unowned self] in
                overlay = .none
                launchSelected()
            })
        }
        for action in item.extraActions where !footerOnly || action.shortcut != nil {
            entries.append(MenuEntry(title: action.title, keys: action.shortcut?.symbols ?? []) { [unowned self] in
                overlay = .none
                action.run()
            })
        }
        if !footerOnly, let forceKill = item.forceKill {
            entries.append(MenuEntry(title: "Force Kill", keys: config.keybinds.forceQuit.first?.symbols ?? []) {
                [unowned self] in
                overlay = .none
                forceKill()
            })
        }
        if let target = item.hotkeyTarget, !footerOnly || item.quit == nil {
            entries.append(MenuEntry(title: "Set Hotkey", keys: config.keybinds.setHotkey.first?.symbols ?? []) {
                [unowned self] in startRecording(target, title: item.title)
            })
            if !footerOnly, hotkeyFor(target) != nil {
                entries.append(MenuEntry(title: "Remove Hotkey", keys: []) { [unowned self] in
                    overlay = .none
                    showStatus(onRemoveHotkey(target))
                })
            }
        }
        if !footerOnly, let close = item.closeAgent {
            entries.append(MenuEntry(title: close.title, keys: config.keybinds.closeAgent.first?.symbols ?? []) {
                [unowned self] in
                overlay = .none
                close.run()
            })
        }
        if let save = item.saveLink {
            entries.append(MenuEntry(title: save.title, keys: config.keybinds.saveLink.first?.symbols ?? []) {
                [unowned self] in saveLinkSelected()
            })
        }
        if let alias = item.setAlias {
            entries.append(MenuEntry(title: "Set Alias", keys: config.keybinds.setAlias.first?.symbols ?? []) {
                [unowned self] in
                overlay = .none
                alias()
            })
        }
        if let copy = item.copy {
            entries.append(MenuEntry(title: copy.title, keys: config.keybinds.copy.first?.symbols ?? []) {
                [unowned self] in copySelected()
            })
        }
        if footerOnly { return entries }
        if let uninstall = item.uninstall {
            entries.append(MenuEntry(title: "Uninstall", keys: config.keybinds.uninstall.first?.symbols ?? []) {
                [unowned self] in
                overlay = .none
                uninstall()
            })
        }
        if item.bury != nil {
            entries.append(MenuEntry(title: "Bury", keys: config.keybinds.bury.first?.symbols ?? []) {
                [unowned self] in burySelected()
            })
        }
        if item.disable != nil {
            entries.append(MenuEntry(title: "Disable", keys: config.keybinds.disableCommand.first?.symbols ?? []) {
                [unowned self] in disableSelected()
            })
        }
        if let open = item.openInApp {
            entries.append(MenuEntry(title: open.title, keys: config.keybinds.openInApp.first?.symbols ?? []) {
                [unowned self] in
                overlay = .none
                dismiss(restoreFocus: false)
                open.run()
            })
        }
        if item.quit != nil, item.isRunning() {
            entries.append(MenuEntry(title: "Quit", keys: config.keybinds.quit.first?.symbols ?? []) {
                [unowned self] in control(.quit)
            })
            entries.append(MenuEntry(title: "Force Quit", keys: config.keybinds.forceQuit.first?.symbols ?? []) {
                [unowned self] in control(.forceQuit)
            })
            entries.append(MenuEntry(title: "Restart", keys: config.keybinds.restart.first?.symbols ?? []) {
                [unowned self] in control(.restart)
            })
        }
        return entries
    }

    /// Copies what the selected item pastes and closes the panel; nothing is pasted.
    func copySelected() {
        overlay = .none
        guard selected < results.count, let copy = results[selected].copy else { return }
        dismiss()
        copy.run()
    }

    /// True when the copy keybind is for the selected item: it has a copy action and no text is selected
    /// in the search field (⌘C copies selected text).
    var copiesItem: Bool {
        guard selected < results.count, results[selected].copy != nil else { return false }
        return (input.currentEditor()?.selectedRange.length ?? 0) == 0
    }

    /// Saves or removes the selected web address, then searches again so the list shows the change.
    func saveLinkSelected() {
        overlay = .none
        guard selected < results.count, let save = results[selected].saveLink else { return }
        let message = save.run()
        let (keptSelected, keptOffset) = (selected, offset)
        requery()
        if results.count > 0 {
            selected = min(keptSelected, results.count - 1)
            offset = min(keptOffset, selected)
            refresh()
        }
        showStatus(message)
    }

    /// Turns the selected command off; the list is searched again without it.
    func burySelected() {
        overlay = .none
        guard selected < results.count, let bury = results[selected].bury else { return }
        showStatus(bury())
    }

    func disableSelected() {
        overlay = .none
        guard selected < results.count, let disable = results[selected].disable else { return }
        showStatus(disable())
    }

    /// Quits or restarts the selected app, keeping the panel open to show the result.
    func control(_ how: AppControl) {
        overlay = .none
        guard selected < results.count, let quit = results[selected].quit else { return }
        showStatus(quit(how))
        refresh()
    }

    func appControl(for combo: KeyCombo) -> AppControl? {
        let k = config.keybinds
        if k.forceQuit.contains(combo) { return .forceQuit }
        if k.quit.contains(combo) { return .quit }
        if k.restart.contains(combo) { return .restart }
        return nil
    }
}
