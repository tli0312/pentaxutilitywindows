// Lens Test, ported from the Mac's Tools/LensTest/LensTestModel.swift.

import Foundation
import ImageKit
import PTPKit
import ToolKit

/// One zone of one shot.
struct LensZoneResult: Identifiable, Sendable {
    var id: LensZone { zone }
    let zone: LensZone
    /// Where the zone is, as fractions of the picture from the top left.
    let rect: CGRect
    /// MTF50 in line pairs per picture height, from an edge running up and
    /// down and from one running across.
    let vertical: Double?
    let horizontal: Double?
    /// Linear brightness of the white paper, 0 to 1, for light falloff.
    let brightness: Double

    var sharpness: Double? {
        let values = [vertical, horizontal].compactMap { $0 }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

/// One measured shot.
struct LensShotResult: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let aperture: String?
    let fNumber: Double?
    let lens: String?
    let focalLength: Double?
    /// The camera model and body ID from the photo, for saving the run.
    let model: String?
    let bodyID: String?
    let pictureHeight: Int
    let zones: [LensZoneResult]
    /// What was found, in words, for the log and the table's note.
    let report: LensTestReport

    var name: String { url.lastPathComponent }
    var label: String { aperture ?? url.deletingPathExtension().lastPathComponent }
    var note: String? { report.note }

    func sharpness(_ ring: LensZone.Ring) -> Double? {
        Self.sharpness(zones, ring)
    }

    static func sharpness(_ zones: [LensZoneResult], _ ring: LensZone.Ring) -> Double? {
        let values = zones.filter { $0.zone.ring == ring }.compactMap { $0.sharpness }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// How many stops darker the ring is than the centre.
    func falloff(_ ring: LensZone.Ring) -> Double? {
        guard ring != .centre, let centre = zones.first(where: { $0.zone == .centre })?.brightness else { return nil }
        let values = zones.filter { $0.zone.ring == ring }.map { $0.brightness }
        guard !values.isEmpty else { return nil }
        return LensZone.falloff(centre: centre, value: values.reduce(0, +) / Double(values.count))
    }
}

/// Lens Test's series and results. CameraSession owns it, so shots that
/// arrive while another tool is showing are still measured.
@CoreActor
public final class LensTestModel: CorePart, SideShotReceiver {
    public let partName = "lensTest"
    enum Phase: Equatable {
        case idle
        case shooting(shot: Int, of: Int, aperture: String)
    }

    enum Focus: String, CaseIterable, Identifiable {
        case firstShot, everyShot, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .firstShot: return "First shot"
            case .everyShot: return "Every shot"
            case .off: return "Off"
            }
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var results: [LensShotResult] = []
    private(set) var preview: PhotoPixelData? { didSet { previewVersion += 1 } }
    private var previewVersion = 0
    private var writtenVersion = -1
    private var previewPath: String?
    private(set) var shown: LensShotResult?
    private(set) var message: String?
    private(set) var folder: URL?
    /// The photo being measured now, and how many wait behind it.
    private(set) var measuringName: String?
    private(set) var waitingToMeasure = 0
    var selected: Set<Int64> = []
    var focus: Focus {
        didSet { Defaults.standard.set(focus.rawValue, forKey: "lensTestFocus") }
    }

    weak var session: Session?
    private var plan: [(value: Int64, label: String)] = []
    /// In M, the shutter speed for each step of the plan, so every shot gets
    /// the same exposure.
    private var shutterPlan: [Int64?] = []
    private var index = 0
    private var restoreValue: Int64?
    private var restoreShutter: Int64?
    /// The files of the shot on its way: with RAW+JPEG the shot counts as
    /// done only once both are in, so the aperture doesn't change while the
    /// RAW is still coming.
    private var shotFiles = ShotFiles(expect: .unknown)
    private var partnerWait: Task<Void, Never>?
    private var retries = 0
    private var shotHandled = false
    private var timeout: Task<Void, Never>?
    private var stopAfterShot = false
    private var measureQueue: [(URL, String?)] = []
    private var measuring = false
    /// The results from here on make up the run being saved for reports: a
    /// series starts a new one, and photos you drop join the current one.
    private var runStart = 0
    private var savedRun: (stem: String, date: Date)?

    /// The share of the picture's longer edge each zone covers.
    nonisolated static let zoneFraction: CGFloat = 0.12

    init(session: Session) {
        self.session = session
        focus = Focus(rawValue: Defaults.standard.string(forKey: "lensTestFocus") ?? "") ?? .firstShot
        session.receivers[.lensTest] = self
    }

    var isShooting: Bool {
        if case .shooting = phase { return true }
        return false
    }

    var apertureControl: ExposureControl? {
        session?.controls.first { $0.kind == .aperture }
    }

    var shutterControl: ExposureControl? {
        session?.controls.first { $0.kind == .shutter }
    }

    /// M on the mode dial: the camera keeps the shutter speed and ISO, so each
    /// smaller aperture would come out darker unless the shutter follows.
    var isManualExposure: Bool {
        session?.conditions?.exposureMode == 8
    }

    /// Shutter speeds that keep the exposure the same as now, at the
    /// aperture `current` and the shutter's current speed, or nil for a step
    /// the camera's speeds can't match. The note says what was done, for the
    /// log.
    nonisolated static func matchingShutters(apertures: [Int64], current: Int64, shutter: ExposureControl)
        -> (values: [Int64?], note: String) {
        guard current > 0, let start = PentaxFormat.shutterSeconds(shutter.current), start > 0 else {
            return ([Int64?](repeating: nil, count: apertures.count), "the shutter speed couldn't be read, so it stays as set")
        }
        let choices = shutter.allowed.map { PentaxFormat.shutterSeconds($0) ?? 0 }
        var values: [Int64?] = []
        var parts: [String] = []
        var worst = 0.0
        for aperture in apertures {
            let stops = ExposureMatch.stops(from: Double(current) / 100, to: Double(aperture) / 100)
            if let match = ExposureMatch.shutter(start: start, stops: stops, choices: choices) {
                let value = shutter.allowed[match.index]
                values.append(value)
                worst = max(worst, abs(match.offBy))
                let fLabel = PentaxFormat.aperture(Double(aperture) / 100)
                let speed = shutter.labels.indices.contains(match.index) ? shutter.labels[match.index] : PentaxFormat.shutter(value)
                parts.append(fLabel + " " + speed)
            } else {
                values.append(nil)
            }
        }
        var note = "shutter follows the aperture: " + parts.joined(separator: ", ")
        if worst > 0.5 {
            note += String(format: " (up to %.1f stops off where the camera's speeds run out)", worst)
        }
        return (values, note)
    }

    /// Wide open and each full stop, as a starting choice.
    func suggestApertures() {
        guard let control = apertureControl, !control.allowed.isEmpty else { return }
        let stops: Set<String> = ["1.4", "2", "2.0", "2.8", "4", "4.0", "5.6", "8", "8.0", "11", "16", "22"]
        var pick: Set<Int64> = [control.allowed[0]]
        for (value, label) in zip(control.allowed, control.labels) {
            let number = label.replacingOccurrences(of: "f/", with: "").replacingOccurrences(of: "F", with: "")
                .trimmingCharacters(in: .whitespaces)
            if stops.contains(number) { pick.insert(value) }
        }
        selected = pick
        publish()
    }

    // MARK: The series

    func start() {
        guard let session, !isShooting else { return }
        guard let control = apertureControl, control.changeable, !control.allowed.isEmpty else {
            message = "The camera doesn't offer aperture changes. Set the lens to its A position, or test one aperture at a time with your own shots."
            publish()
            return
        }
        plan = zip(control.allowed, control.labels).filter { selected.contains($0.0) }.map { (value: $0.0, label: $0.1) }
        guard !plan.isEmpty else {
            message = "Choose at least one aperture."
            publish()
            return
        }
        guard let folder = SeriesFolder.make(in: session.settings.folderURL, tool: "Lens Tests") else {
            message = "Couldn't make a folder in the save folder. Check it in Tether."
            publish()
            return
        }
        self.folder = folder
        message = nil
        shutterPlan = plan.map { _ in nil }
        restoreShutter = nil
        var exposureNote = ""
        if isManualExposure {
            if let shutter = shutterControl, shutter.changeable, !shutter.allowed.isEmpty {
                let matched = Self.matchingShutters(apertures: plan.map { $0.value }, current: control.current, shutter: shutter)
                shutterPlan = matched.values
                restoreShutter = shutter.current
                exposureNote = "; camera in M, " + matched.note
            } else {
                message = "The camera is in M and its shutter speed can't be changed from here, so each smaller aperture will be darker and may be too dark to measure. Av mode keeps the exposure even."
                exposureNote = "; camera in M, shutter speed can't be changed, exposure will drop with each stop"
            }
        }
        restoreValue = control.current
        stopAfterShot = false
        index = 0
        runStart = results.count
        savedRun = nil
        session.clearSideShotFiles(.lensTest)
        session.record("Lens test: \(plan.map { $0.label }.joined(separator: " ")) into \(folder.lastPathComponent)\(exposureNote)")
        take()
    }

    func stop() {
        if isShooting { stopAfterShot = true }
        publish()
    }

    private func take(retry: Bool = false) {
        guard let session, let control = apertureControl, index < plan.count else {
            finish()
            return
        }
        let step = plan[index]
        phase = .shooting(shot: index + 1, of: plan.count, aperture: step.label)
        publish()
        if !retry { retries = 0 }
        partnerWait?.cancel()
        partnerWait = nil
        shotHandled = false
        shotFiles = shotFiles.next(expect: ShotFiles.expect(writingFormat: session.conditions?.writingFormat))
        let autofocus = focus == .everyShot || (focus == .firstShot && index == 0)
        var commands: [TetherCommand] = [.setProperty(code: control.code, value: step.value)]
        if index < shutterPlan.count, let speed = shutterPlan[index], let shutter = shutterControl {
            commands.append(.setProperty(code: shutter.code, value: speed))
        }
        commands += [.pause(seconds: 1), .sideShot(.lensTest, autofocus: autofocus)]
        guard session.send(commands) else {
            phase = .idle
            publish()
            return
        }
        timeout?.cancel()
        timeout = Task { @CoreActor [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            guard let self, !Task.isCancelled, self.isShooting, self.shotFiles.files.isEmpty else { return }
            self.message = "No photo arrived at \(step.label). Check the camera can focus and the card has room. The shots so far are kept."
            self.finish()
        }
    }

    /// A shot from the camera. With RAW+JPEG the shot counts as done only
    /// once both files are in (a K-1 DNG comes about 3.5 s after its JPEG),
    /// then the RAW file is measured.
    public func arrived(_ url: URL) {
        guard let folder, let moved = SeriesFolder.move(url, into: folder) else { return }
        guard isShooting, !shotHandled else { return }
        switch shotFiles.add(moved, cameraName: url) {
        case .ignored:
            session?.record("Lens test: passed over \(url.lastPathComponent), which isn't from the shot on its way")
        case .waiting:
            timeout?.cancel()
            guard partnerWait == nil else { return }
            let seconds: UInt64 = shotFiles.expect == .pair ? 60 : 6
            partnerWait = Task { @CoreActor [weak self] in
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.partnerWait = nil
                if self.shotFiles.expect == .pair {
                    self.session?.record("Lens test: the other half of \(self.shotFiles.name ?? "the shot") didn't come; measuring what came")
                }
                self.shotComplete()
            }
        case .complete:
            timeout?.cancel()
            partnerWait?.cancel()
            partnerWait = nil
            shotComplete()
        }
    }

    /// The camera took the shot command but no photo came. The shot is asked
    /// for once more; a second miss stops the series, so no aperture is
    /// skipped without a word.
    public func shotMissed() {
        guard isShooting, !shotHandled, shotFiles.files.isEmpty, index < plan.count else { return }
        timeout?.cancel()
        let label = plan[index].label
        if retries < 1 {
            retries += 1
            session?.record("Lens test: no photo came from the shot at \(label); taking it again")
            take(retry: true)
            return
        }
        message = "The shot at \(label) didn't come from the camera, twice, so the series stopped there. Check the camera can focus and the card has room. The shots so far are kept."
        session?.record("Lens test: no photo came twice at \(label); stopped")
        finish()
    }

    private func shotComplete() {
        guard isShooting, !shotHandled else { return }
        shotHandled = true
        let file = shotFiles.rawFirst
        Task { @CoreActor [weak self] in
            guard let self else { return }
            if let file { self.enqueueMeasure(file, aperture: self.plan[self.index].label) }
            self.index += 1
            if let file, ImageFormats.isRaw(file) {
                let pixelShift = await Task.detached(priority: .userInitiated) { () -> Bool in
                    LensTestModel.isPixelShift(file)
                }.value
                if pixelShift, self.isShooting {
                    self.stopForPixelShift(file)
                    return
                }
            }
            if self.stopAfterShot || self.index >= self.plan.count {
                self.finish()
            } else {
                self.take()
            }
        }
    }

    /// Pixel Shift puts four frames in each file, about four times the size,
    /// so the series stops at the first one and says why.
    private func stopForPixelShift(_ file: URL) {
        let name = file.lastPathComponent
        var size = ""
        if let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            size = " (\(bytes / 1_000_000) MB)"
        }
        let more = index < plan.count ? " The series stopped after this shot." : ""
        message = "\(name)\(size) is a Pixel Shift file, so Pixel Shift is on in the camera.\(more) Turn Pixel Shift off on the camera and start the series again. This shot is still measured, but compare its numbers only with other Pixel Shift shots."
        session?.record("Lens test: \(name) is a Pixel Shift file with 4 frames, so Pixel Shift is on in the camera; series stopped")
        finish()
    }

    /// True when a RAW file holds more than one frame, as Pixel Shift files do.
    nonisolated static func isPixelShift(_ url: URL) -> Bool {
        guard ImageFormats.isRaw(url), case .success(let info) = PixelShiftMerger.info(url) else { return false }
        return info.frameCount > 1
    }

    private func finish() {
        timeout?.cancel()
        partnerWait?.cancel()
        partnerWait = nil
        if isShooting { phase = .idle }
        var restore: [TetherCommand] = []
        if let restoreValue, let control = apertureControl {
            restore.append(.setProperty(code: control.code, value: restoreValue))
        }
        if let restoreShutter, let shutter = shutterControl {
            restore.append(.setProperty(code: shutter.code, value: restoreShutter))
        }
        if !restore.isEmpty { session?.send(restore, stopLiveView: false) }
        restoreValue = nil
        restoreShutter = nil
        stopAfterShot = false
        publish()
    }

    // MARK: Measuring

    /// Measures photos you drop or choose; the aperture comes from each file.
    func measure(_ urls: [URL]) {
        for url in urls where ImageFormats.isCandidate(url) { enqueueMeasure(url, aperture: nil) }
    }

    private func enqueueMeasure(_ url: URL, aperture: String?) {
        measureQueue.append((url, aperture))
        if measuring {
            waitingToMeasure = measureQueue.count
        } else {
            measureNext()
        }
        publish()
    }

    /// Photos are measured one at a time, so a run of large RAW files doesn't
    /// hold several decoded pictures in memory at once.
    private func measureNext() {
        guard !measureQueue.isEmpty else {
            measuring = false
            measuringName = nil
            waitingToMeasure = 0
            saveRun()
            return
        }
        measuring = true
        let (url, aperture) = measureQueue.removeFirst()
        measuringName = url.lastPathComponent
        waitingToMeasure = measureQueue.count
        publish()
        Task { @CoreActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> MeasureOutcome in
                LensTestModel.measureFile(url, aperture: aperture)
            }.value
            guard let self else { return }
            let result = outcome.result
            self.results.append(result)
            if outcome.preview != nil || self.shown == nil {
                self.shown = result
                self.preview = outcome.preview
            }
            self.session?.record(result.report.logLine)
            self.measureNext()
            self.publish()
        }
    }

    private struct MeasureOutcome: Sendable {
        var result: LensShotResult
        var preview: PhotoPixelData?
    }

    nonisolated private static func measureFile(_ url: URL, aperture: String?) -> MeasureOutcome {
        let started = Date()
        let facts = PhotoPixels.facts(url)
        let pixelShift = isPixelShift(url)
        let label = aperture ?? facts.apertureLabel
        let name = url.lastPathComponent

        func failed(_ why: String) -> MeasureOutcome {
            let report = LensTestReport(name: name, aperture: label, seconds: Date().timeIntervalSince(started),
                                        pixelShift: pixelShift, failure: why, iso: facts.iso)
            let result = LensShotResult(url: url, aperture: label, fNumber: facts.fNumber, lens: facts.lens,
                                        focalLength: facts.focalLength, model: facts.model, bodyID: facts.bodyID,
                                        pictureHeight: 0, zones: [], report: report)
            return MeasureOutcome(result: result, preview: nil)
        }

        guard let image = PhotoPixels.image(url, rendering: .linear) else {
            return failed("Windows couldn't open it as a photo.")
        }
        // Render the picture once; reading nine places from the RAW file
        // directly would decode it nine times.
        guard let whole = PhotoPixels.renderWhole(image) else {
            return failed("Windows couldn't render its pixels.")
        }
        let frame = CGRect(x: 0, y: 0, width: CGFloat(whole.width), height: CGFloat(whole.height))
        let longEdge = max(whole.width, whole.height)
        let height = min(whole.width, whole.height)
        let window = max(32, min(96, longEdge / 100))
        var zones: [LensZoneResult] = []
        var unreadable: [LensZone] = []
        var noEdge: [LensZone] = []
        for zone in LensZone.allCases {
            let point = CGPoint(x: zone.point.x, y: zone.point.y)
            let rect = PhotoPixels.patch(around: point, in: frame, fraction: zoneFraction)
            guard let pixels = PhotoPixels.pixels(of: whole, crop: rect) else {
                unreadable.append(zone)
                continue
            }
            let luma = SlantedEdge.linearLuma(rgba: pixels.rgba, width: pixels.width, height: pixels.height)
            let edges = SlantedEdge.bestEdges(luma, width: pixels.width, height: pixels.height, size: window)
            // The paper's brightness, not the squares': the level that a tenth
            // of the zone is brighter than.
            let brightness = luma.isEmpty ? 0 : Double(luma.sorted()[min(luma.count - 1, luma.count * 9 / 10)])
            let result = LensZoneResult(zone: zone, rect: rect,
                                        vertical: edges.vertical.map { $0.mtf50 * Double(height) },
                                        horizontal: edges.horizontal.map { $0.mtf50 * Double(height) },
                                        brightness: brightness)
            if result.sharpness == nil { noEdge.append(zone) }
            zones.append(result)
        }
        guard !zones.isEmpty else {
            return failed("Couldn't read the pixels in any of the \(LensZone.allCases.count) places.")
        }
        let found = zones.filter { $0.sharpness != nil }.count
        let report = LensTestReport(name: name, aperture: label, seconds: Date().timeIntervalSince(started),
                                    centre: LensShotResult.sharpness(zones, .centre),
                                    middle: LensShotResult.sharpness(zones, .middle),
                                    corner: LensShotResult.sharpness(zones, .corner),
                                    found: found, total: LensZone.allCases.count,
                                    unreadable: unreadable, noEdge: noEdge, pixelShift: pixelShift,
                                    paper: zones.first(where: { $0.zone == .centre })?.brightness, iso: facts.iso)
        let result = LensShotResult(url: url, aperture: label, fNumber: facts.fNumber, lens: facts.lens,
                                    focalLength: facts.focalLength, model: facts.model, bodyID: facts.bodyID,
                                    pictureHeight: height, zones: zones, report: report)
        return MeasureOutcome(result: result, preview: PhotoPixels.scaled(whole, maxPixelSize: 1400))
    }

    // MARK: Results

    func show(_ result: LensShotResult) {
        shown = result
        let url = result.url
        Task { @CoreActor [weak self] in
            let image = await Task.detached(priority: .userInitiated) { () -> PhotoPixelData? in
                Preview.thumbnail(url, maxPixelSize: 1400)
            }.value
            guard let self, self.shown?.id == result.id else { return }
            self.preview = image
            self.publish()
        }
    }

    func clear() {
        results = []
        shown = nil
        preview = nil
        message = nil
        runStart = 0
        savedRun = nil
        publish()
    }

    // MARK: Saving for reports

    /// Saves the current run's results, so other apps on the engine (such as
    /// PentaxAI) can report on them. Each save replaces the last one of the
    /// same run.
    private func saveRun() {
        guard runStart < results.count else { return }
        let shots = Array(results[runStart...])
        let first = shots.first(where: { $0.report.failure == nil }) ?? shots[0]
        let run = savedRun ?? (stem: TestRunStore.stem(), date: Date())
        savedRun = run
        let model = first.model?.trimmingCharacters(in: .whitespaces) ?? ""
        let lens = first.lens?.trimmingCharacters(in: .whitespaces) ?? ""
        let gear = RunGear(model: model.isEmpty ? "Unknown camera" : model, bodyID: first.bodyID,
                           lens: lens.isEmpty ? nil : lens, focalLength: first.focalLength)
        let saved = LensTestRun(fileStem: run.stem, date: run.date, gear: gear, shots: shots.map { result in
            LensTestRun.Shot(aperture: result.aperture, fNumber: result.fNumber, pictureHeight: result.pictureHeight,
                             zones: result.zones.map {
                                 LensTestRun.Zone(zone: $0.zone, mtf50: $0.sharpness, brightness: $0.brightness)
                             },
                             pixelShift: result.report.pixelShift, paper: result.report.paper,
                             failure: result.report.failure)
        })
        do {
            try TestRunStore.pentaxUtility.save(saved)
        } catch {
            session?.record("Lens test: couldn't save the run: \(error.localizedDescription)")
        }
    }


    nonisolated static func csv(_ results: [LensShotResult]) -> String {
        func number(_ v: Double?, _ format: String) -> String { v.map { String(format: format, $0) } ?? "" }
        var lines = ["file,aperture,lens,focal length,centre lp/ph,middle lp/ph,corner lp/ph,middle falloff EV,corner falloff EV,note"]
        for r in results {
            let lens = (r.lens ?? "").replacingOccurrences(of: ",", with: " ")
            lines.append([r.name, r.aperture ?? "", lens, number(r.focalLength, "%.0f"),
                          number(r.sharpness(.centre), "%.0f"), number(r.sharpness(.middle), "%.0f"),
                          number(r.sharpness(.corner), "%.0f"), number(r.falloff(.middle), "%.2f"),
                          number(r.falloff(.corner), "%.2f"),
                          (r.note ?? "").replacingOccurrences(of: ",", with: ";")].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }


}


// MARK: Bridge

extension LensTestModel {
    struct ZoneRow: Encodable {
        let zone: String
        let rect: [Double]
        let vertical: Double?
        let horizontal: Double?
        let sharpness: Double?
        let brightness: Double
    }

    struct ResultRow: Encodable {
        let id: String
        let name: String
        let path: String
        let label: String
        let aperture: String?
        let fNumber: Double?
        let lens: String?
        let focalLength: Double?
        let pictureHeight: Int
        let centre: Double?
        let middle: Double?
        let corner: Double?
        let middleFalloff: Double?
        let cornerFalloff: Double?
        let note: String?
        let failure: String?
        let pixelShift: Bool
        let zones: [ZoneRow]
    }

    struct ApertureChoice: Encodable {
        let value: Int64
        let label: String
        let selected: Bool
    }

    struct State: Encodable {
        let phase: String
        let shot: Int?
        let of: Int?
        let aperture: String?
        let results: [ResultRow]
        let shownID: String?
        let previewPath: String?
        let message: String?
        let folder: String?
        let measuringName: String?
        let waitingToMeasure: Int
        let focus: String
        let apertures: [ApertureChoice]
        let apertureChangeable: Bool
        let manualExposure: Bool
        let canShoot: Bool
    }

    func row(_ r: LensShotResult) -> ResultRow {
        ResultRow(id: r.id.uuidString, name: r.name, path: r.url.path, label: r.label, aperture: r.aperture,
                  fNumber: r.fNumber, lens: r.lens, focalLength: r.focalLength, pictureHeight: r.pictureHeight,
                  centre: r.sharpness(.centre), middle: r.sharpness(.middle), corner: r.sharpness(.corner),
                  middleFalloff: r.falloff(.middle), cornerFalloff: r.falloff(.corner), note: r.note,
                  failure: r.report.failure, pixelShift: r.report.pixelShift,
                  zones: r.zones.map { z in
                      ZoneRow(zone: z.zone.rawValue, rect: [z.rect.minX, z.rect.minY, z.rect.width, z.rect.height].map { Double($0) },
                              vertical: z.vertical, horizontal: z.horizontal, sharpness: z.sharpness, brightness: z.brightness)
                  })
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "start": start()
        case "stop": stop()
        case "clear": clear()
        case "suggest": suggestApertures()
        case "setSelected":
            selected = Set(args.doubles("values").map { Int64($0) })
            publish()
        case "toggleAperture":
            if let v = args.double("value") {
                let value = Int64(v)
                if selected.contains(value) { selected.remove(value) } else { selected.insert(value) }
                publish()
            }
        case "setFocus": if let v = args.string("value"), let f = Focus(rawValue: v) { focus = f; publish() }
        case "measure": measure(args.urls("paths"))
        case "show": if let id = args.string("id"), let r = results.first(where: { $0.id.uuidString == id }) { show(r); publish() }
        case "exportCSV":
            if let url = args.url("path"), !results.isEmpty {
                do { try Self.csv(results).write(to: url, atomically: true, encoding: .utf8) }
                catch { message = "Couldn't save \(url.lastPathComponent): \(error.localizedDescription)" }
                publish()
            }
        case "saveChart":
            if let url = args.url("path") {
                do { try LensChart.pdf().write(to: url, options: .atomic) }
                catch { message = "Couldn't save the chart." }
                publish()
            }
        case "dismissMessage": message = nil; publish()
        default: break
        }
    }

    public func publish() {
        if writtenVersion != previewVersion {
            writtenVersion = previewVersion
            previewPath = Preview.write(preview, name: "lensTestShot")
        }
        var phaseName = "idle"
        var shot: Int?, of: Int?, aperture: String?
        if case .shooting(let s, let total, let a) = phase { phaseName = "shooting"; shot = s; of = total; aperture = a }
        let control = apertureControl
        let choices = control.map { c in
            zip(c.allowed, c.labels).map { ApertureChoice(value: $0.0, label: $0.1, selected: selected.contains($0.0)) }
        } ?? []
        EventSink.shared.send("state", part: partName, value: State(
            phase: phaseName, shot: shot, of: of, aperture: aperture, results: results.map(row),
            shownID: shown?.id.uuidString, previewPath: previewPath, message: message, folder: folder?.path,
            measuringName: measuringName, waitingToMeasure: waitingToMeasure, focus: focus.rawValue,
            apertures: choices, apertureChangeable: control?.changeable ?? false, manualExposure: isManualExposure,
            canShoot: session?.canShoot ?? false))
    }
}

/// A printable chart of black squares turned a few degrees, so every part of
/// the frame has edges leaning the right amount. The same layout as the
/// Mac's, written as a one-page PDF by hand.
enum LensChart {
    static func pdf() -> Data {
        let pageW = 792.0, pageH = 612.0
        let columns = 8, rows = 6
        let margin = 30.0
        let cellW = (pageW - 2 * margin) / Double(columns)
        let cellH = (pageH - 2 * margin - 14) / Double(rows)
        let side = min(cellW, cellH) * 0.58
        let angle = 5.0 * Double.pi / 180
        let c = cos(angle), s = sin(angle)
        func f(_ v: Double) -> String { String(format: "%.3f", v) }
        var content = "1 g 0 0 \(f(pageW)) \(f(pageH)) re f\n0 g\n"
        for row in 0..<rows {
            for column in 0..<columns {
                let cx = margin + (Double(column) + 0.5) * cellW
                let cy = margin + 14 + (Double(row) + 0.5) * cellH
                let h = side / 2
                let corners = [(-h, -h), (h, -h), (h, h), (-h, h)].map { (x, y) in (cx + x * c - y * s, cy + x * s + y * c) }
                content += "\(f(corners[0].0)) \(f(corners[0].1)) m "
                for p in corners.dropFirst() { content += "\(f(p.0)) \(f(p.1)) l " }
                content += "h f\n"
            }
        }
        let note = "PentaxUtility slanted-edge chart. Print at 100% on matte paper, mount flat, and fill the frame with it, square to the camera."
        content += "0.5 g BT /F1 8 Tf \(f(margin)) 12 Td (\(note)) Tj ET\n"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(Int(pageW)) \(Int(pageH))] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)endstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        ]
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (i, object) in objects.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for o in offsets { out += String(format: "%010d 00000 n \n", o) }
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }
}
