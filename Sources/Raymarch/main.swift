import AppKit
import RaymarchCore

let args = CommandLine.arguments.dropFirst()

// macOS AutoFill (passwords, one-time codes) keeps a window of its own under every focused text field.
// When it shows over the search field, it is a blank rounded rectangle on top of the rows. Raymarch has
// no field AutoFill can fill, so AppKit's AutoFill heuristics are off for the whole app. AppKit reads
// this once, so it is set before the app starts.
UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false])

if args.contains("--help") {
    print("usage: raymarch [--check | --show | --snapshot FILE | --bench]\n  --check       validate the config and exit\n  --show        open the launcher immediately\n  --snapshot    render the launcher to a PNG and exit\n  --bench       time searching, typing, moving the selection and opening, then exit")
    exit(0)
}

if args.contains("--check") {
    do {
        let url = try ConfigLocation.ensureExists()
        let c = try Config.load(from: url)
        let lua = LuaCommands(configURL: url)
        try LuaPlugin.validate()
        try lua.validate()
        print("bundled Lua plugins: \(LuaPlugin.ids.count)")
        for id in lua.scripts.keys.sorted() { print(ScriptCommand.commandID(id)) }
        print("config ok: \(url.path)")
        print("hotkey: \(c.hotkey)")
        let apps = AppIndex.scan(paths: c.search.paths, maxDepth: c.search.maxDepth)
        print("apps indexed: \(apps.count)")
        let shortcuts = ShortcutImport.resolve(ShortcutImport.load(paths: c.shortcutImports), manual: c.appShortcuts,
                                               apps: apps) { Bundle(path: $0)?.bundleIdentifier }
        print("app shortcuts: \(shortcuts.count)")
        for app in apps where shortcuts[app.path] != nil {
            print("  \(app.name): \(shortcuts[app.path]!.joined(separator: " "))")
        }
        exit(0)
    } catch {
        FileHandle.standardError.write("config error: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
