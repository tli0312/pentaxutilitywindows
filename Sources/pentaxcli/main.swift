// pentaxcli: a small command-line tool on the Windows engine, for checking a
// camera without the app.
//
//   pentaxcli list          portable devices Windows sees
//   pentaxcli usb           Ricoh USB devices and their drivers
//   pentaxcli info          opens the first Pentax and reads its details,
//                           vendor mode and shooting conditions
//   pentaxcli version       the engine and LibRaw versions (the build checks
//                           with it that the bundled DLLs load)
//   pentaxcli hotpixels F   measures dark frame F as Hot Pixel Check does:
//                           background level, whether it looks lit, count
//   pentaxcli rawinfo F     opens RAW file F as Pixel Shift does and prints
//                           its size and number of frames
//   pentaxcli tifftest F    writes a 16-bit test pattern to TIFF file F the
//                           way Pixel Shift and Film Scanning do (the build
//                           checks it with scripts/check-tiff.py)
//
// It never prints serial numbers or device paths.

import Foundation
import PTPKit
import CameraKitWin
import AppCore
import ToolKit
import ImageKit
import ImagingBridge
import LibRawBridge

func line(_ s: String) { print(s); fflush(stdout) }

func list() throws {
    let devices = try PortableDevices.list()
    if devices.isEmpty { line("No portable devices found."); return }
    for d in devices { line((d.isPentax ? "* " : "  ") + d.logDescription) }
}

func info() async throws {
    guard let device = try PortableDevices.list().first(where: { $0.isPentax }) else {
        line("No Pentax or Ricoh camera found. Is it on, in PTP mode, and plugged in?")
        return
    }
    line("Opening " + device.logDescription)
    let transport = try WPDTransport(path: device.path)
    defer { transport.close() }
    let camera = PentaxCamera(transport: transport)
    let di = try DeviceInfo(try await camera.deviceInfoBytes())
    line("Model: \(di.manufacturer) \(di.model), firmware \(di.deviceVersion)")
    line("Vendor extension: \(String(format: "0x%08X", di.vendorExtensionID)) v\(di.vendorExtensionVersion)")
    line("Operations: \(di.operations.count), of which vendor: \(di.operations.filter { $0 >= 0x9000 }.count)")
    let vendor = transport.vendorOperations
    line("Vendor operations the driver will pass: \(vendor.count)")
    guard let model = PentaxModel.identify(deviceModel: di.model, usbProductID: device.usbProductID) else {
        line("This body is not in the app's list of USB bodies.")
        return
    }
    line("Known body: \(model.name)")
    let on = try await camera.setVendorMode(model, enabled: true)
    line("SetVendorMode on: \(PTPCode.responseName(on.code))")
    if on.code == PTPCode.ok {
        let c = try await camera.conditions()
        line("Conditions: \(c)")
        let off = try await camera.setVendorMode(model, enabled: false)
        line("SetVendorMode off: \(PTPCode.responseName(off.code))")
    }
    let ids = try await camera.storageIDsBytes()
    line("Storage ID bytes: \(ids.count)")
}

func hotPixels(_ path: String) {
    let url = URL(fileURLWithPath: path)
    let outcome = HotPixelCheck.measure(url, sensitivity: .medium)
    if let error = outcome.error { line(error); exit(1) }
    guard let scan = outcome.scan else { line("No result."); exit(1) }
    line("Picture: \(scan.width) x \(scan.height)")
    line(String(format: "Background mean: %.2f (above 25 counts as lit)", scan.backgroundMean))
    line(String(format: "Background spread: %.2f", scan.backgroundSpread))
    line("Looks lit: \(scan.looksLit ? "yes" : "no")")
    line("Threshold: \(scan.threshold)")
    line("Hot pixels: \(scan.pixels.count)\(scan.truncated ? " (stopped at the limit)" : "")")
}

func rawInfo(_ path: String) {
    var info = LRBInfo()
    var error = [CChar](repeating: 0, count: 256)
    let size = error.count
    let status = URL(fileURLWithPath: path).withUnsafeFileSystemRepresentation { p in
        ib_raw_info(p, &info, &error, size)
    }
    if status != 0 {
        line("Couldn't open it: " + error.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        exit(1)
    }
    line("Picture: \(info.width) x \(info.height), \(info.frameCount) frame(s)")
}

func tiffTest(_ path: String) {
    let width = 64, height = 48
    var rgb = [UInt16](repeating: 0, count: width * height * 3)
    for y in 0..<height {
        for x in 0..<width {
            let r = UInt16(truncatingIfNeeded: x * 1031 + y * 17)
            let i = 3 * (y * width + x)
            rgb[i] = r; rgb[i + 1] = r ^ 0x5555; rgb[i + 2] = 65535 - r
        }
    }
    do {
        try TIFFWriter.write16(rgb, width: width, height: height, to: URL(fileURLWithPath: path))
        line("Wrote a \(width) x \(height) 16-bit test TIFF")
    } catch {
        line("Couldn't write it: \(error.localizedDescription)")
        exit(1)
    }
}

let args = CommandLine.arguments.dropFirst()
do {
    switch args.first ?? "list" {
    case "list": try list()
    case "usb": line(PortableDevices.usbReport())
    case "info": try await info()
    case "version": line(CoreInfo.engineVersion); line("LibRaw " + CoreInfo.libRawVersion)
    case "hotpixels" where args.count >= 2: hotPixels(args[args.startIndex + 1])
    case "rawinfo" where args.count >= 2: rawInfo(args[args.startIndex + 1])
    case "tifftest" where args.count >= 2: tiffTest(args[args.startIndex + 1])
    default: line("Usage: pentaxcli list | usb | info | version | hotpixels <file> | rawinfo <file> | tifftest <file>")
    }
} catch {
    line("Error: \(error)")
    exit(1)
}
