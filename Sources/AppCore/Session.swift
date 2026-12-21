// The one object that owns the camera connection, ported from the Mac's
// Camera/CameraSession.swift: the camera watcher, the tethering engine, the
// log and the recent photos. Every tool goes through it, so only one thing
// sends commands at a time. The window and viewer parts of the Mac class
// live in the WinUI app; this side publishes state as JSON.

import CameraKitWin
import Foundation
import ImageKit
import PTPKit
import ToolKit

/// What a tool hears from the session about its side shots.
@CoreActor
public protocol SideShotReceiver: AnyObject {
    func arrived(_ url: URL)
    func shotMissed()
    func downloadFailed()
}

public extension SideShotReceiver {
    func shotMissed() {}
    func downloadFailed() {}
}

@CoreActor
public final class Session: CorePart {
    public static let shared = Session()
    public let partName = "session"

    public enum Mode: String, Encodable {
        case searching, connecting, tethered, basic, stopped
    }

    public struct LoggedPhoto: Encodable {
        public let name: String
        public let detail: String
        public let path: String?
    }

    public let settings: AppSettings
    /// The bodies seen on this PC, told apart by a salted hash of the serial.
    public let bodies = BodyRegistry()
    public let log: FileLog

    public private(set) var mode: Mode = .searching
    public private(set) var statusText = "Starting…"
    public private(set) var camera: CameraSummary?
    public private(set) var conditions: PentaxConditions?
    public private(set) var controls: [ExposureControl] = []
    public private(set) var captureState: CaptureState = .idle
    public private(set) var recentPhotos: [LoggedPhoto] = []
    public private(set) var problem: String?
    public private(set) var stuckPhoto = false
    public private(set) var liveViewActive = false
    public private(set) var cameraInfo: CameraInfoReport?
    public private(set) var readingCameraInfo = false
    public private(set) var clock: CameraClockReading?
    public private(set) var settingClock = false
    public private(set) var lastReportURL: URL?
    public private(set) var intervalRemaining: Int?
    public private(set) var focusCheck = FocusCheckState()

    /// Tools that take side shots, by kind.
    public var receivers: [SideShot: SideShotReceiver] = [:]
    /// Called for every ordinary photo saved (Film Scanning, Pixel Shift, Health Log).
    public var photoListeners: [(URL) -> Void] = []
    /// Called when a camera connects or Camera Info is read (Health Log).
    public var connectListeners: [(CameraSummary) -> Void] = []
    public var cameraInfoListeners: [(CameraInfoReport) -> Void] = []
    /// Called with each live view frame (Live View, Film Scanning, Star Focus).
    public var liveViewListeners: [(Data) -> Void] = []
    public var liveViewActiveListeners: [(Bool) -> Void] = []

    private var watcher: CameraWatcher?
    private var device: PortableDevice?
    private var transport: WPDTransport?
    private var engine: TetherEngine?
    private var loggingTransport: LoggingTransport?
    private var engineTask: Task<Void, Never>?
    private var intervalTask: Task<Void, Never>?
    private var started = false
    /// Events from an engine that has since been replaced are ignored.
    private var generation = 0
    private var focusCheckURLs: [URL] = []
    private var focusCheckLoad: Task<Void, Never>?

    public static var sideShotFolder: URL { AppFolders.cache }

    private init() {
        settings = AppSettings()
        log = FileLog()
    }

    public var hasCamera: Bool { device != nil }
    public var canShoot: Bool { mode == .tethered }
    public var isTethered: Bool { mode == .tethered }

    // MARK: Logging

    public func record(_ line: String) {
        log.write(line)
        EventSink.shared.log(line)
    }

    nonisolated func makeLogClosure() -> @Sendable (String) -> Void {
        // The shared engine's lines were written for the Mac; on Windows the
        // computer is a PC.
        { line in
            let text = line.replacingOccurrences(of: " from the Mac", with: " from the PC")
            Task { @CoreActor in Session.shared.record(text) }
        }
    }

    // MARK: Lifecycle

    public func start() {
        guard !started else { return }
        started = true
        record(SystemInfo.summary)
        record("Save folder: \(settings.folderURL.displayPath)")
        record("Log file: \(log.url.displayPath)")
        for line in PortableDevices.usbReport().split(separator: "\n") { record(String(line)) }
        SideShot.allCases.forEach(clearSideShotFiles)
        let watcher = CameraWatcher { event in
            Task { @CoreActor in Session.shared.handle(event) }
        }
        self.watcher = watcher
        statusText = "Looking for a Pentax camera on USB…"
        watcher.start()
        publish()
    }

    private func handle(_ event: CameraWatcher.Event) {
        switch event {
        case .found(let found):
            device = found
            mode = .connecting
            record("Using \(found.logDescription)")
            startEngine(on: found)
        case .removed:
            record("Camera disconnected")
            cameraGone()
        case .ignored(let note):
            record(note)
        case .failed(let message):
            record("Couldn't list cameras: \(message)")
            statusText = "Windows Portable Devices isn't answering"
        }
        publish()
    }

    private func cameraGone() {
        stopInterval()
        engineTask?.cancel()
        let oldEngine = engine
        Task { await oldEngine?.stop() }
        engine = nil
        transport?.close()
        transport = nil
        generation += 1
        device = nil
        camera = nil
        conditions = nil
        controls = []
        captureState = .idle
        setLiveViewActive(false)
        cameraInfo = nil
        readingCameraInfo = false
        settingClock = false
        clock = nil
        if focusCheck.state == "waiting" { focusCheck = FocusCheckState() }
        mode = .searching
        statusText = "Looking for a Pentax camera on USB…"
    }

    private func startEngine(on device: PortableDevice) {
        engineTask?.cancel()
        transport?.close()
        let logLine = makeLogClosure()
        let wpd: WPDTransport
        do {
            wpd = try WPDTransport(path: device.path)
        } catch {
            mode = .stopped
            statusText = "Couldn't open the camera"
            showProblem("Couldn't open the camera: \(error). Quit IMAGE Transmitter, Photos and other photo apps, then choose Camera > Reconnect.")
            return
        }
        transport = wpd
        let vendorOps = wpd.vendorOperations
        if !vendorOps.isEmpty {
            record("Vendor operations Windows lists for the camera: " + vendorOps.map { String(format: "0x%04X", $0) }.joined(separator: " "))
        }
        let logged = LoggingTransport(wpd, log: logLine)
        logged.verbose = settings.values.verboseLogging
        loggingTransport = logged
        generation += 1
        let myGeneration = generation
        let engine = TetherEngine(transport: logged, usbProductID: device.usbProductID, config: engineConfig(),
                                  log: logLine,
                                  emit: { event in
                                      Task { @CoreActor in Session.shared.handle(event, generation: myGeneration) }
                                  })
        self.engine = engine
        mode = .connecting
        engineTask = Task.detached { await engine.run() }
    }

    public func engineConfig() -> EngineConfig {
        EngineConfig(folder: settings.folderURL, blockSize: max(64, settings.values.blockSizeKB) * 1024,
                     reverseFocus: settings.values.reverseFocus, sideShotFolder: Session.sideShotFolder)
    }

    /// Call after a setting changes.
    public func settingsChanged() {
        ToolModels.viewer?.saveFolderChanged()
        loggingTransport?.verbose = settings.values.verboseLogging
        let config = engineConfig()
        Task { await engine?.update(config) }
        publish()
    }

    private func handle(_ event: TetherEvent, generation eventGeneration: Int) {
        guard eventGeneration == generation else { return }
        switch event {
        case .status(let text):
            statusText = text
        case .connected(let summary):
            camera = summary
            clock = nil
            connectListeners.forEach { $0(summary) }
            if settings.values.setClockOnConnect, let engine {
                settingClock = true
                record("Setting the camera clock to the PC's time, as set in Camera Info")
                Task { await engine.enqueue(.setClock) }
            }
            mode = summary.vendorMode ? .tethered : .basic
            statusText = summary.vendorMode ? "Ready" : "Basic mode: reading only"
            if !summary.vendorMode {
                record("Basic mode: Camera Info can read this camera, but shooting needs Pentax control mode")
            }
        case .conditions(let c):
            conditions = c
        case .controls(let list):
            controls = list
        case .properties:
            break
        case .capture(let state):
            captureState = state
        case .photoSaved(let photo):
            let mb = Double(photo.bytes) / 1_048_576
            addPhoto(name: photo.url.lastPathComponent, detail: String(format: "%.1f MB in %.1f s", mb, photo.seconds), url: photo.url)
            problem = nil
            photoListeners.forEach { $0(photo.url) }
        case .sideShotSaved(let kind, let photo):
            if kind == .focusCheck {
                record("Focus check shot ready: \(photo.url.lastPathComponent)")
                focusCheckArrived(photo.url)
            } else {
                if kind != .starFocus { record("\(kind.what) ready: \(photo.url.lastPathComponent)") }
                receivers[kind]?.arrived(photo.url)
            }
        case .shotMissed(let kind):
            switch kind {
            case .starFocus?, .lensTest?, .focusStack?:
                receivers[kind!]?.shotMissed()
            case let other?:
                showProblem("\(other.what) didn't come from the camera. Check the camera, its exposure and the memory card.")
            case nil:
                break
            }
        case .cameraInfo(let report):
            cameraInfo = report
            readingCameraInfo = false
            cameraInfoListeners.forEach { $0(report) }
        case .clock(let reading):
            clock = reading
            if settingClock {
                settingClock = false
                if reading.justSet {
                    record("Camera clock set to the PC's time" + (reading.offset.map { String(format: " (now %+.0f s)", $0) } ?? ""))
                } else if let problem = reading.problem {
                    showProblem(problem)
                }
            }
        case .liveViewFrame(let data):
            liveViewListeners.forEach { $0(data) }
            // Frames go out on their own, not inside the session state.
            return
        case .liveViewActive(let on):
            setLiveViewActive(on)
        case .problem(let message):
            showProblem(message)
        case .stuckPhoto(let stuck):
            stuckPhoto = stuck
            if stuck { receivers[.fineTune]?.downloadFailed() }
        case .diagnosticsReport(let text):
            lastReportURL = log.writeReport(text, prefix: "CameraCheck")
            record("Camera check saved to \(lastReportURL?.displayPath ?? "(not saved)")")
            log.write("\n" + text)
            statusText = "Camera check saved"
        case .stopped(let reason):
            stopInterval()
            setLiveViewActive(false)
            readingCameraInfo = false
            settingClock = false
            if focusCheck.state == "waiting" { focusCheck = FocusCheckState() }
            captureState = .idle
            if let reason { showProblem(reason + " Choose Camera > Reconnect to try again.") }
            mode = .stopped
            statusText = "Not connected"
            engine = nil
        }
        publish()
    }

    private func setLiveViewActive(_ on: Bool) {
        let changed = liveViewActive != on
        liveViewActive = on
        if changed { liveViewActiveListeners.forEach { $0(on) } }
    }

    private func addPhoto(name: String, detail: String, url: URL?) {
        recentPhotos.insert(LoggedPhoto(name: name, detail: detail, path: url?.path), at: 0)
        if recentPhotos.count > 30 { recentPhotos.removeLast(recentPhotos.count - 30) }
    }

    public func showProblem(_ message: String) {
        problem = message
        record("PROBLEM: \(message)")
        publish()
    }

    public func dismissProblem() {
        problem = nil
        publish()
    }

    // MARK: Commands

    public func takePhoto() {
        guard mode == .tethered else {
            record("Take Photo needs Pentax control mode")
            return
        }
        let af = settings.values.autofocusOnCapture
        Task { await engine?.enqueue(.capture(autofocus: af)) }
    }

    public func autofocus() { Task { await engine?.enqueue(.autofocusOnly) } }

    public func focus(steps: Int) { send([.focus(steps: steps)]) }

    public func setControl(code: UInt16, value: Int64) {
        guard let control = controls.first(where: { $0.code == code }) else { return }
        record("Setting \(control.title) to \(ExposureControl.label(control.kind, value, allowed: control.allowed))")
        Task { await engine?.enqueue(.setProperty(code: code, value: value)) }
    }

    public func refreshControls() { Task { await engine?.enqueue(.refreshControls) } }

    public func setLiveView(_ on: Bool) { Task { await engine?.enqueue(.liveView(on)) } }

    // MARK: Focus check

    public struct FocusCheckState: Encodable {
        /// idle, waiting, loading, ready or failed
        public var state = "idle"
        public var name: String?
        /// A JPEG of the whole photo, upright, at full resolution.
        public var imagePath: String?
        public var width: Int?
        public var height: Int?
        public var message: String?
    }

    public func takeFocusCheck() {
        guard isTethered else {
            showProblem("The focus check shot needs Pentax control mode.")
            return
        }
        focusCheckLoad?.cancel()
        clearSideShotFiles(.focusCheck)
        focusCheckURLs = []
        focusCheck = FocusCheckState(state: "waiting")
        record("Taking a focus check shot")
        Task { await engine?.enqueue(.sideShot(.focusCheck, autofocus: false)) }
        publish()
    }

    public func dismissFocusCheck() {
        focusCheckLoad?.cancel()
        focusCheck = FocusCheckState()
        publish()
    }

    /// Shows the JPEG of a RAW+JPEG pair when there is one: it opens faster
    /// and is what the camera itself shows.
    private func focusCheckArrived(_ url: URL) {
        focusCheckURLs.append(url)
        let jpeg = focusCheckURLs.first { !ImageFormats.isRaw($0) }
        let chosen = jpeg ?? url
        if focusCheck.state == "ready", focusCheck.name == chosen.lastPathComponent { return }
        if focusCheck.state == "ready", let name = focusCheck.name, !ImageFormats.isRaw(URL(fileURLWithPath: name)) { return }
        focusCheck = FocusCheckState(state: "loading", name: chosen.lastPathComponent)
        focusCheckLoad?.cancel()
        let folder = engineConfig().folder(for: .focusCheck)
        focusCheckLoad = Task { @CoreActor in
            let loaded = await Task.detached(priority: .userInitiated) { () -> (String, Int, Int)? in
                Preview.uprightJPEG(of: chosen, in: folder)
            }.value
            guard !Task.isCancelled else { return }
            if let (path, w, h) = loaded {
                self.focusCheck = FocusCheckState(state: "ready", name: chosen.lastPathComponent, imagePath: path, width: w, height: h)
            } else {
                self.focusCheck = FocusCheckState(state: "failed", name: chosen.lastPathComponent,
                                                  message: "Couldn't open \(chosen.lastPathComponent).")
            }
            self.publish()
        }
    }

    public func clearSideShotFiles(_ kind: SideShot) {
        let fm = FileManager.default
        let folder = engineConfig().folder(for: kind)
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for item in items { try? fm.removeItem(at: item) }
    }

    // MARK: Side shots

    /// Takes a photo for a tool. Stops live view first, because the dark
    /// frame needs the shutter closed and the AF test needs the viewfinder's AF.
    @discardableResult
    public func takeSideShot(_ kind: SideShot, autofocus: Bool, focusOffFirst: Int = 0, clearFirst: Bool = true) -> Bool {
        guard isTethered, let engine else {
            showProblem("This needs a camera in Pentax control mode.")
            return false
        }
        if clearFirst { clearSideShotFiles(kind) }
        record("Taking \(kind.what.prefix(1).lowercased() + kind.what.dropFirst())")
        let wasLive = liveViewActive
        Task {
            if focusOffFirst != 0 {
                if !wasLive {
                    await engine.enqueue(.liveView(true))
                    await engine.enqueue(.pause(seconds: Self.liveViewStartPause))
                }
                await engine.enqueue(.focus(steps: focusOffFirst))
                await engine.enqueue(.pause(seconds: 0.5))
                await engine.enqueue(.liveView(false))
                await engine.enqueue(.pause(seconds: Self.liveViewStopPause))
            } else if wasLive {
                await engine.enqueue(.liveView(false))
                await engine.enqueue(.pause(seconds: Self.liveViewStopPause))
            }
            await engine.enqueue(.sideShot(kind, autofocus: autofocus))
        }
        return true
    }

    public static let liveViewStartPause = 1.5
    public static let liveViewStopPause = 1.0

    /// Sends a tool's commands to the camera in order (CameraSession.send on the Mac).
    @discardableResult
    public func send(_ commands: [TetherCommand], stopLiveView: Bool = true, startLiveView: Bool = false) -> Bool {
        guard isTethered, let engine else {
            showProblem("This needs a camera in Pentax control mode.")
            return false
        }
        let movesFocus = commands.contains { command in
            if case .focus = command { return true }
            return false
        }
        let live = liveViewActive
        let keepLive = movesFocus || startLiveView
        let stop = stopLiveView && live && !keepLive
        let start = keepLive && !live
        if start { record("Starting live view, since the camera moves focus only in live view") }
        Task {
            if stop { await engine.enqueue(.liveView(false)) }
            if start {
                await engine.enqueue(.liveView(true))
                await engine.enqueue(.pause(seconds: Self.liveViewStartPause))
            }
            for command in commands { await engine.enqueue(command) }
        }
        return true
    }

    // MARK: Camera Info

    public func readCameraInfo() {
        guard let engine else { return }
        readingCameraInfo = true
        Task {
            await engine.enqueue(.readCameraInfo)
            await engine.enqueue(.readClock)
        }
        publish()
    }

    public func readClock() {
        guard let engine else { return }
        Task { await engine.enqueue(.readClock) }
    }

    /// Sets the camera's date and time to the PC's local time.
    public func setClock() {
        guard let engine, !settingClock else { return }
        settingClock = true
        record("Setting the camera clock to the PC's time")
        Task { await engine.enqueue(.setClock) }
        publish()
    }

    public func discardStuckPhoto() { Task { await engine?.enqueue(.discardStuckPhoto) } }

    public func runCameraCheck() {
        guard let engine else {
            showProblem("Connect the camera first.")
            return
        }
        var environment = SystemInfo.summary
        if let device { environment += "\nWindows portable device: \(device.logDescription)" }
        environment += "\n" + PortableDevices.usbReport()
        statusText = "Running camera check…"
        Task { await engine.enqueue(.diagnostics(environment: environment)) }
        publish()
    }

    public func reconnect() {
        record("Reconnecting")
        problem = nil
        stopInterval()
        let oldTask = engineTask
        let oldEngine = engine
        engine = nil
        generation += 1
        Task { @CoreActor in
            await oldEngine?.stop()
            _ = await oldTask?.value
            self.transport?.close()
            self.transport = nil
            if let device = self.device {
                self.mode = .connecting
                self.startEngine(on: device)
            } else {
                self.mode = .searching
                self.statusText = "Looking for a Pentax camera on USB…"
                self.watcher?.rescan()
            }
            self.publish()
        }
    }

    public func disconnect() {
        record("Disconnecting")
        stopInterval()
        let oldTask = engineTask
        let oldEngine = engine
        engine = nil
        generation += 1
        Task { @CoreActor in
            await oldEngine?.stop()
            _ = await oldTask?.value
            self.transport?.close()
            self.transport = nil
            self.mode = .stopped
            self.statusText = "Disconnected. Choose Camera > Reconnect to connect again."
            self.publish()
        }
    }

    /// Leaves live view and vendor mode before the app quits, so the camera
    /// goes back to normal. Gives up after 4 seconds.
    public func shutdown() async {
        stopInterval()
        watcher?.stop()
        SideShot.allCases.forEach(clearSideShotFiles)
        if let engine, let task = engineTask {
            record("Quitting: returning the camera to normal")
            await engine.stop()
            let finished = await withTaskGroup(of: Bool.self, returning: Bool.self) { group in
                group.addTask { _ = await task.value; return true }
                group.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000); return false }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            if !finished { record("Camera didn't answer in time; quitting anyway") }
        }
        transport?.close()
        transport = nil
        log.flush()
    }

    // MARK: Interval shooting

    public func startInterval() {
        guard canShoot else { return }
        stopInterval()
        let seconds = max(2, settings.values.intervalSeconds)
        let count = max(1, settings.values.intervalCount)
        record("Interval shooting: \(count) photos, every \(seconds) s")
        intervalRemaining = count
        intervalTask = Task { @CoreActor in
            for shot in 1...count {
                if Task.isCancelled { break }
                self.intervalRemaining = count - shot + 1
                self.publish()
                self.takePhoto()
                if shot == count { break }
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            }
            self.intervalRemaining = nil
            self.publish()
        }
        publish()
    }

    public func stopInterval() {
        intervalTask?.cancel()
        intervalTask = nil
        intervalRemaining = nil
    }

    // MARK: Commands from the app

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "start": start()
        case "takePhoto": takePhoto()
        case "autofocus": autofocus()
        case "focus": focus(steps: args.int("steps") ?? 0)
        case "setControl":
            if let code = args.int("code"), let value = args.double("value") { setControl(code: UInt16(code), value: Int64(value)) }
        case "refreshControls": refreshControls()
        case "liveView": setLiveView(args.bool("on") ?? false)
        case "focusCheck": takeFocusCheck()
        case "dismissFocusCheck": dismissFocusCheck()
        case "readCameraInfo": readCameraInfo()
        case "setClock": setClock()
        case "discardStuckPhoto": discardStuckPhoto()
        case "cameraCheck": runCameraCheck()
        case "reconnect": reconnect()
        case "disconnect": disconnect()
        case "startInterval": startInterval()
        case "stopInterval": stopInterval(); publish()
        case "dismissProblem": dismissProblem()
        case "settings":
            let oldFolder = settings.values.folderPath
            settings.apply(args)
            if settings.values.folderPath != oldFolder { record("Save folder: \(settings.folderURL.displayPath)") }
            settingsChanged()
        case "record": if let line = args.string("line") { record(line) }
        default: record("Unknown session command \(action)")
        }
    }

    // MARK: State for the app

    public func publish() {
        EventSink.shared.send("state", part: partName, value: SessionState(self))
    }
}

/// The session as the app sees it.
struct SessionState: Encodable {
    /// As the Mac's CameraInfoTool.cardLines.
    static func cardLines(_ info: CameraInfoReport) -> [String] {
        guard info.storageReadable else { return ["The camera didn't say"] }
        var lines = info.storages.map { card -> String in
            let name = card.storageDescription.isEmpty ? "Slot \(card.slot)" : card.storageDescription
            var line = "\(name): \(fileSize(card.freeBytes)) free of \(fileSize(card.maxCapacity))"
            switch card.photosLeft(typicalPhotoBytes: info.knownModel?.typicalRawBytes) {
            case .camera(let count):
                line += ", about \(grouped(count)) more photos"
            case .estimate(let count):
                line += ", roughly \(grouped(count)) more RAW photos (estimated from the free space)"
            case nil:
                break
            }
            if card.isReadOnly { line += ", locked" }
            return line
        }
        if info.emptySlots > 0 { lines.append(info.emptySlots == 1 ? "1 empty slot" : "\(info.emptySlots) empty slots") }
        return lines.isEmpty ? ["No card"] : lines
    }

    /// Sizes as the Mac's ByteCountFormatter writes them for files (1000-based).
    static func fileSize(_ bytes: UInt64) -> String {
        let units = ["bytes", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1000 && unit < units.count - 1 { value /= 1000; unit += 1 }
        if unit == 0 { return "\(bytes) bytes" }
        let text = value >= 100 ? String(format: "%.0f", value) : String(format: "%.1f", value)
        return text.replacingOccurrences(of: ".0", with: "") + " " + units[unit]
    }

    static func grouped(_ n: Int) -> String {
        let digits = String(n)
        var out = ""
        for (i, ch) in digits.reversed().enumerated() {
            if i > 0 && i % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return String(out.reversed())
    }

    struct Camera: Encodable {
        let displayName: String
        let deviceModel: String
        let firmware: String
        let modelName: String?
        let vendorMode: Bool
        let canInitiateCapture: Bool
        let tested: Bool
        let focusFamily: String?
    }

    struct Conditions: Encodable {
        let exposureMode: UInt32
        let exposureModeName: String
        let isBusy: Bool
        let isMovieMode: Bool
        let isContinuousDrive: Bool
        let afMode: UInt32
        let writingFormat: UInt32?
        let apertureText: String?
        let exposureCompText: String?
        let iso: UInt32
        let changeable: UInt32
    }

    struct Control: Encodable {
        let kind: String
        let code: UInt16
        let title: String
        let current: Int64
        let currentLabel: String
        let allowed: [Int64]
        let labels: [String]
        let changeable: Bool
    }

    struct Capture: Encodable {
        let state: String
        let name: String?
        let received: Int?
    }

    struct Info: Encodable {
        let manufacturer: String
        let model: String
        let firmware: String
        let vendorExtension: String
        let operationCount: Int
        let propertyCount: Int
        let knownModel: String?
        let knownModelTested: Bool
        let vendorMode: Bool
        let batteryPercent: Int?
        let batteryCurrent: Int64?
        let batteryMinimum: Int64?
        let batteryMaximum: Int64?
        let storages: [Storage]
        let emptySlots: Int
        let storageReadable: Bool
        let readAt: Date
        /// The memory cards, one line each, as the Mac's Camera Info shows them.
        let cardLines: [String]
    }

    struct Storage: Encodable {
        let id: UInt32
        let description: String
        let maxCapacity: UInt64
        let freeBytes: UInt64
        let freeImages: UInt32?
    }

    struct Clock: Encodable {
        let text: String?
        let date: Date?
        let readAt: Date
        let listed: Bool
        let writable: Bool?
        let problem: String?
        let justSet: Bool
        let offset: Double?
    }

    let mode: Session.Mode
    let statusText: String
    let camera: Camera?
    let conditions: Conditions?
    let controls: [Control]
    let capture: Capture
    let recentPhotos: [Session.LoggedPhoto]
    let problem: String?
    let stuckPhoto: Bool
    let liveViewActive: Bool
    let focusCheck: Session.FocusCheckState
    let cameraInfo: Info?
    let readingCameraInfo: Bool
    let clock: Clock?
    let settingClock: Bool
    let lastReportPath: String?
    let logPath: String
    let intervalRemaining: Int?
    let canShoot: Bool
    let isTethered: Bool
    let hasCamera: Bool
    let settings: SettingsValues

    @CoreActor
    init(_ s: Session) {
        mode = s.mode
        statusText = s.statusText
        camera = s.camera.map {
            Camera(displayName: $0.displayName, deviceModel: $0.deviceModel, firmware: $0.firmware, modelName: $0.model?.name,
                   vendorMode: $0.vendorMode, canInitiateCapture: $0.canInitiateCapture,
                   tested: $0.model?.testedWithPentaxTether ?? false, focusFamily: $0.model?.focusFamily.rawValue)
        }
        conditions = s.conditions.map {
            Conditions(exposureMode: $0.exposureMode, exposureModeName: $0.exposureModeName, isBusy: $0.isBusy,
                       isMovieMode: $0.isMovieMode, isContinuousDrive: $0.isContinuousDrive, afMode: $0.afMode,
                       writingFormat: $0.writingFormat, apertureText: $0.apertureText, exposureCompText: $0.exposureCompText,
                       iso: $0.iso, changeable: $0.changeable)
        }
        controls = s.controls.map {
            Control(kind: $0.kind.rawValue, code: $0.code, title: $0.title, current: $0.current, currentLabel: $0.currentLabel,
                    allowed: $0.allowed, labels: $0.labels, changeable: $0.changeable)
        }
        switch s.captureState {
        case .idle: capture = Capture(state: "idle", name: nil, received: nil)
        case .waitingForCamera: capture = Capture(state: "waiting", name: nil, received: nil)
        case .downloading(let name, let received): capture = Capture(state: "downloading", name: name, received: received)
        }
        recentPhotos = s.recentPhotos
        problem = s.problem
        stuckPhoto = s.stuckPhoto
        liveViewActive = s.liveViewActive
        focusCheck = s.focusCheck
        cameraInfo = s.cameraInfo.map { r in
            Info(manufacturer: r.manufacturer, model: r.model, firmware: r.firmware, vendorExtension: r.vendorExtension,
                 operationCount: r.operationCount, propertyCount: r.propertyCount, knownModel: r.knownModel?.name,
                 knownModelTested: r.knownModel?.testedWithPentaxTether ?? false, vendorMode: r.vendorMode, batteryPercent: r.battery?.percent, batteryCurrent: r.battery?.current,
                 batteryMinimum: r.battery?.minimum, batteryMaximum: r.battery?.maximum,
                 storages: r.storages.map { Storage(id: $0.id, description: $0.storageDescription, maxCapacity: $0.maxCapacity,
                                                    freeBytes: $0.freeBytes, freeImages: $0.freeImages) },
                 emptySlots: r.emptySlots, storageReadable: r.storageReadable, readAt: r.readAt,
                 cardLines: SessionState.cardLines(r))
        }
        readingCameraInfo = s.readingCameraInfo
        clock = s.clock.map {
            Clock(text: $0.text, date: $0.date, readAt: $0.readAt, listed: $0.listed, writable: $0.writable,
                  problem: $0.problem, justSet: $0.justSet, offset: $0.offset)
        }
        settingClock = s.settingClock
        lastReportPath = s.lastReportURL?.path
        logPath = s.log.url.path
        intervalRemaining = s.intervalRemaining
        canShoot = s.canShoot
        isTethered = s.isTethered
        hasCamera = s.hasCamera
        settings = s.settings.values
    }
}
