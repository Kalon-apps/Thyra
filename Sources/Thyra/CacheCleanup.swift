import Foundation
import ThyraCore

/// Removes stale cache files created by Thyra inside ~/Library/Caches/thyra:
/// old PNG icons, older-OS Unicode tables, reverted system-settings-v1 files,
/// superseded raw ad-hoc icons for older mtimes, and raw ad-hoc icons unused for 30 days.
enum CacheCleanup {
    static let rawMaxAge: TimeInterval = 30 * 86_400

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("thyra", isDirectory: true)
    }

    static func runInBackground() {
        let dir = defaultDirectory
        let currentUnicode = SymbolCatalog.currentNamedCacheFileName
        DispatchQueue.global(qos: .background).async {
            clean(directory: dir, currentUnicodeName: currentUnicode, now: Date())
        }
    }

    static func clean(directory: URL,
                      currentUnicodeName: String = SymbolCatalog.currentNamedCacheFileName,
                      now: Date = Date()) {
        guard isRealDirectory(directory) else { return }
        let fm = FileManager.default

        // 1. Top-level ~/Library/Caches/thyra: earlier OS Unicode tables and reverted system-settings-v1 files.
        for name in (try? fm.contentsOfDirectory(atPath: directory.path)) ?? [] {
            guard isOldUnicodeCache(name, current: currentUnicodeName) || isRevertedSystemSettings(name) else { continue }
            let url = directory.appendingPathComponent(name)
            if regularFileMtime(url) != nil { try? fm.removeItem(at: url) }
        }

        // 2. ~/Library/Caches/thyra/icons: legacy PNG icons (<_path>-<mtime>-<px>.png).
        let iconsDir = directory.appendingPathComponent("icons", isDirectory: true)
        guard isRealDirectory(iconsDir) else { return }
        for name in (try? fm.contentsOfDirectory(atPath: iconsDir.path)) ?? [] {
            guard isOldPNGIcon(name) else { continue }
            let url = iconsDir.appendingPathComponent(name)
            if regularFileMtime(url) != nil { try? fm.removeItem(at: url) }
        }

        // 3. ~/Library/Caches/thyra/icons/raw: superseded mtimes for the same icon, and files unused > 30 days.
        let rawDir = iconsDir.appendingPathComponent("raw", isDirectory: true)
        guard isRealDirectory(rawDir) else { return }
        let cutoff = now.timeIntervalSince1970 - rawMaxAge
        var newestByGroup: [String: Int64] = [:]
        var parsed: [(url: URL, group: String, mtime: Int64, fileMtime: TimeInterval)] = []
        for name in (try? fm.contentsOfDirectory(atPath: rawDir.path)) ?? [] {
            guard let info = parseRawIcon(name) else { continue }
            let url = rawDir.appendingPathComponent(name)
            guard let fileMtime = regularFileMtime(url) else { continue }
            parsed.append((url, info.group, info.mtime, fileMtime))
            if let existing = newestByGroup[info.group] {
                if info.mtime > existing { newestByGroup[info.group] = info.mtime }
            } else {
                newestByGroup[info.group] = info.mtime
            }
        }
        for item in parsed {
            if item.mtime < (newestByGroup[item.group] ?? item.mtime) || item.fileMtime < cutoff {
                try? fm.removeItem(at: item.url)
            }
        }
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    private static func regularFileMtime(_ url: URL) -> TimeInterval? {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return TimeInterval(st.st_mtimespec.tv_sec)
    }

    private static func isOldUnicodeCache(_ name: String, current: String) -> Bool {
        name.hasPrefix("unicode-named-v1-") && name.hasSuffix(".bin") && name != current
    }

    private static func isRevertedSystemSettings(_ name: String) -> Bool {
        name.hasPrefix("system-settings-v1-") && name.hasSuffix(".bin")
    }

    /// Matches legacy IconCache PNG filenames: `<path-with-slashes-as-_>-<mtime>-<px>.png`.
    private static func isOldPNGIcon(_ name: String) -> Bool {
        guard name.hasPrefix("_"), name.hasSuffix(".png") else { return false }
        let stem = name.dropLast(4)
        guard let pxDash = stem.lastIndex(of: "-") else { return false }
        let pxPart = stem[stem.index(after: pxDash)...]
        guard isDigits(pxPart) else { return false }
        let beforePx = stem[..<pxDash]
        guard let mtimeDash = beforePx.lastIndex(of: "-") else { return false }
        let mtimePart = beforePx[beforePx.index(after: mtimeDash)...]
        let pathPart = beforePx[..<mtimeDash]
        return pathPart.count >= 2 && isDigits(mtimePart)
    }

    /// Matches raw BGRA icon filenames: `<16-hex-path>-<mtime>-<px>-<16-hex-space>.bin`.
    private static func parseRawIcon(_ name: String) -> (group: String, mtime: Int64)? {
        guard name.hasSuffix(".bin") else { return nil }
        let stem = name.dropLast(4)
        guard let firstDash = stem.firstIndex(of: "-"),
              let lastDash = stem.lastIndex(of: "-"),
              firstDash < lastDash else { return nil }
        let pathHash = stem[..<firstDash]
        let spaceTag = stem[stem.index(after: lastDash)...]
        guard isHex16(pathHash), isHex16(spaceTag) else { return nil }
        let middle = stem[stem.index(after: firstDash)..<lastDash]
        guard let pxDash = middle.lastIndex(of: "-") else { return nil }
        let pxPart = middle[middle.index(after: pxDash)...]
        let mtimePart = middle[..<pxDash]
        guard isDigits(pxPart), isSignedDigits(mtimePart), let mtime = Int64(mtimePart) else { return nil }
        return ("\(pathHash)-\(pxPart)-\(spaceTag)", mtime)
    }

    private static func isDigits(_ s: Substring) -> Bool {
        !s.isEmpty && s.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    private static func isSignedDigits(_ s: Substring) -> Bool {
        if s.first == "-" { return isDigits(s.dropFirst()) }
        return isDigits(s)
    }

    private static func isHex16(_ s: Substring) -> Bool {
        s.utf8.count == 16 && s.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }
}
