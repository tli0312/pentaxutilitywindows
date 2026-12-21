import CameraKit
import Foundation
@preconcurrency import ImageCaptureCore
import PTPKit

/// A camera connection without any screens or windows: finds a Pentax body
/// on USB, starts the tethering engine in Pentax control mode, and takes
/// side shots for tools. For apps on this engine other than PentaxUtility,
/// whose own CameraSession also runs the viewer, basic mode downloads and
/// interval shooting.
///
/// It follows CameraSession's steps (including trying control mode again
/// once the camera has finished reading its card), so the next engine step
/// is to move CameraSession onto it and keep one copy.
@MainActor
public final class CameraLink: ObservableObject {
    public enum Mode: Equatable, Sendable {
        case searching
        case connecting
        /// Full control through Pentax vendor commands.
        case tethered
        /// The camera answered but not in Pentax control mode. Side shots need control mode.
        case basic
        case stopped
    }

    @Published public private(set) var mode: Mode = .searching
    @Published public private(set) var statusText = "Starting…"
    @Published public private(set) var camera: CameraSummary?
    @Published public private(set) var controls: [ExposureControl] = []
    /// The camera's status block, read about every 0.15 s in control mode:
    /// focus (AF or MF), drive, file format and the exposure mode's code.
    /// Not published: with Auto ISO it changes as the light does, and every
    /// screen watching the link would redraw each time. Read it when needed.
    public private(set) var conditions: PentaxConditions?
    /// The properties from the last `readSettings(properties:)`, by code.
    @Published public private(set) var properties: [UInt16: PropertyReading] = [:]
    /// When the camera last answered `readSettings(properties:)`.
    @Published public private(set) var settingsReadAt: Date?
    @Published public private(set) var captureState: CaptureState = .idle
    @Published public private(set) var liveViewActive = false
    /// The last ordinary photo saved to `saveFolder` (not a side shot).
    @Published public private(set) var lastPhoto: URL?
    @Published public private(set) var problem: String?

    /// Called for every side shot the camera sends back.
    public var onSideShot: ((SideShot, URL) -> Void)?
    /// Called with each live view frame (a JPEG, about 720 × 480) while
    /// live view runs. Frames are not kept.
    public var onLiveViewFrame: ((Data) -> Void)?
    /// Called for every ordinary photo saved to `saveFolder`.
    public var onPhotoSaved: ((URL) -> Void)?
    /// Swaps near and far for `focus(steps:)`, for a body that turns the other way.
    public var reverseFocus = false
    /// Called once a body is connected.
    public var onConnected: ((CameraSummary) -> Void)?
    /// Every log line, for the app's log view. Lines also go to `log`.
    public var onLog: ((String) -> Void)?

    public let log: FileLog
    public let sideShotFolder: URL
    /// Normal photos (not side shots) are saved here.
    public var saveFolder: URL

    private var browser: CameraBrowser?
    private var device: ICCameraDevice?
    private var engine: TetherEngine?
    private var engineTask: Task<Void, Never>?
    private var started = false
    private var generation = 0
    private var engineStartedBeforeCatalog = false
    private var retriedAfterCatalog = false

    /// How long to wait after stopping live view before a side shot, so the
    /// mirror is down. Matches CameraSession.
    public static let liveViewStopPause = 1.0

    public init(saveFolder: URL, sideShotFolder: URL, log: FileLog = FileLog()) {
        self.saveFolder = saveFolder
        self.sideShotFolder = sideShotFolder
        self.log = log
    }

    public var hasCamera: Bool { device != nil }
    public var isTethered: Bool { mode == .tethered }

    public func record(_ line: String) {
        log.write(line)
        onLog?(line)
    }

    // MARK: Lifecycle

    public func start() {
        guard !started else { return }
        started = true
        record(SystemInfo.summary)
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
            mode = .connecting
            record("Using \(cam.name ?? "camera"), USB product ID \(hex4(cam.usbProductID))")
        case .sessionReady(let cam):
            startEngine(on: cam)
        case .catalogComplete:
            retryVendorModeIfCameraWasBusy()
        case .sessionFailed(let message):
            mode = .stopped
            statusText = "Couldn't open the camera"
            // Most often another app (PentaxUtility, Image Capture, Photos)
            // already has the camera open.
            showProblem(message + " If PentaxUtility or another photo app is open, quit it and choose Reconnect.")
        case .removed:
            record("Camera disconnected")
            engineTask?.cancel()
            let oldEngine = engine
            Task { await oldEngine?.stop() }
            engine = nil
            generation += 1
            device = nil
            camera = nil
            controls = []
            conditions = nil
            properties = [:]
            settingsReadAt = nil
            captureState = .idle
            liveViewActive = false
            mode = .searching
            statusText = "Looking for a Pentax camera on USB…"
        case .itemsAdded:
            // Basic mode downloads are PentaxUtility's job.
            break
        }
    }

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
        let logLine: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor in self?.record(line) }
        }
        let transport = LoggingTransport(ICCTransport(camera: cam), log: logLine)
        generation += 1
        let myGeneration = generation
        let engine = TetherEngine(transport: transport, usbProductID: Int(cam.usbProductID), config: engineConfig(),
                                  log: logLine,
                                  emit: { [weak self] event in
                                      Task { @MainActor in self?.handle(event, generation: myGeneration) }
                                  })
        self.engine = engine
        mode = .connecting
        engineTask = Task.detached { await engine.run() }
    }

    private func engineConfig() -> EngineConfig {
        EngineConfig(folder: saveFolder, sideShotFolder: sideShotFolder)
    }

    private func handle(_ event: TetherEvent, generation eventGeneration: Int) {
        guard eventGeneration == generation else { return }
        switch event {
        case .status(let text):
            statusText = text
        case .connected(let summary):
            camera = summary
            mode = summary.vendorMode ? .tethered : .basic
            statusText = summary.vendorMode ? "Ready" : "Connected, but not in Pentax control mode"
            onConnected?(summary)
            if !summary.vendorMode { retryVendorModeIfCameraWasBusy() }
        case .controls(let list):
            controls = list
        case .conditions(let c):
            conditions = c
        case .properties(let list):
            // A write answers with the one property it changed, so keep the rest.
            for reading in list { properties[reading.code] = reading }
            settingsReadAt = Date()
        case .capture(let state):
            captureState = state
        case .sideShotSaved(let kind, let photo):
            record("\(kind.what) ready: \(photo.url.lastPathComponent)")
            onSideShot?(kind, photo.url)
        case .liveViewActive(let on):
            liveViewActive = on
        case .problem(let message):
            showProblem(message)
        case .stopped(let reason):
            liveViewActive = false
            captureState = .idle
            if let reason { showProblem(reason + " Choose Reconnect to try again.") }
            mode = .stopped
            statusText = "Not connected"
            conditions = nil
            properties = [:]
            settingsReadAt = nil
            engine = nil
        case .shotMissed(let kind):
            if let kind { showProblem("\(kind.what) didn't come from the camera. Check the camera, its exposure and the memory card.") }
        case .liveViewFrame(let data):
            onLiveViewFrame?(data)
        case .photoSaved(let photo):
            record("Photo saved: \(photo.url.lastPathComponent)")
            lastPhoto = photo.url
            onPhotoSaved?(photo.url)
        case .cameraInfo, .clock, .stuckPhoto, .diagnosticsReport:
            break
        }
    }

    public func showProblem(_ message: String) {
        problem = message
        record("PROBLEM: \(message)")
    }

    public func dismissProblem() { problem = nil }

    // MARK: Commands

    public func set(_ control: ExposureControl, to value: Int64) {
        record("Setting \(control.title) to \(ExposureControl.label(control.kind, value, allowed: control.allowed))")
        Task { await engine?.enqueue(.setProperty(code: control.code, value: value)) }
    }

    /// Properties other than the exposure controls that `writeProperty` may
    /// change: white balance (0x5005) only.
    public static let writableProperties: Set<UInt16> = [0x5005]

    /// Changes one of `writableProperties`, such as white balance. The engine
    /// checks the camera lists the value first and reads it back after;
    /// `properties` then holds what the camera reports. Returns false when
    /// the camera isn't in Pentax control mode or the property isn't one of
    /// `writableProperties`.
    @discardableResult
    public func writeProperty(_ code: UInt16, value: Int64) -> Bool {
        guard Self.writableProperties.contains(code) else {
            record(String(format: "Refused to write property 0x%04X: not one CameraLink writes", code))
            return false
        }
        guard isTethered, let engine else { return false }
        record(String(format: "Setting property 0x%04X to %lld", code, value))
        Task { await engine.enqueue(.writeProperty(code: code, value: value)) }
        return true
    }

    /// Starts or stops live view. Frames then arrive through
    /// `onLiveViewFrame`, and `liveViewActive` follows the camera. Returns
    /// false when the camera isn't in Pentax control mode.
    @discardableResult
    public func setLiveView(_ on: Bool) -> Bool {
        guard isTethered, let engine else { return false }
        record(on ? "Starting live view" : "Stopping live view")
        Task { await engine.enqueue(.liveView(on)) }
        return true
    }

    /// Takes an ordinary photo, saved to `saveFolder`. Live view stays on
    /// (its frames pause for a moment after the shot). With `autofocus` the
    /// camera focuses first; without it, focus stays where it is. Returns
    /// false when the camera isn't in Pentax control mode.
    @discardableResult
    public func takePhoto(autofocus: Bool) -> Bool {
        guard isTethered, let engine else {
            showProblem("Taking a photo needs a camera in Pentax control mode.")
            return false
        }
        record(autofocus ? "Taking a photo with autofocus" : "Taking a photo without autofocus")
        Task { await engine.enqueue(.capture(autofocus: autofocus)) }
        return true
    }

    /// Autofocus without taking a photo. Returns false when the camera isn't
    /// in Pentax control mode.
    @discardableResult
    public func autofocus() -> Bool {
        guard isTethered, let engine else { return false }
        record("Autofocus")
        Task { await engine.enqueue(.autofocusOnly) }
        return true
    }

    /// Moves focus: positive steps farther, negative nearer (swapped with
    /// `reverseFocus`). Pentax bodies move the lens only in live view, so
    /// this returns false, with a problem shown, when live view is off.
    @discardableResult
    public func focus(steps: Int) -> Bool {
        guard isTethered, let engine, steps != 0 else { return false }
        guard liveViewActive else {
            showProblem("Focus moves need live view on: the camera doesn't move the lens without it.")
            return false
        }
        let sent = reverseFocus ? -steps : steps
        record("Focus \(steps > 0 ? "farther" : "nearer") \(abs(steps))")
        Task { await engine.enqueue(.focus(steps: sent)) }
        return true
    }

    /// Reads the camera's settings again without changing any: the exposure
    /// controls, then the given properties (such as 0x5005 white balance).
    /// `settingsReadAt` moves on when the camera has answered. Returns false
    /// when the camera isn't in Pentax control mode.
    @discardableResult
    public func readSettings(properties codes: [UInt16]) -> Bool {
        guard isTethered, let engine else { return false }
        Task {
            await engine.enqueue(.refreshControls)
            await engine.enqueue(.readProperties(codes))
        }
        return true
    }

    /// Takes a photo for a tool, stopping live view first. Returns false when
    /// the camera isn't in Pentax control mode.
    @discardableResult
    public func takeSideShot(_ kind: SideShot, autofocus: Bool, clearFirst: Bool = true) -> Bool {
        guard isTethered, let engine else {
            showProblem("This needs a camera in Pentax control mode.")
            return false
        }
        if clearFirst { clearSideShotFiles(kind) }
        record("Taking \(kind.what.prefix(1).lowercased() + kind.what.dropFirst())")
        let wasLive = liveViewActive
        Task {
            if wasLive {
                await engine.enqueue(.liveView(false))
                await engine.enqueue(.pause(seconds: Self.liveViewStopPause))
            }
            await engine.enqueue(.sideShot(kind, autofocus: autofocus))
        }
        return true
    }

    public func clearSideShotFiles(_ kind: SideShot) {
        let fm = FileManager.default
        let folder = engineConfig().folder(for: kind)
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for item in items { try? fm.removeItem(at: item) }
    }

    public func reconnect() {
        record("Reconnecting")
        problem = nil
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

    /// Leaves live view and vendor mode before the app quits, so the camera
    /// goes back to normal. Gives up after 4 seconds.
    public func shutdown(then done: @escaping @MainActor () -> Void) {
        SideShot.allCases.forEach(clearSideShotFiles)
        guard let engine, let task = engineTask else {
            browser?.closeSession()
            log.flush()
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
}
