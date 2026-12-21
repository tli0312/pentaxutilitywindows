import AppKit
import Foundation
import ImageKit
import PTPKit
import ToolKit
import UniformTypeIdentifiers

/// Camera Health Log's history. CameraSession owns it, so a connection, a
/// Camera Info read or a photo is noted whichever tool is showing.
///
/// What is kept: connections (firmware), Camera Info reads (firmware and
/// battery level), and photos (shutter count and temperature). Hot pixel and
/// dust checks are read from those tools' own histories. Everything stays on
/// this Mac, one history per camera body. Bodies are told apart by a salted
/// hash of the serial number (BodyIdentity); the serial itself isn't kept.
@MainActor
final class HealthLogModel: ObservableObject {
    @Published private(set) var entries: [HealthEntry] = []
    @Published private(set) var message: String?
    @Published private(set) var readingPhoto: String?

    weak var session: CameraSession?
    /// The connected camera's body ID, from the serial it gives over USB.
    @Published private(set) var connectionBodyID: String?
    /// A photo is noted once per connection; later ones only add to the count.
    private var photoNotedThisConnection = false
    /// Set by Read Camera Now, so that read is kept even when nothing changed.
    private var keepNextCameraInfo = false

    init() {
        load()
    }

    static let folder: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("PentaxUtility/HealthLog", isDirectory: true)
    }()

    private static var file: URL { folder.appendingPathComponent("history.json") }

    // MARK: Noting what the camera reports

    func connected(_ summary: CameraSummary) {
        photoNotedThisConnection = false
        let model = summary.deviceModel.isEmpty ? summary.displayName : summary.deviceModel
        let id = BodySalt.bodyID(summary.serialNumber)
        connectionBodyID = id
        if let id {
            session?.bodies.note(id, model: model)
            session?.record("Camera body \(id) (from the serial number over USB, hashed)")
        } else {
            session?.record("Health log: the camera gave no serial number over USB, so this body is noted by model")
        }
        let firmware = summary.firmware.trimmingCharacters(in: .whitespaces)
        add(HealthEntry(date: Date(), model: model, source: .connection,
                        firmware: firmware.isEmpty ? nil : firmware, bodyID: id), automatic: true)
    }

    /// Reads the firmware and battery level from the connected camera.
    func readCameraNow() {
        guard let session, session.camera != nil else { return }
        keepNextCameraInfo = true
        session.readCameraInfo()
    }

    func cameraInfoRead(_ report: CameraInfoReport) {
        let asked = keepNextCameraInfo
        keepNextCameraInfo = false
        var percent: Int?
        var detail: String?
        if let battery = report.battery {
            percent = HealthLog.batteryPercent(current: battery.current, minimum: battery.minimum, maximum: battery.maximum)
            detail = "Battery level \(battery.current) on the camera's scale of \(battery.minimum) to \(battery.maximum)"
        }
        let firmware = report.firmware.trimmingCharacters(in: .whitespaces)
        add(HealthEntry(date: report.readAt, model: report.model, source: .cameraInfo,
                        firmware: firmware.isEmpty ? nil : firmware, batteryPercent: percent, detail: detail,
                        bodyID: connectionBodyID),
            automatic: !asked)
    }

    /// The first photo saved after each connection gives the shutter count
    /// and the body's temperature.
    func photoSaved(_ url: URL) {
        guard !photoNotedThisConnection, ImageFormats.isCandidate(url) else { return }
        photoNotedThisConnection = true
        read(url, automatic: true)
    }

    /// Reads a photo you choose or drop.
    func addPhoto(_ url: URL) {
        read(url, automatic: false)
    }

    private func read(_ url: URL, automatic: Bool) {
        if !automatic {
            message = nil
            readingPhoto = url.lastPathComponent
        }
        Task { @MainActor [weak self] in
            let facts = await Task.detached(priority: .utility) { PhotoPixels.facts(url) }.value
            guard let self else { return }
            if !automatic { self.readingPhoto = nil }
            guard facts.shutterCount != nil || facts.temperature != nil else {
                if automatic {
                    self.session?.record("Health log: no shutter count or temperature in \(url.lastPathComponent)")
                } else {
                    self.message = "\(url.lastPathComponent) has no shutter count or temperature that this app can read. Pentax PEF, DNG and JPEG files straight from the camera have them."
                }
                return
            }
            let model = facts.model?.isEmpty == false ? facts.model! : "Unknown camera"
            var bodyID = facts.bodyID
            if automatic, let usb = self.connectionBodyID {
                if let photo = facts.bodyID, photo != usb {
                    // The camera spells its serial differently over USB and
                    // in its photos. This photo came from the connected
                    // camera, so both IDs are the same body.
                    self.session?.bodies.link(usb, to: photo)
                    self.connectionBodyID = photo
                    self.session?.record("Camera body \(photo) from the photo, \(usb) over USB: linked as one body")
                }
                if bodyID == nil { bodyID = usb }
            }
            self.session?.bodies.note(bodyID, model: model)
            let entry = HealthEntry(date: Date(), model: model, source: .photo, shutterCount: facts.shutterCount,
                                    temperature: facts.temperature, detail: url.lastPathComponent, bodyID: bodyID)
            if !self.add(entry, automatic: automatic), !automatic {
                self.message = "\(url.lastPathComponent) gives the same readings as the last photo in the history."
            }
        }
    }

    /// Adds an entry when a reading changed since the last one from the same
    /// source, or some hours have passed. A Camera Info read asked for with
    /// Read Camera Now is always kept.
    @discardableResult
    private func add(_ entry: HealthEntry, automatic: Bool) -> Bool {
        guard !entry.isEmpty else { return false }
        let directory = self.directory
        let key = directory.groupKey(model: entry.model, bodyID: entry.bodyID)
        let previous = entries.last { $0.source == entry.source && directory.groupKey(model: $0.model, bodyID: $0.bodyID) == key }
        let gap: TimeInterval
        if entry.source == .cameraInfo {
            gap = automatic ? 6 * 3600 : 0
        } else {
            gap = automatic ? 6 * 3600 : .infinity
        }
        guard HealthLog.shouldAdd(entry, after: previous, minimumGap: gap) else { return false }
        entries.append(entry)
        save()
        session?.record("Health log: \(HealthLogModel.line(entry)) (\(entry.source.title), \(directory.name(model: entry.model, bodyID: entry.bodyID)))")
        return true
    }

    func delete(_ entry: HealthEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    // MARK: Bodies and rows

    /// The bodies seen so far; empty without a session.
    var directory: BodyDirectory { session?.bodies.directory ?? BodyDirectory() }

    /// Every body with a reading, newest first, as (key, name to show).
    func bodies(hotPixels: [HotPixelRecord], dust: [DustCheckRecord]) -> [(key: String, name: String)] {
        let directory = self.directory
        var latest: [String: (model: String, date: Date)] = [:]
        func note(_ model: String, _ bodyID: String?, _ date: Date) {
            let key = directory.groupKey(model: model, bodyID: bodyID)
            if let seen = latest[key], seen.date >= date { return }
            latest[key] = (model, date)
        }
        entries.forEach { note($0.model, $0.bodyID, $0.date) }
        hotPixels.forEach { note($0.model, $0.bodyID, $0.date) }
        dust.forEach { note($0.model, $0.bodyID, $0.date) }
        return latest.sorted { $0.value.date > $1.value.date }
            .map { (key: $0.key, name: directory.name(forGroup: $0.key, model: $0.value.model)) }
    }

    /// For a body whose model has two or more bodies and history from before
    /// 0.9.6 (with no body ID): the bodies that history could belong to, and
    /// the one it goes with now.
    func olderHistoryChoice(for key: String, hotPixels: [HotPixelRecord],
                            dust: [DustCheckRecord]) -> (bodies: [CameraBody], owner: String)? {
        let directory = self.directory
        guard let body = directory.body(forGroup: key) else { return nil }
        let modelKey = HealthLog.bodyKey(body.model)
        let same = directory.bodies(ofModel: modelKey)
        guard same.count > 1, let owner = directory.olderHistoryOwner[modelKey] else { return nil }
        let hasOlder = entries.contains { $0.bodyID == nil && HealthLog.bodyKey($0.model) == modelKey }
            || hotPixels.contains { $0.bodyID == nil && HealthLog.bodyKey($0.model) == modelKey }
            || dust.contains { $0.bodyID == nil && HealthLog.bodyKey($0.model) == modelKey }
        return hasOlder ? (same, directory.canonical(owner)) : nil
    }

    /// One body's history, oldest first, with the hot pixel and dust checks
    /// from those tools. nil `key` means every body.
    func rows(for key: String?, hotPixels: [HotPixelRecord], dust: [DustCheckRecord]) -> [HealthEntry] {
        var all = entries
        all += hotPixels.map { (record: HotPixelRecord) -> HealthEntry in
            var parts: [String] = []
            if let exposure = record.exposure { parts.append(exposure) }
            if let iso = record.iso { parts.append("ISO \(iso)") }
            return HealthEntry(id: "hot-" + record.fileStem, date: record.date, model: record.model, source: .hotPixelCheck,
                               shutterCount: record.shutterCount, temperature: record.temperature,
                               hotPixels: record.pixels.count,
                               detail: parts.isEmpty ? record.photoName : parts.joined(separator: " · "),
                               bodyID: record.bodyID)
        }
        all += dust.map { (record: DustCheckRecord) -> HealthEntry in
            HealthEntry(id: "dust-" + record.fileStem, date: record.date, model: record.model, source: .dustCheck,
                        shutterCount: record.shutterCount, temperature: record.temperature,
                        dustSpots: record.spots.count, darkDustSpots: record.count(.dark),
                        detail: record.aperture ?? record.photoName, bodyID: record.bodyID)
        }
        let directory = self.directory
        if let key { all = all.filter { directory.groupKey(model: $0.model, bodyID: $0.bodyID) == key } }
        return all.sorted { $0.date < $1.date }
    }

    /// The readings of one row in a line.
    nonisolated static func line(_ e: HealthEntry) -> String {
        var parts: [String] = []
        if let v = e.shutterCount { parts.append(HealthLog.shots(v)) }
        if let v = e.temperature { parts.append("\(v) °C") }
        if let v = e.firmware { parts.append("firmware \(v)") }
        if let v = e.batteryPercent { parts.append("battery \(v)%") }
        if let v = e.hotPixels { parts.append("\(v) hot pixels") }
        if let v = e.dustSpots {
            let dark = e.darkDustSpots.map { $0 > 0 ? " (\($0) dark)" : "" } ?? ""
            parts.append("\(v) dust spots\(dark)")
        }
        return parts.isEmpty ? "no readings" : parts.joined(separator: " · ")
    }

    // MARK: Export

    func exportCSV(_ rows: [HealthEntry], name: String) {
        guard !rows.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(name) health log.csv"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let directory = self.directory
                let csv = HealthLog.csv(rows, cameraName: { directory.name(model: $0.model, bodyID: $0.bodyID) })
                try csv.write(to: url, atomically: true, encoding: .utf8)
                session?.record("Health log: exported \(rows.count) rows")
            } catch {
                message = "Couldn't save \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    // MARK: Saving

    private func save() {
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            try encoder.encode(entries).write(to: Self.file, options: .atomic)
        } catch {
            message = "Couldn't save the health log: \(error.localizedDescription)"
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        entries = ((try? decoder.decode([HealthEntry].self, from: data)) ?? []).sorted { $0.date < $1.date }
    }
}
