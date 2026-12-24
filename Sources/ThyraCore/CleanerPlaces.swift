import Foundation

/// The fixed list of places. `refusal` is asked for each thing right before it goes.
extension Cleaner {
    static let caches = ["Library", "Caches"], logs = ["Library", "Logs"], downloads = ["Downloads"], trash = [".Trash"]
    static let support = ["Library", "Application Support"], backups = ["Library", "Application Support", "MobileSync", "Backup"]
    /// Caches in a folder that must stay: Android Studio keeps work beside Chrome's, and Spotify its sign-in beside its songs.
    static let spotify = caches + ["com.spotify.client", "Data"], inner = [caches + ["Google", "Chrome"], spotify]

    /// Build folders, each with the file that a project has beside it.
    static let builds = ["node_modules": "package.json", ".build": "Package.swift", "target": "Cargo.toml"]

    /// Caches that are deleted at once: their apps are known to fill them again by themselves.
    private static let certain: Set<String> = [
        "com.google.chrome", "chromium", "org.chromium.chromium", "firefox", "org.mozilla.firefox", "librewolf", "zen", "bravesoftware",
        "com.brave.browser", "microsoft edge", "com.microsoft.edgemac", "vivaldi", "com.vivaldi.vivaldi", "com.operasoftware.opera",
        "arc", "company.thebrowser.browser", "net.imput.helium", "com.tinyspeck.slackmacgap", "com.hnc.discord", "us.zoom.xos",
        "com.microsoft.vscode", "com.microsoft.teams2", "com.figma.desktop", "notion.id", "com.colliderli.iina", "steam", "com.valvesoftware.steam",
    ]
    /// Caches that hold more than a cache: work, settings or environments that nobody makes again.
    private static let neverNames: Set<String> = [
        "apple", "cloudkit", "geoservices", "familycircle", "passkit", "google", "jetbrains", "deno", "pypoetry", "raymarch", "com.spotify.client",
    ]
    private static let neverParts = ["com.apple.", "thyra", "kalon", "galene", "1password", "bitwarden", "keepass", "keychain", "lastpass", "dashlane",
                                     "authenticator", "wallet"]

    static func stays(_ name: String) -> Bool {
        let name = name.lowercased()
        return name.hasPrefix(".") || neverNames.contains(name) || neverParts.contains(where: name.contains)
    }

    /// Why this can't go in this way; nil when it can.
    static func refusal(_ parts: [String], _ way: Way, _ settings: Settings, home: String) -> String? {
        let no = "it is not on the list of places that can be cleaned"
        if way == .tool(CleanerTools.docker) || way == .tool(CleanerTools.versions) { return parts.isEmpty ? nil : no }
        guard !parts.isEmpty, parts.allSatisfy(CleanerFiles.isPlain) else { return no }
        if isLeftAlone(parts, settings, home: home) { return "your settings leave it alone" }
        let folder = Array(parts.dropLast()), name = parts.last!
        let tool = CleanerTools.all.first { $0.parts == parts }
        switch way {
        case .shown:
            return "it is only shown"
        case .tool(let id):
            return tool?.id == id && tool?.arguments != nil ? nil : no
        case .delete:
            if let tool { return tool.deletable ? nil : no }
            return inner.contains(parts) && parts != spotify || folder == caches && certain.contains(name.lowercased()) && !stays(name) ? nil : no
        case .trash:
            if let tool { return tool.toTrash ? nil : no }
            if inner.contains(parts) || (folder == caches || folder == logs) && !stays(name) { return nil }
            if folder == downloads, !name.hasPrefix(".") { return nil }
            return builds[name] != nil && isInProject(folder, settings, home: home) ? nil : no
        }
    }

    /// Whether a folder is in one of the project folders and not in a hidden or built part of it.
    private static func isInProject(_ parts: [String], _ settings: Settings, home: String) -> Bool {
        projectFolders(settings, home: home).contains { root in
            parts.starts(with: root) && !parts.dropFirst(root.count).contains(where: skips)
        }
    }

    /// Folders in which no project is looked for.
    static func skips(_ name: String) -> Bool {
        name.hasPrefix(".") || name == "Library" || builds[name] != nil
            || [".app", ".xcodeproj", ".photoslibrary", ".bundle", ".framework"].contains(where: name.lowercased().hasSuffix)
    }

    /// The project folders of the settings, as parts below the home folder. The home folder itself, Library, hidden
    /// folders, downloads and media, and everything outside the home folder are not taken.
    /// One inside another is part of it.
    static func projectFolders(_ settings: Settings, home: String) -> [[String]] {
        let all: [[String]] = settings.projects.compactMap { path in
            guard path.hasPrefix("/"), let real = CleanerFiles.resolved(path), real.hasPrefix(home + "/") else { return nil }
            let parts = real.dropFirst(home.count + 1).split(separator: "/").map(String.init)
            guard let first = parts.first, !parts.contains(where: skips),
                  !["applications", "downloads", "pictures", "movies", "music", "public", "library"].contains(first.lowercased()) else { return nil }
            return parts
        }
        return all.enumerated().filter { n, mine in
            !all.enumerated().contains { m, other in
                let mine = mine.map { $0.lowercased() }, other = other.map { $0.lowercased() }
                return m != n && mine.starts(with: other) && (mine.count > other.count || m < n)
            }
        }.map(\.element)
    }

    /// The whole project that a build folder belongs to: the outermost folder around it that is one. Working anywhere in it is
    /// working on it, and one package of it can need the others.
    static func project(of build: [String], _ settings: Settings, home: String) -> [String] {
        let folder = Array(build.dropLast())
        guard let root = projectFolders(settings, home: home).first(where: { folder.starts(with: $0) }) else { return folder }
        return (root.count...folder.count).lazy.map { Array(folder.prefix($0)) }
            .first { place in projectMarks.contains { CleanerFiles.exists(home: home, place + [$0]) } } ?? folder
    }
    static let projectMarks = Set(builds.values).union([".git"])

    private static func isLeftAlone(_ parts: [String], _ settings: Settings, home: String) -> Bool {
        isLeftAlone(([home] + parts).joined(separator: "/"), settings)
    }

    static func isLeftAlone(_ path: String, _ settings: Settings) -> Bool {
        func split(_ path: String) -> [String] { path.lowercased().split(separator: "/").map(String.init) }
        let mine = split(path)
        return settings.leaveAlone.contains { path in
            [path, CleanerFiles.resolved(path)].compactMap { $0 }.contains {
                let theirs = split($0)
                return mine.starts(with: theirs) || theirs.starts(with: mine)
            }
        }
    }

    // MARK: Who uses it

    /// Apps whose cache folder has neither their id nor their name.
    private static let owners = ["chrome": "com.google.chrome", "steam": "com.valvesoftware.steam", "bravesoftware": "com.brave.browser",
                                 "zen": "app.zen-browser.zen", "arc": "company.thebrowser.browser", "deriveddata": "com.apple.dt.xcode"]

    /// The apps that a folder in Caches or Logs belongs to, by its name.
    static func apps(of folder: String, among apps: [App]) -> [App] {
        let folder = folder.lowercased()
        return apps.filter { app in
            let id = app.id.lowercased(), name = app.name.lowercased()
            if !id.isEmpty, id == folder || folder.hasPrefix(id + ".") || folder.contains(".") && id.hasPrefix(folder + ".") || owners[folder] == id { return true }
            return !name.isEmpty && (name == folder || [" ", "-", "."].contains { folder.hasPrefix(name + $0) })
        }
    }

    /// The folder whose name says which app something belongs to.
    static func owner(_ parts: [String]) -> String { (parts.last == "Data" ? parts.dropLast() : parts).last ?? "" }

    /// Why something can't go right now; nil when nothing uses it.
    static func held(_ item: Item, _ world: World, _ settings: Settings) -> String? {
        if item.way == .tool(CleanerTools.versions) || item.parts == CleanerTools.brew, let user = CleanerTools.brewUser(world) { return "In use by \(user)" }
        var parts = item.parts
        if parts.isEmpty { return nil }
        // Someone who works in the project will want its build. Its name says nothing about an app.
        if item.kind == .builds { parts = project(of: parts, settings, home: world.home) } else if item.kind != .downloads, let app = apps(of: owner(parts), among: world.running()).first {
            return "Quit \(app.name) first"
        }
        let busy = CleanerTools.all.first { $0.parts == parts }?.busy ?? []
        return world.user(world.path(parts), busy).map { "In use by \($0)" }
    }

    static func trouble(_ size: CleanerFiles.Measure) -> String? {
        if size.unreadable { return "Not allowed to look inside" }
        if size.otherDisk { return "Part of it is on another disk" }
        return size.online ? "Part of it is only in iCloud" : nil
    }
}
