import Darwin
import Foundation

/// The caches of developer tools, one fixed folder each, and the tools' own commands to clear them.
public enum CleanerTools {
    /// A program with everything it gets: no shell, and nothing of Thyra's environment.
    public struct Call: Equatable, Sendable {
        public var program: String, arguments: [String], environment: [String: String]
        public init(program: String, arguments: [String], environment: [String: String]) {
            self.program = program
            self.arguments = arguments
            self.environment = environment
        }
    }

    struct Tool: Sendable {
        let id: String, title: String, parts: [String]
        var programs: [String] = []
        /// What the program gets for this folder. Each is told the folder, so that no setting can point it elsewhere.
        var arguments: (@Sendable (_ folder: String) -> [String])?
        var environment: @Sendable (_ folder: String) -> [String: String] = { _ in [:] }
        /// The folder may be deleted when there is no program for it.
        var deletable = true
        /// Comes back only when someone asks for it: to the Trash, and not chosen beforehand.
        var toTrash = false
        /// Programs that must not run meanwhile.
        var busy: [String] = []
        var note = ""
    }

    static let docker = "docker"
    private static let caches = ["Library", "Caches"]

    static let all: [Tool] = [
        Tool(id: "brew", title: "Homebrew", parts: caches + ["Homebrew"], programs: ["brew"],
             arguments: { _ in ["cleanup", "--prune=all", "-s"] },
             environment: { ["HOMEBREW_CACHE": $0, "HOMEBREW_NO_AUTOREMOVE": "1", "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1",
                             "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_COLOR": "1", "NONINTERACTIVE": "1", "SUDO_ASKPASS": "/usr/bin/false"] },
             busy: ["brew"], note: "downloads and replaced versions"),
        Tool(id: "npm", title: "npm", parts: [".npm", "_cacache"], programs: ["npm"],
             arguments: { ["cache", "clean", "--force", "--cache", ($0 as NSString).deletingLastPathComponent] },
             environment: { _ in ["NPM_CONFIG_USERCONFIG": "/dev/null", "NPM_CONFIG_UPDATE_NOTIFIER": "false"] }, note: "downloads"),
        Tool(id: "pnpm", title: "pnpm", parts: ["Library", "pnpm", "store"], programs: ["pnpm"],
             arguments: { ["store", "prune", "--store-dir", $0] }, deletable: false, busy: ["pnpm"], note: "packages that no project shares"),
        Tool(id: "bun", title: "Bun", parts: [".bun", "install", "cache"], programs: ["bun"],
             arguments: { _ in ["pm", "cache", "rm"] }, environment: { ["BUN_INSTALL_CACHE_DIR": $0] }, deletable: false, busy: ["bun", "bunx"], note: "downloads"),
        Tool(id: "yarn", title: "Yarn", parts: caches + ["Yarn"], note: "downloads"),
        Tool(id: "pip", title: "pip", parts: caches + ["pip"], programs: ["pip3"],
             arguments: { ["cache", "purge", "--cache-dir", $0] }, environment: { _ in ["PIP_CONFIG_FILE": "/dev/null"] }, note: "downloads"),
        // Its guide says never to remove files from it by hand, so only uv itself clears it.
        Tool(id: "uv", title: "uv", parts: [".cache", "uv"], programs: ["uv"],
             arguments: { ["cache", "clean", "--no-config", "--cache-dir", $0] }, environment: { _ in ["UV_LOCK_TIMEOUT": "10"] },
             deletable: false, busy: ["uv", "uvx"], note: "downloads"),
        Tool(id: "go-build", title: "Go builds", parts: caches + ["go-build"], programs: ["go"],
             arguments: { _ in ["clean", "-cache"] }, environment: { ["GOCACHE": $0, "GOENV": "off", "GOTOOLCHAIN": "local"] }, busy: ["go"], note: "built again"),
        Tool(id: "go-mod", title: "Go modules", parts: ["go", "pkg", "mod"], programs: ["go"],
             arguments: { _ in ["clean", "-modcache"] }, environment: { ["GOMODCACHE": $0, "GOENV": "off", "GOTOOLCHAIN": "local"] },
             deletable: false, busy: ["go", "gopls"], note: "downloads"),
        Tool(id: "goimports", title: "goimports", parts: caches + ["goimports"]),
        Tool(id: "gopls", title: "gopls", parts: caches + ["gopls"], busy: ["gopls"]),
        Tool(id: "cargo-cache", title: "Cargo downloads", parts: [".cargo", "registry", "cache"], busy: ["cargo"], note: "downloads"),
        Tool(id: "cargo-src", title: "Cargo sources", parts: [".cargo", "registry", "src"], busy: ["cargo", "rust-analyzer"], note: "unpacked again"),
        Tool(id: "swiftpm", title: "Swift packages", parts: caches + ["org.swift.swiftpm"], busy: ["swift-build", "swift-test", "swift-package"], note: "downloads"),
        Tool(id: "xcode", title: "Xcode builds", parts: ["Library", "Developer", "Xcode", "DerivedData"], busy: ["xcodebuild", "Xcode"], note: "built again"),
        Tool(id: "gradle", title: "Gradle", parts: [".gradle", "caches"], note: "downloads"),
        Tool(id: "cocoapods", title: "CocoaPods", parts: caches + ["CocoaPods"], note: "downloads"),
        Tool(id: "node-gyp", title: "node-gyp", parts: caches + ["node-gyp"], note: "downloads"),
        Tool(id: "electron", title: "Electron", parts: caches + ["electron"], note: "downloads"),
        Tool(id: "typescript", title: "TypeScript", parts: caches + ["typescript"], note: "downloads"),
        Tool(id: "playwright", title: "Test browsers", parts: caches + ["ms-playwright"], deletable: false, toTrash: true, note: "back with “playwright install”"),
    ]

    /// The call that clears a tool's cache; nil when the tool is not on this Mac.
    static func call(_ tool: Tool, _ world: Cleaner.World) -> Call? {
        guard let arguments = tool.arguments, let program = program(tool.programs, world) else { return nil }
        let folder = world.path(tool.parts)
        return Call(program: program, arguments: arguments(folder), environment: environment(world, program).merging(tool.environment(folder)) { $1 })
    }

    static func program(_ names: [String], _ world: Cleaner.World) -> String? {
        names.flatMap { name in world.toolFolders.map { $0 + "/" + name } }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// A folder for its settings that does not exist, so that Docker talks to this Mac and to nothing it is set up for.
    static func dockerCall(_ arguments: [String], _ world: Cleaner.World) -> Call? {
        guard let program = program([docker], world), let socket = world.dockerSockets.first(where: isSocket) else { return nil }
        return Call(program: program, arguments: ["--host", "unix://" + socket] + arguments,
                    environment: environment(world, program).merging(["DOCKER_CONFIG": "/var/empty/none"]) { $1 })
    }

    private static func isSocket(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && st.st_mode & S_IFMT == S_IFSOCK
    }

    private static func environment(_ world: Cleaner.World, _ program: String) -> [String: String] {
        ["HOME": world.home, "PATH": (world.toolFolders + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")]
    }

    /// Runs a program and waits for it. It gets no input, and is stopped when asked or after a quarter of an hour. Its
    /// output goes to a file, because a pipe stays open for as long as anything that the program started.
    public static func run(_ call: Call, stop: CleanerStop) -> (ok: Bool, output: String) {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-cleaner-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let out = try? FileHandle(forWritingTo: log) else { return (false, "no file for its output") }
        defer { try? out.close(); try? FileManager.default.removeItem(at: log) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: call.program)
        p.arguments = call.arguments
        p.environment = call.environment
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = out
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return (false, error.localizedDescription) }
        let limit = Date().addingTimeInterval(900)
        while done.wait(timeout: .now() + 0.1) == .timedOut {
            guard stop.isAsked || Date() > limit else { continue }
            end(p.processIdentifier, SIGTERM)
            if done.wait(timeout: .now() + 3) == .timedOut { end(p.processIdentifier, SIGKILL); done.wait() }
            return (false, stop.isAsked ? "you stopped it" : "it took too long")
        }
        return (p.terminationStatus == 0, String(decoding: ((try? Data(contentsOf: log)) ?? Data()).suffix(20_000), as: UTF8.self))
    }

    /// Signals a program and what it started, the innermost first.
    private static func end(_ pid: pid_t, _ signal: Int32) {
        var children = [pid_t](repeating: 0, count: 64)
        let count = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.stride))
        for child in children.prefix(max(0, Int(count))) where child > 0 { end(child, signal) }
        kill(pid, signal)
    }
}
