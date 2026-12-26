import AppKit
import ThyraCore

/// Where a sending command (Taildrop, AirDrop) finds what to send: the Finder selection, copied files,
/// or copied text or an image saved as a new file.
@MainActor
enum Outgoing {
    private static let staging = ClipboardStaging()
    static func retain(_ files: [URL]) { staging.retain(files) }
    static func release(_ files: [URL]) { staging.release(files) }
    /// The files selected in Finder, if Finder is the app the launcher was opened over.
    static func finderSelection() -> [URL]? {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else { return nil }
        let source = """
        tell application "Finder"
            set out to ""
            repeat with f in (get selection)
                set out to out & POSIX path of (f as alias) & linefeed
            end repeat
            return out
        end tell
        """
        var error: NSDictionary?
        guard let text = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue else {
            if let error { NSLog("thyra: could not read the Finder selection: \(error)") }
            return nil
        }
        let urls = text.split(whereSeparator: \.isNewline).map { URL(fileURLWithPath: String($0)) }
        return urls.isEmpty ? nil : urls
    }

    /// File URLs on the clipboard, e.g. files copied in Finder.
    static func clipboardFiles() -> [URL]? {
        guard !ClipboardPrivacy.isProtected(NSPasteboard.general) else { return nil }
        let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.isEmpty == false ? urls : nil
    }

    /// A web link on the clipboard: a copied URL, or text that is nothing but one http(s) address.
    static func clipboardLink() -> URL? {
        let pb = NSPasteboard.general
        guard !ClipboardPrivacy.isProtected(pb) else { return nil }
        if let url = (pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL])?.first,
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") { return url }
        guard let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.contains(where: \.isWhitespace), let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }

    /// Copied text or an image written to a temporary file under `folder`, named for when it was sent.
    static func clipboardContentFile(folder: String) -> [URL]? {
        let pb = NSPasteboard.general
        guard !ClipboardPrivacy.isProtected(pb) else { return nil }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "Clipboard \(stamp.string(from: Date()))"
        let data: Data, ext: String
        let text = pb.string(forType: .string), wins = ClipboardMonitor.textWins(text)
        if !wins, let png = pb.data(forType: .png) { data = png; ext = "png" }
        else if !wins, let tiff = pb.data(forType: .tiff), let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            data = png; ext = "png"
        } else if let text, !text.isEmpty { data = Data(text.utf8); ext = "txt" }
        else { return nil }
        do { return [try staging.write(data, name: name + "." + ext)] }
        catch { NSLog("thyra: could not save the clipboard: \(error)"); return nil }
    }
}
