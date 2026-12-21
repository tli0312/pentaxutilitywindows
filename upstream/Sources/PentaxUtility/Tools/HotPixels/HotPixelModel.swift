import Foundation
import ImageKit
import PTPKit
import ToolKit

/// Hot Pixel Check's state. CameraSession owns it, so a dark frame that
/// arrives while another tool is showing still gets measured.
@MainActor
final class HotPixelModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case waitingForCamera
        case measuring(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var latest: HotPixelRecord?
    @Published private(set) var comparison: HotPixelComparison?
    @Published private(set) var history: [HotPixelRecord] = []
    @Published private(set) var message: String?
    @Published private(set) var litWarning = false
    @Published var sensitivity: HotPixelFinder.Sensitivity {
        didSet { UserDefaults.standard.set(sensitivity.rawValue, forKey: "hotPixelSensitivity") }
    }

    weak var session: CameraSession?
    private var rawWait: Task<Void, Never>?
    private var work: Task<Void, Never>?

    init() {
        let stored = UserDefaults.standard.object(forKey: "hotPixelSensitivity") as? Int
        sensitivity = stored.flatMap { HotPixelFinder.Sensitivity(rawValue: $0) } ?? .medium
        loadHistory()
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
    }

    func cancelWaiting() {
        rawWait?.cancel()
        if phase == .waitingForCamera { phase = .idle }
    }

    /// A dark frame from the camera. With RAW+JPEG the RAW file is measured,
    /// since the camera's JPEG processing can hide or add bright pixels.
    func arrived(_ url: URL) {
        if ImageFormats.isRaw(url) {
            rawWait?.cancel()
            measure(url, fromCamera: true)
            return
        }
        rawWait?.cancel()
        rawWait = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.measure(url, fromCamera: true)
        }
    }

    // MARK: Measuring

    /// Measures a dark frame from the camera, or one you drop or choose.
    func measure(_ url: URL, fromCamera: Bool = false) {
        work?.cancel()
        message = nil
        litWarning = false
        phase = .measuring(url.lastPathComponent)
        let sensitivity = self.sensitivity
        work = Task { @MainActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> HotPixelCheck.Outcome in
                HotPixelCheck.measure(url, sensitivity: sensitivity)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.finish(outcome, url: url)
        }
    }

    private func finish(_ outcome: HotPixelCheck.Outcome, url: URL) {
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
            // A lit photo would fill the history with false spots.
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

    /// Shows a saved check again, compared with the one before it.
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
    }

    /// Which bodies are the same, for matching a check with the one before it.
    private var bodyDirectory: BodyDirectory {
        session?.bodies.directory ?? BodyDirectory()
    }

    /// The name to show for a check's camera.
    func cameraName(_ record: HotPixelRecord) -> String {
        session?.bodies.name(model: record.model, bodyID: record.bodyID) ?? HealthLog.displayName(record.model)
    }

    // MARK: History

    func delete(_ record: HotPixelRecord) {
        Self.store.delete(record)
        history.removeAll { $0 == record }
        if latest == record { latest = nil; comparison = nil }
    }

    private func save(_ record: HotPixelRecord) {
        do {
            try Self.store.save(record)
            history.insert(record, at: 0)
        } catch {
            message = "Couldn't save this check: \(error.localizedDescription)"
        }
    }

    private func loadHistory() {
        history = Self.store.load()
    }

    // Other tools name their saved files the same way.
    nonisolated static func folderName(_ model: String) -> String { HotPixelCheck.folderName(model) }
    nonisolated static func stem(for date: Date) -> String { HotPixelCheck.stem(for: date) }
}
