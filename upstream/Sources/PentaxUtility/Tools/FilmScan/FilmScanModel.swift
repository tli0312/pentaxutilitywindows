import AppKit
import CoreGraphics
import Foundation
import ImageKit

/// Film Scanning's state. CameraSession owns it and hands it every photo the
/// camera saves; it converts them only while the tool is showing and
/// "Convert each new shot" is on.
@MainActor
final class FilmScanModel: ObservableObject {
    /// The roll's settings, kept between launches.
    @Published var recipe: FilmRecipe {
        didSet {
            guard recipe != oldValue else { return }
            save()
            // A turn is handled by reading the shot again, not by a redraw.
            if recipe.kind != oldValue.kind || recipe.base != oldValue.base
                || recipe.lockedLevels != oldValue.lockedLevels || recipe.adjustments != oldValue.adjustments {
                redrawPreview()
            }
        }
    }
    @Published var autoConvert: Bool {
        didSet { UserDefaults.standard.set(autoConvert, forKey: Self.autoConvertKey) }
    }
    /// The last converted shot, as a positive.
    @Published private(set) var preview: CGImage?
    /// The live view frame, as a positive.
    @Published private(set) var livePreview: CGImage?
    @Published private(set) var lastSource: URL?
    @Published private(set) var lastOutput: URL?
    /// The film base in use for the last shot, picked or found.
    @Published private(set) var shownBase: RGBValue?
    @Published private(set) var working: String?
    @Published private(set) var waitingForRaw = false
    @Published private(set) var batchTotal = 0
    @Published private(set) var batchDone = 0
    @Published private(set) var message: String?
    @Published var pickingBase = false

    weak var session: CameraSession?
    /// True while Film Scanning is on screen.
    var toolVisible = false

    private var small: LinearImage?
    private var autoBase: RGBValue?
    private var shownLevels: NegativeLevels?
    private var queue: [URL] = []
    private var rawWait: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var redraw: Task<Void, Never>?
    private var liveBusy = false
    private var liveLevels: NegativeLevels?
    /// File names (without extension) already converted from the camera, so
    /// the JPEG of a RAW+JPEG pair isn't converted as well.
    private var handledStems: [String] = []

    static let recipeKey = "filmScanRecipe"
    static let autoConvertKey = "filmScanAutoConvert"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.recipeKey),
           let stored = try? JSONDecoder().decode(FilmRecipe.self, from: data) {
            recipe = stored
        } else {
            recipe = FilmRecipe()
        }
        autoConvert = UserDefaults.standard.object(forKey: Self.autoConvertKey) as? Bool ?? true
    }

    private func save() {
        if let data = try? JSONEncoder().encode(recipe) {
            UserDefaults.standard.set(data, forKey: Self.recipeKey)
        }
    }

    // MARK: Roll settings

    var baseIsPicked: Bool { recipe.base != nil }
    var colourIsLocked: Bool { recipe.lockedLevels != nil }
    var isBusy: Bool { working != nil || !queue.isEmpty }

    /// Forgets the picked base and locked colour, for a new roll.
    func newRoll() {
        recipe.base = nil
        recipe.lockedLevels = nil
        recipe.adjustments = NegativeAdjustments()
        handledStems.removeAll()
        message = "New roll: the base and colour will be found in each frame until you pick or lock them."
    }

    func resetAdjustments() {
        recipe.adjustments = NegativeAdjustments()
    }

    func lockColour() {
        guard let levels = shownLevels else { return }
        recipe.lockedLevels = levels
    }

    func unlockColour() {
        recipe.lockedLevels = nil
    }

    func forgetBase() {
        recipe.base = nil
        recipe.lockedLevels = nil
    }

    func rotate() {
        recipe.rotation = (recipe.rotation + 1) % 4
        reconvertForTurn()
    }

    func toggleMirror() {
        recipe.mirror.toggle()
        reconvertForTurn()
    }

    /// Turning changes the pixels themselves, so the last shot is read again.
    private func reconvertForTurn() {
        if let lastSource, working == nil, queue.isEmpty {
            enqueue([lastSource], replace: false)
        }
    }

    /// Picks the film base from a point on the last shot, given from 0 to 1
    /// across and down. Click where only the clear film edge shows.
    func pickBase(atX x: CGFloat, y: CGFloat) {
        pickingBase = false
        guard let small else { return }
        let px = min(small.width - 1, max(0, Int(x * CGFloat(small.width))))
        let py = min(small.height - 1, max(0, Int(y * CGFloat(small.height))))
        guard let base = NegativeConverter.sampleBase(small.rgb, stride: 3, width: small.width, height: small.height,
                                                     x: px, y: py, radius: 4) else { return }
        let brightest = max(base.r, base.g, base.b)
        if let auto = autoBase, brightest < max(auto.r, auto.g, auto.b) * 0.5 {
            message = "That spot is much darker than the clearest part of the frame. Pick the bare film edge between frames or beside the sprocket holes."
        } else {
            message = nil
        }
        // Locked colour was worked out from the old base.
        recipe.lockedLevels = nil
        recipe.base = base
    }

    // MARK: Photos from the camera

    func photoArrived(_ url: URL) {
        guard toolVisible, autoConvert else { return }
        let stem = Self.stem(url)
        if handledStems.contains(stem) { return }
        if ImageFormats.isRaw(url) {
            rawWait?.cancel()
            waitingForRaw = false
            remember(stem)
            enqueue([url], replace: false)
            return
        }
        // A JPEG may be followed by its RAW file; wait a little for it.
        rawWait?.cancel()
        waitingForRaw = true
        rawWait = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.waitingForRaw = false
            if self.handledStems.contains(stem) { return }
            self.remember(stem)
            self.enqueue([url], replace: false)
        }
    }

    private func remember(_ stem: String) {
        handledStems.append(stem)
        if handledStems.count > 50 { handledStems.removeFirst(handledStems.count - 50) }
    }

    nonisolated static func stem(_ url: URL) -> String {
        (url.lastPathComponent as NSString).deletingPathExtension.lowercased()
    }

    // MARK: Converting

    /// Converts the last shot again with the current settings.
    func convertAgain() {
        guard let lastSource else { return }
        enqueue([lastSource], replace: false)
    }

    /// Converts a photo you drop or choose.
    func convert(_ url: URL) {
        enqueue([url], replace: false)
    }

    /// Converts every scan in a folder, RAW preferred over a JPEG of the same name.
    func convertFolder(_ folder: URL) {
        let files = Self.scans(in: folder)
        guard !files.isEmpty else {
            message = "No photos found in \(folder.lastPathComponent)."
            return
        }
        message = nil
        batchTotal = files.count
        batchDone = 0
        enqueue(files, replace: true)
    }

    func cancelBatch() {
        queue.removeAll()
        batchTotal = 0
        batchDone = 0
        message = "Stopped. Positives already saved are kept."
    }

    nonisolated static func scans(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                       options: [.skipsHiddenFiles]) else { return [] }
        var byStem: [String: URL] = [:]
        for url in items where ImageFormats.isCandidate(url) {
            if url.pathExtension.lowercased() == "tif" || url.pathExtension.lowercased() == "tiff" { continue }
            let stem = stem(url)
            if let existing = byStem[stem], ImageFormats.isRaw(existing) { continue }
            byStem[stem] = url
        }
        return byStem.values.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func enqueue(_ urls: [URL], replace: Bool) {
        if replace { queue = urls } else { queue.append(contentsOf: urls) }
        if working == nil { next() }
    }

    private func next() {
        guard !queue.isEmpty else {
            working = nil
            if batchTotal > 0 && batchDone >= batchTotal {
                message = "Converted \(batchDone) frames into the Positives folder."
                batchTotal = 0
            }
            return
        }
        let url = queue.removeFirst()
        working = url.lastPathComponent
        let recipe = self.recipe
        work = Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> FilmResult in
                FilmConverter.convert(url, recipe: recipe)
            }.value
            guard let self else { return }
            self.finished(result, source: url, recipe: recipe)
            self.next()
        }
    }

    private func finished(_ result: FilmResult, source: URL, recipe used: FilmRecipe) {
        if batchTotal > 0 { batchDone += 1 }
        if let error = result.error {
            message = error
            session?.record("Film scan: \(error)")
        }
        guard result.small != nil else { return }
        small = result.small
        lastSource = source
        lastOutput = result.output
        preview = result.preview
        shownBase = result.base
        shownLevels = result.levels
        autoBase = used.base == nil ? result.base : nil
        if let output = result.output {
            session?.record("Positive saved: \(output.lastPathComponent)")
        }
        // Settings moved while this frame was converting: show them now.
        if used.kind != recipe.kind || used.base != recipe.base || used.lockedLevels != recipe.lockedLevels
            || used.adjustments != recipe.adjustments {
            redrawPreview()
        }
    }

    /// Redraws the last shot's preview after a setting changes. The saved
    /// TIFF is only rewritten by Convert Again.
    private func redrawPreview() {
        guard let small else { return }
        let recipe = self.recipe
        let known = autoBase
        redraw?.cancel()
        redraw = Task { @MainActor [weak self] in
            // Let a slider settle before drawing.
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled else { return }
            let drawn = await Task.detached(priority: .userInitiated) { () -> RedrawResult in
                let base = recipe.base ?? known ?? NegativeConverter.estimateBase(small.rgb, stride: 3)
                let levels = recipe.lockedLevels ?? NegativeConverter.levels(small.rgb, stride: 3, base: base)
                let image = FilmConverter.preview(small, base: base, levels: levels, recipe: recipe)
                return RedrawResult(image: image, base: base, levels: levels, autoBase: recipe.base == nil ? base : known)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.preview = drawn.image
            self.shownBase = drawn.base
            self.shownLevels = drawn.levels
            self.autoBase = drawn.autoBase
        }
    }

    private struct RedrawResult: @unchecked Sendable {
        var image: CGImage?
        var base: RGBValue
        var levels: NegativeLevels
        var autoBase: RGBValue?
    }

    // MARK: Live view

    /// Shows a live view frame as a positive. Frames that arrive while one is
    /// still being worked on are skipped.
    func liveFrame(_ frame: CGImage?) {
        guard toolVisible, let frame else {
            if frame == nil { livePreview = nil; liveLevels = nil }
            return
        }
        guard !liveBusy else { return }
        liveBusy = true
        let box = SendableBox(frame)
        let previous = liveLevels
        let recipe = self.recipe
        Task { @MainActor [weak self] in
            let made = await Task.detached(priority: .userInitiated) { () -> SendableBox<(CGImage?, NegativeLevels?)> in
                SendableBox(FilmConverter.livePositive(box.value, previous: previous, recipe: recipe))
            }.value
            guard let self else { return }
            self.liveBusy = false
            if let image = made.value.0 { self.livePreview = image }
            self.liveLevels = made.value.1
        }
    }

    func revealOutput() {
        if let lastOutput { NSWorkspace.shared.activateFileViewerSelecting([lastOutput]) }
    }
}
