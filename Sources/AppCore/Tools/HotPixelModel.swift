// Hot Pixel Check's state, ported from the Mac's
// Tools/HotPixels/HotPixelModel.swift. The session owns it, so a dark frame
// that arrives while another tool is showing still gets measured.

import Foundation
import ImageKit
import PTPKit
import ToolKit

@CoreActor
public final class HotPixelModel: CorePart, SideShotReceiver {
    public let partName = "hotPixels"

    enum Phase: Equatable {
        case idle
        case waitingForCamera
        case measuring(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var latest: HotPixelRecord?
    private(set) var comparison: HotPixelComparison?
    private(set) var history: [HotPixelRecord] = []
    private(set) var message: String?
    private(set) var litWarning = false
    var sensitivity: HotPixelFinder.Sensitivity {
        didSet { Defaults.standard.set(sensitivity.rawValue, forKey: "hotPixelSensitivity") }
    }

    weak var session: Session?
    private var rawWait: Task<Void, Never>?
    private var work: Task<Void, Never>?

    init(session: Session) {
        self.session = session
        let stored = Defaults.standard.object(forKey: "hotPixelSensitivity") as? Int
        sensitivity = stored.flatMap { HotPixelFinder.Sensitivity(rawValue: $0) } ?? .medium
        loadHistory()
        session.receivers[.darkFrame] = self
    }

    static let store = HotPixelHistoryStore.pentaxUtility
    static var historyFolder: URL { store.folder }

    // MARK: Taking a dark frame

    func takeDarkFrame() {
        guard let session else { return }
        message = nil
        litWarning = false
        if session.takeSideShot(.darkFrame, autofocus: false) {
            phase = .waitingForCamera
        }
        publish()
    }

    func cancelWaiting() {
        rawWait?.cancel()
        if phase == .waitingForCamera { phase = .idle }
        publish()
    }

    public func shotMissed() { if phase == .waitingForCamera { phase = .idle; publish() } }
    public func downloadFailed() { shotMissed() }

    /// A dark frame from the camera. With RAW+JPEG the RAW file is measured,
    /// since the camera's JPEG processing can hide or add bright pixels.
    public func arrived(_ url: URL) {
        if ImageFormats.isRaw(url) {
            rawWait?.cancel()
            measure(url, fromCamera: true)
            return
        }
        rawWait?.cancel()
        rawWait = Task { @CoreActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.measure(url, fromCamera: true)
        }
    }

    // MARK: Measuring

    func measure(_ url: URL, fromCamera: Bool = false) {
        work?.cancel()
        message = nil
        litWarning = false
        phase = .measuring(url.lastPathComponent)
        publish()
        let sensitivity = self.sensitivity
        work = Task { @CoreActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> HotPixelCheck.Outcome in
                HotPixelCheck.measure(url, sensitivity: sensitivity)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.finish(outcome, url: url)
        }
    }

    private func finish(_ outcome: HotPixelCheck.Outcome, url: URL) {
        defer { publish() }
        phase = .idle
        guard let scan = outcome.scan else {
            message = outcome.error ?? "Couldn't measure \(url.lastPathComponent)."
            return
        }
        let record = HotPixelCheck.record(scan: scan, facts: outcome.facts, photoName: url.lastPathComponent,
                                          sensitivity: sensitivity)
        session?.bodies.note(record.bodyID, model: record.model)
        latest = record
        if scan.looksLit {
            litWarning = true
            comparison = nil
            session?.record("Hot pixel check: \(url.lastPathComponent) looks lit, not saved")
            return
        }
        let directory = bodyDirectory
        if let previous = HotPixelCheck.previous(of: record, in: history,
                                                 sameBody: { HotPixelCheck.sameBody($0, $1, directory: directory) }) {
            comparison = HotPixelCheck.compare(record, with: previous)
        } else {
            comparison = nil
        }
        save(record)
        session?.record("Hot pixel check: \(record.summaryLine)")
    }

    func show(_ record: HotPixelRecord) {
        latest = record
        litWarning = false
        message = nil
        let directory = bodyDirectory
        if let index = history.firstIndex(of: record),
           let previous = HotPixelCheck.previous(of: record, in: Array(history[(index + 1)...]),
                                                 sameBody: { HotPixelCheck.sameBody($0, $1, directory: directory) }) {
            comparison = HotPixelCheck.compare(record, with: previous)
        } else {
            comparison = nil
        }
        publish()
    }

    private var bodyDirectory: BodyDirectory { session?.bodies.directory ?? BodyDirectory() }

    func cameraName(_ record: HotPixelRecord) -> String {
        session?.bodies.name(model: record.model, bodyID: record.bodyID) ?? HealthLog.displayName(record.model)
    }

    // MARK: History

    func delete(_ record: HotPixelRecord) {
        Self.store.delete(record)
        history.removeAll { $0 == record }
        if latest == record { latest = nil; comparison = nil }
        publish()
    }

    private func save(_ record: HotPixelRecord) {
        do {
            try Self.store.save(record)
            history.insert(record, at: 0)
        } catch {
            message = "Couldn't save this check: \(error.localizedDescription)"
        }
    }

    private func loadHistory() { history = Self.store.load() }

    nonisolated static func folderName(_ model: String) -> String { HotPixelCheck.folderName(model) }
    nonisolated static func stem(for date: Date) -> String { HotPixelCheck.stem(for: date) }

    /// All checks, for Camera Health Log.
    public var allRecords: [HotPixelRecord] { history }

    // MARK: Bridge

    struct RecordRow: Encodable {
        let id: String
        let date: Date
        let camera: String
        let summary: String
        let photoName: String
        let exposure: String?
        let iso: Int?
        let temperature: Int?
        let shutterCount: Int?
        let count: Int
        let truncated: Bool
        let width: Int
        let height: Int
    }

    struct Latest: Encodable {
        let record: RecordRow
        let pixels: [HotPixel]
        let sensitivity: String
        let threshold: Int
        let backgroundMean: Double
    }

    struct Comparison: Encodable {
        let previousDate: Date
        let new: [HotPixel]
        let still: [HotPixel]
        let gone: [HotPixel]
    }

    struct State: Encodable {
        let phase: String
        let measuringName: String?
        let latest: Latest?
        let comparison: Comparison?
        let history: [RecordRow]
        let message: String?
        let litWarning: Bool
        let sensitivity: Int
        let historyFolder: String
    }

    private func row(_ r: HotPixelRecord) -> RecordRow {
        RecordRow(id: r.id, date: r.date, camera: cameraName(r), summary: r.summaryLine, photoName: r.photoName,
                  exposure: r.exposure, iso: r.iso, temperature: r.temperature, shutterCount: r.shutterCount,
                  count: r.pixels.count, truncated: r.truncated, width: r.width, height: r.height)
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "takeDarkFrame": takeDarkFrame()
        case "cancel": cancelWaiting()
        case "measure": if let url = args.url("path") { measure(url) }
        case "setSensitivity":
            if let v = args.int("value"), let s = HotPixelFinder.Sensitivity(rawValue: v) { sensitivity = s; publish() }
        case "show": if let id = args.string("id"), let r = history.first(where: { $0.id == id }) { show(r) }
        case "delete": if let id = args.string("id"), let r = history.first(where: { $0.id == id }) { delete(r) }
        default: break
        }
    }

    public func publish() {
        var phaseName = "idle"
        var measuring: String?
        switch phase {
        case .idle: break
        case .waitingForCamera: phaseName = "waiting"
        case .measuring(let name): phaseName = "measuring"; measuring = name
        }
        let latestState = latest.map { Latest(record: row($0), pixels: $0.pixels, sensitivity: $0.sensitivity,
                                               threshold: $0.threshold, backgroundMean: $0.backgroundMean) }
        let comp = comparison.map { Comparison(previousDate: $0.previousDate, new: $0.new, still: $0.still, gone: $0.gone) }
        EventSink.shared.send("state", part: partName, value: State(
            phase: phaseName, measuringName: measuring, latest: latestState, comparison: comp,
            history: history.prefix(30).map(row), message: message, litWarning: litWarning,
            sensitivity: sensitivity.rawValue, historyFolder: Self.historyFolder.path))
    }
}
