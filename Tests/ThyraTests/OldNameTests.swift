import Foundation
import Testing

/// Thyra began as raymarch, and the credit for that stays. Everywhere else the program and what belongs to it are called Thyra.
@Suite struct OldNameTests {
    /// Where the old name stays, and why.
    private static let allowed = [
        "README.md": "whose work Thyra is based on",
        "docs/guide.md": "the same, and what was changed",
        "Sources/ThyraCore/Origin.swift": "the credit, in one place",
        "Sources/ThyraCore/CommandDescriptions.swift": "what the page with the credit is about",
        "Sources/Thyra/ThyraExtension.swift": "the original can be opened from that page",
        "Sources/ThyraCore/CleanerPlaces.swift": "its files are left alone when caches are cleaned up",
        "scripts/bundle.sh": "the copyright line of the app",
        "Tests/ThyraTests/OldNameTests.swift": "this list",
    ]
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static func isIn(_ text: String) -> Bool { text.range(of: "raymarch|omniwm|stillwm|\\bdbar", options: [.regularExpression, .caseInsensitive]) != nil }

    /// What git knows, new files too. The source of Lua is a repository of its own.
    private static func files() throws -> [String] {
        let git = Process(), said = Pipe()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-C", root.path, "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
        git.standardOutput = said
        try git.run()
        let list = said.fileHandleForReading.readDataToEndOfFile()
        git.waitUntilExit()
        return String(decoding: list, as: UTF8.self).split(separator: "\0").map(String.init)
    }
    private static func text(_ file: String) -> String { (try? String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)) ?? "" }

    @Test func theOldNameIsOnlyLeftWhereItMustBe() throws {
        let files = try Self.files()
        #expect(files.count > 100)
        var found = files.filter { Self.isIn($0) && Self.allowed[$0] == nil }
        for file in files where Self.allowed[file] == nil {
            for (index, line) in Self.text(file).components(separatedBy: "\n").enumerated() where Self.isIn(line) {
                found.append("\(file):\(index + 1): \(line.trimmingCharacters(in: .whitespaces).prefix(100))")
            }
        }
        #expect(found.isEmpty, "\(found.prefix(40).joined(separator: "\n"))")
    }

    @Test func everyExceptionIsStillNeeded() {
        #expect(Self.allowed.keys.filter { !Self.isIn(Self.text($0)) }.isEmpty)
    }
}
