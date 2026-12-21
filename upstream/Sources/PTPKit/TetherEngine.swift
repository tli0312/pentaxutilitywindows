import Foundation

/// Something the app asks the camera to do. All camera traffic goes through
/// one loop, so commands never overlap with status polls or downloads.
public enum TetherCommand: Sendable {
    case capture(autofocus: Bool)
    /// Experimental: InitiateCapture with focus mode 1 (focus without release).
    case autofocusOnly
    /// Experimental: positive steps focus farther, negative nearer.
    case focus(steps: Int)
    case setProperty(code: UInt16, value: Int64)
    case refreshControls
    /// Reads the current value of other camera properties, such as white
    /// balance (0x5005) or focus mode (0x500A), and answers with one
    /// `.properties` event. Read-only: nothing is changed on the camera.
    case readProperties([UInt16])
    /// Writes one property that isn't an exposure control, such as white
    /// balance (0x5005), after checking the camera says it is writable and
    /// lists the value. Answers with a `.properties` event holding the value
    /// read back, or a `.problem`.
    case writeProperty(code: UInt16, value: Int64)
    /// PC live view through 0xD035 and 0x9006.
    case liveView(Bool)
    /// Takes a photo for one of the tools and saves it to that tool's folder
    /// instead of the save folder, so the viewer and the photo list never see it.
    case sideShot(SideShot, autofocus: Bool)
    /// Reads model, firmware, battery and memory cards for Camera Info.
    case readCameraInfo
    /// Reads the camera's clock. Read-only.
    case readClock
    /// Sets the camera's clock to the Mac's local time, then reads it back.
    case setClock
    /// Tells the camera to drop a captured file that couldn't be downloaded.
    case discardStuckPhoto
    case diagnostics(environment: String)
    /// Waits before the next command, for example to let the lens settle
    /// after a focus step. Capped at 10 seconds.
    case pause(seconds: Double)
}

/// Photos a tool takes for its own use (a focus check, a dark frame, an AF
/// fine-tune test shot). Each kind has its own folder outside the save folder.
public enum SideShot: String, Sendable, CaseIterable {
    case focusCheck = "FocusCheck"
    case darkFrame = "DarkFrame"
    case fineTune = "FineTune"
    case focusStack = "FocusStack"
    case lensTest = "LensTest"
    case starFocus = "StarFocus"
    case dustCheck = "DustCheck"

    public var what: String {
        switch self {
        case .focusCheck: return "A focus check shot"
        case .darkFrame: return "A dark frame"
        case .fineTune: return "An AF fine-tune test shot"
        case .focusStack: return "A focus stack shot"
        case .lensTest: return "A lens test shot"
        case .starFocus: return "A star focus test shot"
        case .dustCheck: return "A dust check shot"
        }
    }
}

public struct EngineConfig: Sendable {
    public var folder: URL
    /// Bytes asked for per 0x900D block.
    public var blockSize: Int
    /// Swap near and far for focus commands, in case a body's sign is the other way.
    public var reverseFocus: Bool
    public var pollInterval: TimeInterval
    /// Side shots go in a subfolder of this, one per kind. Kept apart from the
    /// save folder so the viewer and the photo list never see them.
    public var sideShotFolder: URL
    /// Seconds to wait for a photo, on top of the shutter time, before the
    /// shot counts as missed.
    public var shotGrace: TimeInterval

    public init(folder: URL, blockSize: Int = 2 * 1024 * 1024, reverseFocus: Bool = false, pollInterval: TimeInterval = 0.15,
                sideShotFolder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("PentaxUtility", isDirectory: true),
                shotGrace: TimeInterval = 20) {
        self.folder = folder
        self.blockSize = blockSize
        self.reverseFocus = reverseFocus
        self.pollInterval = pollInterval
        self.sideShotFolder = sideShotFolder
        self.shotGrace = shotGrace
    }

    public func folder(for kind: SideShot) -> URL {
        sideShotFolder.appendingPathComponent(kind.rawValue, isDirectory: true)
    }
}

public struct CameraSummary: Sendable, Equatable {
    public var displayName: String
    public var deviceModel: String
    public var firmware: String
    public var model: PentaxModel?
    public var vendorMode: Bool
    public var vendorFlags: UInt32?
    /// From DeviceInfo, only for telling bodies of one model apart. It never
    /// shows when printed or logged.
    public var serialNumber: USBSerialNumber?
    /// Whether DeviceInfo lists the standard capture command (0x100E), which
    /// basic mode uses to take a photo. The K-3 II, for one, doesn't.
    public var canInitiateCapture: Bool = true
}

/// The serial number a camera gives over USB. Its text never shows when the
/// value is printed, logged or dumped; read `value` only to make a body ID.
public struct USBSerialNumber: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let value: String

    public init(_ value: String) { self.value = value }

    public var description: String { "(serial number hidden)" }
    public var debugDescription: String { "(serial number hidden)" }
    public var customMirror: Mirror { Mirror(self, children: [Mirror.Child]()) }
}

/// One camera property as the camera reported it: its current value and
/// the values it allows. Read-only.
public struct PropertyReading: Sendable, Equatable {
    public var code: UInt16
    public var current: Int64
    public var allowed: [Int64]
    public var writable: Bool

    public init(code: UInt16, current: Int64, allowed: [Int64], writable: Bool) {
        self.code = code
        self.current = current
        self.allowed = allowed
        self.writable = writable
    }
}

public struct ExposureControl: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable { case aperture, shutter, iso, exposureComp }
    public var id: UInt16 { code }
    public var kind: Kind
    public var code: UInt16
    public var title: String
    public var dataType: PTPDataType
    public var current: Int64
    public var allowed: [Int64]
    public var labels: [String]
    public var changeable: Bool

    public var currentLabel: String {
        if let i = allowed.firstIndex(of: current) { return labels[i] }
        return ExposureControl.label(kind, current, allowed: allowed)
    }

    public static func label(_ kind: Kind, _ v: Int64, allowed: [Int64]) -> String {
        switch kind {
        case .aperture: return PentaxFormat.aperture(Double(v) / 100)
        case .shutter: return PentaxFormat.shutter(v)
        case .iso: return PentaxFormat.iso(v)
        case .exposureComp: return PentaxFormat.evRaw(v, allowed: allowed)
        }
    }
}

/// What Camera Info shows about the body. The serial number is left out on
/// purpose, as in every log and report.
public struct CameraInfoReport: Sendable, Equatable {
    public var manufacturer: String
    public var model: String
    public var firmware: String
    public var vendorExtension: String
    public var operationCount: Int
    public var propertyCount: Int
    public var knownModel: PentaxModel?
    public var vendorMode: Bool
    /// nil when the camera doesn't report a battery level.
    public var battery: BatteryReading?
    /// Slots with a card in them.
    public var storages: [StorageInfo]
    /// Slots the camera lists without a card.
    public var emptySlots: Int
    /// False when the camera didn't answer the memory card questions.
    public var storageReadable: Bool
    public var readAt: Date
}

public struct SavedPhoto: Sendable, Equatable {
    public var url: URL
    public var bytes: Int
    public var seconds: TimeInterval
    public var check: String
}

public enum CaptureState: Sendable, Equatable {
    case idle
    case waitingForCamera
    case downloading(name: String, received: Int)
}

public enum TetherEvent: Sendable {
    case status(String)
    case connected(CameraSummary)
    case conditions(PentaxConditions)
    case controls([ExposureControl])
    /// The answer to `.readProperties`: the properties the camera answered,
    /// in the order asked. Sent even when none answered.
    case properties([PropertyReading])
    case capture(CaptureState)
    case photoSaved(SavedPhoto)
    /// A tool's own photo, saved in that tool's folder.
    case sideShotSaved(SideShot, SavedPhoto)
    /// The camera took the shot command but no photo came, for a tool's
    /// shot (with its kind) or an ordinary one (nil).
    case shotMissed(SideShot?)
    case cameraInfo(CameraInfoReport)
    case clock(CameraClockReading)
    case liveViewFrame(Data)
    case liveViewActive(Bool)
    case problem(String)
    case stuckPhoto(Bool)
    case diagnosticsReport(String)
    case stopped(String?)
}

/// Writes a finished file into the session folder.
public protocol PhotoWriting: Sendable {
    func write(_ data: [UInt8], folder: URL, preferredName: String) throws -> URL
}

public struct DiskPhotoWriter: PhotoWriting {
    public init() {}

    /// Atomic write: Foundation writes a hidden temporary file in the same
    /// folder and renames it, so a folder watcher never sees half a photo.
    public func write(_ data: [UInt8], folder: URL, preferredName: String) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = FileNaming.uniqueURL(in: folder, fileName: preferredName) { fm.fileExists(atPath: $0.path) }
        try Data(data).write(to: url, options: .atomic)
        return url
    }
}

/// Runs a tethering session over any PTP transport: vendor-mode handshake,
/// status polling, capture, download, settings, focus and live view.
public actor TetherEngine {
    private let camera: PentaxCamera
    private let usbProductID: Int?
    private let log: @Sendable (String) -> Void
    private let emit: @Sendable (TetherEvent) -> Void
    private let writer: PhotoWriting
    private var config: EngineConfig

    private var queue: [TetherCommand] = []
    private var stopping = false
    private var model: PentaxModel?
    private var deviceInfo: DeviceInfo?
    private var deviceInfoRaw: [UInt8] = []
    private var vendorMode = false
    private var vendorFlags: UInt32?
    private var lastConditions: PentaxConditions?
    private var controls: [ExposureControl] = []
    private var unsupportedProps: Set<UInt16> = []
    private var lastControlsRefresh = Date.distantPast
    private var exposureChangedSinceRefresh = false
    private var pendingCaptureDeadline: Date?
    private var failedHandles: [UInt32: Int] = [:]
    private var ignoredHandles: Set<UInt32> = []
    private var liveView = false
    /// While set, downloads are side shots of this kind: until the deadline
    /// for the first file, then only the RAW or JPEG partner of that file.
    private var sideShot: SideShot?
    private var sideShotUntil: Date?
    private var sideShotBaseName: String?
    private var liveViewErrors = 0
    private var consecutiveFailures = 0
    private var photosThisSession = 0

    public init(transport: PTPTransport,
                usbProductID: Int?,
                config: EngineConfig,
                writer: PhotoWriting = DiskPhotoWriter(),
                log: @escaping @Sendable (String) -> Void,
                emit: @escaping @Sendable (TetherEvent) -> Void) {
        self.camera = PentaxCamera(transport: transport)
        self.usbProductID = usbProductID
        self.config = config
        self.writer = writer
        self.log = log
        self.emit = emit
    }

    public func update(_ config: EngineConfig) { self.config = config }

    public func enqueue(_ command: TetherCommand) { queue.append(command) }

    public func stop() { stopping = true }

    // MARK: Session

    /// Connects, then polls and serves commands until stopped or cancelled.
    /// Always tries to leave vendor mode on the way out.
    public func run() async {
        await connect()
        var reason: String?
        while !stopping && !Task.isCancelled {
            do {
                try await step()
                consecutiveFailures = 0
            } catch PTPError.cancelled {
                break
            } catch {
                consecutiveFailures += 1
                log("loop error \(consecutiveFailures): \(error)")
                if consecutiveFailures >= 5 {
                    reason = "Lost contact with the camera: \(error)"
                    break
                }
                await sleep(0.5)
            }
        }
        await disconnect()
        emit(.stopped(reason))
    }

    private func connect() async {
        emit(.status("Reading camera information…"))
        do {
            deviceInfoRaw = try await camera.deviceInfoBytes()
            deviceInfo = try DeviceInfo(deviceInfoRaw)
            log("DeviceInfo: model=\"\(deviceInfo?.model ?? "")\" firmware=\"\(deviceInfo?.deviceVersion ?? "")\" vendorExt=0x\(String(deviceInfo?.vendorExtensionID ?? 0, radix: 16)) ops=\(deviceInfo?.operations.count ?? 0)")
        } catch {
            log("GetDeviceInfo failed: \(error)")
        }
        model = PentaxModel.identify(deviceModel: deviceInfo?.model, usbProductID: usbProductID)
        let name = model.map { "PENTAX \($0.name)" } ?? deviceInfo?.model ?? "Camera"
        guard let model else {
            log("No vendor-mode entry for model \"\(deviceInfo?.model ?? "?")\" pid=\(usbProductID.map { String(format: "0x%04X", $0) } ?? "?")")
            let connected = summary(name: name)
            emit(.connected(connected))
            if connected.canInitiateCapture {
                emit(.problem("PentaxUtility doesn't know this camera model, so only basic mode is available."))
            } else {
                log("No standard capture command (0x100E) either, so basic mode can't take photos with this camera")
                emit(.problem("PentaxUtility can't control this camera over USB, and it has no capture command, so Take Photo is off. Camera Info can still read its battery, memory cards and clock, and its photos can be dropped on the file tools."))
            }
            return
        }
        log("Identified \(model.name): model number \(model.modelNumber), extension \(model.extensionVersion), focus \(model.focusFamily.rawValue)")
        if let pid = usbProductID, pid != model.usbProductID {
            log(String(format: "note: USB product ID 0x%04X differs from the expected 0x%04X", pid, model.usbProductID))
        }
        emit(.status("Starting Pentax vendor mode…"))
        do {
            let result = try await camera.setVendorMode(model, enabled: true)
            if result.isOK {
                vendorMode = true
                vendorFlags = result.params.count >= 2 ? result.params[1] : nil
                log("Vendor mode on, response params \(result.params)")
            } else {
                log("SetVendorMode refused: \(PTPCode.responseName(result.code))")
                emit(.problem("The camera refused Pentax control mode (\(PTPCode.responseName(result.code))). Make sure it shows the normal shooting screen, then choose Camera > Reconnect."))
            }
        } catch {
            log("SetVendorMode failed: \(error)")
            emit(.problem("Couldn't start Pentax control mode: \(error)"))
        }
        emit(.connected(summary(name: name)))
        guard vendorMode else { return }
        if let c = try? await camera.conditions() {
            lastConditions = c
            emit(.conditions(c))
            log("Initial conditions (\(c.raw.count) bytes): \(c.summary)")
        }
        await refreshControls()
        emit(.status("Ready"))
    }

    private func summary(name: String) -> CameraSummary {
        let serial = deviceInfo?.serialNumber.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return CameraSummary(displayName: name, deviceModel: deviceInfo?.model ?? "", firmware: deviceInfo?.deviceVersion ?? "",
                             model: model, vendorMode: vendorMode, vendorFlags: vendorFlags,
                             serialNumber: serial.isEmpty ? nil : USBSerialNumber(serial),
                             canInitiateCapture: deviceInfo?.operations.contains(PTPCode.initiateCapture) ?? true)
    }

    private func disconnect() async {
        if liveView {
            _ = try? await camera.setProp(PentaxProp.usbLiveViewMode, bytes: [0])
            liveView = false
            emit(.liveViewActive(false))
        }
        if vendorMode, let model {
            do {
                let r = try await camera.setVendorMode(model, enabled: false)
                log("Vendor mode off: \(PTPCode.responseName(r.code))")
            } catch {
                log("Leaving vendor mode failed: \(error)")
            }
            vendorMode = false
        }
    }

    // MARK: Loop

    private func step() async throws {
        if !queue.isEmpty {
            let command = queue.removeFirst()
            await handle(command)
            return
        }
        guard vendorMode else {
            await sleep(0.3)
            return
        }
        if liveView {
            try await liveViewStep()
            return
        }
        let c = try await camera.conditions()
        if c != lastConditions { emit(.conditions(c)) }
        if let old = lastConditions, TetherEngine.exposureChanged(old, c) { exposureChangedSinceRefresh = true }
        lastConditions = c
        if c.hasCandidate && !ignoredHandles.contains(c.candidateHandle) {
            await download(handle: c.candidateHandle)
            return
        }
        checkMissedShot()
        // Re-read the setting lists when the camera's dials changed something,
        // at most every 3 s, and otherwise every 10 s (shutter speed isn't in the
        // status block, so a dial change there shows up within 10 s). 0.1.1 read them every
        // 4 s, which was most of the log and up to 0.6 s of every 4 on the KP.
        let sinceRefresh = Date().timeIntervalSince(lastControlsRefresh)
        if !c.isBusy && pendingCaptureDeadline == nil
            && ((exposureChangedSinceRefresh && sinceRefresh > 3) || sinceRefresh > 10) {
            await refreshControls()
        }
        await sleep(config.pollInterval)
    }

    private func handle(_ command: TetherCommand) async {
        switch command {
        case .capture(let autofocus): await capture(focusMode: autofocus ? 3 : 2)
        case .autofocusOnly: await capture(focusMode: 1)
        case .sideShot(let kind, let autofocus): await capture(focusMode: autofocus ? 3 : 2, sideShot: kind)
        case .readCameraInfo: await readCameraInfo()
        case .readClock: await readClock(justSet: false, problem: nil)
        case .setClock: await setClock()
        case .focus(let steps): await focus(steps: steps)
        case .setProperty(let code, let value): await setProperty(code: code, value: value)
        case .refreshControls: await refreshControls()
        case .readProperties(let codes): await readProperties(codes)
        case .writeProperty(let code, let value): await writeProperty(code: code, value: value)
        case .liveView(let on): await setLiveView(on)
        case .discardStuckPhoto: await discardStuckPhoto()
        case .diagnostics(let environment): await runDiagnostics(environment: environment)
        case .pause(let seconds): await sleep(min(10, max(0, seconds)))
        }
    }

    private func requireVendorMode(_ what: String) -> Bool {
        if !vendorMode { emit(.problem("\(what) needs Pentax control mode, which isn't active.")) }
        return vendorMode
    }

    // MARK: Capture and download

    /// When a shot is still on its way, waits for it and downloads every
    /// photo the camera is holding, so focus never moves during an exposure
    /// and a new shot is never asked for while the last one waits. A K-1
    /// holding a photo reports itself busy and ignores a new shot command,
    /// though it answers OK: in 0.9.9 every other Star Focus shot was lost so.
    private func finishShotInFlight() async throws {
        let started = Date()
        while Date().timeIntervalSince(started) < 600 {
            if stopping || Task.isCancelled { throw PTPError.cancelled }
            let c = try await camera.conditions()
            if c != lastConditions { emit(.conditions(c)) }
            lastConditions = c
            if c.hasCandidate && !ignoredHandles.contains(c.candidateHandle) {
                await download(handle: c.candidateHandle)
                continue
            }
            guard pendingCaptureDeadline != nil else { return }
            if checkMissedShot() { return }
            await sleep(0.1)
        }
    }

    /// Reports a shot whose photo never came. Returns true when it did.
    @discardableResult
    private func checkMissedShot() -> Bool {
        guard let deadline = pendingCaptureDeadline, Date() > deadline else { return false }
        pendingCaptureDeadline = nil
        let kind = sideShotBaseName == nil ? sideShot : nil
        sideShot = nil
        sideShotUntil = nil
        sideShotBaseName = nil
        log("No photo came from the last shot" + (kind.map { " (\($0.what.lowercased()))" } ?? ""))
        emit(.capture(.idle))
        emit(.shotMissed(kind))
        if kind == nil {
            emit(.problem("The camera didn't report a new photo. Check that a shot was taken (memory card, focus, flash ready)."))
        }
        return true
    }

    private func capture(focusMode: UInt32, sideShot kind: SideShot? = nil) async {
        guard requireVendorMode(kind?.what ?? (focusMode == 1 ? "Autofocus" : "Taking a photo")) else { return }
        do {
            // The last shot's photos first, while they still count as its own.
            try await finishShotInFlight()
            if focusMode != 1 {
                // A new shot ends any side shot that is still waiting.
                sideShot = nil
                sideShotUntil = nil
                sideShotBaseName = nil
            }
            var c = try await camera.conditions()
            var waited = 0.0
            while c.isBusy && waited < 5 {
                if c.hasCandidate && !ignoredHandles.contains(c.candidateHandle) {
                    // The partner of a RAW+JPEG pair, or a photo taken on the camera.
                    await download(handle: c.candidateHandle)
                } else {
                    await sleep(0.25); waited += 0.25
                }
                c = try await camera.conditions()
            }
            lastConditions = c
            if c.isMovieMode {
                emit(.problem("The camera is in movie mode. Switch it to still photos."))
                return
            }
            if c.needsHeldBulb {
                emit(.problem("Bulb needs the camera's Bulb timer in this version. Turn the timer on in the camera, or use a timed shutter speed."))
                return
            }
            if c.isContinuousDrive {
                emit(.problem("The camera is set to continuous shooting. Set the drive mode to single frame for tethered shots."))
                return
            }
            if c.isBusy { log("camera still busy after 5 s; trying anyway") }
            var result = try await camera.initiateCapture(releaseMode: 0, focusMode: focusMode)
            var tries = 1
            while result.code == PTPCode.deviceBusy && tries < 4 {
                await sleep(0.4)
                result = try await camera.initiateCapture(releaseMode: 0, focusMode: focusMode)
                tries += 1
            }
            guard result.isOK else {
                emit(.problem("The camera refused the shot (\(PTPCode.responseName(result.code)))."))
                return
            }
            guard focusMode != 1 else { return }
            var shutter = controls.first { $0.kind == .shutter }.flatMap { PentaxFormat.shutterSeconds($0.current) } ?? 0
            if c.changeable & PentaxConditions.bulbTimerOn != 0, c.bulbTimerDenominator > 0 {
                shutter = max(shutter, Double(c.bulbTimerNumerator) / Double(c.bulbTimerDenominator))
            }
            // Long exposure noise reduction takes a dark frame as long again.
            pendingCaptureDeadline = Date().addingTimeInterval(config.shotGrace + max(0, shutter) * 2.5)
            if let kind {
                sideShot = kind
                sideShotUntil = pendingCaptureDeadline
            }
            emit(.capture(.waitingForCamera))
        } catch PTPError.cancelled {
            return
        } catch {
            emit(.problem("Taking the photo failed: \(error)"))
        }
    }

    /// How many times a file may be started over before the download counts
    /// as failed, and how long to wait each time, so a camera that is still
    /// writing a large RAW file gets about 25 seconds to finish.
    static let maximumFileRestarts = 80
    static let fileRestartPause = 0.3

    private func download(handle: UInt32) async {
        let started = Date()
        do {
            let info = try await camera.candidateInfo()
            let name = info.fileName ?? FileNaming.generatedName(extension: info.formatExtension)
            let side = sideShotKind(for: name)
            log("Candidate 0x\(String(handle, radix: 16)): \(name) format=\(info.format) quality=\(info.quality) size=\(info.sizeCode)")
            emit(.capture(.downloading(name: name, received: 0)))

            var assembler = TransferAssembler()
            var commands = 0
            var lastProgress = Date()
            transfer: while true {
                commands += 1
                guard commands < 100_000 else { throw PTPError.malformed("too many file commands") }
                let op = try await camera.fileOperation()
                if commands == 1 && op.kind != .begin { throw PTPError.malformed("first file command was \(op)") }
                if commands <= 3 || op.kind != .read { log("file command \(op)") }
                switch op.kind {
                case .end?:
                    try assembler.apply(op)
                    break transfer
                case .read?:
                    try assembler.apply(op)
                    guard op.value > 0 else { throw PTPError.malformed("read of \(op.value) bytes") }
                    var remaining = Int(op.value)
                    while remaining > 0 {
                        if stopping || Task.isCancelled { throw PTPError.cancelled }
                        let request = min(remaining, max(64 * 1024, config.blockSize))
                        let block = try await camera.dataBlock(requested: request, timeout: 60)
                        guard !block.isEmpty else { throw PTPError.malformed("empty data block") }
                        try assembler.write(block)
                        remaining -= block.count
                        if block.count < request {
                            log("short block: \(block.count) of \(request) bytes, \(remaining) left in this read; asking for the next command")
                            break
                        }
                        if Date().timeIntervalSince(lastProgress) > 0.25 {
                            lastProgress = Date()
                            emit(.capture(.downloading(name: name, received: assembler.data.count)))
                        }
                    }
                case .begin?:
                    if assembler.began {
                        let restarts = assembler.restarts + 1
                        guard restarts <= TetherEngine.maximumFileRestarts else {
                            throw PTPError.malformed("the camera started the file over \(restarts) times")
                        }
                        if restarts == 1 || restarts % 10 == 0 {
                            log("The camera started \(name) over (\(restarts)), most likely still writing it; waiting and following it")
                        }
                        await sleep(TetherEngine.fileRestartPause)
                    }
                    try assembler.apply(op)
                case .seekFromStart?, .seekFromCurrent?, .seekFromEnd?:
                    try assembler.apply(op)
                case nil:
                    throw PTPError.malformed("unknown file command \(op)")
                }
            }
            guard !assembler.data.isEmpty else { throw PTPError.malformed("the camera sent an empty file") }
            for note in assembler.mendDirectoryLinks() { log("\(name): \(note)") }
            let check = FileCheck.describe(assembler.data)
            let url = try writer.write(assembler.data, folder: side.map { config.folder(for: $0) } ?? config.folder, preferredName: name)
            let seconds = Date().timeIntervalSince(started)
            let restartNote = assembler.restarts > 0 ? ", after \(assembler.restarts) restarts by the camera" : ""
            log((side.map { "\($0.what) saved as " } ?? "Saved ") + "\(url.lastPathComponent): \(assembler.data.count) bytes in \(String(format: "%.2f", seconds)) s, \(commands) file commands, \(check)\(restartNote)")
            try await camera.finalizeCandidate()
            failedHandles[handle] = nil
            pendingCaptureDeadline = nil
            let saved = SavedPhoto(url: url, bytes: assembler.data.count, seconds: seconds, check: check)
            if let side {
                // Wait a few seconds more for the other half of a RAW+JPEG pair.
                sideShotBaseName = TetherEngine.baseName(name)
                sideShotUntil = Date().addingTimeInterval(5)
                emit(.sideShotSaved(side, saved))
            } else {
                photosThisSession += 1
                emit(.photoSaved(saved))
            }
            emit(.capture(.idle))
        } catch {
            let count = (failedHandles[handle] ?? 0) + 1
            failedHandles[handle] = count
            log("Download of candidate 0x\(String(handle, radix: 16)) failed (attempt \(count)): \(error)")
            emit(.capture(.idle))
            if count >= 3 {
                ignoredHandles.insert(handle)
                emit(.stuckPhoto(true))
                emit(.problem("A photo couldn't be downloaded after 3 tries: \(error). It is still on the memory card. Choose Camera > Discard Stuck Photo to let the camera carry on."))
            } else {
                await sleep(0.5)
            }
        }
    }

    /// Which side shot a file arriving now belongs to, if any. After the first
    /// file only its RAW or JPEG partner (same name, other extension) counts,
    /// so a photo taken on the camera straight after isn't caught.
    private func sideShotKind(for name: String) -> SideShot? {
        guard let kind = sideShot, let until = sideShotUntil else { return nil }
        guard Date() < until else {
            sideShot = nil
            sideShotUntil = nil
            sideShotBaseName = nil
            return nil
        }
        if let base = sideShotBaseName { return TetherEngine.baseName(name) == base ? kind : nil }
        return kind
    }

    static func baseName(_ name: String) -> String {
        (name as NSString).deletingPathExtension.uppercased()
    }

    private func discardStuckPhoto() async {
        guard requireVendorMode("Discarding a photo") else { return }
        do {
            try await camera.finalizeCandidate()
            log("Stuck candidate released")
        } catch {
            emit(.problem("The camera didn't accept the discard: \(error)"))
        }
        ignoredHandles.removeAll()
        failedHandles.removeAll()
        emit(.stuckPhoto(false))
    }

    // MARK: Exposure controls

    /// Whether something shown in the setting lists changed on the camera.
    static func exposureChanged(_ a: PentaxConditions, _ b: PentaxConditions) -> Bool {
        a.exposureMode != b.exposureMode || a.changeable != b.changeable || a.iso != b.iso
            || a.apertureNumerator != b.apertureNumerator || a.apertureDenominator != b.apertureDenominator
            || a.exposureCompNumerator != b.exposureCompNumerator || a.exposureCompDenominator != b.exposureCompDenominator
    }

    private func refreshControls() async {
        guard vendorMode else { return }
        lastControlsRefresh = Date()
        exposureChangedSinceRefresh = false
        let changeable = lastConditions?.changeable ?? 0
        var result: [ExposureControl] = []
        let wanted: [(ExposureControl.Kind, [UInt16], String)] = [
            (.aperture, [PentaxProp.fNumber], "Aperture"),
            (.shutter, [PentaxProp.shutterSpeed], "Shutter"),
            (.iso, [PentaxProp.extendedISO, PentaxProp.standardISO], "ISO"),
            (.exposureComp, [PentaxProp.exposureBias], "Exposure comp."),
        ]
        for (kind, codes, title) in wanted {
            let bit = TetherEngine.changeBit(kind)
            for code in codes where !unsupportedProps.contains(code) {
                do {
                    let desc = try await camera.propDesc(code)
                    let allowed = desc.allowedValues
                    let labels = allowed.map { ExposureControl.label(kind, $0, allowed: allowed) }
                    result.append(ExposureControl(kind: kind, code: code, title: title, dataType: desc.dataType,
                                                  current: desc.current, allowed: allowed, labels: labels,
                                                  changeable: changeable & bit != 0))
                    break
                } catch PTPError.response(let code2, _) {
                    log(String(format: "property 0x%04X not available (", code) + PTPCode.responseName(code2) + "); won't ask again this session")
                    unsupportedProps.insert(code)
                } catch {
                    log(String(format: "reading property 0x%04X failed: ", code) + "\(error)")
                    break
                }
            }
        }
        if result != controls {
            controls = result
            emit(.controls(result))
        }
    }

    /// Reads each property's descriptor. A property the camera says it
    /// doesn't have is not asked for again this session.
    private func readProperties(_ codes: [UInt16]) async {
        var out: [PropertyReading] = []
        for code in codes where !unsupportedProps.contains(code) {
            do {
                let desc = try await camera.propDesc(code)
                out.append(PropertyReading(code: code, current: desc.current, allowed: desc.allowedValues,
                                           writable: desc.writable))
            } catch PTPError.response(let code2, _) {
                log(String(format: "property 0x%04X not available (", code) + PTPCode.responseName(code2) + "); won't ask again this session")
                unsupportedProps.insert(code)
            } catch {
                log(String(format: "reading property 0x%04X failed: ", code) + "\(error)")
            }
        }
        emit(.properties(out))
    }

    /// Writes a property after checking its descriptor: it must be writable
    /// and, when the camera lists values, list this one. Reads it back after
    /// the same pause as an exposure change.
    private func writeProperty(code: UInt16, value: Int64) async {
        let name = String(format: "property 0x%04X", code)
        guard requireVendorMode("Changing settings") else { return }
        guard !unsupportedProps.contains(code) else {
            emit(.problem("The camera doesn't have \(name)."))
            return
        }
        do {
            let desc = try await camera.propDesc(code)
            guard desc.writable else {
                emit(.problem("The camera doesn't allow changing \(name)."))
                return
            }
            let allowed = desc.allowedValues
            guard allowed.isEmpty || allowed.contains(value) else {
                emit(.problem("The camera doesn't list \(value) for \(name)."))
                return
            }
            log("Setting \(name) to \(value) (was \(desc.current))")
            let result = try await camera.setProp(code, bytes: desc.dataType.encode(value))
            if !result.isOK {
                emit(.problem("The camera refused the change to \(name) (\(PTPCode.responseName(result.code)))."))
            }
            await sleep(0.35)
            let after = try await camera.propDesc(code)
            if after.current != value { log("after setting \(name) to \(value), the camera reports \(after.current)") }
            emit(.properties([PropertyReading(code: code, current: after.current, allowed: after.allowedValues,
                                              writable: after.writable)]))
        } catch PTPError.response(let code2, _) {
            log("\(name) not available (" + PTPCode.responseName(code2) + "); won't ask again this session")
            unsupportedProps.insert(code)
            emit(.problem("The camera doesn't have \(name)."))
        } catch {
            emit(.problem("Changing \(name) failed: \(error)"))
        }
    }

    private func setProperty(code: UInt16, value: Int64) async {
        guard requireVendorMode("Changing settings") else { return }
        guard let control = controls.first(where: { $0.code == code }) else {
            emit(.problem("That setting isn't available."))
            return
        }
        do {
            let c = try await camera.conditions()
            lastConditions = c
            let bit = TetherEngine.changeBit(control.kind)
            if c.changeable & bit == 0 {
                emit(.problem("The camera doesn't allow changing \(control.title.lowercased()) in its current mode."))
                await refreshControls()
                return
            }
            let bytes = control.dataType.encode(value)
            let result = try await camera.setProp(code, bytes: bytes)
            if !result.isOK {
                emit(.problem("The camera refused the \(control.title.lowercased()) change (\(PTPCode.responseName(result.code)))."))
            }
            // The camera applies changes a moment later; the status block shows
            // it first, so wait briefly before reading back.
            await sleep(0.35)
            if let c2 = try? await camera.conditions() { lastConditions = c2; emit(.conditions(c2)) }
            controls.removeAll { $0.code == code } // force a fresh emit
            await refreshControls()
            if let now = controls.first(where: { $0.code == code }), now.current != value {
                log("after setting \(control.title) to \(value), the camera reports \(now.current)")
            }
        } catch {
            emit(.problem("Changing \(control.title.lowercased()) failed: \(error)"))
        }
    }

    // MARK: Focus

    private func focus(steps: Int) async {
        guard requireVendorMode("Focus control"), let model, steps != 0 else { return }
        do {
            // Never move the lens while a shot is still being taken.
            try await finishShotInFlight()
            let c = try await camera.conditions()
            lastConditions = c
            if c.afMode == 0 {
                emit(.problem("Focus control needs the camera and lens set to AF."))
                return
            }
            if !liveView {
                log("Focus step sent with live view off: Pentax bodies answer OK but don't move the lens")
            }
            var far = steps > 0
            if config.reverseFocus { far.toggle() }
            let magnitude = min(abs(steps), 7)
            let result: PTPResult
            switch model.focusFamily {
            case .old:
                // 0x9016: amount 5 per step; direction 0 = near, 1 = far.
                result = try await camera.focusOld(amount: UInt32(5 * magnitude), direction: far ? 1 : 0)
            case .new:
                // 0x9017: displacement openAvNum × 5/6 per step; positive = far.
                guard c.openAvNum > 0 else {
                    emit(.problem("The camera didn't report the lens aperture needed for a focus step."))
                    return
                }
                let unit = Int(c.openAvNum) * 5 / 6
                let displacement = Int32(clamping: unit * magnitude * (far ? 1 : -1))
                let asked = steps > 0 ? "farther" : "nearer"
                let sent = far ? "far" : "near"
                let reversed = config.reverseFocus ? ", reversed by the Reverse focus setting" : ""
                log("Focus move: \(magnitude) steps \(asked), sent as \(sent)\(reversed), displacement \(displacement) (\(unit) per step)")
                result = try await camera.focusNew(displacement: displacement)
                if result.code == 0xA00C {
                    emit(.problem("The camera refused a focus move of \(magnitude) steps (displacement \(displacement)), most likely as too small. Moves of 3 steps work on the KP."))
                    return
                }
            }
            if !result.isOK {
                emit(.problem("The camera answered the focus step with \(PTPCode.responseName(result.code))."))
            }
        } catch PTPError.cancelled {
            return
        } catch {
            emit(.problem("Focus step failed: \(error)"))
        }
    }

    // MARK: Live view

    private func setLiveView(_ on: Bool) async {
        guard requireVendorMode("Live view") else { return }
        guard on != liveView else { return }
        do {
            let result = try await camera.setProp(PentaxProp.usbLiveViewMode, bytes: [on ? 1 : 0])
            if !result.isOK && on {
                emit(.problem("The camera refused live view (\(PTPCode.responseName(result.code)))."))
                return
            }
            liveView = on
            liveViewErrors = 0
            emit(.liveViewActive(on))
        } catch {
            emit(.problem("Live view failed: \(error)"))
        }
    }

    private var liveViewCounter = 0

    private func liveViewStep() async throws {
        liveViewCounter += 1
        let result = try await camera.liveViewFrame()
        if result.isOK, let start = FileCheck.jpegStart(result.data) {
            liveViewErrors = 0
            emit(.liveViewFrame(Data(result.data[start...])))
        } else {
            liveViewErrors += 1
            // The K-1 answers 0xA008 for about 0.5 s after live view starts and
            // for up to 1.5 s after each shot (24 in a row in the 12 December
            // test), so don't count misses while a shot is still on its way.
            if pendingCaptureDeadline != nil { liveViewErrors = min(liveViewErrors, 10) }
            if liveViewErrors == 100 {
                emit(.problem("The camera isn't sending live view frames (last answer \(PTPCode.responseName(result.code)))."))
                await setLiveView(false)
                return
            }
        }
        // Keep picking up photos while live view runs.
        if liveViewCounter % 5 == 0 {
            let c = try await camera.conditions()
            if c != lastConditions { emit(.conditions(c)) }
            lastConditions = c
            if c.hasCandidate && !ignoredHandles.contains(c.candidateHandle) {
                await download(handle: c.candidateHandle)
            } else {
                checkMissedShot()
            }
        }
        await sleep(0.06)
    }

    // MARK: Camera Info

    /// Reads what Camera Info shows. Read-only: changes nothing on the camera.
    private func readCameraInfo() async {
        if let raw = try? await camera.deviceInfoBytes(), let fresh = try? DeviceInfo(raw) {
            deviceInfo = fresh
        }
        var battery: BatteryReading?
        do {
            battery = BatteryReading(try await camera.propDesc(PTPCode.batteryLevel))
            log("Battery level: \(battery.map { "\($0.current) on a scale of \($0.minimum) to \($0.maximum)" } ?? "-")")
        } catch {
            log("Battery level not available: \(error)")
        }
        var storages: [StorageInfo] = []
        var emptySlots = 0
        var storageReadable = true
        do {
            var r = ByteReader(try await camera.storageIDsBytes())
            let ids = try r.u32Array(limit: 16)
            for id in ids {
                guard StorageInfo.hasMedia(id) else { emptySlots += 1; continue }
                do {
                    let info = try StorageInfo(id: id, try await camera.storageInfoBytes(id))
                    let sizes = "\(info.freeBytes / 1_048_576) MB free of \(info.maxCapacity / 1_048_576) MB, \(info.freeImages.map(String.init) ?? "-") photos"
                    if info.isPlaceholder {
                        log(String(format: "Storage 0x%08X: ", id) + "not a real card (" + sizes + "), left out")
                        continue
                    }
                    storages.append(info)
                    log(String(format: "Storage 0x%08X: ", id) + "\(info.storageDescription), " + sizes)
                } catch {
                    log(String(format: "GetStorageInfo 0x%08X failed: ", id) + "\(error)")
                }
            }
        } catch {
            storageReadable = false
            log("Reading memory cards failed: \(error)")
        }
        let info = deviceInfo
        emit(.cameraInfo(CameraInfoReport(
            manufacturer: info?.manufacturer ?? "",
            model: info?.model ?? "",
            firmware: info?.deviceVersion ?? "",
            vendorExtension: info?.vendorExtensionDesc ?? "",
            operationCount: info?.operations.count ?? 0,
            propertyCount: info?.properties.count ?? 0,
            knownModel: model,
            vendorMode: vendorMode,
            battery: battery,
            storages: storages,
            emptySlots: emptySlots,
            storageReadable: storageReadable,
            readAt: Date())))
    }

    // MARK: Clock

    /// Reads the camera's clock and reports it with the Mac's time.
    private func readClock(justSet: Bool, problem: String?) async {
        if deviceInfo == nil, let raw = try? await camera.deviceInfoBytes(), let fresh = try? DeviceInfo(raw) {
            deviceInfo = fresh
        }
        let listed = deviceInfo?.properties.contains(PTPCode.dateTime) ?? false
        var writable: Bool?
        if let desc = try? await camera.propDescBytes(PTPCode.dateTime), desc.count >= 5 {
            writable = desc[4] == 1
        }
        var text: String?
        var trouble = problem
        do {
            text = try await camera.dateTimeText()
        } catch {
            if trouble == nil {
                trouble = listed ? "The camera didn't give its date and time: \(error)"
                                 : "This camera doesn't offer its date and time over USB."
            }
        }
        let readAt = Date()
        let date = text.flatMap { PTPDateTime.parse($0) }
        if let text, date == nil, trouble == nil {
            trouble = "The camera's date and time (\(text)) couldn't be read."
        }
        var line = "Camera clock: " + (text ?? "-")
        if let date { line += String(format: ", %+.0f s from the Mac", date.timeIntervalSince(readAt)) }
        let writableText: String = writable.map { (w: Bool) -> String in w ? "yes" : "no" } ?? "unknown"
        line += ", listed \(listed), writable \(writableText)"
        log(line)
        emit(.clock(CameraClockReading(text: text, date: date, readAt: readAt, listed: listed, writable: writable,
                                       problem: trouble, justSet: justSet)))
    }

    /// Sets the camera's clock to the Mac's local time, to the second.
    private func setClock() async {
        // Wait for the start of the next second, so the camera's whole-second
        // clock lands as close to the Mac's as it can.
        let now = Date()
        let wait = 1 - now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
        await sleep(wait)
        let text = PTPDateTime.format(Date().addingTimeInterval(0.05))
        var problem: String?
        do {
            let result = try await camera.setDateTime(text)
            if result.isOK {
                log("Set the camera clock to \(text)")
            } else {
                problem = "The camera refused the new date and time (\(PTPCode.responseName(result.code)))."
            }
        } catch {
            problem = "Setting the camera's date and time failed: \(error)"
        }
        if let problem { log(problem) }
        await readClock(justSet: problem == nil, problem: problem)
    }

    // MARK: Diagnostics

    /// Read-only camera check. Changes nothing on the camera.
    private func runDiagnostics(environment: String) async {
        var lines: [String] = ["PentaxUtility camera check", environment, ""]
        func add(_ s: String) { lines.append(s) }
        add("USB product ID: " + (usbProductID.map { String(format: "0x%04X", $0) } ?? "unknown"))
        do {
            let raw = try await camera.deviceInfoBytes()
            let info = try DeviceInfo(raw)
            add("\n== DeviceInfo ==\n" + info.report)
            add("Has standard InitiateCapture (0x100E): \(info.operations.contains(PTPCode.initiateCapture) ? "yes" : "no")")
            add("Has Pentax InitiateCapture (0x9011): \(info.operations.contains(PentaxOp.initiateCapture) ? "yes" : "no (may still work in vendor mode)")")
        } catch {
            add("GetDeviceInfo failed: \(error)")
        }
        add("\n== Model ==")
        if let model {
            add("Matched \(model.name): model number \(model.modelNumber), extension \(model.extensionVersion), focus command \(model.focusFamily == .old ? "0x9016" : "0x9017")")
        } else {
            add("No match in PentaxUtility's model table")
        }
        add("Vendor mode active: \(vendorMode ? "yes" : "no")" + (vendorFlags.map { String(format: ", flags 0x%08X", $0) } ?? ""))
        add("Photos downloaded this session: \(photosThisSession)")
        if let ids = try? await camera.storageIDsBytes() {
            add("\n== Storage IDs ==\n" + Hex.string(ids, limit: 64))
        }
        if vendorMode {
            do {
                let raw = try await camera.ok(PTPOperation(PentaxOp.getAllConditions)).data
                add("\n== GetAllConditions (\(raw.count) bytes) ==")
                if let c = try? PentaxConditions(raw) { add(c.summary) }
                add(Hex.dump(raw))
            } catch {
                add("GetAllConditions failed: \(error)")
            }
        }
        add("\n== Device properties ==")
        let props: [UInt16] = [0x5001, 0x5005, 0x5007, 0x500A, 0x500F, 0x5010, 0x5011, 0xD00F, 0xD013, 0xD01B, 0xD01E, 0xD035]
        for code in props {
            let name = String(format: "0x%04X ", code) + PTPCode.propertyName(code)
            do {
                let raw = try await camera.propDescBytes(code)
                if let d = try? DevicePropDesc(raw) {
                    let values = d.allowedValues
                    add("\(name): type=0x\(String(d.dataType.rawValue, radix: 16)) writable=\(d.writable) current=\(d.current) values(\(values.count))=\(values.prefix(80).map(String.init).joined(separator: ","))")
                } else {
                    add("\(name): unparsed")
                }
                add("    raw: " + Hex.string(raw, limit: 512))
            } catch {
                add("\(name): \(error)")
            }
        }
        add("\nEnd of camera check.")
        emit(.diagnosticsReport(lines.joined(separator: "\n")))
    }

    static func changeBit(_ kind: ExposureControl.Kind) -> UInt32 {
        switch kind {
        case .aperture: return PentaxConditions.canChangeAperture
        case .shutter: return PentaxConditions.canChangeShutter
        case .iso: return PentaxConditions.canChangeISO
        case .exposureComp: return PentaxConditions.canChangeEV
        }
    }

    private func sleep(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}
