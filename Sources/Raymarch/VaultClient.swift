import Foundation
import RaymarchCore
import Security

/// The other end of the plugin protocol: raymarch-vault, or a stand-in in the tests.
@MainActor
protocol VaultConnection: AnyObject {
    /// The code signature that names the program, to give a kept key back to the same program only.
    var identity: String? { get }
    /// The program on disk is no longer the one that runs: it was updated.
    var outdated: Bool { get }
    /// Starts it. 'received' gets each line in order, 'ended' that it stopped by itself.
    func start(received: @escaping @MainActor (Data) -> Void, ended: @escaping @MainActor () -> Void) throws
    func send(_ line: Data)
    func stop()
}

/// Runs `raymarch-vault plugin`. Requests and replies, with passwords in them, go through its pipes only.
@MainActor
final class VaultProcess: VaultConnection {
    private let path: String
    private var process: Process?
    private var input: FileHandle?
    private var file: String?
    private(set) var identity: String?

    init(path: String) { self.path = path }

    /// The configured path, else ~/.local/bin, /opt/homebrew/bin or /usr/local/bin.
    static func find(_ configured: String) -> String? {
        if !configured.isEmpty { return FileManager.default.isExecutableFile(atPath: configured) ? configured : nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            .map { $0 + "/raymarch-vault" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var outdated: Bool {
        guard process != nil, let now = Self.stamp(path) else { return false }
        return now != file
    }

    private static func stamp(_ path: String) -> String? {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let a = try? FileManager.default.attributesOfItem(atPath: real) else { return nil }
        return "\(real) \(a[.systemFileNumber] ?? "") \((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    func start(received: @escaping @MainActor (Data) -> Void, ended: @escaping @MainActor () -> Void) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["plugin"]
        let input = Pipe(), out = Pipe()
        p.standardInput = input
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        // A write after it stopped must fail, not end Raymarch.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let lines = LineBuffer()
        // The main queue keeps the lines in order.
        out.fileHandleForReading.readabilityHandler = { [weak self, weak p] h in
            let chunk = h.availableData
            guard !chunk.isEmpty else {
                h.readabilityHandler = nil
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let p, self.process === p else { return }
                        self.stop()
                        ended()
                    }
                }
                return
            }
            for line in lines.add(chunk) {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let p, self.process === p else { return }
                        received(line)
                    }
                }
            }
        }
        file = Self.stamp(path)
        try p.run()
        process = p
        self.input = input.fileHandleForWriting
        identity = Self.identity(of: p.processIdentifier)
    }

    func send(_ line: Data) { try? input?.write(contentsOf: line + Data([0x0A])) }

    func stop() {
        let p = process
        process = nil
        try? input?.close()   // it ends with its stdin
        input = nil
        identity = nil
        if p?.isRunning == true { p?.terminate() }
    }

    /// The designated requirement of the running program, when its signature is valid. Read from the
    /// process and not from the file, which could be replaced in between.
    private static func identity(of pid: pid_t) -> String? {
        var code: SecCode?, onDisk: SecStaticCode?, requirement: SecRequirement?, text: CFString?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &onDisk) == errSecSuccess, let onDisk,
              SecCodeCopyDesignatedRequirement(onDisk, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess else { return nil }
        return text as String?
    }
}

/// Sends requests to raymarch-vault and gives each reply to the one that asked.
@MainActor
final class VaultClient {
    typealias Line = VaultPlugin.Line

    struct Problem: Error, CustomStringConvertible {
        var code: String
        var description: String
        var wrongPassword: Bool { code == "wrong_password" }
    }

    private let connection: VaultConnection
    private let event: @MainActor (Line) -> Void
    private let ended: @MainActor (Problem) -> Void
    private var waiting: [Int: @MainActor (Result<Line, Problem>) -> Void] = [:]
    private var last = 0
    private var greeted = false
    private(set) var running = false

    var identity: String? { connection.identity }
    var outdated: Bool { connection.outdated }

    init(_ connection: VaultConnection, event: @escaping @MainActor (Line) -> Void, ended: @escaping @MainActor (Problem) -> Void) {
        self.connection = connection
        self.event = event
        self.ended = ended
    }

    func start() throws {
        try connection.start(received: { [weak self] in self?.receive($0) }, ended: { [weak self] in
            guard let self else { return }
            self.end(Problem(code: "ended", description: self.greeted ? "raymarch-vault stopped"
                                : "This raymarch-vault is too old for this Raymarch: brew upgrade raymarch-vault"))
        })
        running = true
    }

    func ask(_ op: String, _ fields: [String: Any] = [:], _ done: @escaping @MainActor (Result<Line, Problem>) -> Void = { _ in }) {
        last += 1
        var request = fields
        request["op"] = op
        request["id"] = last
        guard running, let line = try? JSONSerialization.data(withJSONObject: request) else {
            done(.failure(Problem(code: "ended", description: "raymarch-vault is not running")))
            return
        }
        waiting[last] = done
        connection.send(line)
    }

    /// Stops it; the replies still due do not come.
    func stop() {
        running = false
        waiting = [:]
        connection.stop()
    }

    private func end(_ problem: Problem) {
        guard running else { return }
        running = false
        let due = waiting
        waiting = [:]
        ended(problem)
        for done in due.sorted(by: { $0.key < $1.key }) { done.value(.failure(problem)) }
    }

    private func receive(_ data: Data) {
        guard running, let line = VaultPlugin.line(data) else { return }
        if let id = line.id {
            guard let done = waiting.removeValue(forKey: id) else { return }
            done(line.ok == true ? .success(line) : .failure(Problem(code: line.code ?? "failed", description: line.error ?? "raymarch-vault failed")))
        } else if line.event == "hello" {
            greeted = true
            if line.protocol != VaultPlugin.version {
                connection.stop()
                end(Problem(code: "ended", description: (line.protocol ?? 0) > VaultPlugin.version
                                ? "This raymarch-vault is too new for this Raymarch: update Raymarch"
                                : "This raymarch-vault is too old for this Raymarch: brew upgrade raymarch-vault"))
            }
        } else {
            event(line)
        }
    }
}
