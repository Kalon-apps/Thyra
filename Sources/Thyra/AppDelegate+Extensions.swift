import AppKit
import ThyraCore

extension AppDelegate {
    func applyExtensions() {
        activeExtensions = allExtensions.filter { ext in
            let id = type(of: ext).id
            guard let settings = config.extensions[id], settings.enabled else { return false }
            do { try ext.apply(settings); return true }
            catch { NSLog("thyra: extension \(id) is off: \(error)"); return false }
        }
        for ext in allExtensions where !activeExtensions.contains(where: { $0 === ext }) { ext.disable() }
    }

    /// Re-reads the config even if the file looks unchanged, and applies it.
    func reloadNow() {
        reloadLua()
        configModified = nil
        if reloadConfig() { applyConfig() }
        rescan()
        if panel.isVisible { panel.reloadResults() }
    }

    func applyConfig() {
        panel.apply(config: config)
        LoginItem.sync(enabled: config.launchAtLogin)
        AgentRows.typedLast = config.search.agentsLast
        AgentRows.folderLimit = config.search.agentFolder
        Fuzzy.anyWordOrder = config.search.anyWordOrder
        colorPicker.apply(config.colorPicker)
        registerHotKey()
        watchConfig()
    }

    /// live_reload: applies the config as soon as it is saved, redrawing the launcher if it is open.
    /// Watches the directory, since editors often replace the file instead of writing into it.
    func watchConfig() {
        guard config.liveReload, let configURL else {
            configWatcher = nil
            return
        }
        // A symlinked config.toml and its sibling commands folder can have different parents.
        let paths = Set([configURL, configURL.resolvingSymlinksInPath()].map {
            $0.deletingLastPathComponent().resolvingSymlinksInPath().path
        }).sorted()
        guard configWatcher?.paths != paths else { return }
        configWatcher = DirectoryWatcher(paths: paths, latency: 0.1) { [weak self] in
            guard let self else { return }
            reloadLua()
            guard reloadConfig() else { return }
            applyConfig()
            if panel.isVisible { panel.reloadResults() }
        }
    }

    func reloadLua() {
        guard let configURL else { return }
        luaLoad?.cancel()
        luaLoad = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { LuaCommands(configURL: configURL) }.value
            guard !Task.isCancelled, let self else { return }
            for error in loaded.errors { NSLog("thyra: Lua: \(error)") }
            guard luaScripts != loaded.scripts else { return }
            luaScripts = loaded.scripts
            catalogStore = nil
            if panel.isVisible { panel.reloadResults() }
        }
    }
}
