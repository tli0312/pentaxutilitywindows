import CoreGraphics
import Foundation
import ImageKit
import PTPKit
import ToolKit

/// RAW photos are measured in linear light, with Apple's tone curve, local
/// tone map and lens corrections off.
private let dustCheckRendering = RawRendering.linear

/// One saved dust check. Kept on this Mac only, without the camera's serial
/// number; the body ID is a salted hash of it.
struct DustCheckRecord: Codable, Identifiable, Sendable, Equatable {
    var id: String { fileStem }
    var fileStem: String
    var date: Date
    var model: String
    var photoName: String
    var width: Int
    var height: Int
    var aperture: String?
    var fNumber: Double?
    var exposure: String?
    var iso: Int?
    /// Added in 0.9.0, so older checks don't have it.
    var shutterCount: Int?
    var temperature: Int?
    var sensitivity: String
    var threshold: Double
    var brightness: Double
    var truncated: Bool
    var spots: [DustSpot]
    /// How a RAW photo was rendered for measuring: "linear" from 0.9.5. Missing
    /// on older checks and on JPEG checks.
    var rendering: String? = nil
    /// Which body, from 0.9.6. nil on older checks and photos without a serial.
    var bodyID: String? = nil
    /// "light" from 0.9.7: spot depths are a share of the light. Missing on
    /// older checks, whose depths were measured on sRGB-encoded values.
    var depthScale: String? = nil

    var verdict: DustVerdict { DustVerdict(spots) }

    /// How the photo was measured. Only checks measured the same way are
    /// compared: RAW checks from before 0.9.5 went through Apple's tone curve,
    /// and checks from before 0.9.7 measured depths on sRGB-encoded values,
    /// so their spot depths differ from later ones.
    var measurement: String {
        let base = rendering
            ?? (ImageFormats.isRaw(URL(fileURLWithPath: photoName)) ? RawRendering.camera.rawValue : "file")
        if let depthScale { return base + "/" + depthScale }
        return base
    }

    /// A RAW check measured the way builds before 0.9.5 did.
    var measuredBeforeLinear: Bool {
        rendering == nil && ImageFormats.isRaw(URL(fileURLWithPath: photoName))
    }

    /// A check whose spot depths were measured on sRGB-encoded values, as
    /// builds before 0.9.7 did.
    var measuredBeforeLinearDepths: Bool { depthScale == nil }

    func count(_ grade: DustGrade) -> Int { spots.filter { $0.grade == grade }.count }

    var summaryLine: String {
        var parts = ["\(spots.count)\(truncated ? "+" : "") spots"]
        let dark = count(.dark), noticeable = count(.noticeable)
        if dark > 0 || noticeable > 0 { parts.append("\(dark) dark, \(noticeable) noticeable") }
        if let aperture { parts.append(aperture) }
        return parts.joined(separator: " · ")
    }
}

/// How the latest check compares with the one before it.
struct DustComparison: Sendable, Equatable {
    var previousDate: Date
    var previousAperture: String?
    var new: [DustSpot]
    var still: [DustSpot]
    var gone: [DustSpot]
}

/// Sensor Dust Check's state. CameraSession owns it, so a test shot that
/// arrives while another tool is showing still gets measured.
@MainActor
final class DustCheckModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case waitingForCamera
        case measuring(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var latest: DustCheckRecord?
    @Published private(set) var comparison: DustComparison?
    @Published private(set) var history: [DustCheckRecord] = []
    @Published private(set) var message: String?
    /// Why the latest photo wasn't fair enough to keep, or what to keep in mind.
    @Published private(set) var warnings: [String] = []
    /// False when the latest result was shown but not kept in the history.
    @Published private(set) var latestSaved = true
    /// The latest photo with the contrast raised, so dust stands out.
    @Published private(set) var enhanced: CGImage?
    @Published var sensitivity: DustFinder.Sensitivity {
        didSet { UserDefaults.standard.set(sensitivity.rawValue, forKey: "dustSensitivity") }
    }

    weak var session: CameraSession?
    private var rawWait: Task<Void, Never>?
    private var work: Task<Void, Never>?

    init() {
        let stored = UserDefaults.standard.object(forKey: "dustSensitivity") as? Int
        sensitivity = stored.flatMap { DustFinder.Sensitivity(rawValue: $0) } ?? .medium
        loadHistory()
    }

    static let historyFolder: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("PentaxUtility/DustChecks", isDirectory: true)
    }()

    // MARK: Taking a test shot

    func takeTestShot() {
        guard let session else { return }
        message = nil
        warnings = []
        if session.takeSideShot(.dustCheck, autofocus: false) {
            phase = .waitingForCamera
        }
    }

    func cancelWaiting() {
        rawWait?.cancel()
        if phase == .waitingForCamera { phase = .idle }
    }

    /// A test shot from the camera. With RAW+JPEG the RAW file is measured,
    /// since the camera's JPEG processing can smooth faint spots away.
    func arrived(_ url: URL) {
        if ImageFormats.isRaw(url) {
            rawWait?.cancel()
            measure(url)
            return
        }
        rawWait?.cancel()
        rawWait = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.measure(url)
        }
    }

    // MARK: Measuring

    /// Measures a test shot from the camera, or one you drop or choose.
    func measure(_ url: URL) {
        work?.cancel()
        message = nil
        warnings = []
        phase = .measuring(url.lastPathComponent)
        let sensitivity = self.sensitivity
        work = Task { @MainActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> MeasureOutcome in
                DustCheckModel.measureFile(url, sensitivity: sensitivity)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.finish(outcome, url: url)
        }
    }

    private struct MeasureOutcome: Sendable {
        var scan: DustScan?
        var facts: PhotoFacts
        var error: String?
    }

    nonisolated private static func measureFile(_ url: URL, sensitivity: DustFinder.Sensitivity) -> MeasureOutcome {
        let facts = PhotoPixels.facts(url)
        guard let image = PhotoPixels.image(url, rendering: dustCheckRendering) else {
            return MeasureOutcome(scan: nil, facts: facts, error: "Couldn't open \(url.lastPathComponent) as a photo.")
        }
        guard let pixels = PhotoPixels.render(image) else {
            return MeasureOutcome(scan: nil, facts: facts, error: "Couldn't read the pixels of \(url.lastPathComponent).")
        }
        let scan = DustFinder.scan(rgba: pixels.rgba, width: pixels.width, height: pixels.height, sensitivity: sensitivity)
        return MeasureOutcome(scan: scan, facts: facts, error: nil)
    }

    private func finish(_ outcome: MeasureOutcome, url: URL) {
        phase = .idle
        guard let scan = outcome.scan else {
            message = outcome.error ?? "Couldn't measure \(url.lastPathComponent)."
            return
        }
        let model = outcome.facts.model?.isEmpty == false ? outcome.facts.model! : "Unknown camera"
        let date = Date()
        let record = DustCheckRecord(fileStem: HotPixelModel.stem(for: date), date: date, model: model,
                                     photoName: url.lastPathComponent, width: scan.width, height: scan.height,
                                     aperture: outcome.facts.apertureLabel, fNumber: outcome.facts.fNumber,
                                     exposure: outcome.facts.exposure, iso: outcome.facts.iso,
                                     shutterCount: outcome.facts.shutterCount, temperature: outcome.facts.temperature,
                                     sensitivity: sensitivity.title, threshold: scan.threshold,
                                     brightness: scan.brightness, truncated: scan.truncated, spots: scan.spots,
                                     rendering: ImageFormats.isRaw(url) ? dustCheckRendering.rawValue : nil,
                                     bodyID: outcome.facts.bodyID,
                                     depthScale: DustFinder.depthScale)
        session?.bodies.note(record.bodyID, model: model)
        latest = record
        enhanced = DustCheckModel.grayImage(scan.enhanced, width: scan.enhancedWidth, height: scan.enhancedHeight)
        warnings = DustCheckModel.warnings(for: scan, fNumber: outcome.facts.fNumber)

        if !scan.usable {
            // An unfair photo would fill the history with false spots.
            latestSaved = false
            comparison = nil
            session?.record("Dust check: \(url.lastPathComponent) isn't plain enough, not saved")
            return
        }
        latestSaved = true
        comparison = compare(record, from: history)
        save(record)
        session?.record("Dust check: \(record.summaryLine)")
    }

    nonisolated static func warnings(for scan: DustScan, fNumber: Double?) -> [String] {
        var list: [String] = []
        if scan.looksTooDark {
            list.append("The photo is too dark to show dust well. Add exposure (+1 EV) so the sky or wall is bright but not white.")
        }
        if scan.looksClipped {
            list.append("The photo is nearly white, so dust shadows are lost. Take exposure down a stop.")
        }
        if scan.looksBusy {
            list.append("The photo isn't plain enough: it has detail, shadows or clouds. Use a clear sky or a plain wall, and blur it more with the focus ring.")
        }
        if let fNumber, fNumber > 0, fNumber < 11 {
            let label = fNumber >= 10 ? String(format: "f/%.0f", fNumber) : String(format: "f/%g", (fNumber * 10).rounded() / 10)
            list.append("This was shot at \(label). Dust shows best at f/16 to f/22, so smaller spots may be missed, and the count won't match checks at f/16.")
        }
        if scan.truncated {
            list.append("The count stopped at \(DustFinder.maximumCount). Try Low sensitivity, or check the photo is of a plain subject.")
        }
        return list
    }

    private func compare(_ record: DustCheckRecord, from list: [DustCheckRecord]) -> DustComparison? {
        guard let previous = list.first(where: {
            $0.id != record.id && $0.date < record.date && isComparable($0, record)
                && $0.measurement == record.measurement
        }) else { return nil }
        let tolerance = DustFinder.tolerance(width: record.width, height: record.height)
        let result = DustFinder.compare(record.spots, with: previous.spots, tolerance: tolerance)
        return DustComparison(previousDate: previous.date, previousAperture: previous.aperture,
                              new: result.new, still: result.still, gone: result.gone)
    }

    /// Same body (by body ID, and older checks by the body their model's
    /// older history goes with) and same picture size.
    private func isComparable(_ a: DustCheckRecord, _ b: DustCheckRecord) -> Bool {
        let directory = session?.bodies.directory ?? BodyDirectory()
        return directory.groupKey(model: a.model, bodyID: a.bodyID) == directory.groupKey(model: b.model, bodyID: b.bodyID)
            && a.width == b.width && a.height == b.height
    }

    /// The name to show for a check's camera.
    func cameraName(_ record: DustCheckRecord) -> String {
        session?.bodies.name(model: record.model, bodyID: record.bodyID) ?? HealthLog.displayName(record.model)
    }

    /// True when `record` has no earlier check to compare with only because
    /// the earlier ones were measured differently (before 0.9.5 or 0.9.7).
    func onlyEarlierChecksMeasuredDifferently(_ record: DustCheckRecord) -> Bool {
        guard comparison == nil, latest == record else { return false }
        return history.contains {
            $0.id != record.id && $0.date < record.date && isComparable($0, record)
                && $0.measurement != record.measurement
        }
    }

    /// Shows a saved check again, compared with the one before it.
    func show(_ record: DustCheckRecord) {
        latest = record
        latestSaved = true
        enhanced = nil
        warnings = []
        message = nil
        comparison = compare(record, from: history)
    }

    /// The newest saved check for each camera model, for other tools.
    var latestByModel: [String: DustCheckRecord] {
        var out: [String: DustCheckRecord] = [:]
        for record in history where out[record.model] == nil { out[record.model] = record }
        return out
    }

    // MARK: History

    func delete(_ record: DustCheckRecord) {
        try? FileManager.default.removeItem(at: url(for: record))
        history.removeAll { $0 == record }
        if latest == record { latest = nil; comparison = nil; enhanced = nil }
    }

    private func save(_ record: DustCheckRecord) {
        let target = url(for: record)
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(record).write(to: target, options: .atomic)
            history.insert(record, at: 0)
        } catch {
            message = "Couldn't save this check: \(error.localizedDescription)"
        }
    }

    private func loadHistory() {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var records: [DustCheckRecord] = []
        let folders = (try? fm.contentsOfDirectory(at: Self.historyFolder, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "json" {
                if let data = try? Data(contentsOf: file), let record = try? decoder.decode(DustCheckRecord.self, from: data) {
                    records.append(record)
                }
            }
        }
        history = records.sorted { $0.date > $1.date }
    }

    private func url(for record: DustCheckRecord) -> URL {
        Self.historyFolder
            .appendingPathComponent(HotPixelModel.folderName(record.model), isDirectory: true)
            .appendingPathComponent(record.fileStem + ".json")
    }

    // MARK: Picture

    nonisolated static func grayImage(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, bytes.count >= width * height else { return nil }
        let data = Data(bytes.prefix(width * height))
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
