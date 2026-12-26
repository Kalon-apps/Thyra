import Foundation
import ThyraCore

/// Runs `brew install` / `brew uninstall` / `brew upgrade` in the background and keeps a short status per install for the launcher.
@MainActor
final class BrewInstaller {
    enum State: Equatable {
        case running(String)
        case done(String)
        case failed(String)
    }

    private(set) var jobs: [String: State] = [:]
    /// Started jobs, newest first, for listing them once the search text is cleared.
    private(set) var recent: [(action: Brew.Action, args: [String])] = []
    /// Called on the main thread whenever a status changes.
    var onChange: () -> Void = {}

    /// Every line each job printed, oldest first, kept until the job is forgotten.
    private(set) var logs: [String: [String]] = [:]
    private static let logLimit = 5000

    private var pending: [String: String] = [:]
    private var lastError: [String: String] = [:]

    var brewPath = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }

    static func key(_ action: Brew.Action, _ args: [String]) -> String { ([action.rawValue] + args).joined(separator: " ") }

    func state(for action: Brew.Action, _ args: [String]) -> State? { jobs[Self.key(action, args)] }

    func log(for action: Brew.Action, _ args: [String]) -> [String] { logs[Self.key(action, args)] ?? [] }

    private func append(_ line: String, to key: String) {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        logs[key, default: []].append(line)
        if logs[key]!.count > Self.logLimit { logs[key]!.removeFirst(logs[key]!.count - Self.logLimit) }
    }

    func run(_ action: Brew.Action, _ args: [String]) {
        let key = Self.key(action, args)
        if case .running = jobs[key] { return }
        recent.removeAll { Self.key($0.action, $0.args) == key }
        recent.insert((action, args), at: 0)
        guard let brew = brewPath else {
            logs[key] = ["$ brew " + key, "Homebrew not found in /opt/homebrew/bin or /usr/local/bin"]
            update(key, .failed("Homebrew not found"))
            return
        }
        guard let arguments = Brew.arguments(action, args) else {
            logs[key] = ["Couldn't prepare brew command"]
            update(key, .failed("Couldn't prepare brew command"))
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: brew)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["NONINTERACTIVE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_COLOR"] = "1"
        // Uninstalling only removes what was named, not also every dependency nothing needs any more.
        env["HOMEBREW_NO_AUTOREMOVE"] = "1"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        let reader = pipe.fileHandleForReading
        let ended = DispatchSemaphore(value: 0)
        reader.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                ended.signal()
                return
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.consume(data, for: key) } }
        }
        process.terminationHandler = { p in
            // A program that brew left running keeps the pipe open, so its end is waited for one second only.
            _ = ended.wait(timeout: .now() + 1)
            reader.readabilityHandler = nil
            let code = p.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.finish(key, code: code, action: action, args: args)
                }
            }
        }
        pending[key] = ""
        lastError[key] = nil
        logs[key] = ["$ brew " + key]
        update(key, .running("Starting…"))
        do { try process.run() } catch {
            append("Couldn't run brew: \(error.localizedDescription)", to: key)
            update(key, .failed("Couldn't run brew: \(error.localizedDescription)"))
        }
    }

    private func consume(_ data: Data, for key: String) {
        guard !data.isEmpty else { return }
        var text = (pending[key] ?? "") + String(decoding: data, as: UTF8.self)
        var lines = text.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
        text = lines.removeLast()
        pending[key] = text
        for line in lines { append(line, to: key) }
        let progress = Brew.progress(lines)
        if let reason = progress?.reason { lastError[key] = reason }
        if let latest = progress?.latest, case .running = jobs[key] { update(key, .running(latest)) }
    }

    private func finish(_ key: String, code: Int32, action: Brew.Action, args: [String]) {
        if let tail = pending[key] { append(tail, to: key) }
        append(code == 0 ? "[exited 0]" : "[exited with status \(code)]", to: key)
        if let tail = pending[key], let progress = Brew.progress([tail]) {
            if let reason = progress.reason { lastError[key] = reason }
            if let latest = progress.latest, case .running = jobs[key] { jobs[key] = .running(latest) }
        }
        pending[key] = nil
        let last: String? = if case .running(let s) = jobs[key] { s } else { nil }
        if code == 0 {
            update(key, .done(Brew.completion(action, args, last: last)))
        } else {
            update(key, .failed(lastError[key] ?? "brew exited with status \(code)"))
        }
    }

    /// Forgets finished jobs, e.g. when the launcher closes; running ones stay listed.
    func clearFinished() {
        recent.removeAll { item in
            if case .running = jobs[Self.key(item.action, item.args)] { return false }
            jobs[Self.key(item.action, item.args)] = nil
            logs[Self.key(item.action, item.args)] = nil
            return true
        }
    }

    private func update(_ key: String, _ state: State) {
        jobs[key] = state
        onChange()
    }
}
