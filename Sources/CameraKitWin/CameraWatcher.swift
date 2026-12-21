// Finds a Pentax camera among Windows' portable devices and notices when it
// is plugged in or out, in place of the Mac's ICDeviceBrowser.

import Foundation
import PTPKit
import WPDBridge

public struct PortableDevice: Sendable, Equatable {
    /// The WPD path. It holds the USB serial number, so it is never logged.
    public var path: String
    public var name: String
    public var manufacturer: String
    public var usbVendorID: Int
    public var usbProductID: Int

    public var isRicoh: Bool { usbVendorID == PentaxModel.usbVendorID }

    /// A memory card, card reader or drive, which Windows also lists as a
    /// portable device, named by its volume label (often "K-1" on a card
    /// formatted in the camera). Its path names the storage stack rather
    /// than a USB camera.
    public var isStorageVolume: Bool {
        let p = path.uppercased()
        return p.contains("STORAGE#VOLUME") || p.contains("USBSTOR") || p.contains("WPDBUSENUM") || p.contains("SCSI#")
    }

    /// Whether this looks like a Pentax or Ricoh camera.
    public var isPentax: Bool {
        isRicoh || manufacturer.uppercased().contains("PENTAX") || manufacturer.uppercased().contains("RICOH")
            || PentaxModel.looksLikePentax(deviceName: name)
    }

    /// A description for the log, with no serial number in it.
    public var logDescription: String {
        "\"\(name)\" by \"\(manufacturer)\", USB " + String(format: "%04X:%04X", usbVendorID, usbProductID)
    }
}

public enum PortableDevices {
    public static func list() throws -> [PortableDevice] {
        var infos = [WPDDeviceInfo](repeating: WPDDeviceInfo(), count: 32)
        var error = [CChar](repeating: 0, count: 256)
        let n = wpd_list_devices(&infos, Int32(infos.count), &error, error.count)
        guard n >= 0 else { throw PTPError.transport(String(cString: error)) }
        return infos.prefix(Int(n)).map { info in
            PortableDevice(path: cString(info.path), name: cString(info.name), manufacturer: cString(info.manufacturer),
                           usbVendorID: Int(info.usbVendorID), usbProductID: Int(info.usbProductID))
        }
    }

    /// The USB devices from Ricoh Imaging and the drivers Windows gave them.
    public static func usbReport() -> String {
        var buffer = [CChar](repeating: 0, count: 8192)
        wpd_usb_report(&buffer, buffer.count)
        return String(cString: buffer)
    }

    static func cString<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

/// Polls the device list and reports a Pentax camera arriving or leaving.
public final class CameraWatcher: @unchecked Sendable {
    public enum Event: Sendable {
        case found(PortableDevice)
        case removed(PortableDevice)
        case ignored(String)
        case failed(String)
    }

    private let interval: TimeInterval
    private let onEvent: @Sendable (Event) -> Void
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "PentaxUtility.watcher")
    private var current: PortableDevice?
    private var reportedOthers: Set<String> = []
    private var lastError: String?

    public init(interval: TimeInterval = 1.5, onEvent: @escaping @Sendable (Event) -> Void) {
        self.interval = interval
        self.onEvent = onEvent
    }

    public func start() {
        queue.async { [weak self] in
            guard let self, self.timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now(), repeating: self.interval)
            t.setEventHandler { [weak self] in self?.poll() }
            self.timer = t
            t.resume()
        }
    }

    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
        }
    }

    /// Forgets the current camera, so it is reported again on the next poll
    /// (Reconnect).
    public func rescan() {
        queue.async { [weak self] in
            self?.current = nil
            self?.poll()
        }
    }

    private func poll() {
        let devices: [PortableDevice]
        do {
            devices = try PortableDevices.list()
            lastError = nil
        } catch {
            let text = "\(error)"
            if text != lastError { onEvent(.failed(text)) }
            lastError = text
            return
        }
        if let current, !devices.contains(where: { $0.path == current.path }) {
            self.current = nil
            onEvent(.removed(current))
        }
        guard self.current == nil else { return }
        for device in devices {
            if device.isRicoh {
                current = device
                onEvent(.found(device))
                return
            }
            if !reportedOthers.contains(device.path) {
                reportedOthers.insert(device.path)
                if device.isStorageVolume {
                    if PentaxModel.looksLikePentax(deviceName: device.name) {
                        onEvent(.ignored("\"\(device.name)\" is a memory card or drive, not a camera connection, so it is left alone. A camera connected as a drive (USB set to MSC) can't be controlled: set its USB connection to PTP. Photos on the card can still be dropped on Camera Info, Hot Pixel Check, Sensor Dust Check and Camera Health Log."))
                    }
                } else if device.isPentax {
                    onEvent(.ignored(PentaxModel.ignoredDeviceNote(name: device.name, usbVendorID: device.usbVendorID)))
                }
            }
        }
    }
}
