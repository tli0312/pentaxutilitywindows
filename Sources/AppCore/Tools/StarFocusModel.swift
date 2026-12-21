// Star Focus Meter, ported from the Mac's Tools/StarFocus/StarFocusModel.swift.

import Foundation
import ImageKit
import PTPKit
import ToolKit

/// Star Focus Meter's state: star sizes measured from live view frames or
/// from test shots, the focus position, and the sweep that finds best focus.
/// CameraSession owns it and hands it every test shot.
@CoreActor
public final class StarFocusModel: CorePart, SideShotReceiver {
    public let partName = "starFocus"
    enum Source: String, CaseIterable, Identifiable {
        case liveView, testShots
        var id: String { rawValue }
        var title: String { self == .liveView ? "Live view" : "Test shots" }
    }

    enum Phase: Equatable {
        case idle
        /// One shot, or shots one after another while Repeat is on.
        case shooting
        case sweeping(shot: Int, of: Int)
    }

    struct Reading: Identifiable, Equatable {
        let id: Int
        let hfr: Double
        let stars: Int
        /// Focus steps from where the position was last set to zero.
        let position: Int
        let fromShot: Bool
    }

    /// What was measured last, for drawing the stars on the picture.
    struct Measured {
        var stars: [Star]
        /// The size of the measured area, in pixels.
        var width: Int
        var height: Int
        /// The box it was measured in, in fractions of the frame.
        var box: CGRect
    }

    var source: Source {
        didSet { Defaults.standard.set(source.rawValue, forKey: "starSource") }
    }
    /// The area measured, in fractions of the frame from the top left.
    var box: CGRect {
        didSet { saveBox() }
    }
    var stepSize: Int { didSet { Defaults.standard.set(stepSize, forKey: "starStepSize") } }
    var sweepShots: Int { didSet { Defaults.standard.set(sweepShots, forKey: "starSweepShots") } }
    var settle: Double { didSet { Defaults.standard.set(settle, forKey: "starSettle") } }
    var repeatShots = false

    private(set) var phase: Phase = .idle
    private(set) var readings: [Reading] = []
    private(set) var measured: Measured?
    /// The last test shot, small, for the whole-frame view.
    private(set) var shotPreview: PhotoPixelData? { didSet { imageVersion += 1 } }
    /// The box area of the last test shot at full size.
    private(set) var shotBox: PhotoPixelData? { didSet { imageVersion += 1 } }
    private var imageVersion = 0
    private var writtenVersion = -1
    private var previewPath: String?
    private var boxPath: String?
    private(set) var position = 0
    private(set) var best: FocusCurve.Best?
    private(set) var message: String?
    /// After a sweep whose smallest stars were at or next to an end of its
    /// range: offer a sweep centred on that spot.
    private(set) var offerResweep = false
    private(set) var measuring = false

    weak var session: Session?
    var toolVisible = false

    private var nextID = 0
    private var liveBusy = false
    private var lastLive = Date.distantPast
    /// The files of the shot on its way; late files of earlier shots are passed over.
    private var shotFiles = ShotFiles(expect: .unknown)
    /// Waits for the RAW half of a RAW+JPEG pair, in case it never comes.
    private var partnerWait: Task<Void, Never>?
    /// Shots asked for again after the camera took no photo, this shot.
    private var retries = 0
    /// This shot has been measured, so a late file of it changes nothing.
    private var shotMeasured = false
    private var timeout: Task<Void, Never>?
    private var sweepPlan: [Int] = []
    private var sweepIndex = 0
    private var sweepPoints: [(position: Int, hfr: Double)] = []
    private var sweepCentre = 0
    private var stopAfterShot = false
    /// The sweep's readings with their star counts, and the first shot's
    /// facts, for saving the sweep for reports.
    private var sweepLog: [StarFocusRun.Point] = []
    private var sweepFacts: PhotoFacts?

    nonisolated static let stepRange = 1...20
    nonisolated static let sweepRange = 5...21
    nonisolated static let maxReadings = 400

    init(session: Session) {
        self.session = session
        let d = Defaults.standard
        source = Source(rawValue: d.string(forKey: "starSource") ?? "") ?? .liveView
        stepSize = min(Self.stepRange.upperBound, max(1, d.object(forKey: "starStepSize") as? Int ?? 2))
        sweepShots = min(Self.sweepRange.upperBound, max(Self.sweepRange.lowerBound, d.object(forKey: "starSweepShots") as? Int ?? 9))
        settle = min(5, max(0, d.object(forKey: "starSettle") as? Double ?? 1))
        if let list = (d.object(forKey: "starBox") as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), list.count == 4,
           list[2] > 0.01, list[3] > 0.01 {
            box = CGRect(x: list[0], y: list[1], width: list[2], height: list[3])
        } else {
            box = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        }
        session.receivers[.starFocus] = self
        session.liveViewListeners.append { [weak self] data in self?.liveFrame(data) }
    }

    private func saveBox() {
        Defaults.standard.set([box.minX, box.minY, box.width, box.height].map { Double($0) }, forKey: "starBox")
    }

    var isBusy: Bool { phase != .idle }

    var bestReading: Reading? { readings.min { $0.hfr < $1.hfr } }

    /// Sets the box from two corners, in fractions of the frame.
    func setBox(from a: CGPoint, to b: CGPoint) {
        let x0 = max(0, min(a.x, b.x)), x1 = min(1, max(a.x, b.x))
        let y0 = max(0, min(a.y, b.y)), y1 = min(1, max(a.y, b.y))
        guard x1 - x0 > 0.02, y1 - y0 > 0.02 else { return }
        box = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        publish()
    }

    func wholeFrame() {
        box = CGRect(x: 0, y: 0, width: 1, height: 1)
        publish()
    }

    func clearReadings() {
        readings.removeAll()
        best = nil
        message = nil
        offerResweep = false
        publish()
    }

    /// Calls where focus is now position 0.
    func zeroPosition() {
        position = 0
        clearReadings()
        publish()
    }

    // MARK: Moving focus

    func move(_ steps: Int) {
        guard let session, phase == .idle, steps != 0 else { return }
        if session.send(FocusStackPlan.moves(steps).map { TetherCommand.focus(steps: $0) }, stopLiveView: false) {
            position += steps
        }
        publish()
    }

    // MARK: Live view

    /// Measures a live view frame, at most about three times a second.
    func liveFrame(_ frame: Data?) {
        guard toolVisible, source == .liveView, phase == .idle, let frame, !liveBusy,
              Date().timeIntervalSince(lastLive) > 0.3 else { return }
        liveBusy = true
        lastLive = Date()
        let box = self.box
        let bytes = SendableBox([UInt8](frame))
        Task { @CoreActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> SendableBox<BoxResult?> in
                guard let image = PhotoPixels.decodeImage(bytes.value) else { return SendableBox(nil) }
                return SendableBox(Self.measure(image, box: box, maxRadius: 10))
            }.value
            guard let self else { return }
            self.liveBusy = false
            guard self.source == .liveView, let m = result.value else { return }
            self.measured = Measured(stars: m.reading.stars, width: m.width, height: m.height, box: box)
            if let hfr = m.reading.hfr { self.add(hfr: hfr, stars: m.reading.stars.count, fromShot: false) }
            self.publish()
        }
    }

    // MARK: Test shots

    /// Takes one test shot, or keeps taking them while Repeat is on.
    func shoot() {
        guard let session, phase == .idle else { return }
        message = nil
        offerResweep = false
        stopAfterShot = false
        phase = .shooting
        if !takeShot(moveFirst: 0) { phase = .idle }
        session.record("Star focus: test shot\(repeatShots ? "s, repeating" : "")")
        publish()
    }

    /// Stops after the shot that is on its way.
    func stop() {
        if phase != .idle { stopAfterShot = true }
        publish()
    }

    /// Shoots across a range of focus positions centred on where focus is
    /// now, then moves to where the stars were smallest.
    func findBestFocus() {
        guard let session, phase == .idle else { return }
        message = nil
        best = nil
        offerResweep = false
        stopAfterShot = false
        sweepCentre = position
        sweepPlan = FocusCurve.sweep(shots: sweepShots, step: stepSize).map { position + $0 }
        sweepIndex = 0
        sweepPoints = []
        sweepLog = []
        sweepFacts = nil
        phase = .sweeping(shot: 1, of: sweepPlan.count)
        session.record("Star focus: sweep of \(sweepPlan.count) shots, \(stepSize) steps apart, positions \(sweepPlan.first ?? 0) to \(sweepPlan.last ?? 0), centred on \(sweepCentre)")
        if !takeShot(moveFirst: sweepPlan[0] - position) { phase = .idle }
        publish()
    }

    @discardableResult
    private func takeShot(moveFirst steps: Int, retry: Bool = false) -> Bool {
        guard let session else { return false }
        if !retry { retries = 0 }
        partnerWait?.cancel()
        partnerWait = nil
        shotMeasured = false
        shotFiles = shotFiles.next(expect: ShotFiles.expect(writingFormat: session.conditions?.writingFormat))
        var commands = FocusStackPlan.moves(steps).map { TetherCommand.focus(steps: $0) }
        if steps != 0 && settle > 0 { commands.append(.pause(seconds: settle)) }
        commands.append(.sideShot(.starFocus, autofocus: false))
        session.clearSideShotFiles(.starFocus)
        // A sweep moves focus, which the camera does only in live view, so
        // the whole sweep stays in live view.
        var sweeping = false
        if case .sweeping = phase { sweeping = true }
        guard session.send(commands, stopLiveView: !sweeping, startLiveView: sweeping) else { return false }
        position += steps
        timeout?.cancel()
        timeout = Task { @CoreActor [weak self] in
            // Long enough for a long exposure and its download.
            try? await Task.sleep(nanoseconds: 150_000_000_000)
            guard let self, !Task.isCancelled, self.phase != .idle, self.shotFiles.files.isEmpty else { return }
            self.message = "No test shot arrived. Check the camera, its exposure and the memory card."
            self.phase = .idle
            self.publish()
        }
        return true
    }

    /// A test shot from the camera. With RAW+JPEG the shot counts as done
    /// only once both files are in, so focus doesn't move on while the RAW
    /// is still coming; then the JPEG is measured, because it opens faster.
    public func arrived(_ url: URL) {
        guard phase != .idle, !shotMeasured else { return }
        switch shotFiles.add(url) {
        case .ignored:
            session?.record("Star focus: passed over \(url.lastPathComponent), which isn't from the shot on its way")
        case .waiting:
            timeout?.cancel()
            guard partnerWait == nil else { return }
            // A K-1 DNG comes about 3.5 s after its JPEG; a Pixel Shift RAW
            // or a slow card takes longer. Without a known format, wait a little.
            let seconds: UInt64 = shotFiles.expect == .pair ? 60 : 6
            partnerWait = Task { @CoreActor [weak self] in
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.partnerWait = nil
                if self.shotFiles.expect == .pair {
                    self.session?.record("Star focus: the other half of \(self.shotFiles.name ?? "the shot") didn't come; measuring what came")
                }
                self.measureShot()
            }
        case .complete:
            timeout?.cancel()
            partnerWait?.cancel()
            partnerWait = nil
            measureShot()
        }
    }

    /// The camera took the shot command but no photo came. The shot is asked
    /// for once more; a second miss stops, so no reading lands on the wrong
    /// focus position.
    public func shotMissed() {
        guard phase != .idle, shotFiles.files.isEmpty else { return }
        timeout?.cancel()
        if retries < 1 {
            retries += 1
            session?.record("Star focus: no photo came from the shot at position \(position); taking it again")
            if !takeShot(moveFirst: 0, retry: true) { phase = .idle }
            return
        }
        var which = "The test shot"
        if case .sweeping(let shot, let total) = phase { which = "Shot \(shot) of \(total)" }
        message = "\(which) didn't come from the camera, twice, so it stopped there. Check the camera, its exposure and the memory card."
        session?.record("Star focus: no photo came twice at position \(position); stopped")
        phase = .idle
        publish()
    }

    private func measureShot() {
        guard !shotMeasured, let chosen = shotFiles.forMeasuring else { return }
        shotMeasured = true
        let box = self.box
        measuring = true
        publish()
        Task { @CoreActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> ShotResult in
                var out = ShotResult()
                out.facts = PhotoPixels.facts(chosen)
                out.preview = Preview.thumbnail(chosen, maxPixelSize: 1400)
                if let image = PhotoPixels.image(chosen) {
                    out.measurement = Self.measure(image, box: box, maxRadius: 25)
                }
                return out
            }.value
            guard let self else { return }
            self.measuring = false
            self.shotPreview = result.preview
            if case .sweeping = self.phase, self.sweepFacts == nil { self.sweepFacts = result.facts }
            var hfr: Double?
            if let m = result.measurement {
                self.measured = Measured(stars: m.reading.stars, width: m.width, height: m.height, box: box)
                self.shotBox = m.image
                hfr = m.reading.hfr
                if let hfr { self.add(hfr: hfr, stars: m.reading.stars.count, fromShot: true) }
            }
            if hfr == nil {
                self.message = result.measurement == nil
                    ? "\(chosen.lastPathComponent) couldn't be read."
                    : "No stars found in the box. Make the exposure longer, raise the ISO, or move the box onto brighter stars."
            }
            self.shotDone(hfr: hfr)
            self.publish()
        }
    }

    private struct ShotResult: @unchecked Sendable {
        var preview: PhotoPixelData?
        var measurement: BoxResult?
        var facts: PhotoFacts?
    }

    private func shotDone(hfr: Double?) {
        switch phase {
        case .idle:
            return
        case .shooting:
            if repeatShots && !stopAfterShot {
                takeShot(moveFirst: 0)
            } else {
                phase = .idle
            }
        case .sweeping:
            if let hfr {
                sweepPoints.append((position, hfr))
                sweepLog.append(StarFocusRun.Point(position: position, hfr: hfr, stars: readings.last?.stars ?? 0))
            }
            sweepIndex += 1
            if sweepIndex < sweepPlan.count && !stopAfterShot {
                phase = .sweeping(shot: sweepIndex + 1, of: sweepPlan.count)
                takeShot(moveFirst: sweepPlan[sweepIndex] - position)
            } else {
                finishSweep()
            }
        }
    }

    private func finishSweep() {
        phase = .idle
        guard let found = FocusCurve.best(sweepPoints) else {
            message = "No stars were measured in the sweep, so focus wasn't moved."
            return
        }
        best = found
        saveSweep()
        let target = Int(found.position.rounded())
        // Come back to the best place from the same side the sweep moved, so
        // play in the focus drive doesn't shift it.
        let moves = FocusCurve.returnMoves(from: position, to: target, backlash: 2 * stepSize)
        session?.send(moves.flatMap { FocusStackPlan.moves($0) }.map { TetherCommand.focus(steps: $0) }, stopLiveView: false)
        position = target
        let end = target < sweepCentre ? "near" : "far"
        let range = "\(sweepPlan.first ?? target) to \(sweepPlan.last ?? target)"
        offerResweep = found.atEdge || found.nearEdge
        if found.atEdge {
            message = "Best focus wasn't found: the smallest stars were at the \(end) end of the range (position \(target)), so it may lie beyond it. Focus is at that end now. Sweep Again Here centres a new range on it."
            session?.record("Star focus: sweep finished with the smallest stars at the \(end) end of the range (\(range)), position \(target); best focus may lie beyond it")
        } else if found.nearEdge {
            message = "Best focus is at position \(target) (star size " + String(format: "%.2f", found.hfr) + " px), next to the \(end) end of the range, so only one shot shows the stars growing on that side. Focus has moved there. Sweep Again Here checks it with shots on both sides."
            session?.record("Star focus: sweep finished, best at \(target), next to the \(end) end of the range (\(range))")
        } else {
            message = "Best focus is at position \(target) (star size " + String(format: "%.2f", found.hfr) + " px). Focus has moved there; take a test shot to check."
            session?.record("Star focus: sweep finished, best at \(target)")
        }
        if moves.isEmpty {
            session?.record("Star focus: focus is already at \(target), where the sweep ended")
        }
        publish()
    }

    /// Saves the sweep, so other apps on the engine (such as PentaxAI) can
    /// report on it.
    private func saveSweep() {
        guard !sweepLog.isEmpty else { return }
        let facts = sweepFacts ?? PhotoFacts()
        let date = Date()
        let run = StarFocusRun(fileStem: TestRunStore.stem(for: date), date: date, gear: RunGear(facts),
                               exposure: facts.exposure, iso: facts.iso, stepSize: stepSize,
                               plannedShots: sweepPlan.count, points: sweepLog)
        do {
            try TestRunStore.pentaxUtility.save(run)
            session?.record("Star focus: sweep saved for reports")
        } catch {
            session?.record("Star focus: couldn't save the sweep: \(error.localizedDescription)")
        }
    }

    private func add(hfr: Double, stars: Int, fromShot: Bool) {
        readings.append(Reading(id: nextID, hfr: hfr, stars: stars, position: position, fromShot: fromShot))
        nextID += 1
        if readings.count > Self.maxReadings { readings.removeFirst(readings.count - Self.maxReadings) }
        publish()
    }

    // MARK: Measuring

    struct BoxResult: @unchecked Sendable {
        var reading: StarReading
        var width: Int
        var height: Int
        /// The measured area, for showing.
        var image: PhotoPixelData?
    }

    nonisolated static func measure(_ image: PhotoImage, box: CGRect, maxRadius: Int) -> BoxResult? {
        guard let pixels = PhotoPixels.render(image, crop: box) else { return nil }
        let luma = StarMeasure.linearLuma(rgba: pixels.rgba, width: pixels.width, height: pixels.height)
        // An 8-bit value of 250 or more counts as clipped.
        let reading = StarMeasure.measure(luma, width: pixels.width, height: pixels.height,
                                          maxRadius: maxRadius, saturation: StarMeasure.linearTable[250])
        return BoxResult(reading: reading, width: pixels.width, height: pixels.height, image: pixels)
    }
}

// MARK: Bridge

extension StarFocusModel {
    struct StarDot: Encodable {
        let x: Double
        let y: Double
        let hfr: Double
        let saturated: Bool
    }

    struct ReadingRow: Encodable {
        let id: Int
        let hfr: Double
        let stars: Int
        let position: Int
        let fromShot: Bool
    }

    struct MeasuredState: Encodable {
        let stars: [StarDot]
        let width: Int
        let height: Int
        let box: [Double]
    }

    struct BestState: Encodable {
        let position: Double
        let hfr: Double
        let atEdge: Bool
        let nearEdge: Bool
    }

    struct State: Encodable {
        let source: String
        let box: [Double]
        let stepSize: Int
        let sweepShots: Int
        let settle: Double
        let repeatShots: Bool
        let phase: String
        let sweepShot: Int?
        let sweepOf: Int?
        let readings: [ReadingRow]
        let bestReading: ReadingRow?
        let measured: MeasuredState?
        let shotPreviewPath: String?
        let shotBoxPath: String?
        let position: Int
        let best: BestState?
        let message: String?
        let offerResweep: Bool
        let measuring: Bool
        let canShoot: Bool
    }

    private func row(_ r: Reading) -> ReadingRow {
        ReadingRow(id: r.id, hfr: r.hfr, stars: r.stars, position: r.position, fromShot: r.fromShot)
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "visible": toolVisible = args.bool("value") ?? false
        case "setSource": if let v = args.string("value"), let s = Source(rawValue: v) { source = s; publish() }
        case "setBox":
            if let a = args.point("x0", "y0"), let b = args.point("x1", "y1") { setBox(from: a, to: b) }
        case "wholeFrame": wholeFrame()
        case "setStepSize": if let v = args.int("value") { stepSize = min(Self.stepRange.upperBound, max(1, v)); publish() }
        case "setSweepShots":
            if let v = args.int("value") { sweepShots = min(Self.sweepRange.upperBound, max(Self.sweepRange.lowerBound, v)); publish() }
        case "setSettle": if let v = args.double("value") { settle = min(5, max(0, v)); publish() }
        case "setRepeat": repeatShots = args.bool("value") ?? false; publish()
        case "clear": clearReadings()
        case "zero": zeroPosition()
        case "move": if let v = args.int("steps") { move(v) }
        case "shoot": shoot()
        case "stop": stop()
        case "sweep": findBestFocus()
        default: break
        }
    }

    public func publish() {
        var phaseName = "idle"
        var shot: Int?, of: Int?
        switch phase {
        case .idle: break
        case .shooting: phaseName = "shooting"
        case .sweeping(let s, let total): phaseName = "sweeping"; shot = s; of = total
        }
        let m = measured.map { m in
            MeasuredState(stars: m.stars.map { StarDot(x: Double($0.x), y: Double($0.y), hfr: $0.hfr, saturated: $0.saturated) },
                          width: m.width, height: m.height,
                          box: [m.box.minX, m.box.minY, m.box.width, m.box.height].map { Double($0) })
        }
        if writtenVersion != imageVersion {
            writtenVersion = imageVersion
            previewPath = Preview.write(shotPreview, name: "starFocusShot")
            boxPath = Preview.write(shotBox, name: "starFocusBox", png: true)
        }
        EventSink.shared.send("state", part: partName, value: State(
            source: source.rawValue, box: [box.minX, box.minY, box.width, box.height].map { Double($0) },
            stepSize: stepSize, sweepShots: sweepShots, settle: settle, repeatShots: repeatShots,
            phase: phaseName, sweepShot: shot, sweepOf: of, readings: readings.map(row), bestReading: bestReading.map(row),
            measured: m, shotPreviewPath: previewPath, shotBoxPath: boxPath, position: position,
            best: best.map { BestState(position: $0.position, hfr: $0.hfr, atEdge: $0.atEdge, nearEdge: $0.nearEdge) },
            message: message, offerResweep: offerResweep, measuring: measuring, canShoot: session?.canShoot ?? false))
    }
}
