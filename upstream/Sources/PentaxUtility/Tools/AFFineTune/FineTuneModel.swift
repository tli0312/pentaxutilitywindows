import CoreGraphics
import Foundation
import ImageKit
import PTPKit
import ToolKit

/// One test shot and how sharp it measured.
struct FineTuneShot: Identifiable, Sendable {
    let id = UUID()
    let value: Int
    let url: URL
    var score: Double?
}

/// AF Fine-Tune Helper's series. CameraSession owns it, so shots that arrive
/// while another tool is showing still count.
@MainActor
final class FineTuneModel: ObservableObject {
    enum Preset: String, CaseIterable, Identifiable {
        case wide, medium, fine

        var id: String { rawValue }
        var values: [Int] {
            switch self {
            case .wide: return [-8, -4, 0, 4, 8]
            case .medium: return [-6, -3, 0, 3, 6]
            case .fine: return [-2, -1, 0, 1, 2]
            }
        }
        var title: String {
            values.map { FineTuneModel.label($0) }.joined(separator: " ")
        }
    }

    enum Phase: Equatable {
        /// No series yet.
        case idle
        /// Waiting for you to set this value on the camera and press Shoot.
        case ready(Int)
        /// Taking the shots for this value.
        case shooting(Int)
        /// Every value has its shots.
        case finished
    }

    /// The camera's AF Fine Adjustment goes from −10 to +10.
    nonisolated static let range = -10...10
    /// The share of the photo's longer edge that is measured.
    nonisolated static let patchFraction: CGFloat = 0.1

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var values: [Int] = Preset.wide.values
    @Published private(set) var shots: [FineTuneShot] = []
    @Published private(set) var lastPreview: CGImage?
    @Published private(set) var message: String?
    @Published private(set) var measuring = 0
    @Published private(set) var measurePoint = CGPoint(x: 0.5, y: 0.5)
    @Published var preset: Preset = .wide
    @Published var shotsPerValue: Int {
        didSet { UserDefaults.standard.set(shotsPerValue, forKey: "fineTuneShotsPerValue") }
    }
    /// Turn the focus away before each shot, so the camera focuses from
    /// scratch every time, as it does in real use.
    @Published var defocusFirst: Bool {
        didSet { UserDefaults.standard.set(defocusFirst, forKey: "fineTuneDefocusFirst") }
    }

    weak var session: CameraSession?
    private var inFlight = false
    private var shotCounter = 0
    private var lastAcceptedBase: String?
    private var timeout: Task<Void, Never>?
    private var rawWait: Task<Void, Never>?
    private var pendingAfterNextShot: Task<Void, Never>?
    /// The saved run for this series, once it has been saved, so measuring
    /// again at another point replaces it rather than adding a second.
    private var savedRun: (stem: String, date: Date)?
    /// Save the series as soon as every shot has its score.
    private var saveWhenMeasured = false

    init() {
        let stored = UserDefaults.standard.object(forKey: "fineTuneShotsPerValue") as? Int
        shotsPerValue = min(5, max(1, stored ?? 3))
        defocusFirst = UserDefaults.standard.object(forKey: "fineTuneDefocusFirst") as? Bool ?? true
    }

    nonisolated static func label(_ value: Int) -> String {
        value > 0 ? "+\(value)" : value < 0 ? "−\(-value)" : "0"
    }

    // MARK: The series

    func start(_ newValues: [Int]? = nil) {
        stopShooting()
        let list = (newValues ?? preset.values).filter { Self.range.contains($0) }
        values = Array(Set(list)).sorted()
        shots = []
        lastPreview = nil
        message = nil
        lastAcceptedBase = nil
        shotCounter = 0
        savedRun = nil
        saveWhenMeasured = false
        session?.clearSideShotFiles(.fineTune)
        if let first = values.first {
            phase = .ready(first)
            session?.record("AF fine-tune series: \(values.map { FineTuneModel.label($0) }.joined(separator: " ")), \(shotsPerValue) shots each")
        } else {
            phase = .idle
        }
    }

    /// A second series around the best value, one step apart.
    func refine() {
        guard let best = best?.value else { return }
        start(Array((best - 2)...(best + 2)))
    }

    /// Takes the shots for the value the camera is set to now.
    func shoot() {
        guard case .ready(let value) = phase else { return }
        message = nil
        phase = .shooting(value)
        takeNext()
    }

    /// Stops after the shot that is on its way, if any.
    func stopShooting() {
        timeout?.cancel()
        rawWait?.cancel()
        pendingAfterNextShot?.cancel()
        inFlight = false
        if case .shooting(let value) = phase { phase = .ready(value) }
    }

    /// Ends the series early and shows the result of the shots so far.
    func finishNow() {
        stopShooting()
        phase = shots.isEmpty ? .idle : .finished
        if phase == .finished { saveRunWhenMeasured() }
    }

    func reset() {
        stopShooting()
        phase = .idle
        shots = []
        lastPreview = nil
        message = nil
        savedRun = nil
        saveWhenMeasured = false
        session?.clearSideShotFiles(.fineTune)
    }

    private func count(for value: Int) -> Int {
        shots.filter { $0.value == value }.count
    }

    private func takeNext() {
        guard case .shooting(let value) = phase, let session else { return }
        guard count(for: value) < shotsPerValue else {
            advance(after: value)
            return
        }
        var offset = 0
        if defocusFirst {
            // Alternate near and far, so a lens that always lands short or
            // long from one side doesn't skew the result.
            offset = shotCounter % 2 == 0 ? -5 : 5
        }
        shotCounter += 1
        guard session.takeSideShot(.fineTune, autofocus: true, focusOffFirst: offset, clearFirst: false) else {
            phase = .ready(value)
            return
        }
        inFlight = true
        timeout?.cancel()
        timeout = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, !Task.isCancelled, self.inFlight else { return }
            self.inFlight = false
            self.message = "No photo arrived within a minute. Check that the lens is set to AF, the camera can focus on the target, and the memory card has room. Then press Shoot to carry on."
            if case .shooting(let v) = self.phase { self.phase = .ready(v) }
        }
    }

    private func advance(after value: Int) {
        if let index = values.firstIndex(of: value), index + 1 < values.count {
            phase = .ready(values[index + 1])
        } else {
            phase = .finished
            if let best {
                session?.record("AF fine-tune result: sharpest at \(Self.label(best.value))")
            }
            saveRunWhenMeasured()
        }
    }

    /// The camera's photo couldn't be downloaded. Stops waiting for it, so
    /// the same value can be shot again once the stuck photo is discarded.
    func downloadFailed() {
        guard inFlight else { return }
        inFlight = false
        timeout?.cancel()
        rawWait?.cancel()
        message = "The test shot couldn't be downloaded from the camera. Press Discard Stuck Photo, then Shoot to take it again."
        if case .shooting(let value) = phase { phase = .ready(value) }
    }

    // MARK: Arriving shots

    /// A test shot from the camera. With RAW+JPEG the JPEG is measured, since
    /// it opens faster and both come from the same exposure.
    func arrived(_ url: URL) {
        let base = (url.lastPathComponent as NSString).deletingPathExtension.uppercased()
        guard base != lastAcceptedBase else { return }
        guard inFlight else { return }
        if ImageFormats.isRaw(url) {
            rawWait?.cancel()
            rawWait = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                self?.accept(url, base: base)
            }
        } else {
            rawWait?.cancel()
            accept(url, base: base)
        }
    }

    private func accept(_ url: URL, base: String) {
        guard inFlight, case .shooting(let value) = phase else { return }
        inFlight = false
        timeout?.cancel()
        lastAcceptedBase = base
        let shot = FineTuneShot(value: value, url: url, score: nil)
        shots.append(shot)
        measure(shot, preview: true)
        pendingAfterNextShot = Task { @MainActor [weak self] in
            // A moment for the camera to settle before the next shot.
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            self?.takeNext()
        }
    }

    // MARK: Measuring

    private struct Measured: @unchecked Sendable {
        var score: Double?
        var preview: CGImage?
    }

    private func measure(_ shot: FineTuneShot, preview: Bool) {
        let point = measurePoint
        measuring += 1
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Measured in
                FineTuneModel.measureFile(shot.url, at: point, preview: preview)
            }.value
            guard let self else { return }
            self.measuring -= 1
            if let index = self.shots.firstIndex(where: { $0.id == shot.id }) {
                self.shots[index].score = result.score
            }
            if self.measuring == 0, self.saveWhenMeasured { self.saveRun() }
            if let image = result.preview { self.lastPreview = image }
            if result.score == nil {
                self.message = "Couldn't measure \(shot.url.lastPathComponent)."
            }
        }
    }

    nonisolated private static func measureFile(_ url: URL, at point: CGPoint, preview: Bool) -> Measured {
        var result = Measured(score: nil, preview: nil)
        if let image = PhotoPixels.image(url) {
            let patch = PhotoPixels.patch(around: point, in: image.extent, fraction: patchFraction)
            if let pixels = PhotoPixels.render(image, crop: patch) {
                result.score = Sharpness.score(luma: pixels.luma, width: pixels.width, height: pixels.height)
            }
        }
        if preview { result.preview = PhotoPixels.preview(url, maxPixelSize: 1400) }
        return result
    }

    /// Moves the measured patch and measures every shot again there.
    func setMeasurePoint(_ point: CGPoint) {
        measurePoint = CGPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
        for index in shots.indices { shots[index].score = nil }
        for shot in shots { measure(shot, preview: false) }
        // A finished series is saved again with the new scores.
        if phase == .finished, !shots.isEmpty { saveWhenMeasured = true }
    }

    // MARK: Saving for reports

    /// Saves the series once every shot has its score, so other apps on the
    /// engine (such as PentaxAI) can report on it.
    private func saveRunWhenMeasured() {
        saveWhenMeasured = true
        if measuring == 0 { saveRun() }
    }

    private func saveRun() {
        saveWhenMeasured = false
        guard let first = shots.first else { return }
        let measured = scores
        guard !measured.isEmpty else { return }
        let run = savedRun ?? (stem: TestRunStore.stem(), date: Date())
        savedRun = run
        let settings = measured.keys.sorted().map { FineTuneRun.Setting(value: $0, scores: measured[$0] ?? []) }
        let perValue = shotsPerValue
        let defocus = defocusFirst
        let point = measurePoint
        let url = first.url
        Task { @MainActor [weak self] in
            let facts = await Task.detached(priority: .utility) { PhotoPixels.facts(url) }.value
            let saved = FineTuneRun(fileStem: run.stem, date: run.date, gear: RunGear(facts), settings: settings,
                                    shotsPerValue: perValue, defocusFirst: defocus,
                                    measureX: Double(point.x), measureY: Double(point.y))
            do {
                try TestRunStore.pentaxUtility.save(saved)
                self?.session?.record("AF fine-tune: series saved for reports")
            } catch {
                self?.session?.record("AF fine-tune: couldn't save the series: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Results

    /// Scores per value, with each value's shots in the order taken.
    var scores: [Int: [Double]] {
        var out: [Int: [Double]] = [:]
        for shot in shots {
            if let score = shot.score { out[shot.value, default: []].append(score) }
        }
        return out
    }

    var best: (value: Int, peak: Double)? {
        Sharpness.best(scores)
    }

    /// The highest single score, for showing scores as a share of it.
    var topScore: Double {
        shots.compactMap(\.score).max() ?? 0
    }

    /// True when the sharpest value is at either end of the series, so the
    /// real best may lie beyond it.
    var bestIsAtEdge: Bool {
        guard let best, values.count > 1 else { return false }
        return best.value == values.first || best.value == values.last
    }
}
