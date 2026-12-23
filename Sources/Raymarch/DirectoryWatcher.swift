import CoreServices
import Foundation

/// Calls back on the main queue whenever anything changes under the given directories, via FSEvents.
/// Lets the app index be rebuilt only when apps were added, removed or moved, instead of on every open.
/// With `relevant`, changes are reported file by file and only those it accepts call back. It runs on a
/// background queue, so a busy folder such as the home folder costs the main thread nothing.
final class DirectoryWatcher {
    typealias Filter = @Sendable (_ path: String, _ flags: Int) -> Bool

    /// What the stream's callback uses. The stream retains it, so a callback under way on the
    /// background queue stays valid when the watcher goes.
    private final class Handler {
        let relevant: Filter?
        let onChange: () -> Void
        init(relevant: Filter?, onChange: @escaping () -> Void) { self.relevant = relevant; self.onChange = onChange }
    }

    let paths: [String]
    private var stream: FSEventStreamRef?

    init?(paths: [String], latency: TimeInterval = 0.5, relevant: Filter? = nil, onChange: @escaping () -> Void) {
        self.paths = paths
        guard !paths.isEmpty else { return nil }
        let handler = Handler(relevant: relevant, onChange: onChange)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
                                           retain: { info in
                                               guard let info else { return nil }
                                               return UnsafeRawPointer(Unmanaged<Handler>.fromOpaque(info).retain().toOpaque())
                                           },
                                           release: { info in
                                               guard let info else { return }
                                               Unmanaged<Handler>.fromOpaque(info).release()
                                           }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            guard let relevant = handler.relevant else { handler.onChange(); return }
            let paths = unsafeBitCast(eventPaths, to: NSArray.self)
            for i in 0..<count {
                guard let path = paths[i] as? String, relevant(path, Int(eventFlags[i])) else { continue }
                let onChange = handler.onChange
                DispatchQueue.main.async(execute: onChange)
                return
            }
        }
        let flags = relevant == nil ? kFSEventStreamCreateFlagNone
            : kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                               FSEventStreamCreateFlags(flags)) else { return nil }
        FSEventStreamSetDispatchQueue(stream, relevant == nil ? .main : DispatchQueue(label: "raymarch.watch", qos: .utility))
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
