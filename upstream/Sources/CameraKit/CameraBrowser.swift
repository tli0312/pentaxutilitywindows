import Foundation
@preconcurrency import ImageCaptureCore
import PTPKit

/// Finds a Pentax camera on USB with ImageCaptureCore, opens a session and
/// reports what happens. Delegate calls arrive on the main thread and are
/// passed on to the main actor.
public final class CameraBrowser: NSObject, ICDeviceBrowserDelegate, ICCameraDeviceDelegate, @unchecked Sendable {
    public enum Event {
        case log(String)
        case status(String)
        case found(ICCameraDevice)
        case sessionReady(ICCameraDevice)
        case sessionFailed(String)
        case removed
        /// Files that appeared on the card after Image Capture finished reading it.
        case itemsAdded([ICCameraItem])
        /// Image Capture finished reading the card (it may come after sessionReady
        /// when the wait ran out).
        case catalogComplete
    }

    /// How long to wait for Image Capture to read the card before trying the
    /// camera anyway, if the camera doesn't answer the early checks first. While it reads, the camera doesn't answer other commands:
    /// in the 12 December test a K-3 Mark III with a full card was still being
    /// read after 75 s, and commands sent after 8 s got no answer.
    public static let catalogWait: TimeInterval = 180

    private let browser = ICDeviceBrowser()
    public private(set) var camera: ICCameraDevice?
    private var readyTimer: Timer?
    private var sessionReported = false
    private var sessionOpenedAt = Date()
    /// Files Image Capture has listed so far while reading the card.
    private var filesListed = 0
    public private(set) var catalogComplete = false
    /// A question sent to the camera while Image Capture reads the card, to
    /// see whether the camera already answers. Only one is out at a time.
    private var probeOut = false
    /// Early checks that got no usable answer, so the log notes only some.
    private var probeMisses = 0
    private let onEvent: @MainActor (Event) -> Void

    public init(onEvent: @escaping @MainActor (Event) -> Void) {
        self.onEvent = onEvent
        super.init()
        browser.delegate = self
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue) ?? .camera
    }

    private func send(_ event: Event) {
        let handler = onEvent
        Task { @MainActor in handler(event) }
    }

    public func start() {
        send(.status("Looking for a Pentax camera on USB…"))
        browser.start()
    }

    public func stopBrowsing() {
        browser.stop()
    }

    /// Opens a session on the current camera again, after a disconnect.
    public func reopen() {
        guard let camera else {
            send(.status("No camera connected"))
            return
        }
        open(camera)
    }

    public func closeSession() {
        readyTimer?.invalidate()
        readyTimer = nil
        sessionReported = false
        catalogComplete = false
        camera?.requestCloseSession()
    }

    /// Basic mode: the standard PTP capture command, through ImageCaptureCore.
    public func takePictureBasic() {
        camera?.requestTakePicture()
    }

    public func downloadBasic(_ file: ICCameraFile, to folder: URL, completion: @escaping @MainActor (String?, String?) -> Void) {
        let options: [ICDownloadOption: Any] = [.downloadsDirectoryURL: folder, .overwrite: false]
        _ = file.requestDownload(options: options) { name, error in
            Task { @MainActor in completion(name, error?.localizedDescription) }
        }
    }

    private func open(_ camera: ICCameraDevice) {
        sessionReported = false
        catalogComplete = false
        probeOut = false
        probeMisses = 0
        filesListed = 0
        sessionOpenedAt = Date()
        send(.status("Opening \(camera.name ?? "camera")…"))
        camera.requestOpenSession()
    }

    private func reportSessionReady(_ camera: ICCameraDevice, why: String) {
        guard !sessionReported else { return }
        sessionReported = true
        readyTimer?.invalidate()
        readyTimer = nil
        send(.log("Session ready (\(why))"))
        send(.sessionReady(camera))
    }

    /// Image Capture reads every file on the card before it reports the
    /// camera ready, and on a full card that takes minutes. The camera may
    /// already answer our own commands in between, so ask it something that
    /// only the camera can answer (the battery level), one question at a time.
    /// If it answers, start at once; the card's old files are never needed,
    /// since tethering only takes new photos.
    private func probe(_ camera: ICCameraDevice) {
        guard !sessionReported, !probeOut, camera === self.camera else { return }
        probeOut = true
        let sentAt = Date()
        let question = PTPOperation(PTPCode.getDevicePropValue, [UInt32(PTPCode.batteryLevel)])
        let command = Data(question.commandContainer(transactionID: 1))
        camera.requestSendPTPCommand(command, outData: nil) { [weak self] _, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.probeOut = false
                guard camera === self.camera, !self.sessionReported else { return }
                let waited = String(format: "%.1f s", Date().timeIntervalSince(self.sessionOpenedAt))
                let took = String(format: "%.1f s", Date().timeIntervalSince(sentAt))
                func missed(_ why: String) {
                    self.probeMisses += 1
                    if self.probeMisses == 1 || self.probeMisses % 15 == 0 {
                        self.send(.log("Early check \(self.probeMisses) at \(waited): \(why); waiting for the card to be read"))
                    }
                }
                if let error {
                    missed(error.localizedDescription)
                    return
                }
                guard let answer = PTPResult.parseResponseContainer([UInt8](response)) else {
                    missed("unreadable answer")
                    return
                }
                let code = "0x" + String(answer.code, radix: 16, uppercase: true)
                if answer.code == PTPCode.deviceBusy {
                    missed("the camera says it is busy (\(code))")
                    return
                }
                let percent = camera.contentCatalogPercentCompleted
                self.send(.log("The camera answered after \(waited) (in \(took), \(code)) while Image Capture is still reading the card (\(percent)%, \(self.filesListed) files so far)"))
                self.reportSessionReady(camera, why: "camera answers while the card is still being read")
            }
        }
    }

    // MARK: ICDeviceBrowserDelegate

    public func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        let vid = Int(device.usbVendorID)
        let pid = Int(device.usbProductID)
        send(.log("Found device \"\(device.name ?? "?")\" USB \(hex4(vid)):\(hex4(pid))"))
        guard camera == nil, let cam = device as? ICCameraDevice else { return }
        guard vid == PentaxModel.usbVendorID else {
            send(.log(PentaxModel.ignoredDeviceNote(name: device.name, usbVendorID: vid)))
            return
        }
        camera = cam
        cam.delegate = self
        send(.found(cam))
        open(cam)
    }

    public func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        guard device === camera else { return }
        cameraGone()
    }

    private func cameraGone() {
        readyTimer?.invalidate()
        readyTimer = nil
        camera = nil
        sessionReported = false
        catalogComplete = false
        send(.removed)
    }

    // MARK: ICDeviceDelegate

    public func didRemove(_ device: ICDevice) {
        guard device === camera else { return }
        cameraGone()
    }

    public func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        if let error {
            send(.sessionFailed("Couldn't open the camera: \(error.localizedDescription). Quit Image Capture, Photos, PentaxWifi and other photo apps, then choose Camera > Reconnect."))
            return
        }
        send(.log("Session open"))
        // The catalog can be complete before this arrives (an empty card).
        guard !sessionReported else { return }
        send(.status("Reading the camera's memory card…"))
        if let cam = camera { probe(cam) }
        // The camera only answers our commands once Image Capture has finished
        // reading the card. A full card can take minutes, so show progress and
        // only give up waiting after catalogWait.
        readyTimer?.invalidate()
        readyTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self, let cam = self.camera, !self.sessionReported else {
                timer.invalidate()
                return
            }
            let waited = Date().timeIntervalSince(self.sessionOpenedAt)
            if waited >= CameraBrowser.catalogWait {
                self.reportSessionReady(cam, why: "card still being read after \(Int(waited)) s, \(self.filesListed) files so far; trying anyway")
            } else {
                self.probe(cam)
                var done = "\(Int(waited)) s"
                let percent = cam.contentCatalogPercentCompleted
                if percent > 0 && percent < 100 { done += ", \(percent)%" }
                if self.filesListed > 0 { done += ", \(self.filesListed) files" }
                self.send(.status("macOS is reading the photos already on the memory card (\(done)). The camera waits for this, so a full card takes a while; a fresh card connects at once."))
            }
        }
    }

    public func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        send(.log("Session closed" + (error.map { ": \($0.localizedDescription)" } ?? "")))
    }

    public func deviceDidBecomeReady(_ device: ICDevice) {
        send(.log("Device ready"))
        if let cam = camera, device === cam { probe(cam) }
    }

    public func device(_ device: ICDevice, didEncounterError error: Error?) {
        if let error { send(.log("Image Capture error: \(error.localizedDescription)")) }
    }

    // MARK: ICCameraDeviceDelegate

    public func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        guard device === camera, !catalogComplete else { return }
        catalogComplete = true
        let waited = Date().timeIntervalSince(sessionOpenedAt)
        send(.log(String(format: "Card catalog complete after %.1f s (%ld files listed while reading)", waited, filesListed)))
        reportSessionReady(device, why: "card catalog complete")
        send(.catalogComplete)
    }

    public func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        // Until the catalog is complete, added items are files already on the
        // card, not new photos. 0.1.1 passed them on and basic mode copied a
        // K-3 Mark III's old card files into the save folder.
        guard catalogComplete else {
            filesListed += items.count
            return
        }
        send(.itemsAdded(items))
    }

    public func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}

    public func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}

    public func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}

    public func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

    public func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

    public func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {
        let bytes = [UInt8](eventData)
        send(.log("PTP event [\(Hex.string(bytes, limit: 32))]"))
    }

    public func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        send(.log("Camera access restriction removed"))
    }

    public func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        send(.log("Camera access restriction on (the camera may be locked or busy)"))
    }
}

public func hex4<T: BinaryInteger>(_ value: T) -> String {
    let s = String(Int(value), radix: 16, uppercase: true)
    return String(repeating: "0", count: max(0, 4 - s.count)) + s
}
