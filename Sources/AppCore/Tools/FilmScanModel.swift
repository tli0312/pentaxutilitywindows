// Film Scanning, ported from the Mac's Tools/FilmScan/FilmScanModel.swift.

import Foundation
import ImageKit
import ToolKit

/// Film Scanning's state. CameraSession owns it and hands it every photo the
/// camera saves; it converts them only while the tool is showing and
/// "Convert each new shot" is on.
@CoreActor
public final class FilmScanModel: CorePart {
    public let partName = "filmScan"
    /// The roll's settings, kept between launches.
    var recipe: FilmRecipe {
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
    var autoConvert: Bool {
        didSet { Defaults.standard.set(autoConvert, forKey: Self.autoConvertKey) }
    }
    /// The last converted shot, as a positive.
    private(set) var preview: PhotoPixelData? { didSet { previewVersion += 1 } }
    private var previewVersion = 0
    private var writtenVersion = -1
    private var previewPath: String?
    /// The live view frame, as a positive.
    private(set) var livePreview: PhotoPixelData?
    private(set) var lastSource: URL?
    private(set) var lastOutput: URL?
    /// The film base in use for the last shot, picked or found.
    private(set) var shownBase: RGBValue?
    private(set) var working: String?
    private(set) var waitingForRaw = false
    private(set) var batchTotal = 0
    private(set) var batchDone = 0
    private(set) var message: String?
    var pickingBase = false

    weak var session: Session?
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

    init(session: Session) {
        self.session = session
        if let data = Defaults.standard.data(forKey: Self.recipeKey),
           let stored = try? JSONDecoder().decode(FilmRecipe.self, from: data) {
            recipe = stored
        } else {
            recipe = FilmRecipe()
        }
        autoConvert = (Defaults.standard.object(forKey: Self.autoConvertKey) as? NSNumber)?.boolValue ?? true
        session.photoListeners.append { [weak self] url in self?.photoArrived(url) }
        session.liveViewListeners.append { [weak self] data in self?.liveFrame(data) }
        session.liveViewActiveListeners.append { [weak self] on in if !on { self?.liveFrame(nil) } }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(recipe) {
            Defaults.standard.set(data: data, forKey: Self.recipeKey)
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
        publish()
    }

    func resetAdjustments() {
        recipe.adjustments = NegativeAdjustments()
        publish()
    }

    func lockColour() {
        guard let levels = shownLevels else { return }
        recipe.lockedLevels = levels
        publish()
    }

    func unlockColour() {
        recipe.lockedLevels = nil
        publish()
    }

    func forgetBase() {
        recipe.base = nil
        recipe.lockedLevels = nil
        publish()
    }

    func rotate() {
        recipe.rotation = (recipe.rotation + 1) % 4
        reconvertForTurn()
        publish()
    }

    func toggleMirror() {
        recipe.mirror.toggle()
        reconvertForTurn()
        publish()
    }

    /// Turning changes the pixels themselves, so the last shot is read again.
    private func reconvertForTurn() {
        if let lastSource, working == nil, queue.isEmpty {
            enqueue([lastSource], replace: false)
        }
    }

    /// Picks the film base from a point on the last shot, given from 0 to 1
    /// across and down. Click where only the clear film edge shows.
    func pickBase(atX x: Double, y: Double) {
        pickingBase = false
        guard let small else { return }
        let px = min(small.width - 1, max(0, Int(x * Double(small.width))))
        let py = min(small.height - 1, max(0, Int(y * Double(small.height))))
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
        publish()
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
        publish()
        rawWait = Task { @CoreActor [weak self] in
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
        url.deletingPathExtension().lastPathComponent.lowercased()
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
            publish()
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
        publish()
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
        publish()
    }

    private func next() {
        guard !queue.isEmpty else {
            working = nil
            if batchTotal > 0 && batchDone >= batchTotal {
                message = "Converted \(batchDone) frames into the Positives folder."
                batchTotal = 0
            }
            publish()
            return
        }
        let url = queue.removeFirst()
        working = url.lastPathComponent
        publish()
        let recipe = self.recipe
        work = Task { @CoreActor [weak self] in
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
        redraw = Task { @CoreActor [weak self] in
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
            self.publish()
        }
    }

    private struct RedrawResult: Sendable {
        var image: PhotoPixelData?
        var base: RGBValue
        var levels: NegativeLevels
        var autoBase: RGBValue?
    }

    // MARK: Live view

    /// Shows a live view frame as a positive. Frames that arrive while one is
    /// still being worked on are skipped.
    func liveFrame(_ frame: Data?) {
        guard toolVisible, let frame else {
            if frame == nil { livePreview = nil; liveLevels = nil }
            return
        }
        guard !liveBusy else { return }
        liveBusy = true
        let box = SendableBox([UInt8](frame))
        let previous = liveLevels
        let recipe = self.recipe
        Task { @CoreActor [weak self] in
            let made = await Task.detached(priority: .userInitiated) { () -> SendableBox<(PhotoPixelData?, NegativeLevels?)> in
                SendableBox(FilmConverter.livePositive(box.value, previous: previous, recipe: recipe))
            }.value
            guard let self else { return }
            self.liveBusy = false
            if let image = made.value.0 {
                self.livePreview = image
                if let jpeg = Preview.encode(image, quality: 85) {
                    EventSink.shared.send("filmScanLive", value: jpeg.base64EncodedString())
                }
            }
            self.liveLevels = made.value.1
        }
    }

}

// MARK: Bridge

extension FilmScanModel {
    struct State: Encodable {
        let kind: String
        let adjustments: NegativeAdjustments
        let rotation: Int
        let mirror: Bool
        let autoConvert: Bool
        let baseIsPicked: Bool
        let colourIsLocked: Bool
        let pickingBase: Bool
        let shownBase: RGBValue?
        let previewPath: String?
        let lastSource: String?
        let lastOutput: String?
        let working: String?
        let waitingForRaw: Bool
        let batchTotal: Int
        let batchDone: Int
        let busy: Bool
        let message: String?
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "visible":
            toolVisible = args.bool("value") ?? false
            if !toolVisible { livePreview = nil; liveLevels = nil }
        case "setKind": if let v = args.string("value"), let k = FilmKind(rawValue: v) { recipe.kind = k; publish() }
        case "setAdjustments":
            if let json = args.string("json"), let data = json.data(using: .utf8),
               let a = try? JSONDecoder().decode(NegativeAdjustments.self, from: data) {
                recipe.adjustments = a
                publish()
            }
        case "setAutoConvert": autoConvert = args.bool("value") ?? true; publish()
        case "newRoll": newRoll()
        case "resetAdjustments": resetAdjustments()
        case "lockColour": lockColour()
        case "unlockColour": unlockColour()
        case "forgetBase": forgetBase()
        case "rotate": rotate()
        case "mirror": toggleMirror()
        case "startPickingBase": pickingBase = true; publish()
        case "cancelPickingBase": pickingBase = false; publish()
        case "pickBase": if let x = args.double("x"), let y = args.double("y") { pickBase(atX: x, y: y) }
        case "convertAgain": convertAgain()
        case "convert": for url in args.urls("paths") { convert(url) }
        case "convertFolder": if let url = args.url("path") { convertFolder(url) }
        case "cancelBatch": cancelBatch()
        case "dismissMessage": message = nil; publish()
        default: break
        }
    }

    public func publish() {
        if writtenVersion != previewVersion {
            writtenVersion = previewVersion
            previewPath = Preview.write(preview, name: "filmScanPositive")
        }
        EventSink.shared.send("state", part: partName, value: State(
            kind: recipe.kind.rawValue, adjustments: recipe.adjustments, rotation: recipe.rotation, mirror: recipe.mirror,
            autoConvert: autoConvert, baseIsPicked: baseIsPicked, colourIsLocked: colourIsLocked, pickingBase: pickingBase,
            shownBase: shownBase, previewPath: previewPath, lastSource: lastSource?.path, lastOutput: lastOutput?.path,
            working: working, waitingForRaw: waitingForRaw, batchTotal: batchTotal, batchDone: batchDone,
            busy: isBusy, message: message))
    }
}
