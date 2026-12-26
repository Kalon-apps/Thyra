import Foundation

/// What uninstalling an app removes besides the app: which Homebrew cask owns it, and the files it
/// left in the user's Library.
public enum AppUninstall {
    /// The casks Homebrew installed, by the app each one put in place and by the bundle id each one quits.
    public struct Casks: Equatable, Sendable {
        public var byApp: [String: String] = [:]
        public var byBundleID: [String: String] = [:]
        /// Where brew put an app, by the same name as in `byApp`.
        public var places: [String: String] = [:]

        public init() {}

        /// The cask that owns an app; nil for an app that Homebrew did not install.
        public func token(appPath: String, bundleID: String?) -> String? {
            let name = (appPath as NSString).lastPathComponent.lowercased()
            if let t = byApp[name] {
                // Another copy, while the one brew put in place is still there, is not the cask's.
                func real(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
                if let place = places[name], FileManager.default.fileExists(atPath: place), real(place) != real(appPath) { return nil }
                return t
            }
            return bundleID.flatMap { byBundleID[$0.lowercased()] }
        }
    }

    public static let caskrooms = ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"]

    /// Reads the Caskroom folders. No brew process runs. A cask's version folder holds a link named as
    /// its app; its receipt names the apps too, and the bundle ids it quits (a cask that installs a package).
    public static func casks(in rooms: [String] = caskrooms) -> Casks {
        let fm = FileManager.default
        var out = Casks()
        for room in rooms {
            for token in ((try? fm.contentsOfDirectory(atPath: room)) ?? []).sorted() where !token.hasPrefix(".") {
                let dir = (room as NSString).appendingPathComponent(token)
                for version in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !version.hasPrefix(".") {
                    for name in (try? fm.contentsOfDirectory(atPath: (dir as NSString).appendingPathComponent(version))) ?? []
                    where name.lowercased().hasSuffix(".app") {
                        out.byApp[name.lowercased()] = token
                        let link = "\(dir)/\(version)/\(name)"
                        out.places[name.lowercased()] = try? fm.destinationOfSymbolicLink(atPath: link)
                    }
                }
                let receipt = (dir as NSString).appendingPathComponent(".metadata/INSTALL_RECEIPT.json")
                guard let data = fm.contents(atPath: receipt),
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                for case let artifact as [String: Any] in root["uninstall_artifacts"] as? [Any] ?? [] {
                    for case let item in artifact["app"] as? [Any] ?? [] {
                        let name = (item as? String) ?? ((item as? [String: Any])?["target"] as? String) ?? ""
                        if name.lowercased().hasSuffix(".app") { out.byApp[(name as NSString).lastPathComponent.lowercased()] = token }
                    }
                    for case let step as [String: Any] in artifact["uninstall"] as? [Any] ?? [] {
                        let ids = (step["quit"] as? [String]) ?? (step["quit"] as? String).map { [$0] } ?? []
                        for id in ids { out.byBundleID[id.lowercased()] = token }
                    }
                }
            }
        }
        return out
    }

    /// Whether a running process is the app that is being uninstalled. Its bundle id counts only when no
    /// other installed app (`others`, their ids) has it: a second copy keeps running.
    public static func isRunning(path: String?, bundleID: String?, of app: String, id: String?, others: Set<String>) -> Bool {
        path == app || (id != nil && bundleID == id && !others.contains(id!))
    }

    /// What brew gets to remove a cask after its app went to the Trash. --force, because without it brew
    /// stops at a cask whose app is not in place, or whose app is in the Caskroom (a brew that stopped
    /// before). --zap also removes the files the cask lists; not when a file is marked to stay.
    public static func brewArguments(cask: String, zap: Bool) -> [String] {
        ["uninstall", "--cask", "--force"] + (zap ? ["--zap"] : []) + [cask]
    }

    /// Why an app can't be uninstalled; nil when it can.
    public static func refusal(appPath: String, bundleID: String?) -> String? {
        if appPath.hasPrefix("/System/") { return "macOS owns this app" }
        if let id = bundleID?.lowercased(), id.hasPrefix("com.apple.") { return "an Apple app" }
        return nil
    }

    /// The folders of ~/Library where an app keeps files under its bundle id.
    static let byID = ["Application Support", "Caches", "Preferences", "Preferences/ByHost", "Saved Application State", "Containers",
                       "Application Scripts", "Group Containers", "Logs", "HTTPStorages", "WebKit", "Cookies", "LaunchAgents"]
    /// The folders where it may keep them under its name instead.
    static let byName = ["Application Support", "Caches", "Logs"]
    static let endings = [".plist", ".savedstate", ".binarycookies"]

    /// The files and folders an app left in a Library folder. An entry is the app's when its name is the
    /// bundle id, or starts with the bundle id and a dot (a helper, a ByHost preference), or ends with it
    /// after a team or "group." prefix, or is the app's name. An entry that fits another installed app
    /// with a longer bundle id ('others') is that app's, and stays.
    public static func leftovers(bundleID: String, name: String, library: URL, others: Set<String> = []) -> [URL] {
        let id = bundleID.lowercased(), named = name.lowercased()
        let fm = FileManager.default
        let rivals = others.map { $0.lowercased() }.filter { $0 != id && $0.count > id.count }
        func fits(_ stem: String, _ owner: String) -> Bool { stem == owner || stem.hasPrefix(owner + ".") }
        func mine(_ stem: String) -> Bool { fits(stem, id) && !rivals.contains { fits(stem, $0) } }
        var found: Set<URL> = []
        if id.contains("."), !id.hasPrefix("com.apple.") {
            for folder in byID {
                let dir = library.appendingPathComponent(folder)
                for entry in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
                    var stem = entry.lowercased()
                    for e in endings where stem.hasSuffix(e) { stem.removeLast(e.count) }
                    // "group.<id>" and "<team>.<id>".
                    let grouped = (folder == "Group Containers" || folder == "Application Scripts") && stem.hasSuffix("." + id)
                        && !rivals.contains { stem.hasSuffix("." + $0) }
                    if mine(stem) || grouped { found.insert(dir.appendingPathComponent(entry)) }
                }
            }
        }
        if named.count >= 3 {
            for folder in byName {
                let dir = library.appendingPathComponent(folder)
                for entry in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where entry.lowercased() == named {
                    found.insert(dir.appendingPathComponent(entry))
                }
            }
        }
        return found.sorted { $0.path < $1.path }
    }
}
