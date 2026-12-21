import CoreServices
import Foundation
import ImageKit

enum FolderStatus: Equatable {
    case scanning
    case ok
    case missing
    case unreadable
}

/// What the viewer needs to know after the folder changed. Delivered on the main queue.
struct FolderUpdate {
    let session: Session
    let status: FolderStatus
    /// Keys of shots that appeared since the last update (empty for the first scan).
    let newShotKeys: [String]
    /// Paths of files that just finished being written or rewritten.
    let finishedPaths: Set<String>
    let isInitialScan: Bool
}

/// Keeps the session list in step with the folder: FSEvents says something changed,
/// StabilityTracker says when a new file has finished copying, then the viewer hears about it.
final class FolderMonitor {
    let folder: URL
    /// Set before calling start(). Called on the main queue.
    var onUpdate: ((FolderUpdate) -> Void)?

    private let queue = DispatchQueue(label: "PentaxUtility.Viewer.FolderMonitor", qos: .userInitiated)
    private var watcher: FolderWatcher?
    private var session = Session()
    private var tracker = StabilityTracker(quietPeriod: 0.7)
    private var known: [String: FileSnapshot] = [:]
    /// How many times a JPEG has looked finished by size but lacked its end marker.
    private var incompleteJPEGChecks: [String: Int] = [:]
    private var checkTimer: DispatchSourceTimer?
    private var status: FolderStatus = .scanning
    private var stopped = false

    /// How often a file that is still being copied gets re-checked. Only runs while
    /// such a file exists; an idle folder costs nothing.
    private let checkInterval: TimeInterval = 0.2

    init(folder: URL) {
        self.folder = folder.standardizedFileURL.resolvingSymlinksInPath()
    }

    func start() {
        queue.async { self.startOnQueue() }
    }

    func stop() {
        queue.sync {
            stopped = true
            checkTimer?.cancel()
            checkTimer = nil
            watcher?.stop()
            watcher = nil
        }
    }

    // MARK: - Work on the monitor queue

    private func startOnQueue() {
        guard !stopped else { return }
        fullScan(initial: true)
        let watcher = FolderWatcher(root: folder, queue: queue) { [weak self] events in
            self?.handle(events)
        }
        if watcher.start() { self.watcher = watcher }
    }

    private func fullScan(initial: Bool) {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            session = Session()
            known.removeAll()
            tracker.reset()
            status = .missing
            publish(newShotKeys: [], finished: [], initial: initial)
            return
        }

        let keys: [URLResourceKey] = [
            .isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .addedToDirectoryDateKey, .creationDateKey,
        ]
        guard let enumerator = fm.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            status = .unreadable
            publish(newShotKeys: [], finished: [], initial: initial)
            return
        }

        let now = Date()
        var files: [(url: URL, arrival: Date)] = []
        var snapshots: [String: FileSnapshot] = [:]
        for case let url as URL in enumerator {
            guard ImageFormats.isCandidate(url),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? .distantPast
            if size == 0 || now.timeIntervalSince(modified) < 3 {
                // Possibly still being copied: let the stability check decide.
                tracker.track(url.path, now: now)
                continue
            }
            files.append((url, FolderMonitor.arrivalDate(values)))
            snapshots[url.standardizedFileURL.path] = FileSnapshot(size: size, modified: modified)
        }

        let before = Set(session.shots.map(\.key))
        session.replaceAll(with: files)
        known = snapshots
        status = .ok
        let newKeys = initial ? [] : session.shots.map(\.key).filter { !before.contains($0) }
        publish(newShotKeys: newKeys, finished: [], initial: initial)
        updateCheckTimer()
    }

    private func handle(_ events: [FolderWatcher.Event]) {
        guard !stopped else { return }
        var rescan = false
        var removedAny = false
        let now = Date()

        for event in events {
            let f = event.flags
            if f.has(kFSEventStreamEventFlagMustScanSubDirs) || f.has(kFSEventStreamEventFlagUserDropped)
                || f.has(kFSEventStreamEventFlagKernelDropped) || f.has(kFSEventStreamEventFlagRootChanged) {
                rescan = true
                continue
            }
            if f.has(kFSEventStreamEventFlagItemIsDir) {
                // A folder of photos moved in or out: simplest to look again.
                if f.has(kFSEventStreamEventFlagItemRenamed) || f.has(kFSEventStreamEventFlagItemRemoved)
                    || f.has(kFSEventStreamEventFlagItemCreated) {
                    rescan = true
                }
                continue
            }
            // Ignore metadata-only changes (tags, Spotlight, permissions).
            let contentChange = f.has(kFSEventStreamEventFlagItemCreated) || f.has(kFSEventStreamEventFlagItemModified)
                || f.has(kFSEventStreamEventFlagItemRenamed) || f.has(kFSEventStreamEventFlagItemRemoved)
            guard contentChange else { continue }

            let url = URL(fileURLWithPath: event.path).standardizedFileURL
            guard ImageFormats.isCandidate(url), ImageFormats.isVisible(url, inside: folder) else { continue }

            if FileManager.default.fileExists(atPath: url.path) {
                tracker.track(url.path, now: now)
            } else {
                tracker.forget(url.path)
                known[url.path] = nil
                if session.remove(url) { removedAny = true }
            }
        }

        if rescan {
            fullScan(initial: false)
            return
        }
        if removedAny {
            publish(newShotKeys: [], finished: [], initial: false)
        }
        updateCheckTimer()
    }

    private func checkPendingFiles() {
        guard !stopped else { return }
        let now = Date()
        var newKeys: [String] = []
        var finished: Set<String> = []
        var removedAny = false

        for path in tracker.pendingPaths {
            let snapshot = FolderMonitor.snapshot(atPath: path)
            switch tracker.observe(path, snapshot: snapshot, now: now) {
            case .waiting:
                break
            case .abandoned:
                incompleteJPEGChecks[path] = nil
            case .gone:
                incompleteJPEGChecks[path] = nil
                known[path] = nil
                if session.remove(URL(fileURLWithPath: path)) { removedAny = true }
            case .ready:
                guard let snapshot else { break }
                if known[path] == snapshot, session.contains(path: path) { break } // nothing really changed
                if FolderMonitor.isJPEG(path), !FolderMonitor.hasJPEGEndMarker(path),
                   incompleteJPEGChecks[path, default: 0] < 3 {
                    // A transfer that paused longer than the quiet period: the size held
                    // still but the JPEG isn't complete yet. Keep watching a little longer
                    // (about 3 s at most, in case a camera pads its JPEGs oddly).
                    incompleteJPEGChecks[path, default: 0] += 1
                    tracker.track(path, now: now)
                    break
                }
                incompleteJPEGChecks[path] = nil
                known[path] = snapshot
                let url = URL(fileURLWithPath: path)
                let result = session.upsert(url, arrival: FolderMonitor.arrivalDate(of: url))
                if result.isNewShot { newKeys.append(Session.key(for: url)) }
                finished.insert(url.standardizedFileURL.path)
            }
        }

        if !newKeys.isEmpty || !finished.isEmpty || removedAny {
            publish(newShotKeys: newKeys, finished: finished, initial: false)
        }
        updateCheckTimer()
    }

    /// Runs the re-check timer only while some file is still being copied.
    private func updateCheckTimer() {
        if tracker.isIdle {
            checkTimer?.cancel()
            checkTimer = nil
            return
        }
        guard checkTimer == nil, !stopped else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + checkInterval, repeating: checkInterval, leeway: .milliseconds(30))
        timer.setEventHandler { [weak self] in self?.checkPendingFiles() }
        timer.resume()
        checkTimer = timer
    }

    private func publish(newShotKeys: [String], finished: Set<String>, initial: Bool) {
        let update = FolderUpdate(
            session: session,
            status: status,
            newShotKeys: newShotKeys,
            finishedPaths: finished,
            isInitialScan: initial
        )
        let handler = onUpdate
        DispatchQueue.main.async { handler?(update) }
    }

    // MARK: - File facts

    private static func snapshot(atPath path: String) -> FileSnapshot? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              (attributes[.type] as? FileAttributeType) == .typeRegular else { return nil }
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let modified = attributes[.modificationDate] as? Date ?? .distantPast
        return FileSnapshot(size: size, modified: modified)
    }

    private static func isJPEG(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "jpg" || ext == "jpeg"
    }

    /// A complete JPEG ends with the bytes FF D9. Some cameras add padding after
    /// it, so the last 64 KB are searched.
    private static func hasJPEGEndMarker(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end >= 2 else { return false }
        let start = end > 65_536 ? end - 65_536 : 0
        guard (try? handle.seek(toOffset: start)) != nil,
              let tail = try? handle.readToEnd() else { return false }
        let bytes = [UInt8](tail)
        guard bytes.count >= 2 else { return false }
        for i in stride(from: bytes.count - 2, through: 0, by: -1) where bytes[i] == 0xFF && bytes[i + 1] == 0xD9 {
            return true
        }
        return false
    }

    /// When the file arrived in this folder. "Date Added" is the right clock for a
    /// tethering session; creation and modification dates are fallbacks.
    private static func arrivalDate(_ values: URLResourceValues) -> Date {
        values.addedToDirectoryDate ?? values.creationDate ?? values.contentModificationDate ?? Date()
    }

    private static func arrivalDate(of url: URL) -> Date {
        let fresh = URL(fileURLWithPath: url.path) // a new URL, so no cached values
        let values = try? fresh.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey])
        return values.map { FolderMonitor.arrivalDate($0) } ?? Date()
    }
}
