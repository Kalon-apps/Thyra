import Darwin
import Foundation

/// Measures and removes files for the clean-up. Every folder is opened from the one above it, starting at
/// the home folder, and never through a link, so what is measured or removed is always really below it.
public enum CleanerFiles {
    /// What a file or folder holds, exact enough to notice any change to it later.
    public struct Measure: Equatable, Sendable {
        /// The space that comes back when it goes. A file with another name elsewhere (a hard link) frees nothing.
        public var bytes: Int64 = 0
        public var entries = 0
        /// The newest change of anything in it, in nanoseconds, and the newest change of a file's contents, in seconds.
        public var changed: Int64 = 0, written: Int64 = 0
        public var device: Int32 = 0, inode: UInt64 = 0
        public var isFolder = false
        /// Holds something of another disk, something that is only in iCloud, or something Thyra may not open.
        public var otherDisk = false, online = false, unreadable = false
        /// Only looked for with `watch`: an app, and the first thing that no cache should hold.
        public var holdsApp = false
        /// Holds copies that share their space with others, so that less may come back than `bytes`.
        public var shares = false
        public var precious: String?
        public init() {}
    }

    public enum Trouble: Error, Equatable {
        case gone, link, notAllowed, otherDisk, changed, other(String)

        init(_ code: Int32) {
            switch code {
            case ENOENT: self = .gone
            case ELOOP: self = .link
            case EPERM, EACCES: self = .notAllowed
            default: self = .other(String(cString: strerror(code)))
            }
        }
        public var words: String {
            switch self {
            case .gone: "it is gone already"
            case .link: "it is a link to somewhere else"
            case .notAllowed: "not allowed"
            case .otherDisk: "it is on another disk"
            case .changed: "it changed since you looked"
            case .other(let why): why
            }
        }
    }

    public struct Removal: Sendable {
        public var freed: Int64 = 0
        /// The first few things that stayed, and how many there are.
        public var left: [(name: String, why: String)] = []
        public var leftCount = 0
        public var stopped = false

        mutating func leave(_ name: String, _ trouble: Trouble) {
            leftCount += 1
            if left.count < 10 { left.append((name, trouble.words)) }
        }
    }

    /// A path with its links followed; nil when it does not exist.
    public static func resolved(_ path: String) -> String? {
        guard !path.contains("\0"), let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    static func isPlain(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.utf8.contains(UInt8(ascii: "/")) && !name.utf8.contains(0)
    }

    // MARK: Opening

    /// The folder that holds the last of the parts, opened without following a link, and what is known of the last part.
    /// With `missing` the last part need not be there.
    static func open<T>(home: String, _ parts: [String], missing: Bool = false, _ body: (_ folder: Int32, _ name: String, _ found: stat) throws -> T) throws -> T {
        guard let last = parts.last, parts.allSatisfy(isPlain) else { throw Trouble.other("not a plain name") }
        var folder = Darwin.open(home, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { throw Trouble(errno) }
        defer { close(folder) }
        var top = stat(), disk = statfs()
        guard fstat(folder, &top) == 0, fstatfs(folder, &disk) == 0 else { throw Trouble(errno) }
        guard disk.f_flags & UInt32(MNT_LOCAL) != 0 else { throw Trouble.otherDisk }
        for part in parts.dropLast() {
            let next = try enter(folder, part, device: top.st_dev)
            close(folder)
            folder = next
        }
        var found = stat()
        if fstatat(folder, last, &found, AT_SYMLINK_NOFOLLOW) != 0 {
            guard missing, errno == ENOENT else { throw Trouble(errno) }
        } else {
            guard found.st_dev == top.st_dev else { throw Trouble.otherDisk }
        }
        return try body(folder, last, found)
    }

    private static func enter(_ folder: Int32, _ name: String, device: Int32) throws -> Int32 {
        var before = stat()
        guard fstatat(folder, name, &before, AT_SYMLINK_NOFOLLOW) == 0 else { throw Trouble(errno) }
        if before.st_mode & S_IFMT == S_IFLNK { throw Trouble.link }
        let next = openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard next >= 0 else { throw Trouble(errno) }
        var now = stat()
        guard fstat(next, &now) == 0, now.st_dev == device else { close(next); throw Trouble.otherDisk }
        return next
    }

    static func exists(home: String, _ parts: [String]) -> Bool { (try? open(home: home, parts) { _, _, _ in true }) ?? false }

    /// The folders in a folder, itself first, with their permissions; a thousand at most.
    static func folders(home: String, _ parts: [String]) -> [(parts: [String], mode: mode_t)] {
        guard let top = try? open(home: home, parts, { _, _, found in found }), mayEnter(top) else { return [] }
        var out = [(parts: parts, mode: top.st_mode & 0o777)], at = 0
        while at < out.count, out.count < 1000 {
            let here = out[at].parts
            out += ((try? list(home: home, here)) ?? []).filter { mayEnter($0.info) && here.count - parts.count < deepest }.map { (here + [$0.name], $0.info.st_mode & 0o777) }
            at += 1
        }
        return out
    }

    /// Makes an empty folder where none is; false when it can't.
    @discardableResult static func makeFolder(home: String, _ parts: [String], mode: mode_t) -> Bool {
        (try? open(home: home, parts, missing: true) { folder, name, _ in mkdirat(folder, name, 0o700) == 0 && fchmodat(folder, name, mode, AT_SYMLINK_NOFOLLOW) == 0 }) ?? false
    }

    /// When something came to the folder it is in, in seconds. Its own dates can be much older. nil when macOS does not know.
    static func arrived(home: String, _ parts: [String]) -> Int64? {
        try? open(home: home, parts) { folder, name, _ in
            var wanted = attrlist()
            wanted.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            wanted.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_ADDEDTIME)
            var bytes = [UInt8](repeating: 0, count: 64)
            guard getattrlistat(folder, name, &wanted, &bytes, bytes.count, UInt(FSOPT_NOFOLLOW)) == 0 else { throw Trouble(errno) }
            return try bytes.withUnsafeBytes {
                guard $0.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self).commonattr & attrgroup_t(ATTR_CMN_ADDEDTIME) != 0 else { throw Trouble.gone }
                return Int64($0.loadUnaligned(fromByteOffset: 4 + MemoryLayout<attribute_set_t>.size, as: timespec.self).tv_sec)
            }
        }
    }

    /// Whether a file may share its space with a copy of it elsewhere, which macOS makes without copying anything.
    private static func shares(_ folder: Int32, _ name: String) -> Bool {
        var wanted = attrlist(), bytes = [UInt8](repeating: 0, count: 32)
        wanted.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        wanted.forkattr = attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)
        guard getattrlistat(folder, name, &wanted, &bytes, bytes.count, UInt(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)) == 0 else { return false }
        return bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) } & UInt64(EF_MAY_SHARE_BLOCKS) != 0
    }

    /// What is directly in a folder.
    static func list(home: String, _ parts: [String]) throws -> [(name: String, info: stat)] {
        try open(home: home, parts) { folder, name, found in
            let inside = try enter(folder, name, device: found.st_dev)
            guard let list = fdopendir(inside) else { close(inside); throw Trouble(errno) }
            defer { closedir(list) }
            return entries(list).compactMap { name in
                var st = stat()
                return fstatat(inside, name, &st, AT_SYMLINK_NOFOLLOW) == 0 ? (name, st) : nil
            }
        }
    }

    /// The next names of an open folder, `limit` at most.
    private static func entries(_ list: UnsafeMutablePointer<DIR>, limit: Int = .max) -> [String] {
        var out: [String] = []
        while out.count < limit, let entry = readdir(list) {
            let name = String(cString: cName(entry))
            if name != ".", name != ".." { out.append(name) }
        }
        return out
    }

    private static let nameOffset = MemoryLayout<dirent>.offset(of: \dirent.d_name)!
    private static func cName(_ entry: UnsafeMutablePointer<dirent>) -> UnsafePointer<CChar> {
        UnsafeRawPointer(entry).advanced(by: nameOffset).assumingMemoryBound(to: CChar.self)
    }

    /// Whether something is a folder that can be opened without macOS loading it from iCloud.
    static func mayEnter(_ st: stat) -> Bool { st.st_mode & S_IFMT == S_IFDIR && st.st_flags & UInt32(SF_DATALESS) == 0 }

    private static func nanoseconds(_ t: timespec) -> Int64 { Int64(t.tv_sec) * 1_000_000_000 + Int64(t.tv_nsec) }
    /// Deeper folders than this count as something Thyra can't open.
    private static let deepest = 100

    // MARK: Measuring

    /// Everything directly in an open folder, with what `add` needs of it. macOS hands over many entries at once, which
    /// is several times quicker than asking for each. Returns false when the folder could not be read to its end.
    private static func eachEntry(of folder: Int32, _ body: (UnsafePointer<CChar>, stat, _ shares: Bool) -> Bool) -> Bool {
        var wanted = attrlist()
        wanted.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = ATTR_CMN_RETURNED_ATTRS | attrgroup_t(bitPattern: ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME
            | ATTR_CMN_FLAGS | ATTR_CMN_FILEID | ATTR_CMN_ERROR)
        wanted.fileattr = attrgroup_t(bitPattern: ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE)
        wanted.forkattr = attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)
        let size = 64 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }
        while true {
            let count = getattrlistbulk(folder, &wanted, buffer, size, UInt64(FSOPT_ATTR_CMN_EXTENDED))
            guard count > 0 else { return count == 0 }
            var entry = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                var at = entry + 4
                func take<T>(_ type: T.Type) -> T { defer { at += MemoryLayout<T>.size }; return at.loadUnaligned(as: type) }
                let has = take(attribute_set_t.self)
                func common(_ bit: Int32) -> Bool { has.commonattr & attrgroup_t(bitPattern: bit) != 0 }
                var st = stat()
                // The order is fixed; an error comes first.
                guard !common(ATTR_CMN_ERROR) || take(UInt32.self) == 0, common(ATTR_CMN_NAME) else { return false }
                let nameAt = at, name = take(attrreference_t.self)
                if common(ATTR_CMN_DEVID) { st.st_dev = take(Int32.self) }
                if common(ATTR_CMN_OBJTYPE) {
                    let type = take(UInt32.self)
                    st.st_mode = type == VDIR.rawValue ? S_IFDIR : type == VREG.rawValue ? S_IFREG : S_IFLNK
                }
                if common(ATTR_CMN_MODTIME) { st.st_mtimespec = take(timespec.self) }
                if common(ATTR_CMN_CHGTIME) { st.st_ctimespec = take(timespec.self) }
                if common(ATTR_CMN_FLAGS) { st.st_flags = take(UInt32.self) }
                if common(ATTR_CMN_FILEID) { st.st_ino = take(UInt64.self) }
                if has.fileattr & attrgroup_t(bitPattern: ATTR_FILE_LINKCOUNT) != 0 { st.st_nlink = UInt16(clamping: take(UInt32.self)) }
                if has.fileattr & attrgroup_t(bitPattern: ATTR_FILE_ALLOCSIZE) != 0 { st.st_blocks = take(Int64.self) / 512 }
                let shares = has.forkattr & attrgroup_t(ATTR_CMNEXT_EXT_FLAGS) != 0 && take(UInt64.self) & UInt64(EF_MAY_SHARE_BLOCKS) != 0
                let text = (nameAt + Int(name.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
                guard body(text, st, shares) else { return true }
                entry += Int(entry.loadUnaligned(as: UInt32.self))
            }
        }
    }

    /// Names that say a folder holds more than copies that can be made again.
    private static let preciousNames: Set<String> = [
        "cookies", "cookies.binarycookies", "cookies.sqlite", "login data", "web data", "logins.json", "key3.db", "key4.db", "cert9.db", "places.sqlite",
        "local storage", "indexeddb", "keychains", "localhistory", "virtualenvs", "wallets", "autosave information", "autosave", "backups", "unsaved",
    ]
    private static let preciousEndings = [".keychain", ".keychain-db", ".kdbx", ".p12", ".sparsebundle", ".sparseimage", ".photoslibrary", ".docx", ".xlsx", ".pptx", ".pages"]

    /// What is there. `watch` also looks for an app and for precious things. Throws CancellationError when asked to stop.
    public static func measure(home: String, _ parts: [String], watch: Bool = false, stop: CleanerStop = CleanerStop()) throws -> Measure {
        try open(home: home, parts) { folder, name, found in
            var out = Measure()
            out.device = found.st_dev
            out.inode = found.st_ino
            out.isFolder = found.st_mode & S_IFMT == S_IFDIR
            var shared: [UInt64: (links: Int, seen: Int, bytes: Int64)] = [:]
            func add(_ st: stat) {
                out.entries += 1
                out.changed = max(out.changed, nanoseconds(st.st_ctimespec))
                if st.st_mode & S_IFMT == S_IFREG { out.written = max(out.written, Int64(st.st_mtimespec.tv_sec)) }
                if st.st_flags & UInt32(SF_DATALESS) != 0 { out.online = true }
                let bytes = Int64(st.st_blocks) * 512
                if st.st_nlink > 1, st.st_mode & S_IFMT == S_IFREG {
                    shared[st.st_ino, default: (Int(st.st_nlink), 0, bytes)].seen += 1
                } else { out.bytes += bytes }
            }
            func look(_ folder: Int32, _ name: UnsafePointer<CChar>, depth: Int) {
                let inside = depth < deepest ? openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) : -1
                guard inside >= 0 else { out.unreadable = true; return }
                defer { close(inside) }
                var here = stat()
                guard fstat(inside, &here) == 0, here.st_dev == found.st_dev else { out.otherDisk = true; return }
                let whole = eachEntry(of: inside) { next, st, shares in
                    if watch { inspect(String(cString: next).lowercased(), isFolder: st.st_mode & S_IFMT == S_IFDIR) }
                    guard st.st_dev == found.st_dev else { out.otherDisk = true; return !stop.isAsked }
                    add(st)
                    if shares { out.shares = true }
                    if mayEnter(st) { look(inside, next, depth: depth + 1) }
                    return !stop.isAsked
                }
                if !whole { out.unreadable = true }
            }
            func inspect(_ name: String, isFolder: Bool) {
                if isFolder, name.hasSuffix(".app") { out.holdsApp = true }
                if out.precious == nil, preciousNames.contains(name) || preciousEndings.contains(where: name.hasSuffix) { out.precious = name }
            }
            add(found)
            if !out.isFolder { out.shares = shares(folder, name) }
            if mayEnter(found) { look(folder, name, depth: 0) }
            if stop.isAsked { throw CancellationError() }
            for file in shared.values where file.seen >= file.links { out.bytes += file.bytes }
            return out
        }
    }

    // MARK: Removing

    /// Deletes a file, or a folder with everything in it. `expected` is what it was when it was looked at: something
    /// else in its place throws, and a file that is newer than that stays, with the folders that hold it.
    public static func remove(home: String, _ parts: [String], expected: Measure, stop: CleanerStop = CleanerStop()) throws -> Removal {
        try open(home: home, parts) { folder, name, found in
            guard found.st_ino == expected.inode, found.st_dev == expected.device,
                  (found.st_mode & S_IFMT == S_IFDIR) == expected.isFolder else { throw Trouble.changed }
            var out = Removal()
            /// Files with several names: removing one name changes the file's date, which must not keep the others.
            var ours: Set<UInt64> = []
            /// Returns whether it is gone.
            func remove(_ folder: Int32, _ name: String, _ depth: Int) -> Bool {
                if stop.isAsked { out.stopped = true; return false }
                var st = stat()
                guard fstatat(folder, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return errno == ENOENT }
                guard st.st_dev == found.st_dev else { out.leave(name, .otherDisk); return false }
                guard st.st_mode & S_IFMT == S_IFDIR else {
                    guard nanoseconds(st.st_ctimespec) <= expected.changed || ours.contains(st.st_ino) else { out.leave(name, .changed); return false }
                    guard unlinkat(folder, name, 0) == 0 || errno == ENOENT else { out.leave(name, Trouble(errno)); return false }
                    if st.st_nlink > 1 { ours.insert(st.st_ino) } else { out.freed += Int64(st.st_blocks) * 512 }
                    return true
                }
                let inside = openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard inside >= 0, depth < deepest, let list = fdopendir(inside) else {
                    out.leave(name, inside < 0 ? Trouble(errno) : .other("too many folders inside each other"))
                    if inside >= 0 { close(inside) }
                    return false
                }
                defer { closedir(list) }
                var now = stat()
                guard fstat(inside, &now) == 0, now.st_ino == st.st_ino, now.st_dev == st.st_dev else { out.leave(name, .changed); return false }
                // Removing while reading can skip names, so the folder is read again until nothing more goes.
                var kept: Set<String> = [], went = true
                while went {
                    went = false
                    rewinddir(list)
                    while !out.stopped {
                        let some = entries(list, limit: 2000)
                        if some.isEmpty { break }
                        for next in some where !kept.contains(next) {
                            if remove(inside, next, depth + 1) { went = true } else { kept.insert(next) }
                            if out.stopped { return false }
                        }
                    }
                }
                guard kept.isEmpty else { return false }
                guard unlinkat(folder, name, AT_REMOVEDIR) == 0 || errno == ENOENT else {
                    out.leave(name, errno == ENOTEMPTY ? .changed : Trouble(errno))
                    return false
                }
                out.freed += Int64(st.st_blocks) * 512
                return true
            }
            _ = remove(folder, name, 0)
            return out
        }
    }
}
