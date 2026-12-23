import AppKit
import ThyraCore

/// downloads:show_last shows the file added last to the downloads folder, selected in Finder or Locator.
/// downloads:show_last_media does the same for the movie or picture added last under the media folders.
@MainActor
final class DownloadsExtension: LauncherExtension {
    static let id = "downloads"
    private let host: ExtensionHost
    private var folder = ""
    private var useLocator = false
    private var mediaFolders: [String] = []
    private var problem = ""

    init(host: ExtensionHost) { self.host = host }

    func apply(_ s: ExtensionSettings) throws {
        useLocator = try s.bool("use_locator")
        folder = try s.path("path")
        mediaFolders = try s.strings("media_paths").map { ($0 as NSString).expandingTildeInPath }
    }

    var commands: [Command] {
        [Command(id: "show_last") { [unowned self] in showLast() },
         Command(id: "show_last_media") { [unowned self] in showLastMedia() }]
    }

    private func showLast() {
        let folder = folder
        Task.detached(priority: .userInitiated) {
            let last = Downloads.last(Downloads.entries(in: folder))
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let last { revealDownload(last.path) }
                else { fail("No downloads in \(FileSearch.folder(of: folder + "/x", home: NSHomeDirectory()))") }
            }
        }
    }

    private func revealDownload(_ path: String) {
        let file = URL(fileURLWithPath: path)
        let workspace = NSWorkspace.shared
        guard useLocator, let request = Downloads.locatorURL(for: path),
              let app = workspace.urlForApplication(withBundleIdentifier: "local.locator.Locator") else {
            workspace.activateFileViewerSelecting([file])
            return
        }
        workspace.open([request], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil {
                Task { @MainActor in NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
        }
    }

    private func showLastMedia() {
        let folders = mediaFolders
        Task.detached(priority: .userInitiated) {
            let last = Downloads.last(Downloads.media(in: folders))
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let last { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: last.path)]) }
                else {
                    let home = NSHomeDirectory()
                    fail("No movies or pictures in \(folders.map { FileSearch.folder(of: $0 + "/x", home: home) }.joined(separator: ", "))")
                }
            }
        }
    }

    private func fail(_ message: String) {
        problem = message
        host.show(PanelMode(name: "downloads", placeholder: "downloads", search: { [unowned self] _ in
            PanelResults([PanelItem(title: problem, symbol: "tray", keepsOpen: true) {}])
        }, onClose: host.backToRoot), "")
    }
}
