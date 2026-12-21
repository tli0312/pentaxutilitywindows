import AppKit
import CoreGraphics
import Foundation
import ImageKit

/// Pixel Shift's state. CameraSession owns it and hands it every photo the
/// camera saves; it merges RAW files only while the tool is showing and
/// "Merge each new shot" is on.
@MainActor
final class PixelShiftModel: ObservableObject {
    @Published var settings: PixelShiftSettings {
        didSet {
            guard settings != oldValue else { return }
            save()
            if settings.exposure != oldValue.exposure { redrawPreview() }
        }
    }
    @Published var autoMerge: Bool {
        didSet { UserDefaults.standard.set(autoMerge, forKey: Self.autoMergeKey) }
    }
    @Published var showMotion = false {
        didSet { if showMotion != oldValue { redrawPreview() } }
    }
    @Published private(set) var preview: CGImage?
    @Published private(set) var lastSource: URL?
    @Published private(set) var lastOutput: URL?
    @Published private(set) var working: String?
    @Published private(set) var batchTotal = 0
    @Published private(set) var batchDone = 0
    @Published private(set) var batchMerged = 0
    @Published private(set) var message: String?
    /// What the last merge found, for the line under the picture.
    @Published private(set) var details: String?
    /// The settings the shown picture was saved with.
    @Published private(set) var savedWith: PixelShiftSettings?

    weak var session: CameraSession?
    /// True while Pixel Shift is on screen.
    var toolVisible = false

    private var small: PixelShiftResult?
    private var smallInfo: RawFileInfo?
    private var queue: [URL] = []
    private var work: Task<Void, Never>?
    private var redraw: Task<Void, Never>?
    /// File names (without extension) already merged from the camera.
    private var handledStems: [String] = []

    static let settingsKey = "pixelShiftSettings"
    static let autoMergeKey = "pixelShiftAutoMerge"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let stored = try? JSONDecoder().decode(PixelShiftSettings.self, from: data) {
            settings = stored
        } else {
            settings = PixelShiftSettings()
        }
        autoMerge = UserDefaults.standard.object(forKey: Self.autoMergeKey) as? Bool ?? true
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
    }

    var isBusy: Bool { working != nil || !queue.isEmpty }

    /// True when the shown picture was saved with other settings than the
    /// current ones, so Merge Again would change it.
    var settingsChanged: Bool {
        guard let savedWith else { return false }
        return savedWith != settings
    }

    // MARK: Photos from the camera

    /// A Pixel Shift shot arrives from the camera as one RAW file holding
    /// all four frames. JPEGs are the camera's own merge and are left alone.
    func photoArrived(_ url: URL) {
        guard toolVisible, autoMerge, ImageFormats.isRaw(url) else { return }
        let stem = (url.lastPathComponent as NSString).deletingPathExtension.lowercased()
        if handledStems.contains(stem) { return }
        handledStems.append(stem)
        if handledStems.count > 50 { handledStems.removeFirst(handledStems.count - 50) }
        enqueue([url], replace: false)
    }

    // MARK: Merging

    func merge(_ url: URL) {
        enqueue([url], replace: false)
    }

    func mergeAgain() {
        guard let lastSource else { return }
        enqueue([lastSource], replace: false)
    }

    /// Merges every Pixel Shift RAW file in a folder. Other RAW files are
    /// passed over.
    func mergeFolder(_ folder: URL) {
        let files = PixelShiftMerger.rawFiles(in: folder)
        guard !files.isEmpty else {
            message = "No RAW files found in \(folder.lastPathComponent)."
            return
        }
        message = nil
        batchTotal = files.count
        batchDone = 0
        batchMerged = 0
        enqueue(files, replace: true)
    }

    func cancelBatch() {
        queue.removeAll()
        batchTotal = 0
        batchDone = 0
        message = "Stopped. Pictures already merged are kept."
    }

    private func enqueue(_ urls: [URL], replace: Bool) {
        if replace { queue = urls } else { queue.append(contentsOf: urls) }
        if working == nil { next() }
    }

    private func next() {
        guard !queue.isEmpty else {
            working = nil
            if batchTotal > 0 && batchDone >= batchTotal {
                let skipped = batchTotal - batchMerged
                message = "Merged \(batchMerged) Pixel Shift file\(batchMerged == 1 ? "" : "s") into the Pixel Shift folder."
                    + (skipped > 0 ? " \(skipped) other file\(skipped == 1 ? " wasn't a Pixel Shift file or couldn't be read" : "s weren't Pixel Shift files or couldn't be read")." : "")
                batchTotal = 0
            }
            return
        }
        let url = queue.removeFirst()
        working = url.lastPathComponent
        let settings = self.settings
        let inBatch = batchTotal > 0
        work = Task { @MainActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> PixelShiftOutcome in
                PixelShiftMerger.merge(url, settings: settings)
            }.value
            guard let self else { return }
            self.finished(outcome, source: url, settings: settings, inBatch: inBatch)
            self.next()
        }
    }

    private func finished(_ outcome: PixelShiftOutcome, source: URL, settings used: PixelShiftSettings, inBatch: Bool) {
        if batchTotal > 0 { batchDone += 1 }
        if let error = outcome.error {
            // In a folder, other RAW files are expected; only count them.
            if !(inBatch && outcome.notPixelShift) {
                message = error
                session?.record("Pixel Shift: \(error)")
            }
        }
        guard let small = outcome.small, let info = outcome.info else { return }
        if outcome.output != nil { batchMerged += inBatch ? 1 : 0 }
        if !inBatch && outcome.error == nil { message = nil }
        self.small = small
        smallInfo = info
        lastSource = source
        lastOutput = outcome.output
        preview = outcome.preview
        savedWith = used
        details = Self.describe(outcome, info: info, motion: used.motion)
        if let output = outcome.output {
            session?.record("Pixel Shift merged: \(output.lastPathComponent)")
        }
        if used.exposure != settings.exposure || showMotion { redrawPreview() }
    }

    nonisolated static func describe(_ outcome: PixelShiftOutcome, info: RawFileInfo, motion: MotionCorrection) -> String {
        var parts: [String] = []
        if !info.camera.isEmpty { parts.append(info.camera) }
        parts.append("\(info.width) × \(info.height)")
        parts.append(outcome.offsetsFound ? "frame order found in the picture" : "frame order not clear, camera default used")
        if motion == .off {
            parts.append("motion correction off")
        } else if outcome.motionShare < 0.0005 {
            parts.append("no movement found")
        } else {
            parts.append(String(format: "%.1f%% filled from one frame for movement", outcome.motionShare * 100))
        }
        parts.append(String(format: "%.0f s", outcome.seconds))
        return parts.joined(separator: " · ")
    }

    /// Redraws the preview after the exposure or the motion overlay changes.
    /// The saved TIFF is only rewritten by Merge Again.
    private func redrawPreview() {
        guard let small, let info = smallInfo else { return }
        let exposure = settings.exposure
        let overlay = showMotion
        redraw?.cancel()
        redraw = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled else { return }
            let image = await Task.detached(priority: .userInitiated) { () -> SendableBox<CGImage?> in
                SendableBox(PixelShiftMerger.preview(small, info: info, exposure: exposure, showMotion: overlay))
            }.value
            guard let self, !Task.isCancelled else { return }
            self.preview = image.value
        }
    }

    func revealOutput() {
        if let lastOutput { NSWorkspace.shared.activateFileViewerSelecting([lastOutput]) }
    }
}
