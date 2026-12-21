// Camera Health Log, ported from the Mac's Tools/HealthLog/HealthLogModel.swift.

import CameraKitWin
import Foundation
import ImageKit
import PTPKit
import ToolKit

/// Camera Health Log's history. CameraSession owns it, so a connection, a
/// Camera Info read or a photo is noted whichever tool is showing.
///
/// What is kept: connections (firmware), Camera Info reads (firmware and
/// battery level), and photos (shutter count and temperature). Hot pixel and
/// dust checks are read from those tools' own histories. Everything stays on
/// this Mac, one history per camera body. Bodies are told apart by a salted
/// hash of the serial number (BodyIdentity); the serial itself isn't kept.
@CoreActor
public final class HealthLogModel: CorePart {
    public let partName = "healthLog"
    private(set) var entries: [HealthEntry] = []
    private(set) var message: String?
    private(set) var readingPhoto: String?

    weak var session: Session?
    private weak var hotPixelModel: HotPixelModel?
    private weak var dustModel: DustCheckModel?
    /// The body whose history is shown; nil for every body.
    private var selectedKey: String?
    private var chosen = false
    /// The connected camera's body ID, from the serial it gives over USB.
    private(set) var connectionBodyID: String?
    /// A photo is noted once per connection; later ones only add to the count.
    private var photoNotedThisConnection = false
    /// Set by Read Camera Now, so that read is kept even when nothing changed.
    private var keepNextCameraInfo = false

    init(session: Session, hotPixels: HotPixelModel, dust: DustCheckModel) {
        self.session = session
        hotPixelModel = hotPixels
        dustModel = dust
        load()
        session.connectListeners.append { [weak self] summary in self?.connected(summary) }
        session.cameraInfoListeners.append { [weak self] report in self?.cameraInfoRead(report) }
        session.photoListeners.append { [weak self] url in self?.photoSaved(url) }
    }

    static let folder: URL = {
        AppFolders.support.appendingPathComponent("HealthLog", isDirectory: true)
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
            publish()
        }
        Task { @CoreActor [weak self] in
            let facts = await Task.detached(priority: .utility) { PhotoPixels.facts(url) }.value
            guard let self else { return }
            defer { self.publish() }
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
        publish()
        session?.record("Health log: \(HealthLogModel.line(entry)) (\(entry.source.title), \(directory.name(model: entry.model, bodyID: entry.bodyID)))")
        return true
    }

    func delete(_ entry: HealthEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
        publish()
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

    func exportCSV(_ rows: [HealthEntry], to url: URL) {
        guard !rows.isEmpty else { return }
        do {
            let directory = self.directory
            let csv = HealthLog.csv(rows, cameraName: { directory.name(model: $0.model, bodyID: $0.bodyID) })
            try csv.write(to: url, atomically: true, encoding: .utf8)
            session?.record("Health log: exported \(rows.count) rows")
        } catch {
            message = "Couldn't save \(url.lastPathComponent): \(error.localizedDescription)"
        }
        publish()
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

// MARK: Bridge

extension HealthLogModel {
    struct Row: Encodable {
        let id: String
        let date: Date
        let model: String
        let camera: String
        let source: String
        let sourceTitle: String
        let shutterCount: Int?
        let temperature: Int?
        let firmware: String?
        let batteryPercent: Int?
        let hotPixels: Int?
        let dustSpots: Int?
        let darkDustSpots: Int?
        let detail: String?
        let line: String
        let deletable: Bool
    }

    struct BodyItem: Encodable {
        let key: String
        let name: String
        let bodyID: String?
        let nickname: String?
    }

    struct OlderChoice: Encodable {
        let bodies: [BodyItem]
        let owner: String
    }

    struct SummaryRow: Encodable {
        let title: String
        let value: String?
        /// The note beside the value, or what to do when there is no value.
        let note: String
    }

    struct State: Encodable {
        let name: String
        let summary: [SummaryRow]
        let bodies: [BodyItem]
        let selectedKey: String?
        let connectedKey: String?
        let rows: [Row]
        let olderHistory: OlderChoice?
        let message: String?
        let readingPhoto: String?
        let canReadCamera: Bool
        let folder: String
    }

    /// As the Mac's HealthLogTool.connectsOverUSB.
    static func connectsOverUSB(_ rows: [HealthEntry]) -> Bool {
        if rows.contains(where: { $0.source == .connection || $0.source == .cameraInfo }) { return true }
        let named = rows.filter { !$0.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.model != "Unknown camera" }
        return named.isEmpty || named.contains { PentaxModel.connectsOverUSB(model: $0.model) }
    }

    static func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }

    static func dayText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: date)
    }

    static func when<Value: Sendable & Equatable>(_ reading: HealthReading<Value>) -> String {
        "From \(reading.source.title), \(dateText(reading.date))"
    }

    static func grouped(_ n: Int) -> String { SessionState.grouped(n) }

    /// The summary as the Mac's HealthLogTool.summarySection words it.
    static func summaryRows(_ s: HealthSummary, overUSB: Bool, cameraConnected: Bool) -> [SummaryRow] {
        var rows: [SummaryRow] = []
        var shutterNote = ""
        if let reading = s.shutterCount {
            shutterNote = when(reading)
            if let shots = s.shotsSinceFirst, let first = s.firstShutterCount {
                shutterNote += ". \(HealthLog.shots(shots)) since the count of \(grouped(first.value))"
            }
        }
        rows.append(SummaryRow(title: "Shutter count", value: s.shutterCount.map { grouped($0.value) },
                               note: s.shutterCount == nil
                                   ? (overUSB ? "Not read yet. Take a photo while the camera is connected, or add a photo below." : "Not read yet. Add a photo below.")
                                   : shutterNote))
        var tempNote = "Not read yet. It comes from the same photos as the shutter count."
        if let reading = s.temperature {
            tempNote = when(reading)
            if let warm = s.warmest, warm.value > reading.value {
                tempNote += ". Warmest so far \(warm.value) °C, \(dayText(warm.date))"
            }
        }
        rows.append(SummaryRow(title: "Temperature", value: s.temperature.map { "\($0.value) °C" }, note: tempNote))
        rows.append(SummaryRow(title: "Firmware", value: s.firmware?.value,
                               note: s.firmware.map { when($0) } ?? (overUSB
                                   ? "Not read yet. It is noted when the camera connects."
                                   : "Not available. This app can't connect to this body over USB, which is where the firmware is read.")))
        rows.append(SummaryRow(title: "Battery level", value: s.batteryPercent.map { "\($0.value)%" },
                               note: s.batteryPercent.map { when($0) + ", as the camera reports it over USB" } ?? (!overUSB
                                   ? "Not available. This app can't connect to this body over USB, which is where the battery level is read."
                                   : !cameraConnected
                                   ? "Not read yet. Connect the camera and press Read Camera Now."
                                   : "Not read yet. Press Read Camera Now.")))
        rows.append(SummaryRow(title: "Battery health", value: "Not available",
                               note: "The camera doesn't report battery wear or charge cycles over USB, so this isn't guessed. The camera's own battery menu or the charger is the place to check."))
        var hotNote = "Run a Hot Pixel Check to add it."
        if let reading = s.hotPixels {
            hotNote = when(reading)
            if let before = s.previousHotPixels { hotNote += ". \(before.value) at the check before" }
        }
        rows.append(SummaryRow(title: "Hot pixels", value: s.hotPixels.map { grouped($0.value) }, note: hotNote))
        var dustNote = "Run a Sensor Dust Check to add it."
        if let reading = s.dustSpots {
            dustNote = when(reading)
            if let dark = s.darkDustSpots, dark > 0 { dustNote += ". \(dark) dark" }
            if let before = s.previousDustSpots { dustNote += ". \(before.value) at the check before" }
        }
        rows.append(SummaryRow(title: "Sensor dust", value: s.dustSpots.map { "\($0.value) spots" }, note: dustNote))
        return rows
    }

    private var hotRecords: [HotPixelRecord] { hotPixelModel?.allRecords ?? [] }
    private var dustRecords: [DustCheckRecord] { dustModel?.history ?? [] }

    func connectedKey() -> String? {
        guard let camera = session?.camera else { return nil }
        let model = camera.deviceModel.isEmpty ? camera.displayName : camera.deviceModel
        return directory.groupKey(model: model, bodyID: connectionBodyID)
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "select":
            selectedKey = args.string("key")
            chosen = true
            publish()
        case "readCamera": readCameraNow()
        case "addPhoto": if let url = args.url("path") { addPhoto(url) }
        case "delete": if let id = args.string("id"), let e = entries.first(where: { $0.id == id }) { delete(e) }
        case "export":
            if let url = args.url("path") {
                exportCSV(rows(for: args.string("key"), hotPixels: hotRecords, dust: dustRecords), to: url)
            }
        case "setOlderHistoryOwner":
            if let id = args.string("id"), let model = args.string("model") ?? directory.body(id)?.model {
                session?.bodies.setOlderHistoryOwner(id, model: model)
                publish()
            }
        case "rename":
            if let id = args.string("id") {
                session?.bodies.setNickname(args.string("name") ?? "", for: id)
                publish()
            }
        case "dismissMessage": message = nil; publish()
        default: break
        }
    }

    public func publish() {
        let directory = self.directory
        let hot = hotRecords, dust = dustRecords
        let list = bodies(hotPixels: hot, dust: dust)
        func item(_ key: String, _ name: String) -> BodyItem {
            let body = directory.body(forGroup: key)
            return BodyItem(key: key, name: name, bodyID: body?.id, nickname: body?.nickname)
        }
        let items = list.map { item($0.key, $0.name) }
        var key = selectedKey
        if !chosen || (key != nil && !list.contains(where: { $0.key == key })) {
            key = connectedKey().flatMap { k in list.contains(where: { $0.key == k }) ? k : nil } ?? list.first?.key
        }
        let shown = rows(for: key, hotPixels: hot, dust: dust)
        let rowItems = shown.map { e in
            Row(id: e.id, date: e.date, model: e.model, camera: directory.name(model: e.model, bodyID: e.bodyID),
                source: e.source.rawValue, sourceTitle: e.source.title, shutterCount: e.shutterCount.map { Int($0) },
                temperature: e.temperature, firmware: e.firmware, batteryPercent: e.batteryPercent,
                hotPixels: e.hotPixels, dustSpots: e.dustSpots, darkDustSpots: e.darkDustSpots, detail: e.detail,
                line: HealthLogModel.line(e), deletable: e.source != .hotPixelCheck && e.source != .dustCheck)
        }
        var older: OlderChoice?
        if let key, let choice = olderHistoryChoice(for: key, hotPixels: hot, dust: dust) {
            older = OlderChoice(bodies: choice.bodies.map { b in
                item(directory.groupKey(model: b.model, bodyID: b.id), directory.name(model: b.model, bodyID: b.id))
            }, owner: choice.owner)
        }
        let name = list.first { $0.key == key }?.name ?? "Camera"
        let summary = Self.summaryRows(HealthLog.summary(shown), overUSB: Self.connectsOverUSB(shown),
                                       cameraConnected: session?.camera != nil)
        EventSink.shared.send("state", part: partName, value: State(
            name: name, summary: summary, bodies: items, selectedKey: key, connectedKey: connectedKey(), rows: rowItems, olderHistory: older,
            message: message, readingPhoto: readingPhoto, canReadCamera: session?.camera != nil,
            folder: Self.folder.path))
    }
}
