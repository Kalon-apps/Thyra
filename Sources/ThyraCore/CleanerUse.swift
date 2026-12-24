import Darwin
import Foundation

/// Who uses a folder right now, and what macOS lets Thyra see. Neither asks macOS for a permission.
public enum CleanerUse {
    /// The name of a program that lies below `path`, was started with something in it, has a file open there or works
    /// in it, or that has one of these names. The open files of other accounts' programs can't be seen.
    public static func user(of path: String, named names: [String] = [], arguments: (pid_t) -> [String]? = { CleanerUse.arguments(of: $0) }) -> String? {
        let inside = path + "/", me = getpid()
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        func isInside(_ raw: UnsafeRawBufferPointer) -> Bool {
            guard let start = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return false }
            return strncmp(start, inside, inside.utf8.count) == 0 || strcmp(start, path) == 0
        }
        for pid in pids.prefix(max(0, count)) where pid > 0 {
            if let program = program(of: pid) {
                // Also when the path is inside the app that runs.
                let app = program.range(of: ".app/").map { String(program[..<$0.lowerBound]) + ".app" }
                if (program + "/").hasPrefix(inside) || app.map({ inside.hasPrefix($0 + "/") }) == true { return shownName(of: pid) }
            }
            // Thyra itself opens the folder to look at it.
            guard pid != me else { continue }
            let own = name(of: pid) ?? ""
            if names.contains(own) { return own }
            if let words = arguments(pid) {
                if words.dropFirst().contains(where: { $0.hasPrefix(inside) }) { return shownName(of: pid) }
                // The way to a script can lead over a link.
                if isScriptRunner(own), words.dropFirst().prefix(8).contains(where: { $0.hasPrefix("/") && CleanerFiles.resolved($0)?.hasPrefix(inside) == true }) { return shownName(of: pid) }
                if !names.isEmpty, isScriptRunner(own), let name = names.first(where: { runs($0, words) }) { return name }
            } else if let name = names.first, isScriptRunner(own), isMine(pid) { return "a script, maybe \(name)" }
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

    /// What a program was started with, its own name first; nil when macOS does not say.
    public static func arguments(of pid: pid_t) -> [String]? {
        var what = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&what, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&what, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        // How many there are, the program's path, some zeros, and the arguments, each with a zero at its end.
        let count = Int(bytes.withUnsafeBytes { $0.load(as: Int32.self) })
        var at = bytes[4..<size].firstIndex(of: 0) ?? size
        while at < size, bytes[at] == 0 { at += 1 }
        var out: [String] = []
        while out.count < count, at < size {
            let end = bytes[at..<size].firstIndex(of: 0) ?? size
            out.append(String(decoding: bytes[at..<end], as: UTF8.self))
            at = end + 1
        }
        return out
    }

    /// brew, npm and others are scripts, and macOS calls a script by the name of the program that runs it.
    private static func isScriptRunner(_ name: String) -> Bool {
        ["bash", "sh", "zsh", "dash", "node", "bun", "env"].contains(name) || name.lowercased().hasPrefix("ruby") || name.lowercased().hasPrefix("python")
    }

    /// Whether these arguments start the script `name`: "/bin/bash -p /opt/homebrew/bin/brew upgrade", "ruby … brew.rb" or
    /// "npm install", as npm calls itself.
    private static func runs(_ name: String, _ words: [String]) -> Bool {
        if words.first?.split(separator: " ").first.map(String.init) == name { return true }
        return words.prefix(8).contains { word in
            let file = (word as NSString).lastPathComponent
            return file == name || [".rb", ".sh", ".js", ".cjs", ".mjs", ".py"].contains { file == name + $0 }
        }
    }

    private static func isMine(_ pid: pid_t) -> Bool {
        var info = proc_bsdinfo()
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 && info.pbi_uid == getuid()
    }

    private static func program(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, 4096) > 0 ? String(cString: buffer) : nil
    }

    private static func name(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &buffer, 256) > 0 ? String(cString: buffer) : nil
    }

    /// "Spotify" for a helper deep inside Spotify.app, else the program's own name.
    private static func shownName(of pid: pid_t) -> String {
        if let app = program(of: pid)?.split(separator: "/").first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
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
