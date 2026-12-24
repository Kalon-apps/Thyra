import Darwin
import Foundation

/// Who uses a folder right now, and what macOS lets Thyra see. Neither asks macOS for a permission.
public enum CleanerUse {
    /// The name of a program that has a file open below `path`, works in it, or has one of these names.
    /// Programs of other accounts can't be seen.
    public static func user(of path: String, named names: [String] = []) -> String? {
        let inside = path + "/", me = getpid()
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        func isInside(_ raw: UnsafeRawBufferPointer) -> Bool {
            guard let start = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return false }
            return strncmp(start, inside, inside.utf8.count) == 0 || strcmp(start, path) == 0
        }
        for pid in pids.prefix(max(0, count)) where pid > 0 && pid != me {
            if !names.isEmpty, let name = name(of: pid), names.contains(name) { return name }
            var place = proc_vnodepathinfo()
            if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &place, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0,
               withUnsafeBytes(of: &place.pvi_cdir.vip_path, isInside) { return shownName(of: pid) }
            let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard size > 0 else { continue }
            var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
            let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, size)
            for file in files.prefix(max(0, Int(got)) / MemoryLayout<proc_fdinfo>.stride) where file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 else { continue }
                if withUnsafeBytes(of: &info.pvip.vip_path, isInside) { return shownName(of: pid) }
            }
        }
        return nil
    }

    private static func name(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &buffer, 256) > 0 ? String(cString: buffer) : nil
    }

    /// "Spotify" for a helper deep inside Spotify.app, else the program's own name.
    private static func shownName(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buffer, 4096) > 0,
           let app = String(cString: buffer).split(separator: "/").first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        return name(of: pid) ?? "another program"
    }

    /// macOS's own answer to "is this allowed?", which never opens a question. When it can't be had, the answer is no.
    public static func mayRead(_ folder: Cleaner.Protected) -> Bool {
        typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
        guard let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY),
              let symbol = dlsym(library, "TCCAccessPreflight") else { return false }
        let ask = unsafeBitCast(symbol, to: Preflight.self)
        func allowed(_ f: Cleaner.Protected) -> Bool { ask(("kTCCServiceSystemPolicy" + f.rawValue) as CFString, nil) == 0 }
        return allowed(.all) || folder != .all && allowed(folder)
    }
}
