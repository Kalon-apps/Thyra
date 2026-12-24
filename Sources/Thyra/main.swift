import AppKit
import ThyraCore

let args = CommandLine.arguments.dropFirst()

if args.contains("--help") {
    print("usage: thyra [--check | --show | --snapshot FILE | --bench | --measure | --clipboard-key-from SERVICE]\n  --check       validate the config and exit\n  --show        open the launcher immediately\n  --snapshot    render the launcher to a PNG and exit\n  --bench       time searching, typing, moving the selection and opening, then exit\n  --measure     run hidden beside the one in use, be used for a while and rest, to measure it\n  --clipboard-key-from SERVICE\n                take over the key of a copied clipboard history from another app's Keychain item, and exit\n\n\(Origin.credit) (\(Origin.link)),\n\(Origin.note).")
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
                                               apps: apps) { ShortcutImport.bundleIdentifier(at: $0) }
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

if let i = args.firstIndex(of: "--clipboard-key-from") {
    guard i + 1 < CommandLine.arguments.count else {
        FileHandle.standardError.write("--clipboard-key-from needs the name of a Keychain service\n".data(using: .utf8)!)
        exit(1)
    }
    let problem = ClipboardMonitor.takeKey(from: CommandLine.arguments[i + 1])
    print(problem ?? "The clipboard history's key is taken over.")
    exit(problem == nil ? 0 : 1)
}

SpareMemory.giveBack()

// macOS AutoFill (passwords, one-time codes) keeps a window of its own under every focused text field.
// When it shows over the search field, it is a blank rounded rectangle on top of the rows. Thyra has
// no field AutoFill can fill, so AppKit's AutoFill heuristics are off for the whole app. AppKit reads
// this once, so it is set before the app starts.
UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false])

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
