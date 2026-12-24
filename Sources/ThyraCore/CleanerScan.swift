import Foundation

/// Looks for what can go, one kind at a time. It only reads.
extension Cleaner {
    /// Hands over each thing as soon as it is measured. Returns the names of folders that macOS keeps from Thyra.
    public static func scan(_ kind: Kind, _ world: World, _ settings: Settings, stop: CleanerStop, found: (Item) -> Void) -> [String] {
        guard settings.kinds.contains(kind) else { return [] }
        let shownOnly: Set<Kind> = [.trash, .leftovers, .backups]
        /// Measures one thing and hands it over if it may go and is worth a line. nil leaves it out.
        func add(_ parts: [String], _ make: (CleanerFiles.Measure) -> Item?) {
            // Asked before anything is opened: opening a folder of Apple's can make macOS ask its owner something.
            guard !stop.isAsked, shownOnly.contains(kind) || [.delete, .trash].contains(where: { refusal(parts, $0, settings, home: world.home) == nil })
                || CleanerTools.all.contains(where: { $0.parts == parts }), let size = try? CleanerFiles.measure(home: world.home, parts, watch: kind == .apps, stop: stop),
                  size.bytes >= settings.smallest || size.unreadable, size.precious == nil, var item = make(size),
                  item.way == .shown || refusal(parts, item.way, settings, home: world.home) == nil else { return }
            item.held = trouble(size) ?? (item.way == .shown ? nil : held(item, world, settings))
            if item.held != nil { item.chosen = false }
            found(item)
        }
        func list(_ parts: [String]) throws -> [(name: String, info: stat)] { try CleanerFiles.list(home: world.home, parts) }
        func isKept(_ error: any Error) -> Bool { error as? CleanerFiles.Trouble == .notAllowed }

        switch kind {
        case .apps:
            do {
                let folders = try list(caches).filter { isFolder($0.info) }.map { caches + [$0.name] } + inner
                for parts in folders {
                    guard !CleanerTools.all.contains(where: { $0.parts == parts }) else { continue }
                    let name = owner(parts)
                    // Any app in it could be the only copy of an update, and macOS guards apps.
                    let way: Way = refusal(parts, .delete, settings, home: world.home) == nil ? .delete : .trash
                    add(parts) { size in
                        let title = apps(of: name, among: world.installed).first?.name ?? name
                        // Nobody is sure where Spotify keeps the songs that someone downloaded.
                        let songs = parts == spotify
                        return Item(kind: kind, parts: parts, title: title, note: songs ? "may hold downloaded songs" : title == name ? "" : name,
                                    way: size.holdsApp ? .trash : way, chosen: !songs, size: size)
                    }
                }
            } catch { return isKept(error) ? ["Caches"] : [] }

        case .developer:
            for tool in CleanerTools.all {
                let way: Way = CleanerTools.call(tool, world) != nil ? .tool(tool.id) : tool.toTrash ? .trash : .delete
                add(tool.parts) { Item(kind: kind, parts: tool.parts, title: tool.title, note: tool.note, way: way, chosen: !tool.toTrash, size: $0) }
            }
            if !stop.isAsked, let old = CleanerTools.replacedVersions(world, settings, stop), old.atMost >= settings.smallest, old.atMost > 0 {
                var size = CleanerFiles.Measure()
                size.bytes = old.atMost
                size.shares = true
                var item = Item(kind: kind, parts: [], title: "Homebrew, replaced versions", note: "for good", way: .tool(CleanerTools.versions), chosen: false, size: size)
                item.held = held(item, world, settings)
                found(item)
            }
            if !stop.isAsked, let bytes = dockerCache(world, stop), bytes >= settings.smallest, bytes > 0 {
                var size = CleanerFiles.Measure()
                size.bytes = bytes
                found(Item(kind: kind, parts: [], title: "Docker build cache", note: "built again", way: .tool(CleanerTools.docker), chosen: true, size: size))
            }

        case .logs:
            do {
                for entry in try list(logs) where isFolder(entry.info) || isFile(entry.info) {
                    let title = entry.name == "DiagnosticReports" ? "Crash reports" : entry.name
                    add(logs + [entry.name]) { Item(kind: kind, parts: logs + [entry.name], title: title, way: .trash, chosen: true, size: $0) }
                }
            } catch { return isKept(error) ? ["Logs"] : [] }

        case .builds:
            var kept: [String] = []
            for root in projectFolders(settings, home: world.home) {
                let guarded: [String: Protected] = ["Documents": .documents, "Desktop": .desktop]
                if let folder = guarded[root[0]], !world.mayRead(folder) { kept.append(root[0]); continue }
                findBuilds(in: root, world, stop) { parts, touched in
                    guard days(since: touched, world) >= settings.days else { return }
                    add(parts) { size in
                        let days = days(since: max(touched, size.written), world)
                        guard days >= settings.days else { return nil }
                        return Item(kind: kind, parts: parts, title: "~/" + parts.joined(separator: "/"), note: "untouched for \(days) days", way: .trash, chosen: false, size: size)
                    }
                }
            }
            return Set(kept).sorted()

        case .downloads:
            guard world.mayRead(.downloads) else { return ["Downloads"] }
            do {
                for entry in try list(downloads) where isFile(entry.info) && entry.info.st_flags & UInt32(SF_DATALESS) == 0 {
                    let ending = (entry.name as NSString).pathExtension.lowercased()
                    let isInstaller = ["dmg", "pkg", "mpkg", "xip", "iso"].contains(ending)
                    let dates = Int64(max(entry.info.st_mtimespec.tv_sec, entry.info.st_birthtimespec.tv_sec))
                    // A film from last year that came yesterday is new here.
                    let days = days(since: max(dates, CleanerFiles.arrived(home: world.home, downloads + [entry.name]) ?? dates), world)
                    guard days >= settings.days, !["crdownload", "download", "part"].contains(ending) else { continue }
                    add(downloads + [entry.name]) { size in
                        guard isInstaller || size.bytes >= settings.large else { return nil }
                        return Item(kind: kind, parts: downloads + [entry.name], title: entry.name,
                                    note: (isInstaller ? "installer" : "large file") + ", \(days) days old", way: .trash, chosen: false, size: size)
                    }
                }
            } catch { return isKept(error) ? ["Downloads"] : [] }

        case .trash:
            guard world.mayRead(.all) else { return ["Trash"] }
            add(trash) { Item(kind: kind, parts: trash, title: "Trash", way: .shown, chosen: false, size: $0) }

        case .leftovers:
            // Without the list of apps everything would look left over.
            guard !world.installed.isEmpty else { return [] }
            func maker(_ id: String) -> String { id.lowercased().split(separator: ".").prefix(2).joined(separator: ".") }
            let known = Set((world.installed + world.running()).map { maker($0.id) })
            for entry in (try? list(support)) ?? [] where isFolder(entry.info) {
                let words = entry.name.split(separator: ".", omittingEmptySubsequences: false)
                guard words.count >= 3, (2...4).contains(words[0].count), words.allSatisfy({ !$0.isEmpty && !$0.contains(" ") }),
                      !stays(entry.name), !known.contains(maker(entry.name)), !world.knows(entry.name) else { continue }
                add(support + [entry.name]) { Item(kind: kind, parts: support + [entry.name], title: entry.name, way: .shown, chosen: false, size: $0) }
            }

        case .backups:
            guard world.mayRead(.all) else { return ["iPhone backups"] }
            for entry in (try? list(backups)) ?? [] where isFolder(entry.info) {
                let date = Date(timeIntervalSince1970: TimeInterval(entry.info.st_mtimespec.tv_sec))
                add(backups + [entry.name]) { size in
                    Item(kind: kind, parts: backups + [entry.name], title: "Backup of \(date.formatted(date: .long, time: .omitted))", way: .shown, chosen: false, size: size)
                }
            }
        }
        return []
    }

    private static func isFolder(_ st: stat) -> Bool { CleanerFiles.mayEnter(st) }
    private static func isFile(_ st: stat) -> Bool { st.st_mode & S_IFMT == S_IFREG }
    private static func days(since seconds: Int64, _ world: World) -> Int { Int((world.now().timeIntervalSince1970 - Double(seconds)) / 86_400) }

    /// Finds the build folders below a project folder, each with the time its whole project was last worked on.
    private static func findBuilds(in root: [String], _ world: World, _ stop: CleanerStop, found: ([String], Int64) -> Void) {
        var waiting: [(parts: [String], touched: Int64)] = []
        /// Returns the newest change of a file below this folder; of build folders only their own date counts.
        func walk(_ parts: [String], inProject: Bool) -> Int64 {
            guard !stop.isAsked, parts.count < 60, let entries = try? CleanerFiles.list(home: world.home, parts) else { return 0 }
            var newest: Int64 = 0
            let files = Set(entries.lazy.filter { isFile($0.info) }.map(\.name)), isProject = entries.contains { projectMarks.contains($0.name) }
            for (name, info) in entries {
                if isFile(info) { newest = max(newest, Int64(info.st_mtimespec.tv_sec)) }
                guard isFolder(info) else { continue }
                if name == ".git" {
                    // Switching a branch or committing counts as working on it.
                    for (name, info) in (try? CleanerFiles.list(home: world.home, parts + [name])) ?? [] where ["HEAD", "index"].contains(name) {
                        newest = max(newest, Int64(info.st_mtimespec.tv_sec))
                    }
                } else if !skips(name) { newest = max(newest, walk(parts + [name], inProject: inProject || isProject)) }
            }
            for (name, info) in entries where isFolder(info) {
                if let marker = builds[name], files.contains(marker) { waiting.append((parts + [name], Int64(info.st_mtimespec.tv_sec))) }
            }
            if isProject, !inProject {
                // This is the whole project, so now it is known when someone last worked on any part of it.
                for build in waiting { newest = max(newest, build.touched) }
                for build in waiting { found(build.parts, newest) }
                waiting = []
            }
            return newest
        }
        _ = walk(root, inProject: false)
    }

    // MARK: Docker

    /// What Docker's build cache would give back; nil when Docker or OrbStack does not run.
    static func dockerCache(_ world: World, _ stop: CleanerStop) -> Int64? {
        guard let call = CleanerTools.dockerCall(["system", "df", "--format", "{{json .}}"], world) else { return nil }
        struct Row: Decodable { let Kind: String, Reclaimable: String; enum CodingKeys: String, CodingKey { case Kind = "Type", Reclaimable } }
        let reply = world.run(call, stop)
        guard reply.ok else { return nil }
        for line in reply.output.split(separator: "\n") {
            if let row = try? JSONDecoder().decode(Row.self, from: Data(line.utf8)), row.Kind == "Build Cache" { return dockerBytes(row.Reclaimable) }
        }
        return nil
    }

    /// "1.5GB" or "12.3kB (4%)" as Docker writes it.
    static func dockerBytes(_ text: String) -> Int64? {
        let word = text.prefix { $0 != " " }
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("B", 1)]
        guard let unit = units.first(where: { word.hasSuffix($0.0) }), let number = Double(word.dropLast(unit.0.count)), number >= 0, number < 1e6 else { return nil }
        return Int64((number * unit.1).rounded())
    }
}
