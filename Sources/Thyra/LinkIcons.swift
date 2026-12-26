import AppKit
import ThyraCore

/// The icons of saved links (search.link_favicons): the favicon of a link's site, fetched when the
/// link is saved and kept in ~/Library/Caches/thyra/favicons, one file for each site.
/// Use it on the main thread.
final class LinkIcons {
    /// Called on the main thread when an icon arrives, so the rows can show it.
    var onChange: () -> Void = {}

    /// nil = looked for on disk and not there.
    private var memory: [String: NSImage?] = [:]
    private var fetching = Set<String>()
    private let dir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("thyra/favicons", isDirectory: true)
    }()
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 20
        // Some sites give a page without icons, or none, to a client they do not know.
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"]
        return URLSession(configuration: c)
    }()

    /// The largest icon file kept, and the most of a page that is read for its icon tags.
    private static let maxIcon = 1 << 20, maxPage = 1 << 19
    /// A site that gave no icon is asked again after this long.
    private static let retryAfter: TimeInterval = 7 * 24 * 3600

    /// The icon of the link's site, if there is one on disk. The same image each time, so the panel
    /// draws it once.
    func image(for link: String) -> NSImage? {
        guard let key = Favicons.key(for: link) else { return nil }
        if let hit = memory[key] { return hit }
        let made = (try? Data(contentsOf: file(key))).flatMap(Self.decoded)
        memory[key] = .some(made)
        return made
    }

    /// Fetches the icon of each link that has none; a site that gave none in the last week is left.
    func fetchMissing(_ links: [String]) {
        for link in links where image(for: link) == nil { fetch(link, force: false) }
    }

    /// Fetches the icon of the link's site: reads the page for its icon tags, then tries each icon
    /// until one is an image. `force` also asks a site that gave none before.
    func fetch(_ link: String, force: Bool = true) {
        guard let key = Favicons.key(for: link), let page = URL(string: link), !fetching.contains(key) else { return }
        if !force, let failed = try? FileManager.default.attributesOfItem(atPath: marker(key).path)[.modificationDate] as? Date,
           Date().timeIntervalSince(failed) < Self.retryAfter { return }
        fetching.insert(key)
        let session = session, out = file(key), none = marker(key)
        Task { [weak self] in
            let data = await Self.download(page, with: session)
            try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data {
                try? data.write(to: out, options: .atomic)
                try? FileManager.default.removeItem(at: none)
            } else {
                try? Data().write(to: none)
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.fetching.remove(key)
                guard let data, let image = Self.decoded(data) else { return }
                self.memory[key] = .some(image)
                self.onChange()
            }
        }
    }

    /// Removes the icon of the link's site when none of the links left is of that site.
    func forget(_ link: String, remaining: [String]) {
        guard let key = Favicons.key(for: link), !remaining.contains(where: { Favicons.key(for: $0) == key }) else { return }
        memory[key] = nil
        try? FileManager.default.removeItem(at: file(key))
        try? FileManager.default.removeItem(at: marker(key))
    }

    private func file(_ key: String) -> URL { dir.appendingPathComponent(key) }
    private func marker(_ key: String) -> URL { dir.appendingPathComponent(key + ".none") }

    /// The bytes of the first icon of the page that is an image.
    static func download(_ page: URL, with session: URLSession) async -> Data? {
        var base = page
        var html: String?
        // The link can lead to anything, a disk image say: only a page is read, and only its beginning.
        if let (data, response) = await start(of: page, most: maxPage, with: session, wanted: { response in
            guard let type = response.mimeType?.lowercased() else { return true }
            return type.hasPrefix("text/") || type.contains("html") || type.contains("xml")
        }) {
            base = response.url ?? page
            html = String(decoding: data, as: UTF8.self)
        }
        for url in Favicons.candidates(page: base, html: html).prefix(6) {
            guard let (data, _) = await start(of: url, most: maxIcon + 1, with: session, wanted: { response in
                response.expectedContentLength <= Int64(maxIcon)
                    && (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? true
            }), data.count <= maxIcon, decoded(data) != nil else { continue }
            return data
        }
        return nil
    }

    /// The first bytes of what is at an address, `most` of them, and none if the answer isn't `wanted`. The
    /// rest isn't loaded.
    private static func start(of url: URL, most: Int, with session: URLSession,
                              wanted: (URLResponse) -> Bool) async -> (Data, URLResponse)? {
        guard let (bytes, response) = try? await session.bytes(from: url) else { return nil }
        defer { bytes.task.cancel() }
        var data = Data()
        guard wanted(response) else { return (data, response) }
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count == most { break }
            }
        } catch { return nil }
        return (data, response)
    }

    private static func decoded(_ data: Data) -> NSImage? {
        guard !data.isEmpty, let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
        return image
    }
}
