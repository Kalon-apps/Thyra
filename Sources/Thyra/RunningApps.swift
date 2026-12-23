import AppKit

/// Symlink-resolved bundle paths of the running apps, kept current by observing the workspace, so rows can
/// show which apps are running without resolving every running app's path on each redraw.
@MainActor
final class RunningApps {
    static let shared = RunningApps()

    /// Told after an app with a bundle launches or quits, e.g. to redraw an open panel.
    var onChange: () -> Void = {}

    private var paths: Set<String> = []
    /// Resolving symlinks hits the file system, so each path is resolved once.
    private var resolved: [String: String] = [:]
    private var observation: NSKeyValueObservation?

    private init() {
        reload()
        observation = NSWorkspace.shared.observe(\.runningApplications, options: []) { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { RunningApps.shared.reload() } }
        }
    }

    func isRunning(_ path: String) -> Bool { paths.contains(real(path)) }

    /// Resolve indexed paths on the scan worker, before a scroll first encounters them.
    nonisolated static func resolve(_ path: String) -> String {
        var r = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().path
        r.makeContiguousUTF8()
        return r
    }

    func remember(_ indexed: [String: String]) {
        resolved.merge(indexed) { _, current in current }
    }

    /// Running instances of the app at `path`, matched by bundle location.
    func instances(of path: String) -> [NSRunningApplication] {
        let target = real(path)
        return NSWorkspace.shared.runningApplications.filter { app in
            !app.isTerminated && app.bundleURL.map { real($0.path) } == target
        }
    }

    private func reload() {
        let now = Set(NSWorkspace.shared.runningApplications.compactMap { app in
            app.isTerminated ? nil : app.bundleURL.map { real($0.path) }
        })
        guard now != paths else { return }
        paths = now
        onChange()
    }

    private func real(_ path: String) -> String {
        if let r = resolved[path] { return r }
        let r = Self.resolve(path)
        resolved[path] = r
        return r
    }
}
