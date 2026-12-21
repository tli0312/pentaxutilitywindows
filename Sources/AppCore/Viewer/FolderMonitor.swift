// Keeps the viewer's shot list in step with the save folder, ported from the
// Mac's Viewer/FolderMonitor.swift. The Mac hears of changes from FSEvents;
// here the folder is looked at twice a second, which costs little for a
// tethering folder and needs no Windows API. StabilityTracker (shared with
// the Mac) still decides when a new file has finished copying.

import Foundation
import ImageKit

enum FolderStatus: String, Encodable {
    case scanning, ok, missing, unreadable
}

struct FolderUpdate: Sendable {
    let session: ImageKit.Session
    let status: FolderStatus
    let newShotKeys: [String]
    let finishedPaths: Set<String>
    let isInitialScan: Bool
}

final class FolderMonitor: @unchecked Sendable {
    let folder: URL
    var onUpdate: (@Sendable (FolderUpdate) -> Void)?

    private let queue = DispatchQueue(label: "PentaxUtility.Viewer.FolderMonitor", qos: .userInitiated)
    private var session = ImageKit.Session()
    private var tracker = StabilityTracker(quietPeriod: 0.7)
    private var known: [String: FileSnapshot] = [:]
    private var incompleteJPEGChecks: [String: Int] = [:]
    private var timer: DispatchSourceTimer?
    private var status: FolderStatus = .scanning
    private var stopped = false
    private var tick = 0

    init(folder: URL) {
        self.folder = folder.standardizedFileURL
    }

    func start() {
        queue.async {
            guard !self.stopped else { return }
            self.fullScan(initial: true)
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 0.2, repeating: 0.2, leeway: .milliseconds(30))
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() {
        queue.sync {
            stopped = true
            timer?.cancel()
            timer = nil
        }
    }

    // MARK: Work on the monitor queue

    /// Every 0.2 s while a file is still being copied; a look at the whole
    /// folder every 0.6 s otherwise.
    private func poll() {
        guard !stopped else { return }
        tick += 1
        if !tracker.isIdle { checkPendingFiles() }
        if tick % 3 == 0 { lookForChanges() }
    }

    private struct Listing {
        var files: [String: (url: URL, snapshot: FileSnapshot, arrival: Date)] = [:]
    }

    private func list() -> Listing? {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return Listing()
        }
        var listing = Listing()
        for case let url as URL in enumerator {
            guard ImageFormats.isCandidate(url), ImageFormats.isVisible(url, inside: folder),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let snapshot = FileSnapshot(size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? .distantPast)
            let arrival = values.creationDate ?? values.contentModificationDate ?? Date()
            listing.files[url.standardizedFileURL.path] = (url.standardizedFileURL, snapshot, arrival)
        }
        return listing
    }

    private func fullScan(initial: Bool) {
        guard let listing = list() else {
            session = ImageKit.Session()
            known.removeAll()
            tracker.reset()
            status = .missing
            publish(newShotKeys: [], finished: [], initial: initial)
            return
        }
        let now = Date()
        var files: [(url: URL, arrival: Date)] = []
        var snapshots: [String: FileSnapshot] = [:]
        for (path, entry) in listing.files {
            if entry.snapshot.size == 0 || now.timeIntervalSince(entry.snapshot.modified) < 3 {
                tracker.track(path, now: now)
                continue
            }
            files.append((entry.url, entry.arrival))
            snapshots[path] = entry.snapshot
        }
        let before = Set(session.shots.map(\.key))
        session.replaceAll(with: files)
        known = snapshots
        status = .ok
        let newKeys = initial ? [] : session.shots.map(\.key).filter { !before.contains($0) }
        publish(newShotKeys: newKeys, finished: [], initial: initial)
    }

    private func lookForChanges() {
        guard let listing = list() else {
            if status != .missing { fullScan(initial: false) }
            return
        }
        if status == .missing { fullScan(initial: false); return }
        let now = Date()
        var removedAny = false
        for (path, entry) in listing.files where known[path] != entry.snapshot && !tracker.isTracking(path) {
            tracker.track(path, now: now)
        }
        for path in known.keys where listing.files[path] == nil {
            tracker.forget(path)
            known[path] = nil
            if session.remove(URL(fileURLWithPath: path)) { removedAny = true }
        }
        if removedAny { publish(newShotKeys: [], finished: [], initial: false) }
    }

    private func checkPendingFiles() {
        let now = Date()
        var newKeys: [String] = []
        var finished: Set<String> = []
        var removedAny = false
        for path in tracker.pendingPaths {
            let snapshot = Self.snapshot(atPath: path)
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
                if known[path] == snapshot, session.contains(path: path) { break }
                if Self.isJPEG(path), !Self.hasJPEGEndMarker(path), incompleteJPEGChecks[path, default: 0] < 3 {
                    incompleteJPEGChecks[path, default: 0] += 1
                    tracker.track(path, now: now)
                    break
                }
                incompleteJPEGChecks[path] = nil
                known[path] = snapshot
                let url = URL(fileURLWithPath: path)
                let arrival = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                let result = session.upsert(url, arrival: arrival ?? Date())
                if result.isNewShot { newKeys.append(ImageKit.Session.key(for: url)) }
                finished.insert(url.standardizedFileURL.path)
            }
        }
        if !newKeys.isEmpty || !finished.isEmpty || removedAny {
            publish(newShotKeys: newKeys, finished: finished, initial: false)
        }
    }

    private func publish(newShotKeys: [String], finished: Set<String>, initial: Bool) {
        let update = FolderUpdate(session: session, status: status, newShotKeys: newShotKeys,
                                  finishedPaths: finished, isInitialScan: initial)
        onUpdate?(update)
    }

    private static func snapshot(atPath path: String) -> FileSnapshot? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              (attributes[.type] as? FileAttributeType) == .typeRegular else { return nil }
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let modified = attributes[.modificationDate] as? Date ?? .distantPast
        return FileSnapshot(size: size, modified: modified)
    }

    private static func isJPEG(_ path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ext == "jpg" || ext == "jpeg"
    }

    private static func hasJPEGEndMarker(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end >= 2 else { return false }
        let start = end > 65_536 ? end - 65_536 : 0
        guard (try? handle.seek(toOffset: start)) != nil, let tail = try? handle.readToEnd() else { return false }
        let bytes = [UInt8](tail)
        guard bytes.count >= 2 else { return false }
        for i in stride(from: bytes.count - 2, through: 0, by: -1) where bytes[i] == 0xFF && bytes[i + 1] == 0xD9 {
            return true
        }
        return false
    }
}
