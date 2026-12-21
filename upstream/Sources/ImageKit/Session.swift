import Foundation

/// When the camera saves RAW+JPEG, which of the pair to show.
public enum PairPreference: String, CaseIterable, Sendable {
    case jpeg
    case raw
}

public struct ShotFile: Equatable, Sendable {
    public let url: URL
    /// When the file arrived in the folder.
    public let arrival: Date

    public init(url: URL, arrival: Date) {
        self.url = url
        self.arrival = arrival
    }
}

/// One exposure. A RAW+JPEG pair with the same name (IMGP0042.PEF and IMGP0042.JPG)
/// is one shot, so stepping through the session doesn't show every photo twice.
public struct Shot: Equatable, Sendable {
    public let key: String
    public internal(set) var files: [ShotFile]

    public init(key: String, files: [ShotFile]) {
        self.key = key
        self.files = files
    }

    public var arrival: Date { files.map(\.arrival).min() ?? .distantPast }

    public var rawFile: URL? { files.first { ImageFormats.isRaw($0.url) }?.url }
    public var nonRawFile: URL? { files.first { !ImageFormats.isRaw($0.url) }?.url }

    public func displayFile(preferring preference: PairPreference) -> URL? {
        switch preference {
        case .jpeg: return nonRawFile ?? rawFile
        case .raw: return rawFile ?? nonRawFile
        }
    }

    /// "IMGP0042.JPG" or, for a pair, "IMGP0042.JPG + PEF".
    public func displayName(preferring preference: PairPreference) -> String {
        guard let main = displayFile(preferring: preference) else { return "" }
        let others = files.map(\.url).filter { $0.path != main.path }.map { $0.pathExtension.uppercased() }
        return others.isEmpty ? main.lastPathComponent : ([main.lastPathComponent] + others).joined(separator: " + ")
    }
}

/// The photos in the watched folder, oldest first.
public struct Session: Equatable, Sendable {
    public private(set) var shots: [Shot] = []

    public init() {}

    public var count: Int { shots.count }
    public var isEmpty: Bool { shots.isEmpty }

    public static func key(for url: URL) -> String {
        url.standardizedFileURL.deletingPathExtension().path.lowercased()
    }

    public func index(ofKey key: String) -> Int? {
        shots.firstIndex { $0.key == key }
    }

    public func contains(path: String) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard let i = index(ofKey: Session.key(for: url)) else { return false }
        return shots[i].files.contains { $0.url.path == url.path }
    }

    /// Adds a finished file, or records that a known file was rewritten.
    /// Returns where its shot now sits and whether the shot is new.
    @discardableResult
    public mutating func upsert(_ url: URL, arrival: Date) -> (index: Int, isNewShot: Bool) {
        let url = url.standardizedFileURL
        let key = Session.key(for: url)
        var isNewShot = false
        if let i = index(ofKey: key) {
            var shot = shots.remove(at: i)
            if let j = shot.files.firstIndex(where: { $0.url.path == url.path }) {
                // Keep the first arrival time so a rewrite doesn't reorder the session.
                shot.files[j] = ShotFile(url: url, arrival: min(shot.files[j].arrival, arrival))
            } else {
                shot.files.append(ShotFile(url: url, arrival: arrival))
            }
            insertSorted(shot)
        } else {
            isNewShot = true
            insertSorted(Shot(key: key, files: [ShotFile(url: url, arrival: arrival)]))
        }
        return (index(ofKey: key) ?? shots.count - 1, isNewShot)
    }

    /// Removes a file that was deleted or moved away. Returns false if it wasn't listed.
    @discardableResult
    public mutating func remove(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        guard let i = index(ofKey: Session.key(for: url)) else { return false }
        var shot = shots.remove(at: i)
        let before = shot.files.count
        shot.files.removeAll { $0.url.path == url.path }
        if !shot.files.isEmpty { insertSorted(shot) }
        return shot.files.count != before
    }

    /// Rebuilds the list from a full folder scan.
    public mutating func replaceAll(with files: [(url: URL, arrival: Date)]) {
        var byKey: [String: Shot] = [:]
        for file in files {
            let url = file.url.standardizedFileURL
            let key = Session.key(for: url)
            byKey[key, default: Shot(key: key, files: [])].files.append(ShotFile(url: url, arrival: file.arrival))
        }
        shots = byKey.values.sorted(by: Session.isOrdered)
    }

    private static func isOrdered(_ a: Shot, _ b: Shot) -> Bool {
        let (ta, tb) = (a.arrival, b.arrival)
        return ta != tb ? ta < tb : a.key < b.key
    }

    private mutating func insertSorted(_ shot: Shot) {
        let i = shots.firstIndex { Session.isOrdered(shot, $0) } ?? shots.endIndex
        shots.insert(shot, at: i)
    }
}
