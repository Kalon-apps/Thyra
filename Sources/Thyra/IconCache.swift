import AppKit
import ImageIO
import os

/// App icons rendered once at row size into a single read-only mmap-backed raw BGRA atlas on disk
/// (~/Library/Caches/thyra/icons/atlas-v1-<px>-<spaceTag>.bin), so warm launches decode zero PNGs,
/// spawn zero worker threads, and hold zero dirty pixel memory for app icons.
///
/// Ad-hoc file/folder icons are also persisted on disk as raw pre-converted BGRA files (reloaded via
/// read-only mmap after restarts or eviction from the 128-entry in-memory cache) so reloading them
/// never waits on NSWorkspace or PNG decoding and holds zero dirty pixel memory.
final class IconCache: @unchecked Sendable {
    static let shared = IconCache(directory: defaultDir)

    private static let defaultDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("thyra/icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    let dir: URL
    let rawDir: URL

    init(directory: URL) {
        self.dir = directory
        self.rawDir = directory.appendingPathComponent("raw", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private struct Key: Hashable, Sendable {
        let path: String
        let px: Int
        /// Which color space the pixels are in; another display may have another.
        let space: Int
    }

    private struct AtlasKey: Hashable, Sendable {
        let px: Int
        let space: Int
    }

    /// Read-only mmap-backed atlas of pre-converted BGRA32 icons in one display color space:
    /// header (24 B) + entries (N×16 B: pathOffset UInt32, pathLen UInt32, mtime Int64)
    /// + UTF-8 paths + 16-byte alignment padding + pixels (N × px × px × 4).
    final class Atlas: @unchecked Sendable {
        static let magic: UInt64 = 0x5448_5952_4943_4E31 // "THYRICN1"
        static let headerSize = 24
        static let entrySize = 16

        struct Entry {
            let mtime: Int64
            let pixelOffset: Int
        }

        let base: UnsafeRawPointer
        let mappedSize: Int
        let px: Int
        let entries: [String: Entry]

        init?(url: URL, expectedPx: Int) {
            guard expectedPx > 0, expectedPx <= 1024 else { return nil }
            let fd = open(url.path, O_RDONLY)
            guard fd >= 0 else { return nil }
            var st = stat()
            guard fstat(fd, &st) == 0, st.st_size >= Self.headerSize else { close(fd); return nil }
            let size = Int(st.st_size)
            let mapped = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0)
            close(fd)
            guard mapped != MAP_FAILED, let ptr = mapped else { return nil }
            let raw = UnsafeRawBufferPointer(start: ptr, count: size)
            let magic = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self))
            let px = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self)))
            let count = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 12, as: UInt32.self)))
            let pathsBytes = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 16, as: UInt32.self)))
            let reserved = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 20, as: UInt32.self))
            guard magic == Self.magic, px == expectedPx, reserved == 0 else {
                munmap(ptr, size); return nil
            }
            let (entriesBytes, o1) = count.multipliedReportingOverflow(by: Self.entrySize)
            let (entriesEnd, o2) = Self.headerSize.addingReportingOverflow(entriesBytes)
            let (pathsEnd, o3) = entriesEnd.addingReportingOverflow(pathsBytes)
            let (padded, o4) = pathsEnd.addingReportingOverflow(15)
            let pixelDataOffset = padded & ~15
            let iconBytes = px * px * 4
            let (pixelBytes, o5) = count.multipliedReportingOverflow(by: iconBytes)
            let (expectedSize, o6) = pixelDataOffset.addingReportingOverflow(pixelBytes)
            guard !o1, !o2, !o3, !o4, !o5, !o6, size == expectedSize else {
                munmap(ptr, size); return nil
            }

            var table: [String: Entry] = [:]
            table.reserveCapacity(count)
            for i in 0..<count {
                let off = Self.headerSize + i * Self.entrySize
                let pOff = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: off, as: UInt32.self)))
                let pLen = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: off + 4, as: UInt32.self)))
                let mtime = Int64(littleEndian: raw.loadUnaligned(fromByteOffset: off + 8, as: Int64.self))
                let (pEnd, ov) = pOff.addingReportingOverflow(pLen)
                guard !ov, pEnd <= pathsBytes else {
                    munmap(ptr, size); return nil
                }
                let path = String(decoding: UnsafeRawBufferPointer(rebasing: raw[(entriesEnd + pOff)..<(entriesEnd + pEnd)]), as: UTF8.self)
                table[path] = Entry(mtime: mtime, pixelOffset: pixelDataOffset + i * iconBytes)
            }
            self.base = UnsafeRawPointer(ptr)
            self.mappedSize = size
            self.px = px
            self.entries = table
        }

        deinit {
            munmap(UnsafeMutableRawPointer(mutating: base), mappedSize)
        }

        /// Wraps one icon's read-only mmap slice in a CGImage with zero dirty pixel memory.
        func image(for path: String, space: CGColorSpace) -> CGImage? {
            guard let entry = entries[path] else { return nil }
            let iconBytes = px * px * 4
            let holder = Unmanaged.passRetained(self).toOpaque()
            guard let provider = CGDataProvider(dataInfo: holder,
                                                data: base + entry.pixelOffset,
                                                size: iconBytes,
                                                releaseData: { info, _, _ in
                                                    if let info { Unmanaged<Atlas>.fromOpaque(info).release() }
                                                }) else {
                Unmanaged<Atlas>.fromOpaque(holder).release()
                return nil
            }
            return CGImage(width: px, height: px, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: px * 4, space: space,
                           bitmapInfo: CGBitmapInfo(rawValue: IconCache.bitmapInfo),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }

        /// Packs existing atlas entries plus newly rendered raw BGRA buffers into one flat file.
        static func buildData(px: Int, kept: [(path: String, entry: Entry)], from existing: Atlas?,
                              added: [(path: String, mtime: Int64, pixels: [UInt8])]) -> Data {
            let iconBytes = px * px * 4
            let totalCount = kept.count + added.count
            var pathBuf: [UInt8] = []
            pathBuf.reserveCapacity(totalCount * 48)
            var records: [(pOff: UInt32, pLen: UInt32, mtime: Int64)] = []
            records.reserveCapacity(totalCount)
            for item in kept {
                let start = UInt32(pathBuf.count)
                let bytes = item.path.utf8
                pathBuf.append(contentsOf: bytes)
                records.append((start, UInt32(bytes.count), item.entry.mtime))
            }
            for item in added {
                let start = UInt32(pathBuf.count)
                let bytes = item.path.utf8
                pathBuf.append(contentsOf: bytes)
                records.append((start, UInt32(bytes.count), item.mtime))
            }
            let entriesEnd = headerSize + totalCount * entrySize
            let pathsEnd = entriesEnd + pathBuf.count
            let pixelDataOffset = (pathsEnd + 15) & ~15
            var out = Data(count: pixelDataOffset + totalCount * iconBytes)
            out.withUnsafeMutableBytes { raw in
                let dst = raw.baseAddress!
                var m = magic.littleEndian; memcpy(dst, &m, 8)
                var p = UInt32(px).littleEndian; memcpy(dst + 8, &p, 4)
                var c = UInt32(totalCount).littleEndian; memcpy(dst + 12, &c, 4)
                var pb = UInt32(pathBuf.count).littleEndian; memcpy(dst + 16, &pb, 4)
                var r: UInt32 = 0; memcpy(dst + 20, &r, 4)
                for (i, rec) in records.enumerated() {
                    let off = headerSize + i * entrySize
                    var po = rec.pOff.littleEndian; memcpy(dst + off, &po, 4)
                    var pl = rec.pLen.littleEndian; memcpy(dst + off + 4, &pl, 4)
                    var mt = rec.mtime.littleEndian; memcpy(dst + off + 8, &mt, 8)
                }
                if !pathBuf.isEmpty {
                    _ = pathBuf.withUnsafeBytes { memcpy(dst + entriesEnd, $0.baseAddress!, pathBuf.count) }
                }
                if let existing {
                    for (i, item) in kept.enumerated() {
                        memcpy(dst + pixelDataOffset + i * iconBytes, existing.base + item.entry.pixelOffset, iconBytes)
                    }
                }
                for (j, item) in added.enumerated() {
                    let dstOff = pixelDataOffset + (kept.count + j) * iconBytes
                    _ = item.pixels.withUnsafeBytes { memcpy(dst + dstOff, $0.baseAddress!, iconBytes) }
                }
            }
            return out
        }
    }

    private struct State {
        /// Small cache of mmap-backed CGImage wrappers (0 dirty pixel bytes each) so RowContent.==
        /// keeps pointer identity across frames.
        var atlasWrappers: [Key: CGImage] = [:]
        /// Loaded read-only mmap atlases keyed by (px, CFHash(space)).
        var atlases: [AtlasKey: Atlas] = [:]
        /// Tracks atlas keys we already checked on disk so missing files aren't re-stat'd on every row.
        var checkedAtlases: Set<AtlasKey> = []
        /// Keys whose atlas entry had a stale mtime on first lookup (treated as missing until preload refreshes).
        var staleAtlasKeys: Set<Key> = []
        /// Temporary store for icons rendered during a cold-cache preload so each icon is available
        /// immediately as soon as it finishes, then cleared once the mmap atlas is written and swapped in.
        var preloading: [Key: CGImage] = [:]
        /// Ad-hoc non-atlas icons (files/folders/PDFs), bounded in memory and persisted as raw mmap-able
        /// BGRA files on disk so restarts and evictions reload in ~10 us with zero dirty pixel memory.
        var adHoc: [Key: CGImage] = [:]
        var adHocOrder: [Key] = []
        var adHocHead = 0
        var spaceTags: [Int: String] = [:]
    }

    static let adHocLimit = 128
    private static let coldWorkers = 4
    private let state = OSAllocatedUnfairLock<State>(uncheckedState: State())

    /// Serializes atlas rebuilds so two concurrent preloads never race on writing the same file.
    private let atlasQueue = DispatchQueue(label: "thyra.icons.atlas", qos: .utility)
    /// Writes per-file raw BGRA ad-hoc caches off the worker path.
    private let writes = DispatchQueue(label: "thyra.icons.raw", qos: .utility)

    /// The pixel layout shared by the icons and the rows they are drawn into.
    static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// A panel reads only memory (and read-only mmap atlas slices) during layout.
    /// A miss reserves its space and joins the batch for this frame.
    @MainActor
    final class Visible {
        private let cache: IconCache
        private var missing: Set<Key> = []
        private var loading: Set<Key> = []
        private static let blank = IconCache.bitmap(px: 1, space: CGColorSpaceCreateDeviceRGB()) { _ in }

        init(cache: IconCache = .shared) { self.cache = cache }

        func beginFrame() { missing.removeAll(keepingCapacity: true) }

        func icon(for path: String, points: CGFloat, scale: CGFloat, space: CGColorSpace) -> CGImage? {
            let key = Key(path: path, px: Int((points * scale).rounded()), space: Int(CFHash(space)))
            if let image = cache.cachedOrAtlas(key, space: space) { return image }
            missing.insert(key)
            return Self.blank
        }

        func load(in space: CGColorSpace, refresh: @escaping @MainActor () -> Void) {
            guard !missing.isEmpty else { return }
            let batch = missing.subtracting(loading)
            guard !batch.isEmpty else { return }
            loading.formUnion(batch)
            let cache = self.cache
            let items = Array(batch)
            Task { [weak self] in
                let ready = await Task.detached(priority: .userInitiated) {
                    if items.count <= 1 {
                        return Set(items.filter { cache.adHocIcon($0, space: space) != nil })
                    }
                    let workers = min(IconCache.coldWorkers, items.count)
                    let ok = OSAllocatedUnfairLock<[Key]>(uncheckedState: [])
                    DispatchQueue.concurrentPerform(iterations: workers) { worker in
                        var local: [Key] = []
                        var i = worker
                        while i < items.count {
                            if cache.adHocIcon(items[i], space: space) != nil { local.append(items[i]) }
                            i += workers
                        }
                        if !local.isEmpty { ok.withLockUnchecked { $0.append(contentsOf: local) } }
                    }
                    return Set(ok.withLockUnchecked { $0 })
                }.value
                guard let self else { return }
                loading.subtract(batch)
                // The user may already be on another page, display or zoom level.
                if !missing.isDisjoint(with: ready) { refresh() }
            }
        }
    }

    /// Fast synchronous lookup: checks cached wrappers, in-flight cold preload icons, ad-hoc icons,
    /// and read-only mmap atlas slices (~1 us, 0 dirty pixel bytes). Compares the app's mtime once
    /// when an icon is first taken from an atlas; a changed mtime is treated as missing.
    private func cachedOrAtlas(_ key: Key, space: CGColorSpace) -> CGImage? {
        let aKey = AtlasKey(px: key.px, space: key.space)
        enum Lookup {
            case hit(CGImage)
            case miss
            case checkAtlas(Atlas)
            case loadAtlas
        }
        let first: Lookup = state.withLockUnchecked { s in
            if let hit = s.atlasWrappers[key] ?? s.preloading[key] ?? s.adHoc[key] { return .hit(hit) }
            if s.staleAtlasKeys.contains(key) { return .miss }
            if let atlas = s.atlases[aKey] { return .checkAtlas(atlas) }
            return s.checkedAtlases.contains(aKey) ? .miss : .loadAtlas
        }
        let atlas: Atlas
        switch first {
        case .hit(let img): return img
        case .miss: return nil
        case .checkAtlas(let existing): atlas = existing
        case .loadAtlas:
            let loaded = Atlas(url: atlasURL(px: key.px, space: space), expectedPx: key.px)
            let resolved: Atlas? = state.withLockUnchecked { s in
                s.checkedAtlases.insert(aKey)
                if let loaded, s.atlases[aKey] == nil { s.atlases[aKey] = loaded }
                return s.atlases[aKey]
            }
            guard let resolved else { return nil }
            atlas = resolved
        }
        guard let entry = atlas.entries[key.path] else { return nil }
        if entry.mtime != Self.mtime(of: key.path) {
            state.withLockUnchecked { _ = $0.staleAtlasKeys.insert(key) }
            return nil
        }
        guard let img = atlas.image(for: key.path, space: space) else { return nil }
        return state.withLockUnchecked { s in
            if let existing = s.atlasWrappers[key] { return existing }
            s.atlasWrappers[key] = img
            return img
        }
    }

    /// Loads or renders a non-atlas icon (files, folders, or brand-new apps before preload finishes).
    /// Persists raw pre-converted BGRA pixels on disk and reloads them via read-only mmap so restarts
    /// and 128-entry evictions reload in ~10 us with zero dirty pixel memory.
    func loadAdHoc(path: String, points: CGFloat, scale: CGFloat, space: CGColorSpace) -> CGImage? {
        let key = Key(path: path, px: Int((points * scale).rounded()), space: Int(CFHash(space)))
        return adHocIcon(key, space: space)
    }

    private func adHocIcon(_ key: Key, space: CGColorSpace) -> CGImage? {
        if let hit = cachedOrAtlas(key, space: space) { return hit }
        let px = key.px
        guard px > 0, px <= 1024 else { return nil }
        let mt = Self.mtime(of: key.path)
        let rawFile = adHocDiskURL(path: key.path, mtime: mt, px: px, space: space)

        // Fast disk hit: mmap the pre-converted raw BGRA file (0 dirty pixels, ~10 us).
        var image = readRawMappedImage(at: rawFile, px: px, space: space)
        if image == nil {
            if let buf = Self.renderRawPixels(path: key.path, px: px, space: space) {
                image = Self.cgImage(copying: buf, px: px, space: space)
                let outDir = rawDir
                writes.async {
                    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
                    try? Data(buf).write(to: rawFile, options: .atomic)
                }
            }
        }
        guard let image else { return nil }
        return state.withLockUnchecked { s in
            if let first = s.adHoc[key] { return first }
            while s.adHoc.count >= Self.adHocLimit, s.adHocHead < s.adHocOrder.count {
                let old = s.adHocOrder[s.adHocHead]
                s.adHocHead += 1
                s.adHoc.removeValue(forKey: old)
            }
            if s.adHocHead >= 64 {
                s.adHocOrder.removeFirst(s.adHocHead)
                s.adHocHead = 0
            }
            s.adHoc[key] = image
            s.adHocOrder.append(key)
            return image
        }
    }

    /// Waits for pending background raw-icon disk writes to finish (for deterministic tests).
    func flushWrites() {
        writes.sync {}
    }

    /// Verifies the mmap atlas against app bundle mtimes on a single thread (~0.5 ms when warm,
    /// zero PNG decoding, zero dirty pixels). On a cold/empty cache or app update, renders missing
    /// icons across 4 bounded workers and publishes each icon immediately as soon as it is ready,
    /// then swaps in the single mmap atlas and releases all temporary dirty buffers.
    func preload(_ paths: [String], points: CGFloat, scale: CGFloat, space: CGColorSpace) {
        let px = Int((points * scale).rounded())
        guard px > 0, px <= 1024, !paths.isEmpty else { return }
        let spaceHash = Int(CFHash(space))
        let aKey = AtlasKey(px: px, space: spaceHash)
        let url = atlasURL(px: px, space: space)

        atlasQueue.sync {
            let existing: Atlas? = state.withLockUnchecked { s in
                if let loaded = s.atlases[aKey] { return loaded }
                let fromDisk = Atlas(url: url, expectedPx: px)
                s.checkedAtlases.insert(aKey)
                if let fromDisk { s.atlases[aKey] = fromDisk }
                return fromDisk
            }

            var seen = Set<String>()
            var kept: [(path: String, entry: Atlas.Entry)] = []
            var missing: [(path: String, mtime: Int64)] = []
            kept.reserveCapacity(paths.count)

            for path in paths where seen.insert(path).inserted {
                let mt = Self.mtime(of: path)
                if let existing, let entry = existing.entries[path], entry.mtime == mt {
                    kept.append((path, entry))
                } else {
                    missing.append((path, mt))
                }
            }
            guard !missing.isEmpty || (existing != nil && existing!.entries.count > kept.count + 32) else { return }

            let rendered = OSAllocatedUnfairLock<[(Int, String, Int64, [UInt8])]>(uncheckedState: [])
            let workers = min(Self.coldWorkers, missing.count)
            if workers > 0 {
                DispatchQueue.concurrentPerform(iterations: workers) { worker in
                    var i = worker
                    while i < missing.count {
                        let item = missing[i]
                        autoreleasepool {
                            if let buf = Self.renderRawPixels(path: item.path, px: px, space: space) {
                                // Publish immediately so visible rows don't wait for all 149 icons.
                                if let img = Self.cgImage(copying: buf, px: px, space: space) {
                                    let k = Key(path: item.path, px: px, space: spaceHash)
                                    self.state.withLockUnchecked { s in
                                        if s.preloading[k] == nil { s.preloading[k] = img }
                                    }
                                }
                                rendered.withLockUnchecked { $0.append((i, item.path, item.mtime, buf)) }
                            }
                        }
                        i += workers
                    }
                }
            }

            let added: [(path: String, mtime: Int64, pixels: [UInt8])] = rendered
                .withLockUnchecked { $0 }
                .sorted { $0.0 < $1.0 }
                .map { ($0.1, $0.2, $0.3) }

            autoreleasepool {
                let data = Atlas.buildData(px: px, kept: kept, from: existing, added: added)
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url, options: .atomic)
                    if let fresh = Atlas(url: url, expectedPx: px) {
                        let updatedPaths = Set(added.map(\.path))
                        state.withLockUnchecked { s in
                            s.atlases[aKey] = fresh
                            s.checkedAtlases.insert(aKey)
                            s.staleAtlasKeys = s.staleAtlasKeys.filter { $0.px != px || $0.space != spaceHash }
                            s.preloading.removeAll(keepingCapacity: false)
                            for p in updatedPaths {
                                let k = Key(path: p, px: px, space: spaceHash)
                                s.atlasWrappers.removeValue(forKey: k)
                                s.adHoc.removeValue(forKey: k)
                            }
                        }
                    }
                } catch {
                    state.withLockUnchecked { $0.preloading.removeAll(keepingCapacity: false) }
                }
            }
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    private static func renderRawPixels(path: String, px: Int, space: CGColorSpace) -> [UInt8]? {
        let iconBytes = px * px * 4
        let whole = CGRect(x: 0, y: 0, width: px, height: px)
        var buf = [UInt8](repeating: 0, count: iconBytes)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: px, height: px,
                                      bitsPerComponent: 8, bytesPerRow: px * 4,
                                      space: space, bitmapInfo: Self.bitmapInfo) else { return false }
            let source = NSWorkspace.shared.icon(forFile: path)
            let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
            graphics.imageInterpolation = .high
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            source.draw(in: whole)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        return ok ? buf : nil
    }

    private static func cgImage(copying pixels: [UInt8], px: Int, space: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: px, height: px, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: px * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private func readRawMappedImage(at url: URL, px: Int, space: CGColorSpace) -> CGImage? {
        let expected = px * px * 4
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, Int(st.st_size) == expected else { close(fd); return nil }
        let fileMtime = st.st_mtimespec.tv_sec
        let mapped = mmap(nil, expected, PROT_READ, MAP_PRIVATE, fd, 0)
        close(fd)
        guard mapped != MAP_FAILED, let ptr = mapped else { return nil }
        if time(nil) - fileMtime > 86_400 {
            writes.async {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            }
        }
        guard let provider = CGDataProvider(dataInfo: UnsafeMutableRawPointer(bitPattern: expected),
                                            data: ptr, size: expected,
                                            releaseData: { info, data, size in
                                                let len = info.map { Int(bitPattern: $0) } ?? size
                                                munmap(UnsafeMutableRawPointer(mutating: data), len)
                                            }) else {
            munmap(ptr, expected)
            return nil
        }
        return CGImage(width: px, height: px, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: px * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func mtime(of path: String) -> Int64 {
        var st = stat()
        return stat(path, &st) == 0 ? Int64(st.st_mtimespec.tv_sec) : 0
    }

    private static func fnv1a(_ bytes: some Sequence<UInt8>) -> String {
        var fnv: UInt64 = 14_695_981_039_346_656_037
        for b in bytes { fnv = (fnv ^ UInt64(b)) &* 1_099_511_628_211 }
        return String(format: "%016llx", fnv)
    }

    private func spaceTag(for space: CGColorSpace) -> String {
        let h = Int(CFHash(space))
        if let hit = state.withLockUnchecked({ $0.spaceTags[h] }) { return hit }
        let bytes: Data = (space.copyICCData() as Data?) ?? Data((space.name as String? ?? "default").utf8)
        let tag = Self.fnv1a(bytes)
        return state.withLockUnchecked { s in
            if let hit = s.spaceTags[h] { return hit }
            s.spaceTags[h] = tag
            return tag
        }
    }

    private func atlasURL(px: Int, space: CGColorSpace) -> URL {
        dir.appendingPathComponent("atlas-v1-\(px)-\(spaceTag(for: space)).bin")
    }

    private func adHocDiskURL(path: String, mtime: Int64, px: Int, space: CGColorSpace) -> URL {
        rawDir.appendingPathComponent("\(Self.fnv1a(path.utf8))-\(mtime)-\(px)-\(spaceTag(for: space)).bin")
    }

    /// A square of pixels drawn by `draw`, in the rows' pixel layout.
    static func bitmap(px: Int, space: CGColorSpace, draw: (CGContext) -> Void) -> CGImage? {
        guard px > 0, let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: space, bitmapInfo: bitmapInfo) else { return nil }
        draw(ctx)
        return ctx.makeImage()
    }
}
