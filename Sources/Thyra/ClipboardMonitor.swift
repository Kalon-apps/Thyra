import AppKit
import CryptoKit
import ThyraCore

/// A copied image in the forms an app may ask for, each made only then. Most apps take the PNG, and the TIFF
/// of a large image takes 70 ms to make, which would delay the paste. A dragged one is also offered as a file.
private final class PictureProvider: NSObject, NSPasteboardItemDataProvider {
    private let png: () -> Data?
    private let file: (Data) -> URL?
    init(png: @escaping () -> Data?, file: @escaping (Data) -> URL? = { _ in nil }) {
        self.png = png
        self.file = file
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard let png = png() else { return }
        switch type {
        case .png: item.setData(png, forType: .png)
        case .tiff: if let tiff = NSImage(data: png)?.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        case .fileURL: if let file = file(png) { item.setString(file.absoluteString, forType: .fileURL) }
        default: break
        }
    }
}

/// Polls the general pasteboard for new text and images and keeps the history (and its files) up to date.
@MainActor
final class ClipboardMonitor {
    private(set) var history = ClipboardHistory(limit: 1)
    private var persist = false
    private var timer: Timer?
    private var lastChange = NSPasteboard.general.changeCount
    /// Row-sized thumbnails by image file, kept so each row finds the same image again.
    private var thumbnails: [String: NSImage] = [:]
    private var thumbnailOrder: [String] = []
    private var thumbnailsAsked: Set<String> = []
    /// Pixel edge the current thumbnails were rasterized at; invalidated if a sharper screen connects.
    private var thumbnailEdge = 0
    private static let maxThumbnails = 64
    /// A thumbnail that was asked for, or the saved history, is ready.
    var onThumbnail: () -> Void = {}
    /// Kept while its image is on the pasteboard.
    private var pictureProvider: PictureProvider?
    /// Cached 256-bit key from the login keychain, used to encrypt persisted history and images.
    private var encryptionKey: SymmetricKey?
    /// Where the encryption key comes from; tests pass nil so nothing reaches the Keychain.
    private let loadKey: (() -> SymmetricKey?)?
    /// Optional image folder override so tests never touch Thyra's real image folder.
    private let customImageFolder: URL?
    /// True only after the keychain key was obtained and persisted history was loaded cleanly.
    /// While false, disk writes and image pruning are skipped so existing encrypted history stays intact.
    private var persistenceReady = false
    nonisolated private static let keychainService = "Thyra Clipboard"
    nonisolated private static let keychainAccount = "clipboard-history"

    init(history: ClipboardHistory = ClipboardHistory(limit: 1),
         loadKey: (() -> SymmetricKey?)? = { Keychain.symmetricKey(service: keychainService, account: keychainAccount) },
         imageFolder: URL? = nil) {
        self.history = history
        self.loadKey = loadKey
        self.customImageFolder = imageFolder
    }

    /// When the keychain last refused the key. Until `keyRetryAfter` passes, `key()` does not ask again,
    /// so thumbnails and pastes do not query a locked keychain each time. Opening clipboard:history asks at once.
    private var keyFailedAt: Date?
    private static let keyRetryAfter: TimeInterval = 30

    /// True while macOS is asked for the key away from the main thread; until then there is no key.
    private var askingForKey = false

    private var mayAskForKey: Bool {
        !askingForKey && keyFailedAt.map { Date().timeIntervalSince($0) >= Self.keyRetryAfter } ?? true
    }

    /// Gets the key without holding up the launcher: macOS asks its owner first when this build of Thyra is new
    /// to it, and that takes as long as the owner does. The saved history follows when the key is there.
    private func askForKey(maxItems: Int) {
        guard let loadKey, mayAskForKey else { return }
        askingForKey = true
        nonisolated(unsafe) let ask = loadKey
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = ask()
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.askingForKey = false
                guard self.keep(loaded) != nil, self.persist, !self.persistenceReady else { return }
                self.readSavedHistory(maxItems: maxItems)
                self.onThumbnail()
            } }
        }
    }

    private func key() -> SymmetricKey? {
        if let encryptionKey { return encryptionKey }
        guard let loadKey, mayAskForKey else { return nil }
        return keep(loadKey())
    }

    private func keep(_ loaded: SymmetricKey?) -> SymmetricKey? {
        if loaded == nil {
            if keyFailedAt == nil { NSLog("thyra: could not access keychain for clipboard encryption") }
            keyFailedAt = Date()
        } else {
            keyFailedAt = nil
        }
        encryptionKey = loaded
        return loaded
    }

    /// Copies the key of another app's clipboard history, so a history copied from it stays readable.
    /// macOS asks before it gives the key. Returns what went wrong. An existing key stays, since the
    /// history here needs it.
    nonisolated static func takeKey(from service: String) -> String? {
        guard Keychain.isOpen else { return "Only the installed Thyra with its usual folders uses the Keychain, so nothing was changed." }
        if Keychain.readData(service: keychainService, account: keychainAccount) != nil {
            return "Thyra has a key already, so nothing was changed."
        }
        guard let key = Keychain.readData(service: service, account: keychainAccount), key.count == 32 else {
            return "No key was found in the Keychain item \"\(service)\", or macOS did not give it."
        }
        return Keychain.saveData(key, service: keychainService, account: keychainAccount) ? nil : "The key could not be saved."
    }

    /// Reads an image file from disk, decrypting it if it was saved encrypted.
    nonisolated static func readImageData(at url: URL, key: SymmetricKey?) -> Data? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        guard ClipboardHistory.isEncrypted(raw) else { return raw }
        guard let key else { return nil }
        return try? ClipboardHistory.decrypt(raw, using: key)
    }

    func imageDecryptor() -> (@Sendable (Data) -> Data?)? {
        guard let k = key() else { return nil }
        return { raw in
            guard ClipboardHistory.isEncrypted(raw) else { return raw }
            return try? ClipboardHistory.decrypt(raw, using: k)
        }
    }

    /// Copies bigger than this (as PNG) are not kept.
    nonisolated private static let maxImageBytes = 25_000_000

    /// Folder for newly captured images: only uses the persisted folder when persistence is active and ready.
    var imageFolder: URL { customImageFolder ?? ClipboardHistory.imageFolder(persist: persist && persistenceReady) }

    func imageURL(_ image: ClipImage) -> URL { imageFolder.appendingPathComponent(image.file) }

    /// Starts (or stops, when `c` is nil) watching the pasteboard with these settings.
    func apply(_ c: ClipboardSettings?) {
        guard let c else { stop(); return }
        let wasPersisting = persist
        persist = c.persist
        history.limit = c.maxItems
        if c.persist && (!wasPersisting || !persistenceReady) {
            readSavedHistory(maxItems: c.maxItems)
        } else if !c.persist && wasPersisting {
            let wasReady = persistenceReady
            let sourceFolder = ClipboardHistory.imageFolder(persist: wasReady)
            persistenceReady = false
            if wasReady {
                try? FileManager.default.removeItem(at: ClipboardHistory.storeURL)
                ClipboardHistory.moveImages(history.imageFiles, from: sourceFolder,
                                            to: ClipboardHistory.imageFolder(persist: false), encryptingWith: nil)
                try? FileManager.default.removeItem(at: ClipboardHistory.imageFolder(persist: true))
            }
        }
        start()
    }

    /// Retries loading persisted history when persistence is enabled but previously failed (e.g. keychain locked).
    func retryPersistenceIfNeeded() {
        guard persist && !persistenceReady else { return }
        keyFailedAt = nil
        readSavedHistory(maxItems: history.limit)
    }

    /// Loads persisted history with the keychain key, migrates legacy plaintext images, and encrypts
    /// any temporary images copied before persistence was ready. Leaves on-disk files untouched on failure.
    private func readSavedHistory(maxItems: Int) {
        guard let k = encryptionKey else {
            persistenceReady = false
            askForKey(maxItems: maxItems)
            return
        }
        do {
            var stored = try ClipboardHistory.load(from: ClipboardHistory.storeURL, limit: maxItems, key: k)
            let pendingEntries = history.entries
            let pendingImages = history.imageFiles
            // Anything copied while persistence was off or locked stays on top.
            for e in pendingEntries.reversed() { stored.add(e) }
            let tempFolder = ClipboardHistory.imageFolder(persist: false)
            let persistedFolder = ClipboardHistory.imageFolder(persist: true)
            // Encrypt temporary images as they move into the persisted folder.
            ClipboardHistory.moveImages(pendingImages, from: tempFolder, to: persistedFolder, encryptingWith: k)
            // Migrate every legacy plaintext image already in the persisted folder (including any orphans).
            AppDelegate.ioQueue.async {
                ClipboardHistory.encryptImages(in: persistedFolder, files: nil, using: k)
            }
            history = stored
            persistenceReady = true
            if !pendingEntries.isEmpty { save() }
        } catch {
            NSLog("thyra: could not read clipboard history (skipping disk writes to keep saved history intact): \(error)")
            persistenceReady = false
        }
    }

    private func start() {
        guard timer == nil else { return }
        lastChange = NSPasteboard.general.changeCount
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { self.poll() } }
        t.tolerance = 0.1 // lets the system batch the wakeups with others
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChange else { return }
        lastChange = pb.changeCount
        read(pb)
    }

    /// Takes what was copied into the history.
    func read(_ pb: NSPasteboard) {
        let types = Set((pb.types ?? []).map(\.rawValue))
        guard ClipboardHistory.allowsPasteboardTypes(types) else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let source = front?.localizedName, sourcePath = front?.bundleURL?.path
        // An image on its own (a screenshot, "Copy Image"); copied files also carry their icon as an image.
        let isFile = types.contains(NSPasteboard.PasteboardType.fileURL.rawValue)
        if !isFile, !Self.textWins(pb.string(forType: .string)), let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
            addImage(data, source: source, sourcePath: sourcePath)
        } else if let text = pb.string(forType: .string) {
            let files = isFile ? pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] : nil
            if history.add(text, source: source, sourcePath: sourcePath, files: files?.map(\.path)) { save() }
        }
    }

    /// Converts to PNG and writes the file off the main thread, then records it.
    private func addImage(_ data: Data, source: String?, sourcePath: String?) {
        if persist && !persistenceReady { readSavedHistory(maxItems: history.limit) }
        let canPersist = persist && persistenceReady
        let encKey = canPersist ? key() : nil
        // Never write plaintext into the persisted folder if the key is unavailable.
        let folder = ClipboardHistory.imageFolder(persist: canPersist && encKey != nil)
        let date = Date()
        Task.detached(priority: .utility) {
            guard let rep = NSBitmapImageRep(data: data),
                  let png = data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? data : rep.representation(using: .png, properties: [:]),
                  png.count <= Self.maxImageBytes else { return }
            let name = SHA256.hash(data: png).prefix(16).map { String(format: "%02x", $0) }.joined() + ".png"
            let url = folder.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let existing = try? Data(contentsOf: url)
                let needsWrite = existing == nil || (encKey != nil && !ClipboardHistory.isEncrypted(existing!))
                if needsWrite {
                    let payload = try encKey.map { try ClipboardHistory.encrypt(png, using: $0) } ?? png
                    try payload.write(to: url, options: .atomic)
                }
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } catch {
                NSLog("thyra: could not keep copied image: \(error)")
                return
            }
            let image = ClipImage(file: name, width: rep.pixelsWide, height: rep.pixelsHigh, bytes: png.count)
            await MainActor.run {
                // If persistence state flipped while encoding off-main, move & encrypt into the active folder.
                let activeFolder = self.imageFolder
                if folder != activeFolder {
                    let activeKey = (self.persist && self.persistenceReady) ? self.key() : nil
                    ClipboardHistory.moveImages([name], from: folder, to: activeFolder, encryptingWith: activeKey)
                }
                if self.history.add(ClipEntry(image: image, date: date, source: source, sourcePath: sourcePath)) { self.save() }
            }
        }
    }

    /// Whether text that comes together with an image is what was copied, as spreadsheet cells are. A lone
    /// address is not: a browser's "Copy Image" may add the image's.
    nonisolated static func textWins(_ text: String?) -> Bool {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return false }
        return text.contains(where: \.isWhitespace) || URL(string: text)?.scheme == nil
    }

    /// Puts an entry back on the pasteboard; it moves to the front of the history.
    @discardableResult
    func copy(_ entry: ClipEntry, to pb: NSPasteboard = .general) -> Bool {
        if let image = entry.image {
            // Read it first: what is on the clipboard stays when the file or its key can't be had.
            guard let png = Self.readImageData(at: imageURL(image), key: key()) else { return false }
            pb.clearContents()
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            let provider = PictureProvider(png: { png })
            pictureProvider = provider
            item.setDataProvider(provider, forTypes: [.tiff])
            pb.writeObjects([item])
        } else {
            pb.clearContents()
            // Files that are still there are put back as files, so that they can be pasted as such.
            let files = PanelItem.files(entry.files ?? [])
            if files.isEmpty {
                pb.setString(entry.text, forType: .string)
            } else {
                pb.writeObjects(files)
                // Their names beside them, for a place that takes only text. It reads all items' text as one.
                pb.pasteboardItems?.first?.setString(entry.text, forType: .string)
            }
        }
        lastChange = pb.changeCount
        var again = entry
        again.date = Date()
        if history.add(again) { save() }
        return true
    }

    // MARK: Dragging

    /// Where the files of dragged pictures are made.
    var draggedFolder = FileManager.default.temporaryDirectory.appendingPathComponent("thyra-dragged-pictures", isDirectory: true)

    /// What dragging an entry hands over; empty when its files or its picture are gone. The history stays as it is.
    func dragged(_ entry: ClipEntry) -> [NSPasteboardWriting] {
        if let files = entry.files { return PanelItem.files(files) }
        guard let image = entry.image else { return [entry.text as NSString] }
        let kept = imageURL(image), key = key(), folder = draggedFolder, date = entry.date
        guard FileManager.default.fileExists(atPath: kept.path) else { return [] }
        let item = NSPasteboardItem()
        // Chats want a file, editors the picture itself. It is read each time one is asked for, so none stays in memory.
        item.setDataProvider(PictureProvider(png: { Self.readImageData(at: kept, key: key) },
                                             file: { Self.draggedFile($0, date: date, in: folder) }), forTypes: [.fileURL, .png, .tiff])
        return [item]
    }

    nonisolated private static func draggedFile(_ png: Data, date: Date, in folder: URL) -> URL? {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        // In a folder of its own, so that two pictures of one second keep their names.
        let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = own.appendingPathComponent("Image \(stamp.string(from: date)).png")
        do {
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try png.write(to: file)
            return file
        } catch {
            NSLog("thyra: could not make a file of the dragged picture: \(error)")
            return nil
        }
    }

    /// Removes the files of dragged pictures after an hour; a chat may read them only when the message is sent.
    func removeDraggedPictures(now: Date = Date()) {
        let made = (try? FileManager.default.contentsOfDirectory(at: draggedFolder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in made {
            guard let date = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate, now.timeIntervalSince(date) > 3600 else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// A small version of an entry's image for its row. Making one reads the whole image (70 ms for a
    /// large one), so it is made off the main thread: nil until it is ready, then `onThumbnail` runs.
    func thumbnail(_ image: ClipImage, points: CGFloat, scale: CGFloat? = nil) -> NSImage? {
        let backing = scale ?? max(1, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)
        let edge = max(1, Int(ceil(points * backing)))
        if edge > thumbnailEdge {
            thumbnails.removeAll(keepingCapacity: false)
            thumbnailOrder.removeAll(keepingCapacity: false)
            thumbnailsAsked.removeAll(keepingCapacity: false)
            thumbnailEdge = edge
        }
        if let hit = thumbnails[image.file] {
            touchThumbnail(image.file)
            return hit
        }
        // One that is being made, or could not be made, is not started again.
        guard thumbnailsAsked.insert(image.file).inserted else { return nil }
        let url = imageURL(image), file = image.file, encKey = key()
        Task.detached(priority: .userInitiated) {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: edge] as CFDictionary
            guard let png = Self.readImageData(at: url, key: encKey),
                  let source = CGImageSourceCreateWithData(png as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return }
            await MainActor.run {
                guard edge >= self.thumbnailEdge else { return }
                self.thumbnails[file] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                self.touchThumbnail(file)
                self.thumbnailsAsked.remove(file)
                self.trimThumbnails(keeping: Self.maxThumbnails)
                self.onThumbnail()
            }
        }
        return nil
    }

    private func touchThumbnail(_ file: String) {
        if thumbnailOrder.last == file { return }
        if let i = thumbnailOrder.firstIndex(of: file) { thumbnailOrder.remove(at: i) }
        thumbnailOrder.append(file)
    }

    /// Drops cached thumbnails beyond `maxCount`. At the live cap (`preferNewest == false`), drops the
    /// oldest made/used thumbnails so neither the one just made nor rows currently on show are evicted.
    /// On idle trim (`preferNewest == true`), keeps the newest clipboard history images warm first.
    func trimThumbnails(keeping maxCount: Int, preferNewest: Bool = false) {
        let keep = max(0, maxCount)
        guard thumbnails.count > keep else { return }
        if keep == 0 {
            thumbnails.removeAll(keepingCapacity: false)
            thumbnailOrder.removeAll(keepingCapacity: false)
            return
        }
        var excess = thumbnails.count - keep
        if !preferNewest {
            var removed = 0
            while excess > 0, removed < thumbnailOrder.count {
                let key = thumbnailOrder[removed]
                removed += 1
                if thumbnails.removeValue(forKey: key) != nil { excess -= 1 }
            }
            if removed > 0 { thumbnailOrder.removeFirst(removed) }
            return
        }
        var pinned = Set<String>()
        for entry in history.entries {
            if let file = entry.image?.file {
                pinned.insert(file)
                if pinned.count == keep { break }
            }
        }
        if excess > 0 {
            var remaining: [String] = []
            remaining.reserveCapacity(thumbnailOrder.count)
            for key in thumbnailOrder {
                if excess > 0, !pinned.contains(key), thumbnails.removeValue(forKey: key) != nil {
                    excess -= 1
                } else if thumbnails[key] != nil {
                    remaining.append(key)
                }
            }
            if excess > 0 {
                for key in remaining.prefix(excess) { thumbnails.removeValue(forKey: key) }
                remaining.removeFirst(min(excess, remaining.count))
            }
            thumbnailOrder = remaining
        }
    }

    private func save() {
        if persist && !persistenceReady {
            // Retry loading once keychain becomes available; if still unavailable, skip all disk writes
            // and image pruning so saved history on disk stays intact.
            readSavedHistory(maxItems: history.limit)
            guard persistenceReady else { return }
        }
        let snapshot = history, shouldPersist = persist && persistenceReady
        let encKey = shouldPersist ? key() : nil
        guard !shouldPersist || encKey != nil else { return }
        let folder = imageFolder
        AppDelegate.ioQueue.async {
            if shouldPersist, let encKey {
                do { try snapshot.save(to: ClipboardHistory.storeURL, key: encKey) }
                catch { NSLog("thyra: could not save clipboard history: \(error)") }
            }
            // Images that dropped off the end of the history go too (only in the active folder).
            let keep = snapshot.imageFiles
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for f in files where !keep.contains(f) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) }
        }
    }
}
