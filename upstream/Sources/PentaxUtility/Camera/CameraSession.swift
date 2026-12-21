import AppKit
import CameraKit
import Foundation
import ImageKit
@preconcurrency import ImageCaptureCore
import PTPKit

/// Owns the connection to the camera: the camera browser, the tethering
/// engine, the log and the viewer window. Every tool talks to the camera
/// through this one object, so only one thing sends commands at a time.
/// (This was TetherController in PentaxTether.)
@MainActor
final class CameraSession: ObservableObject {
    static let shared = CameraSession()

    enum Mode: Equatable {
        case searching
        case connecting
        /// Full control through Pentax vendor commands.
        case tethered
        /// Fallback: standard PTP capture plus automatic download of new files.
        case basic
        case stopped
    }

    /// Where the focus check shot stands.
    enum FocusCheckState {
        case idle
        case waiting
        case loading(String)
        case ready(FocusCheckShot)
        case failed(String)
    }

    struct FocusCheckShot {
        let url: URL
        /// The whole photo, upright, at full resolution.
        let image: CGImage
        let takenAt: Date
    }

    struct LoggedPhoto: Identifiable {
        let id = UUID()
        let name: String
        let detail: String
        let url: URL?
    }

    let settings: AppSettings
    let log = FileLog()
    /// The live view picture and what is worked out from it.
    let liveView: LiveViewModel
    /// Hot Pixel Check's dark frames and history.
    let hotPixels: HotPixelModel
    /// AF Fine-Tune Helper's test series.
    let fineTune: FineTuneModel
    /// Film Scanning's state, so it hears about each new photo.
    let filmScan: FilmScanModel
    /// Focus Stacking's series.
    let focusStack: FocusStackModel
    /// Lens Test's series and results.
    let lensTest: LensTestModel
    let pixelShift: PixelShiftModel
    let starFocus: StarFocusModel
    /// Sensor Dust Check's test shots and history.
    let dustCheck: DustCheckModel
    /// Camera Health Log's history of each body.
    let healthLog: HealthLogModel
    /// The bodies seen on this Mac, told apart by a salted hash of the serial.
    let bodies: BodyRegistry

    @Published private(set) var mode: Mode = .searching
    @Published private(set) var statusText = "Starting…"
    @Published private(set) var camera: CameraSummary?
    @Published private(set) var conditions: PentaxConditions?
    @Published private(set) var controls: [ExposureControl] = []
    @Published private(set) var captureState: CaptureState = .idle
    @Published private(set) var recentPhotos: [LoggedPhoto] = []
    @Published private(set) var problem: String?
    @Published private(set) var stuckPhoto = false
    @Published private(set) var liveViewActive = false
    @Published private(set) var focusCheck: FocusCheckState = .idle
    @Published private(set) var cameraInfo: CameraInfoReport?
    @Published private(set) var readingCameraInfo = false
    /// The camera's clock, as last read or set.
    @Published private(set) var clock: CameraClockReading?
    @Published private(set) var settingClock = false
    @Published private(set) var logLines: [String] = []
    @Published private(set) var lastReportURL: URL?
    @Published private(set) var intervalRemaining: Int?

    private var browser: CameraBrowser?
    private var viewer: ViewerWindowController?
    private var device: ICCameraDevice?
    private var engine: TetherEngine?
    private var loggingTransport: LoggingTransport?
    private var engineTask: Task<Void, Never>?
    private var intervalTask: Task<Void, Never>?
    private var started = false
    /// Events from an engine that has since been replaced are ignored.
    private var generation = 0
    /// The engine was started before Image Capture finished reading the card,
    /// so a failed vendor mode may only mean the camera was busy.
    private var engineStartedBeforeCatalog = false
    private var retriedAfterCatalog = false
    /// Basic mode downloads one file at a time.
    private var basicQueue: [ICCameraFile] = []
    private var basicDownloading = false
    /// More new files than this in one go means something other than a shot.
    private static let basicBatchLimit = 8

    /// Side shots (focus checks, dark frames, AF fine-tune test shots) go in
    /// a folder per kind under here, never into the save folder. Each kind's
    /// folder is emptied when a new one is taken and when the app starts or quits.
    static let sideShotFolder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("PentaxUtility", isDirectory: true)
    }()
    private var focusCheckURLs: [URL] = []
    private var focusCheckLoad: Task<Void, Never>?

    private init() {
        let settings = AppSettings()
        self.settings = settings
        liveView = LiveViewModel(settings: settings)
        hotPixels = HotPixelModel()
        fineTune = FineTuneModel()
        filmScan = FilmScanModel()
        focusStack = FocusStackModel()
        lensTest = LensTestModel()
        pixelShift = PixelShiftModel()
        starFocus = StarFocusModel()
        dustCheck = DustCheckModel()
        healthLog = HealthLogModel()
        bodies = BodyRegistry()
        hotPixels.session = self
        fineTune.session = self
        filmScan.session = self
        focusStack.session = self
        lensTest.session = self
        pixelShift.session = self
        starFocus.session = self
        dustCheck.session = self
        healthLog.session = self
    }

    var hasCamera: Bool { device != nil }
    /// Basic mode shoots with the standard capture command, so a camera that
    /// doesn't list it (like the K-3 II) can't shoot at all.
    var canShoot: Bool { mode == .tethered || (mode == .basic && camera?.canInitiateCapture != false) }
    var isTethered: Bool { mode == .tethered }

    // MARK: Logging

    func record(_ line: String) {
        log.write(line)
        logLines.append(line)
        if logLines.count > 400 { logLines.removeFirst(logLines.count - 400) }
    }

    private nonisolated func makeLogClosure() -> @Sendable (String) -> Void {
        { line in
            Task { @MainActor in CameraSession.shared.record(line) }
        }
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        record(SystemInfo.summary)
        record("Save folder: \(settings.folderURL.path)")
        record("Log file: \(log.url.path)")
        SideShot.allCases.forEach(clearSideShotFiles)
        let browser = CameraBrowser { [weak self] event in self?.handle(event) }
        self.browser = browser
        browser.start()
    }

    private func handle(_ event: CameraBrowser.Event) {
        switch event {
        case .log(let line):
            record(line)
        case .status(let text):
            statusText = text
        case .found(let cam):
            device = cam
            retriedAfterCatalog = false
            basicQueue = []
            basicDownloading = false
            mode = .connecting
            record("Using \(cam.name ?? "camera"), USB product ID \(hex4(cam.usbProductID))")
        case .sessionReady(let cam):
            startEngine(on: cam)
        case .catalogComplete:
            retryVendorModeIfCameraWasBusy()
        case .sessionFailed(let message):
            mode = .stopped
            statusText = "Couldn't open the camera"
            showProblem(message)
        case .removed:
            record("Camera disconnected")
            if !basicQueue.isEmpty {
                record("Dropped \(basicQueue.count) basic mode downloads that hadn't started")
            }
            basicQueue = []
            basicDownloading = false
            stopInterval()
            engineTask?.cancel()
            let oldEngine = engine
            Task { await oldEngine?.stop() }
            engine = nil
            generation += 1
            device = nil
            camera = nil
            conditions = nil
            controls = []
            captureState = .idle
            liveViewActive = false
            liveView.clear()
            cameraInfo = nil
            readingCameraInfo = false
            settingClock = false
            clock = nil
            if case .waiting = focusCheck { focusCheck = .idle }
            mode = .searching
            statusText = "Looking for a Pentax camera on USB…"
        case .itemsAdded(let items):
            guard mode == .basic else { return }
            let files = items.compactMap { $0 as? ICCameraFile }
            guard !files.isEmpty else { return }
            if files.count > Self.basicBatchLimit {
                record("Basic mode: \(files.count) files appeared at once (a card change, not a shot); not downloading them")
                return
            }
            for file in files {
                record("Basic mode: new file on camera \(file.name ?? "?")")
                basicQueue.append(file)
            }
            downloadNextBasic()
        }
    }

    private func downloadNextBasic() {
        guard !basicDownloading, mode == .basic, device != nil, !basicQueue.isEmpty else { return }
        let file = basicQueue.removeFirst()
        basicDownloading = true
        captureState = .downloading(name: file.name ?? "photo", received: 0)
        let folder = settings.folderURL
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        browser?.downloadBasic(file, to: folder) { [weak self] name, error in
            guard let self else { return }
            self.basicDownloading = false
            self.captureState = .idle
            if let error {
                self.record("Basic mode download failed: \(error)")
                if self.device != nil { self.showProblem("Download failed: \(error)") }
            } else {
                let saved = name ?? file.name ?? "photo"
                self.record("Basic mode saved \(saved)")
                self.addPhoto(name: saved, detail: "saved by basic mode", url: folder.appendingPathComponent(saved))
            }
            self.downloadNextBasic()
        }
    }

    /// If vendor mode failed only because Image Capture was still reading the
    /// card, try once more now that it has finished.
    private func retryVendorModeIfCameraWasBusy() {
        guard mode == .basic, engineStartedBeforeCatalog, !retriedAfterCatalog,
              browser?.catalogComplete == true, camera?.model != nil else { return }
        retriedAfterCatalog = true
        record("The camera finished reading its card; trying Pentax control mode again")
        reconnect()
    }

    private func startEngine(on cam: ICCameraDevice) {
        engineTask?.cancel()
        engineStartedBeforeCatalog = browser?.catalogComplete != true
        let logLine = makeLogClosure()
        let transport = LoggingTransport(ICCTransport(camera: cam), log: logLine)
        transport.verbose = settings.verboseLogging
        loggingTransport = transport
        let config = engineConfig()
        generation += 1
        let myGeneration = generation
        let engine = TetherEngine(transport: transport, usbProductID: Int(cam.usbProductID), config: config,
                                  log: logLine,
                                  emit: { event in
                                      Task { @MainActor in CameraSession.shared.handle(event, generation: myGeneration) }
                                  })
        self.engine = engine
        mode = .connecting
        engineTask = Task.detached { await engine.run() }
    }

    private func engineConfig() -> EngineConfig {
        EngineConfig(folder: settings.folderURL, blockSize: max(64, settings.blockSizeKB) * 1024, reverseFocus: settings.reverseFocus,
                     sideShotFolder: CameraSession.sideShotFolder)
    }

    /// Call after a setting changes.
    func settingsChanged() {
        loggingTransport?.verbose = settings.verboseLogging
        let config = engineConfig()
        Task { await engine?.update(config) }
    }

    private func handle(_ event: TetherEvent, generation eventGeneration: Int) {
        guard eventGeneration == generation else { return }
        switch event {
        case .status(let text):
            statusText = text
        case .connected(let summary):
            camera = summary
            clock = nil
            healthLog.connected(summary)
            if settings.setClockOnConnect, let engine {
                settingClock = true
                record("Setting the camera clock to the Mac's time, as set in Camera Info")
                Task { await engine.enqueue(.setClock) }
            }
            mode = summary.vendorMode ? .tethered : .basic
            statusText = summary.vendorMode ? "Ready" : (summary.canInitiateCapture ? "Basic mode" : "Basic mode: no shooting")
            if !summary.vendorMode {
                record(summary.canInitiateCapture
                    ? "Basic mode: the camera's own capture command and automatic download of new files"
                    : "Basic mode: reading only, since the camera has no capture command")
                retryVendorModeIfCameraWasBusy()
            }
        case .conditions(let c):
            conditions = c
        case .controls(let list):
            controls = list
        case .properties:
            // Only other apps on the engine ask for these (PentaxAI's Manual Helper).
            break
        case .capture(let state):
            captureState = state
        case .photoSaved(let photo):
            let mb = Double(photo.bytes) / 1_048_576
            addPhoto(name: photo.url.lastPathComponent,
                     detail: String(format: "%.1f MB in %.1f s", mb, photo.seconds),
                     url: photo.url)
            problem = nil
            filmScan.photoArrived(photo.url)
            pixelShift.photoArrived(photo.url)
        case .sideShotSaved(let kind, let photo):
            switch kind {
            case .focusCheck:
                record("Focus check shot ready: \(photo.url.lastPathComponent)")
                focusCheckArrived(photo.url)
            case .darkFrame:
                record("Dark frame ready: \(photo.url.lastPathComponent)")
                hotPixels.arrived(photo.url)
            case .fineTune:
                record("AF fine-tune test shot ready: \(photo.url.lastPathComponent)")
                fineTune.arrived(photo.url)
            case .focusStack:
                record("Focus stack shot ready: \(photo.url.lastPathComponent)")
                focusStack.arrived(photo.url)
            case .lensTest:
                record("Lens test shot ready: \(photo.url.lastPathComponent)")
                lensTest.arrived(photo.url)
            case .starFocus:
                starFocus.arrived(photo.url)
            case .dustCheck:
                record("Dust check shot ready: \(photo.url.lastPathComponent)")
                dustCheck.arrived(photo.url)
            }
        case .shotMissed(let kind):
            switch kind {
            case .starFocus?:
                starFocus.shotMissed()
            case .lensTest?:
                lensTest.shotMissed()
            case .focusStack?:
                focusStack.shotMissed()
            case let other?:
                showProblem("\(other.what) didn't come from the camera. Check the camera, its exposure and the memory card.")
            case nil:
                break
            }
        case .cameraInfo(let report):
            cameraInfo = report
            readingCameraInfo = false
            healthLog.cameraInfoRead(report)
        case .clock(let reading):
            clock = reading
            if settingClock {
                settingClock = false
                if reading.justSet {
                    record("Camera clock set to the Mac's time" + (reading.offset.map { String(format: " (now %+.0f s)", $0) } ?? ""))
                } else if let problem = reading.problem {
                    showProblem(problem)
                }
            }
        case .liveViewFrame(let data):
            liveView.receive(data)
        case .liveViewActive(let on):
            liveViewActive = on
            if !on { liveView.clear() }
        case .problem(let message):
            showProblem(message)
        case .stuckPhoto(let stuck):
            stuckPhoto = stuck
            if stuck { fineTune.downloadFailed() }
        case .diagnosticsReport(let text):
            lastReportURL = log.writeReport(text, prefix: "CameraCheck")
            record("Camera check saved to \(lastReportURL?.path ?? "(not saved)")")
            log.write("\n" + text)
            statusText = "Camera check saved"
        case .stopped(let reason):
            stopInterval()
            liveViewActive = false
            liveView.clear()
            readingCameraInfo = false
            settingClock = false
            if case .waiting = focusCheck { focusCheck = .idle }
            captureState = .idle
            if let reason {
                showProblem(reason + " Choose Camera > Reconnect to try again.")
            }
            mode = .stopped
            statusText = "Not connected"
            engine = nil
        }
    }

    private func addPhoto(name: String, detail: String, url: URL?) {
        recentPhotos.insert(LoggedPhoto(name: name, detail: detail, url: url), at: 0)
        if recentPhotos.count > 30 { recentPhotos.removeLast(recentPhotos.count - 30) }
        if let url { healthLog.photoSaved(url) }
    }

    func showProblem(_ message: String) {
        problem = message
        record("PROBLEM: \(message)")
    }

    func dismissProblem() { problem = nil }

    // MARK: Commands

    func takePhoto() {
        switch mode {
        case .tethered:
            let af = settings.autofocusOnCapture
            Task { await engine?.enqueue(.capture(autofocus: af)) }
        case .basic:
            guard canShoot else {
                record("Basic mode: Take Photo isn't available, since the camera has no capture command")
                return
            }
            record("Basic mode: asking the camera to take a picture")
            browser?.takePictureBasic()
        default:
            break
        }
    }

    func autofocus() {
        Task { await engine?.enqueue(.autofocusOnly) }
    }

    func focus(steps: Int) {
        send([.focus(steps: steps)])
    }

    func set(_ control: ExposureControl, to value: Int64) {
        record("Setting \(control.title) to \(ExposureControl.label(control.kind, value, allowed: control.allowed))")
        Task { await engine?.enqueue(.setProperty(code: control.code, value: value)) }
    }

    func refreshControls() {
        Task { await engine?.enqueue(.refreshControls) }
    }

    func setLiveView(_ on: Bool) {
        Task { await engine?.enqueue(.liveView(on)) }
    }

    // MARK: Focus check

    /// Takes a photo without autofocus and shows it at 100% around the live
    /// view's focus point. The file stays out of the save folder.
    func takeFocusCheck() {
        guard isTethered else {
            showProblem("The focus check shot needs Pentax control mode.")
            return
        }
        focusCheckLoad?.cancel()
        clearSideShotFiles(.focusCheck)
        focusCheckURLs = []
        focusCheck = .waiting
        record("Taking a focus check shot")
        Task { await engine?.enqueue(.sideShot(.focusCheck, autofocus: false)) }
    }

    func dismissFocusCheck() {
        focusCheckLoad?.cancel()
        focusCheck = .idle
    }

    /// Shows the JPEG of a RAW+JPEG pair when there is one: it opens faster and
    /// is what the camera itself shows.
    private func focusCheckArrived(_ url: URL) {
        focusCheckURLs.append(url)
        let jpeg = focusCheckURLs.first { !ImageFormats.isRaw($0) }
        let chosen = jpeg ?? url
        if case .ready(let shot) = focusCheck, shot.url == chosen { return }
        if case .ready(let shot) = focusCheck, !ImageFormats.isRaw(shot.url) { return }
        focusCheck = .loading(chosen.lastPathComponent)
        focusCheckLoad?.cancel()
        focusCheckLoad = Task { @MainActor in
            let loaded = await Task.detached(priority: .userInitiated) {
                ImageDecoder.decode(url: chosen, maxPixelSize: nil)
            }.value
            guard !Task.isCancelled else { return }
            if let loaded {
                self.focusCheck = .ready(FocusCheckShot(url: chosen, image: loaded.image, takenAt: Date()))
            } else {
                self.focusCheck = .failed("macOS couldn't open \(chosen.lastPathComponent).")
            }
        }
    }

    func clearSideShotFiles(_ kind: SideShot) {
        let fm = FileManager.default
        let folder = engineConfig().folder(for: kind)
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for item in items { try? fm.removeItem(at: item) }
    }

    // MARK: Side shots for Hot Pixel Check and AF Fine-Tune Helper

    /// Takes a photo for a tool. Stops live view first, because the dark frame
    /// needs the shutter closed and the AF test needs the viewfinder's AF.
    /// Returns false when the camera isn't in Pentax control mode.
    @discardableResult
    func takeSideShot(_ kind: SideShot, autofocus: Bool, focusOffFirst: Int = 0, clearFirst: Bool = true) -> Bool {
        guard isTethered, let engine else {
            showProblem("This needs a camera in Pentax control mode.")
            return false
        }
        if clearFirst { clearSideShotFiles(kind) }
        record("Taking \(kind.what.prefix(1).lowercased() + kind.what.dropFirst())")
        let wasLive = liveViewActive
        Task {
            if focusOffFirst != 0 {
                // The camera moves the lens on command only in live view, so
                // the move comes before live view stops.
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

    /// How long to wait after starting live view before moving focus. The
    /// camera answers busy for a moment after live view starts.
    static let liveViewStartPause = 1.5
    /// How long to wait after stopping live view before a side shot, so the
    /// mirror is down and the viewfinder's AF is ready. In 0.9.0 an AF shot
    /// 0.3 s after live view stopped came out as a file the KP couldn't send.
    static let liveViewStopPause = 1.0

    /// Sends a tool's commands to the camera in order, stopping live view
    /// first when asked. Returns false when the camera isn't in Pentax
    /// control mode.
    ///
    /// Pentax bodies move the lens on command only in live view: outside it
    /// they answer OK and do nothing. So when the commands move focus, live
    /// view is started first if it's off and stays on for any shot that
    /// follows, whatever `stopLiveView` says. `startLiveView` starts it for
    /// commands that don't move focus, so a series stays in live view from
    /// its first shot.
    @discardableResult
    func send(_ commands: [TetherCommand], stopLiveView: Bool = true, startLiveView: Bool = false) -> Bool {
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

    func readCameraInfo() {
        guard let engine else { return }
        readingCameraInfo = true
        Task {
            await engine.enqueue(.readCameraInfo)
            await engine.enqueue(.readClock)
        }
    }

    func readClock() {
        guard let engine else { return }
        Task { await engine.enqueue(.readClock) }
    }

    /// Sets the camera's date and time to the Mac's local time.
    func setClock() {
        guard let engine, !settingClock else { return }
        settingClock = true
        record("Setting the camera clock to the Mac's time")
        Task { await engine.enqueue(.setClock) }
    }

    func discardStuckPhoto() {
        Task { await engine?.enqueue(.discardStuckPhoto) }
    }

    func runCameraCheck() {
        guard let engine else {
            showProblem("Connect the camera first.")
            return
        }
        var environment = SystemInfo.summary
        if let device {
            environment += "\nImage Capture device: \(device.name ?? "?") USB \(hex4(device.usbVendorID)):\(hex4(device.usbProductID))"
        }
        statusText = "Running camera check…"
        Task { await engine.enqueue(.diagnostics(environment: environment)) }
    }

    func reconnect() {
        record("Reconnecting")
        problem = nil
        stopInterval()
        let oldTask = engineTask
        let oldEngine = engine
        engine = nil
        generation += 1
        Task { @MainActor in
            await oldEngine?.stop()
            _ = await oldTask?.value
            if let device = self.device {
                self.mode = .connecting
                if device.hasOpenSession {
                    self.startEngine(on: device)
                } else {
                    self.browser?.reopen()
                }
            } else {
                self.mode = .searching
                self.statusText = "Looking for a Pentax camera on USB…"
            }
        }
    }

    func disconnect() {
        record("Disconnecting")
        stopInterval()
        let oldTask = engineTask
        let oldEngine = engine
        engine = nil
        generation += 1
        Task { @MainActor in
            await oldEngine?.stop()
            _ = await oldTask?.value
            self.browser?.closeSession()
            self.mode = .stopped
            self.statusText = "Disconnected. Choose Camera > Reconnect to connect again."
        }
    }

    /// Leaves live view and vendor mode before the app quits, so the camera
    /// goes back to normal. Gives up after 4 seconds.
    func shutdown(then done: @escaping @MainActor () -> Void) {
        stopInterval()
        viewer?.stop()
        SideShot.allCases.forEach(clearSideShotFiles)
        guard let engine, let task = engineTask else {
            browser?.closeSession()
            log.flush()
            // Answer after the app has been told to wait, not before.
            Task { @MainActor in done() }
            return
        }
        record("Quitting: returning the camera to normal")
        Task { @MainActor in
            await engine.stop()
            let finished = await withTaskGroup(of: Bool.self, returning: Bool.self) { group in
                group.addTask { _ = await task.value; return true }
                group.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000); return false }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            if !finished { self.record("Camera didn't answer in time; quitting anyway") }
            self.browser?.closeSession()
            self.log.flush()
            done()
        }
    }

    // MARK: Interval shooting

    func startInterval() {
        guard canShoot else { return }
        stopInterval()
        let seconds = max(2, settings.intervalSeconds)
        let count = max(1, settings.intervalCount)
        record("Interval shooting: \(count) photos, every \(seconds) s")
        intervalRemaining = count
        intervalTask = Task { @MainActor in
            for shot in 1...count {
                if Task.isCancelled { break }
                self.intervalRemaining = count - shot + 1
                self.takePhoto()
                if shot == count { break }
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            }
            self.intervalRemaining = nil
        }
    }

    func stopInterval() {
        intervalTask?.cancel()
        intervalTask = nil
        intervalRemaining = nil
    }

    // MARK: Folder and other apps

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.folderURL
        panel.prompt = "Use Folder"
        panel.message = "Photos from the camera are saved here, and the viewer shows the newest one."
        if panel.runModal() == .OK, let url = panel.url {
            settings.folderPath = url.path
            record("Save folder: \(url.path)")
            settingsChanged()
            viewer?.setFolder(settings.folderURL)
        }
    }

    func revealFolder() {
        let url = settings.folderURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealLogs() {
        log.flush()
        NSWorkspace.shared.activateFileViewerSelecting([lastReportURL ?? log.url])
    }

    /// Opens the viewer window, which shows the newest photo in the save folder.
    /// (In PentaxTether this opened the separate Tether Viewer app.)
    func openViewer() {
        let viewer = self.viewer ?? ViewerWindowController(folder: settings.folderURL)
        self.viewer = viewer
        viewer.showWindow()
    }
}
