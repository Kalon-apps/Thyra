import Foundation
import Testing
import ThyraCore
@testable import Thyra

@MainActor
@Test func uninstallPickerReviewsBeforeRemoving() throws {
    let fm = FileManager.default
    let name = "SampleDraw-" + UUID().uuidString
    let app = fm.temporaryDirectory.appendingPathComponent(name + ".app")
    let cache = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
    try fm.createDirectory(at: app, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: app) }
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: cache) }

    var current: PanelMode?
    let host = ExtensionHost(
        present: { mode, _ in current = mode }, show: { mode, _ in current = mode },
        root: { _ in current = nil }, setQuery: { _ in }, refresh: { _ in }, paste: {},
        symbol: { _, fallback in fallback }, iconPoints: { 24 }, warming: { false },
        catalog: { (["app:" + app.path, "app:/System/Applications/Mail.app", "command:test",
                     "app:" + Bundle.main.bundlePath], [name, "Mail", "Test", "Self"], [:]) },
        uses: { _ in 0 }, prefix: { _ in "" }, commandPrefix: { _ in "" }, scopes: { [] }, catalogRows: { _, _ in [] },
        appearance: { Config.standard.appearance })
    let ext = UninstallExtension(host: host)
    let command = try #require(ext.qualifiedCommands.first { $0.id == "uninstall:applications" })
    command.run()
    let list = try #require(current)
    #expect(list.search("").count == 1)
    let match = try #require(list.search("smpldr").first)
    #expect(match.title == name)
    match.action()
    let review = try #require(current)
    func toggle(_ title: String) throws {
        let rows = review.search("")
        try #require((0..<rows.count).map { rows[$0] }.first { $0.title == title }).action()
    }
    try toggle("Move all related files to Trash")
    try toggle("Keep all related files")
    try toggle((cache.path as NSString).abbreviatingWithTildeInPath)
    try toggle("Keep all related files")
    #expect(fm.fileExists(atPath: cache.path))
    #expect(fm.fileExists(atPath: app.path))
}
