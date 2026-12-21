import CoreServices
import Foundation

/// Thin wrapper over FSEvents: macOS tells us when files in the folder (or any
/// folder inside it) are created, written, renamed or removed. No polling.
final class FolderWatcher {
    struct Event {
        let path: String
        let flags: FSEventStreamEventFlags
    }

    let root: URL
    private let queue: DispatchQueue
    fileprivate let handler: ([Event]) -> Void
    private var stream: FSEventStreamRef?

    init(root: URL, queue: DispatchQueue, handler: @escaping ([Event]) -> Void) {
        self.root = root
        self.queue = queue
        self.handler = handler
    }

    deinit { stop() }

    /// Events are delivered on `queue`. Returns false if FSEvents refused the stream.
    @discardableResult
    func start() -> Bool {
        guard stream == nil else { return true }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(truncatingIfNeeded: kFSEventStreamCreateFlagUseCFTypes)
            | FSEventStreamCreateFlags(truncatingIfNeeded: kFSEventStreamCreateFlagFileEvents)
            | FSEventStreamCreateFlags(truncatingIfNeeded: kFSEventStreamCreateFlagNoDefer)
            | FSEventStreamCreateFlags(truncatingIfNeeded: kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            fsEventsCallback,
            &context,
            [root.path] as CFArray,
            FSEventStreamEventId(truncatingIfNeeded: kFSEventStreamEventIdSinceNow),
            0.1, // seconds FSEvents may batch events for
            flags
        ) else { return false }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return false
        }
        self.stream = stream
        return true
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

extension FSEventStreamEventFlags {
    func has<T: BinaryInteger>(_ flag: T) -> Bool {
        self & FSEventStreamEventFlags(truncatingIfNeeded: flag) != 0
    }
}

private let fsEventsCallback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
    guard let info else { return }
    let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
    // With kFSEventStreamCreateFlagUseCFTypes the paths arrive as a CFArray of CFString.
    let array = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue()
    guard let list = (array as NSArray) as? [String] else { return }
    var events: [FolderWatcher.Event] = []
    events.reserveCapacity(min(count, list.count))
    for i in 0..<min(count, list.count) {
        events.append(FolderWatcher.Event(path: list[i], flags: flags[i]))
    }
    watcher.handler(events)
}
