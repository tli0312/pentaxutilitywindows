import Foundation

public struct FileSnapshot: Equatable, Sendable {
    public let size: Int64
    public let modified: Date

    public init(size: Int64, modified: Date) {
        self.size = size
        self.modified = modified
    }
}

public enum StabilityVerdict: Equatable, Sendable {
    /// Still being written, or too soon to tell.
    case waiting
    /// Size and modification time have stayed the same for the quiet period.
    case ready
    /// The file disappeared (deleted, or renamed after a temporary write).
    case gone
    /// Never settled within `giveUpAfter`; stop checking it.
    case abandoned
}

/// Decides when a file that is being copied into the folder has finished.
///
/// fullscreen.sh opened a photo the moment it appeared, which could show a
/// half-written image. Here a file is only "ready" once it is non-empty and its
/// size and modification time have not changed for `quietPeriod` seconds.
public struct StabilityTracker: Sendable {
    private struct Entry: Sendable {
        var last: FileSnapshot?
        var unchangedSince: Date
        let firstSeen: Date
    }

    public let quietPeriod: TimeInterval
    public let giveUpAfter: TimeInterval
    private var entries: [String: Entry] = [:]

    public init(quietPeriod: TimeInterval = 0.6, giveUpAfter: TimeInterval = 600) {
        self.quietPeriod = quietPeriod
        self.giveUpAfter = giveUpAfter
    }

    public var pendingPaths: [String] { entries.keys.sorted() }
    public var isIdle: Bool { entries.isEmpty }

    public func isTracking(_ path: String) -> Bool { entries[path] != nil }

    /// Starts watching a file. Calling it again for a file already watched changes nothing.
    public mutating func track(_ path: String, now: Date) {
        if entries[path] == nil {
            entries[path] = Entry(last: nil, unchangedSince: now, firstSeen: now)
        }
    }

    public mutating func forget(_ path: String) {
        entries[path] = nil
    }

    public mutating func reset() {
        entries.removeAll()
    }

    /// Feeds the file's current size and time (nil if it no longer exists).
    public mutating func observe(_ path: String, snapshot: FileSnapshot?, now: Date) -> StabilityVerdict {
        guard var entry = entries[path] else { return .waiting }
        guard let snapshot else {
            entries[path] = nil
            return .gone
        }
        if entry.last != snapshot {
            entry.last = snapshot
            entry.unchangedSince = now
            entries[path] = entry
        } else if snapshot.size > 0, now.timeIntervalSince(entry.unchangedSince) >= quietPeriod {
            entries[path] = nil
            return .ready
        }
        if now.timeIntervalSince(entry.firstSeen) >= giveUpAfter {
            entries[path] = nil
            return .abandoned
        }
        return .waiting
    }
}
