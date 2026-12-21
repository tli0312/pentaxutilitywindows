// Focus Stacking, ported from the Mac's Tools/FocusStack/FocusStackModel.swift.

import Foundation
import ImageKit
import PTPKit
import ToolKit

/// Focus Stacking's series: shots with the focus moved a set number of steps
/// between them, saved together in their own folder for a stacking app.
/// CameraSession owns it, so shots still arrive if you look at another tool.
@CoreActor
public final class FocusStackModel: CorePart, SideShotReceiver {
    public let partName = "focusStack"
    enum Direction: String, CaseIterable, Identifiable {
        case farther, nearer
        var id: String { rawValue }
        var title: String { self == .farther ? "Farther" : "Nearer" }
        var sign: Int { self == .farther ? 1 : -1 }
    }

    enum Phase: Equatable {
        case idle
        case shooting(shot: Int, of: Int)
        case finished
    }

    private(set) var phase: Phase = .idle
    /// Gaps between shots moved since Mark Start (signed), while measuring
    /// the range. One gap is one press of a gap button: the same focus
    /// commands the series sends between shots.
    private(set) var markedOffset: Int?
    private(set) var folder: URL?
    private(set) var files: [URL] = []
    private(set) var message: String?
    var stepSize: Int { didSet { save() } }
    var shotCount: Int { didSet { save() } }
    var direction: Direction { didSet { save() } }
    /// Seconds to wait after each focus move, for the lens and the camera to settle.
    var settle: Double { didSet { save() } }
    private(set) var stackApp: URL?

    weak var session: Session?
    /// The files of the shot on its way: with RAW+JPEG the shot counts as
    /// done only once both are in, so focus doesn't move while the RAW is
    /// still coming.
    private var shotFiles = ShotFiles(expect: .unknown)
    private var partnerWait: Task<Void, Never>?
    private var retries = 0
    private var shotHandled = false
    private var timeout: Task<Void, Never>?
    private var stopAfterShot = false
    /// Waits for the focus move and the settle time before the shot.
    private var shotTimer: Task<Void, Never>?
    /// Live view sharpness before this gap's move and after it.
    private var scoreBeforeMove: Double?
    private var scoreAfterMove: Double?
    /// What live view showed around each gap of this series.
    private var gapChecks: [FocusGapCheck] = []

    nonisolated static let stepRange = 2...60
    nonisolated static let shotRange = 2...300

    init(session: Session) {
        self.session = session
        let d = Defaults.standard
        stepSize = min(Self.stepRange.upperBound, max(Self.stepRange.lowerBound, d.object(forKey: "stackStepSize") as? Int ?? 12))
        shotCount = min(Self.shotRange.upperBound, max(2, d.object(forKey: "stackShotCount") as? Int ?? 15))
        direction = Direction(rawValue: d.string(forKey: "stackDirection") ?? "") ?? .farther
        settle = min(5, max(0, d.object(forKey: "stackSettle") as? Double ?? 1))
        if let path = d.string(forKey: "stackApp"), FileManager.default.fileExists(atPath: path) {
            stackApp = URL(fileURLWithPath: path)
        }
        session.receivers[.focusStack] = self
    }

    private func save() {
        let d = Defaults.standard
        d.set(stepSize, forKey: "stackStepSize")
        d.set(shotCount, forKey: "stackShotCount")
        d.set(direction.rawValue, forKey: "stackDirection")
        d.set(settle, forKey: "stackSettle")
    }

    var isShooting: Bool {
        if case .shooting = phase { return true }
        return false
    }

    /// Total focus steps the series covers.
    var span: Int { stepSize * (shotCount - 1) }

    // MARK: Moving focus and measuring the range

    /// Moves focus by whole gaps between shots, each sent as the very
    /// commands the series uses, so what you see in live view after one
    /// press is the move between two shots. Counted while measuring.
    func moveGaps(_ gaps: Int) {
        guard let session, !isShooting, gaps != 0 else { return }
        let sign = gaps > 0 ? 1 : -1
        let moves = (0..<abs(gaps)).flatMap { _ in FocusStackPlan.shotStep(stepSize, sign: sign) }
        session.send(moves.map { TetherCommand.focus(steps: $0) }, stopLiveView: false)
        if let offset = markedOffset { markedOffset = offset + gaps }
        publish()
    }

    /// The smallest move the KP accepts (it refuses a single step), for
    /// setting where the series starts. Not used while measuring, since the
    /// series couldn't repeat it.
    nonisolated static let fineSteps = 3

    /// A fine move, for setting where the series starts. Not used while
    /// measuring, since the series couldn't repeat it.
    func nudge(_ steps: Int) {
        guard let session, !isShooting, markedOffset == nil, steps != 0 else { return }
        session.send(FocusStackPlan.moves(steps * Self.fineSteps).map { TetherCommand.focus(steps: $0) }, stopLiveView: false)
    }

    /// Starts counting gaps from here, the first end of the range.
    func markStart() {
        markedOffset = 0
        message = nil
        publish()
    }

    func cancelMarking() {
        markedOffset = nil
        publish()
    }

    /// The second end of the range: the series will run back from here to
    /// the first end, with as many shots as the step size needs.
    func markEnd() {
        guard let offset = markedOffset else { return }
        markedOffset = nil
        guard offset != 0 else {
            message = "Focus didn't move between the two marks. Use the gap buttons to move to the other end."
            publish()
            return
        }
        direction = offset > 0 ? .nearer : .farther
        shotCount = min(Self.shotRange.upperBound, abs(offset) + 1)
        let way = direction == .nearer ? "moving nearer" : "moving farther"
        message = "The range is \(abs(offset)) gaps of \(stepSize) steps: \(shotCount) shots, \(way) from here."
        publish()
    }

    // MARK: The series

    func start() {
        guard let session, !isShooting else { return }
        guard let folder = SeriesFolder.make(in: session.settings.folderURL, tool: "Focus Stacks") else {
            message = "Couldn't make a folder in the save folder. Check it in Tether."
            publish()
            return
        }
        self.folder = folder
        files = []
        message = nil
        markedOffset = nil
        stopAfterShot = false
        gapChecks = []
        scoreBeforeMove = nil
        scoreAfterMove = nil
        session.clearSideShotFiles(.focusStack)
        let gap = FocusStackPlan.shotStep(stepSize, sign: direction.sign).map { String($0) }.joined(separator: ", ")
        session.record("Focus stack: \(shotCount) shots, \(stepSize) steps apart, \(direction.title.lowercased()), into \(folder.lastPathComponent). Each gap is the focus command(s) \(gap), after a take-up move to remove slack in the focus drive")
        take(0)
    }

    /// Stops after the shot that is on its way.
    func stop() {
        if isShooting { stopAfterShot = true }
        publish()
    }

    private func take(_ index: Int) {
        guard let session else { return }
        phase = .shooting(shot: index + 1, of: shotCount)
        publish()
        let moves: [Int]
        if index > 0 {
            moves = FocusStackPlan.shotStep(stepSize, sign: direction.sign)
            scoreBeforeMove = liveScore()
        } else {
            // Take up the slack first: a lens that last moved the other way
            // loses part of its first move to the play in its focus drive.
            moves = FocusStackPlan.takeUp(stepSize, sign: direction.sign)
            scoreBeforeMove = nil
        }
        scoreAfterMove = nil
        // The whole series is shot in live view, the only time the camera
        // moves the lens on command. The move goes first on its own, so
        // live view keeps running while the lens settles and the app can
        // see what the move did before the shot.
        let startsLive = !session.liveViewActive
        guard session.send(moves.map { TetherCommand.focus(steps: $0) }, stopLiveView: false, startLiveView: true) else {
            phase = files.isEmpty ? .idle : .finished
            publish()
            return
        }
        let wait = (startsLive ? Session.liveViewStartPause : 0) + Double(moves.count) * 0.3 + max(0.5, settle)
        shotTimer?.cancel()
        shotTimer = Task { @CoreActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !Task.isCancelled, self.isShooting else { return }
            self.shoot(index)
        }
    }

    private func shoot(_ index: Int, retry: Bool = false) {
        guard let session else { return }
        if !retry {
            retries = 0
            if index > 0 { scoreAfterMove = liveScore() }
        }
        partnerWait?.cancel()
        partnerWait = nil
        shotHandled = false
        shotFiles = shotFiles.next(expect: ShotFiles.expect(writingFormat: session.conditions?.writingFormat))
        guard session.send([.sideShot(.focusStack, autofocus: false)], stopLiveView: false, startLiveView: true) else {
            phase = files.isEmpty ? .idle : .finished
            publish()
            return
        }
        timeout?.cancel()
        timeout = Task { @CoreActor [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            guard let self, !Task.isCancelled, self.isShooting, self.shotFiles.files.isEmpty else { return }
            self.message = "No photo arrived for shot \(index + 1). Check the camera and the memory card. The shots so far are kept."
            self.phase = self.files.isEmpty ? .idle : .finished
            self.publish()
        }
    }

    /// Notes what live view showed around the gap before shot `shot`, now
    /// that the shot is in and live view is back.
    private func checkGap(shot: Int) {
        guard shot > 1, let before = scoreBeforeMove, let after = scoreAfterMove, let now = liveScore() else { return }
        let check = FocusGapCheck(beforeMove: before, afterMove: after, afterShot: now)
        gapChecks.append(check)
        let note = check.cameBack ? "went back after the shot" : (check.moveShowed ? "held through the shot" : "no visible change")
        session?.record("Focus stack gap \(shot - 1): live view sharpness \(Self.format(before)) before the move, \(Self.format(after)) after it, \(Self.format(now)) after the shot (\(note))")
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    /// Sharpness of the newest live view frame, for comparing frames of the
    /// same scene. Nil when live view has no frame.
    private func liveScore() -> Double? {
        guard let frame = ToolModels.liveView?.lastFrame else { return nil }
        return Self.sharpness(of: frame)
    }

    nonisolated static func sharpness(of image: PhotoPixelData) -> Double? {
        guard let small = PhotoPixels.scaled(image, maxPixelSize: 320), small.width >= 3, small.height >= 3 else { return nil }
        return Sharpness.score(luma: small.luma, width: small.width, height: small.height)
    }

    /// A shot from the camera. With RAW+JPEG the shot counts as done only
    /// once both files are in (a K-1 DNG comes about 3.5 s after its JPEG),
    /// so focus doesn't move for the next shot while the RAW is coming.
    public func arrived(_ url: URL) {
        guard let folder else { return }
        guard let moved = SeriesFolder.move(url, into: folder) else {
            message = "Couldn't move \(url.lastPathComponent) into the stack folder."
            publish()
            return
        }
        files.append(moved)
        publish()
        guard isShooting, !shotHandled else { return }
        switch shotFiles.add(moved, cameraName: url) {
        case .ignored:
            session?.record("Focus stack: passed over \(url.lastPathComponent), which isn't from the shot on its way")
        case .waiting:
            timeout?.cancel()
            guard partnerWait == nil else { return }
            let seconds: UInt64 = shotFiles.expect == .pair ? 60 : 6
            partnerWait = Task { @CoreActor [weak self] in
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.partnerWait = nil
                if self.shotFiles.expect == .pair {
                    self.session?.record("Focus stack: the other half of \(self.shotFiles.name ?? "the shot") didn't come; going on")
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

    private func shotComplete() {
        guard case .shooting(let shot, let total) = phase, !shotHandled else { return }
        shotHandled = true
        checkGap(shot: shot)
        if shot >= total || stopAfterShot {
            finish(stoppedEarly: shot < total)
        } else {
            take(shot)
        }
    }

    /// The camera took the shot command but no photo came. The shot is asked
    /// for once more, without moving focus; a second miss stops the series,
    /// so the stack has no gap in it that nobody knows about.
    public func shotMissed() {
        guard case .shooting(let shot, _) = phase, !shotHandled, shotFiles.files.isEmpty else { return }
        timeout?.cancel()
        if retries < 1 {
            retries += 1
            session?.record("Focus stack: no photo came from shot \(shot); taking it again")
            shoot(shot - 1, retry: true)
            return
        }
        shotTimer?.cancel()
        message = "Shot \(shot) didn't come from the camera, twice, so the series stopped there. Check the camera and the memory card. The shots so far are kept."
        session?.record("Focus stack: no photo came twice at shot \(shot); stopped")
        phase = files.isEmpty ? .idle : .finished
        publish()
    }

    private func finish(stoppedEarly: Bool) {
        phase = .finished
        stopAfterShot = false
        shotTimer?.cancel()
        partnerWait?.cancel()
        partnerWait = nil
        var notes: [String] = []
        if stoppedEarly { notes.append("Stopped after \(shotsTaken) shots.") }
        let verdict = FocusGapCheck.verdict(gapChecks)
        switch verdict {
        case .cameBack:
            notes.append("Live view showed each focus move, but after most shots the picture went back to how it looked before the move. The camera seems to put the lens back, or refocus, when it shoots, so the shots may all be focused alike.")
        case .noVisibleMove:
            notes.append("Live view barely changed between shots, so each gap may be too small for this lens and distance. Try more steps between shots.")
        case .held, .unclear:
            break
        }
        message = notes.isEmpty ? nil : notes.joined(separator: " ")
        let shown = gapChecks.filter { $0.moveShowed }.count
        let back = gapChecks.filter { $0.cameBack }.count
        session?.record("Focus stack finished: \(files.count) files. Live view check: \(gapChecks.count) gaps measured, \(shown) changed the picture, \(back) went back after the shot (\(verdict))")
        publish()
    }

    /// How many shots the series has, counting a RAW+JPEG pair once.
    var shotsTaken: Int {
        Set(files.map { $0.deletingPathExtension().lastPathComponent }).count
    }

    /// Moves focus back to where the series started.
    func returnToStart() {
        guard let session, !isShooting else { return }
        let shots = shotsTaken
        guard shots > 1 else { return }
        let back = FocusStackPlan.back(stepSize, sign: direction.sign, gaps: shots - 1)
        session.send(back.map { TetherCommand.focus(steps: $0) }, stopLiveView: false)
    }

    // MARK: Handing the stack on

    /// RAW files when the series has them, otherwise JPEGs.
    var rawFiles: [URL] { files.filter { ImageFormats.isRaw($0) } }
    var jpegFiles: [URL] { files.filter { !ImageFormats.isRaw($0) } }



}

// MARK: Bridge

extension FocusStackModel {
    struct State: Encodable {
        let phase: String
        let shot: Int?
        let of: Int?
        let markedOffset: Int?
        let folder: String?
        let files: [String]
        let shotsTaken: Int
        let rawCount: Int
        let jpegCount: Int
        let message: String?
        let stepSize: Int
        let shotCount: Int
        let direction: String
        let settle: Double
        let span: Int
        let stackApp: String?
        let stackAppName: String?
        let canShoot: Bool
        let liveViewActive: Bool
    }

    func openInStackApp(raw: Bool) {
        let list = raw ? rawFiles : jpegFiles
        guard let app = stackApp, !list.isEmpty else { return }
        let process = Process()
        process.executableURL = app
        process.arguments = list.map { $0.path }
        do {
            try process.run()
        } catch {
            message = "Couldn't open the files: \(error.localizedDescription)"
            publish()
        }
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "moveGaps": if let v = args.int("gaps") { moveGaps(v) }
        case "nudge": if let v = args.int("steps") { nudge(v) }
        case "markStart": markStart()
        case "cancelMarking": cancelMarking()
        case "markEnd": markEnd()
        case "start": start()
        case "stop": stop()
        case "returnToStart": returnToStart()
        case "setStepSize": if let v = args.int("value") { stepSize = min(Self.stepRange.upperBound, max(Self.stepRange.lowerBound, v)); publish() }
        case "setShotCount": if let v = args.int("value") { shotCount = min(Self.shotRange.upperBound, max(2, v)); publish() }
        case "setDirection": if let v = args.string("value"), let d = Direction(rawValue: v) { direction = d; publish() }
        case "setSettle": if let v = args.double("value") { settle = min(5, max(0, v)); publish() }
        case "setStackApp":
            if let url = args.url("path") {
                stackApp = url
                Defaults.standard.set(url.path, forKey: "stackApp")
                publish()
            }
        case "openRaw": openInStackApp(raw: true)
        case "openJpeg": openInStackApp(raw: false)
        case "dismissMessage": message = nil; publish()
        default: break
        }
    }

    public func publish() {
        var phaseName = "idle"
        var shot: Int?, of: Int?
        switch phase {
        case .idle: break
        case .shooting(let s, let total): phaseName = "shooting"; shot = s; of = total
        case .finished: phaseName = "finished"
        }
        EventSink.shared.send("state", part: partName, value: State(
            phase: phaseName, shot: shot, of: of, markedOffset: markedOffset, folder: folder?.path,
            files: files.map { $0.path }, shotsTaken: shotsTaken, rawCount: rawFiles.count, jpegCount: jpegFiles.count,
            message: message, stepSize: stepSize, shotCount: shotCount, direction: direction.rawValue, settle: settle,
            span: span, stackApp: stackApp?.path, stackAppName: stackApp?.deletingPathExtension().lastPathComponent,
            canShoot: session?.canShoot ?? false, liveViewActive: session?.liveViewActive ?? false))
    }
}
