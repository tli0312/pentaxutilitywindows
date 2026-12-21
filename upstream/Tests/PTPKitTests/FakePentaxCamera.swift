import Foundation
@testable import PTPKit

/// A simulated Pentax body that answers the vendor commands the way the
/// published protocol notes describe. It lets the whole tethering loop run in
/// tests without hardware.
final class FakePentaxCamera: PTPTransport, @unchecked Sendable {
    let lock = NSLock()
    var model = "PENTAX K-1"
    /// Lists the standard capture command (0x100E) in DeviceInfo.
    var hasStandardCapture = false
    var file: [UInt8]
    var fileName = "IMGP0001.JPG"
    var readChunk = 300_000
    var hasCandidate = false
    var handle: UInt32 = 0x1001
    var vendorMode = false
    var log: [PTPOperation] = []
    var dataOutLog: [(UInt16, [UInt8])] = []
    var fileCommands: [PentaxFileOperation] = []
    /// Times the camera starts the file and then begins again, as a KP did
    /// while still writing a DNG: a bare begin, or a begin and the first
    /// part of the file.
    var falseStarts = 0
    var offset = 0
    var aperture: Int64 = 800
    /// White balance (0x5005): 2 is the standard's Automatic.
    var whiteBalance: Int64 = 2
    var changeable: UInt32 = 0x0F
    /// The camera's clock text; nil for a body without DateTime over USB.
    var clockText: String? = "20240101T120000"
    /// RAW+JPEG: each shot gives IMGPnnnn.JPG and then IMGPnnnn.DNG, numbered from 1.
    var rawPlusJpeg = false
    /// Like a K-1: while it holds a photo it reports itself busy, and a shot
    /// command is answered OK but takes no photo.
    var busyWhileHolding = false
    /// Shot commands to answer OK without taking a photo.
    var skipCaptures = 0
    /// Seconds from the shot command until its photo is ready.
    var exposure: TimeInterval = 0
    private var readyAt = Date.distantPast
    private var queuedFiles: [(name: String, bytes: [UInt8])] = []
    private var shotNumber = 0
    /// Shot commands that took a photo, and those that didn't.
    var photosTaken = 0
    var capturesIgnored = 0

    init(fileSize: Int = 1_000_000) {
        var bytes = [UInt8](repeating: 0, count: fileSize)
        for i in 0..<fileSize { bytes[i] = UInt8(truncatingIfNeeded: i &* 31 &+ 7) }
        bytes[0] = 0xFF; bytes[1] = 0xD8; bytes[2] = 0xFF
        bytes[fileSize - 2] = 0xFF; bytes[fileSize - 1] = 0xD9
        file = bytes
    }

    var operations: [UInt16] { lock.sync { log.map(\.code) } }

    func transact(_ op: PTPOperation, dataOut: [UInt8]?, timeout: TimeInterval) async throws -> PTPResult {
        lock.sync { () -> PTPResult in
            log.append(op)
            if let dataOut { dataOutLog.append((op.code, dataOut)) }
            return answer(op, dataOut: dataOut)
        }
    }

    private func ok(_ data: [UInt8] = [], params: [UInt32] = []) -> PTPResult {
        PTPResult(code: PTPCode.ok, params: params, data: data)
    }

    private func answer(_ op: PTPOperation, dataOut: [UInt8]?) -> PTPResult {
        switch op.code {
        case PTPCode.getDeviceInfo:
            return ok(FakePentaxCamera.deviceInfo(model: model, clock: clockText != nil, standardCapture: hasStandardCapture))
        case PentaxOp.setVendorMode:
            guard op.params.count == 5, op.params[0] == 13, op.params[1] == 77970 else {
                return PTPResult(code: PTPCode.generalError)
            }
            vendorMode = op.params[2] == 1
            return ok(params: [0, 0x1234])
        case PentaxOp.getAllConditions:
            guard vendorMode else { return PTPResult(code: PTPCode.generalError) }
            if !hasCandidate && !queuedFiles.isEmpty && Date() >= readyAt { nextFile() }
            return ok(conditionsBlock())
        case PentaxOp.initiateCapture:
            if skipCaptures > 0 || (busyWhileHolding && (hasCandidate || !queuedFiles.isEmpty)) {
                skipCaptures = max(0, skipCaptures - 1)
                capturesIgnored += 1
                return ok()
            }
            photosTaken += 1
            if rawPlusJpeg {
                shotNumber += 1
                let stem = String(format: "IMGP%04d", shotNumber)
                queuedFiles = [(stem + ".JPG", file), (stem + ".DNG", file)]
            } else {
                queuedFiles = [(fileName, file)]
            }
            readyAt = Date().addingTimeInterval(exposure)
            if exposure <= 0 { nextFile() }
            return ok()
        case PentaxOp.focusControl, PentaxOp.focusControlNew:
            return ok()
        case PentaxOp.getTransferCandidateFileInfo:
            var w = ByteWriter()
            w.u8(1); w.u8(3); w.u8(1); w.u8(UInt8(fileName.utf16.count))
            for u in fileName.utf16 { w.u16(u) }
            return ok(w.bytes)
        case PentaxOp.getCamFileOperationCommand:
            guard !fileCommands.isEmpty else { return PTPResult(code: PTPCode.generalError) }
            let c = fileCommands.removeFirst()
            if c.kind == .begin { offset = 0 }
            var w = ByteWriter()
            w.u8(c.rawOperation); w.u32(UInt32(bitPattern: c.value))
            return ok(w.bytes)
        case PentaxOp.getTransferFileDataBlock:
            let n = min(Int(op.params[0]), file.count - offset)
            let block = Array(file[offset..<(offset + n)])
            offset += n
            // Real cameras may pad the data phase; Param1 is the valid count.
            return ok(block + [0xEE, 0xEE], params: [UInt32(n)])
        case PentaxOp.deleteTransferCandidate:
            hasCandidate = false
            nextFile()
            return ok([0, 0, 0, 0])
        case PTPCode.getDevicePropDesc:
            return propDesc(UInt16(op.params[0]))
        case PTPCode.getStorageIDs:
            // Slot 1 has a card, slot 2 is empty, and a third entry is one of
            // the extra entries a K-1 lists that isn't a real card.
            var w = ByteWriter()
            w.u32(3); w.u32(0x0001_0001); w.u32(0x0002_0000); w.u32(0x0003_0001)
            return ok(w.bytes)
        case PTPCode.getStorageInfo:
            if op.params.first == 0x0003_0001 { return ok(CameraInfoDatasetTests.k1Placeholder) }
            guard op.params.first == 0x0001_0001 else { return PTPResult(code: 0x2008) } // InvalidStorageID
            return ok(FakePentaxCamera.storageInfo())
        case PTPCode.getDevicePropValue:
            guard op.params.first == 0x5011, let clockText else { return PTPResult(code: 0x200A) }
            var w = ByteWriter()
            w.ptpString(clockText)
            return ok(w.bytes)
        case PTPCode.setDevicePropValue:
            if op.params[0] == 0x5007, let d = dataOut, d.count == 2 {
                aperture = Int64(UInt16(d[0]) | UInt16(d[1]) << 8)
            }
            if op.params[0] == 0x5005, let d = dataOut, d.count == 2 {
                whiteBalance = Int64(UInt16(d[0]) | UInt16(d[1]) << 8)
            }
            if op.params[0] == 0x500A { return PTPResult(code: 0x200F) } // AccessDenied: read-only
            if op.params[0] == 0x5011 {
                guard clockText != nil, let d = dataOut else { return PTPResult(code: 0x200A) }
                var r = ByteReader(d)
                guard let text = try? r.ptpString(), text.count >= 15 else { return PTPResult(code: 0x201C) } // InvalidDevicePropValue
                clockText = text
            }
            return ok()
        default:
            return PTPResult(code: 0x2005) // OperationNotSupported
        }
    }

    /// Makes the next waiting file the candidate.
    private func nextFile() {
        guard !hasCandidate, !queuedFiles.isEmpty else { return }
        let next = queuedFiles.removeFirst()
        fileName = next.name
        hasCandidate = true
        fileCommands = []
        for start in 0..<falseStarts {
            fileCommands.append(PentaxFileOperation(.begin))
            if start % 2 == 1 { fileCommands.append(PentaxFileOperation(.read, Int32(min(1000, next.bytes.count)))) }
        }
        fileCommands.append(PentaxFileOperation(.begin))
        var left = next.bytes.count
        while left > 0 {
            let n = min(readChunk, left)
            fileCommands.append(PentaxFileOperation(.read, Int32(n)))
            left -= n
        }
        fileCommands.append(PentaxFileOperation(.end))
        offset = 0
    }

    /// Shooting while the exposure runs; processing while a photo waits.
    private var activity: UInt32 {
        if !queuedFiles.isEmpty && Date() < readyAt { return 0x0D }
        if busyWhileHolding && (hasCandidate || !queuedFiles.isEmpty) { return 0x0E }
        return 0x0C
    }

    func conditionsBlock() -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 528)
        func put(_ v: UInt32, _ o: Int) { for i in 0..<4 { b[o + i] = UInt8((v >> (8 * UInt32(i))) & 0xff) } }
        put(hasCandidate ? 1 : 0, 32)
        put(hasCandidate ? handle : 0, 36)
        put(activity, 104)
        put(8, 184)          // M
        put(1, 196)          // AF
        put(UInt32(aperture), 280); put(100, 284)
        put(0, 288); put(10, 292)
        put(200, 312)
        put(140, 328)
        put(changeable, 504)
        put(rawPlusJpeg ? 2 : 1, 524)  // RAW, or RAW+JPEG
        return b
    }

    func propDesc(_ code: UInt16) -> PTPResult {
        var w = ByteWriter()
        switch code {
        case 0x5007:
            w.u16(0x5007); w.u16(0x0004); w.u8(1); w.u16(800); w.u16(UInt16(aperture)); w.u8(2)
            let values: [UInt16] = [280, 400, 560, 800, 1100, 1600]
            w.u16(UInt16(values.count)); values.forEach { w.u16($0) }
        case 0xD00F:
            w.u16(0xD00F); w.u16(0x0008); w.u8(1)
            let v: UInt64 = 1 | (125 << 32)
            w.u64(v); w.u64(v); w.u8(2)
            let values: [UInt64] = [1 | (60 << 32), 1 | (125 << 32), 1 | (250 << 32), 2 | (1 << 32)]
            w.u16(UInt16(values.count)); values.forEach { w.u64($0) }
        case 0xD01E:
            w.u16(0xD01E); w.u16(0x0006); w.u8(1); w.u32(100); w.u32(200); w.u8(2)
            let values: [UInt32] = [100, 200, 400, 800]
            w.u16(UInt16(values.count)); values.forEach { w.u32($0) }
        case 0x5001:
            // Battery: uint8, read-only, 72 on a range of 0 to 100.
            w.u16(0x5001); w.u16(0x0002); w.u8(0); w.u8(100); w.u8(72); w.u8(1)
            w.u8(0); w.u8(100); w.u8(1)
        case 0x5011:
            guard let clockText else { return PTPResult(code: 0x200A) }
            w.u16(0x5011); w.u16(0xFFFF); w.u8(1)
            w.ptpString(""); w.ptpString(clockText); w.u8(0)
        case 0x5005:
            // White balance: uint16, writable, Automatic (2) of the standard values.
            w.u16(0x5005); w.u16(0x0004); w.u8(1); w.u16(2); w.u16(UInt16(whiteBalance)); w.u8(2)
            let values: [UInt16] = [2, 4, 5, 6, 7, 0x8001]
            w.u16(UInt16(values.count)); values.forEach { w.u16($0) }
        case 0x500A:
            // Focus mode: uint16, read-only, a vendor value.
            w.u16(0x500A); w.u16(0x0004); w.u8(0); w.u16(2); w.u16(0x8001); w.u8(0)
        case 0x5010:
            w.u16(0x5010); w.u16(0x0003); w.u8(1); w.u16(0); w.u16(0); w.u8(1)
            w.u16(UInt16(bitPattern: -3000)); w.u16(3000); w.u16(500)
        default:
            return PTPResult(code: 0x200A) // DevicePropNotSupported
        }
        return ok(w.bytes)
    }

    static func ptpString(_ s: String, into w: inout ByteWriter) {
        if s.isEmpty { w.u8(0); return }
        let units = Array(s.utf16) + [0]
        w.u8(UInt8(units.count))
        units.forEach { w.u16($0) }
    }

    /// A 64 GB card with 20 GB free and room for 1234 more photos. The volume
    /// label stands in for a name an owner might give a card.
    static func storageInfo() -> [UInt8] {
        var w = ByteWriter()
        w.u16(0x0004); w.u16(0x0002); w.u16(0x0000)
        w.u64(64_000_000_000); w.u64(20_000_000_000); w.u32(1234)
        ptpString("SD1", into: &w)
        ptpString("OWNERS CARD", into: &w)
        return w.bytes
    }

    static func deviceInfo(model: String, clock: Bool = true, standardCapture: Bool = false) -> [UInt8] {
        var w = ByteWriter()
        w.u16(100); w.u32(6); w.u16(100)
        ptpString("microsoft.com: 1.0", into: &w)
        w.u16(0)
        let ops: [UInt16] = [0x1001, 0x1002, 0x1003, 0x1004, 0x1014, 0x1015, 0x1016, 0x9001, 0x900F] + (standardCapture ? [0x100E] : [])
        w.u32(UInt32(ops.count)); ops.forEach { w.u16($0) }
        w.u32(1); w.u16(0x4002)
        let props: [UInt16] = [0x5007, 0x500F, 0xD00F] + (clock ? [0x5011] : [])
        w.u32(UInt32(props.count)); props.forEach { w.u16($0) }
        w.u32(1); w.u16(0x3801)
        w.u32(2); w.u16(0x3801); w.u16(0xB103)
        ptpString("RICOH IMAGING COMPANY, LTD.", into: &w)
        ptpString(model, into: &w)
        ptpString("1.50", into: &w)
        ptpString("1234567", into: &w)
        return w.bytes
    }
}

/// Keeps written files in memory.
final class MemoryWriter: PhotoWriting, @unchecked Sendable {
    let lock = NSLock()
    var files: [String: [UInt8]] = [:]

    func write(_ data: [UInt8], folder: URL, preferredName: String) throws -> URL {
        lock.sync { files[preferredName] = data }
        return folder.appendingPathComponent(preferredName)
    }
}

/// Collects engine events.
final class EventBox: @unchecked Sendable {
    let lock = NSLock()
    var events: [TetherEvent] = []

    func add(_ e: TetherEvent) { lock.sync { events.append(e) } }

    // Typed lookups, so the compiler never has to infer the type of a
    // multi-statement closure.
    var connected: CameraSummary? {
        first { (e: TetherEvent) -> CameraSummary? in if case .connected(let s) = e { return s }; return nil }
    }
    var photoSaved: SavedPhoto? {
        first { (e: TetherEvent) -> SavedPhoto? in if case .photoSaved(let p) = e { return p }; return nil }
    }
    func sideShotSaved(_ kind: SideShot) -> SavedPhoto? {
        first { (e: TetherEvent) -> SavedPhoto? in
            if case .sideShotSaved(let k, let p) = e, k == kind { return p }
            return nil
        }
    }
    func sideShots(_ kind: SideShot) -> [SavedPhoto] {
        lock.sync {
            events.compactMap { (e: TetherEvent) -> SavedPhoto? in
                if case .sideShotSaved(let k, let p) = e, k == kind { return p }
                return nil
            }
        }
    }
    var missed: [SideShot?] {
        lock.sync {
            events.compactMap { (e: TetherEvent) -> SideShot?? in
                if case .shotMissed(let k) = e { return .some(k) }
                return nil
            }
        }
    }
    var clockReadings: [CameraClockReading] {
        lock.sync { events.compactMap { (e: TetherEvent) -> CameraClockReading? in if case .clock(let c) = e { return c }; return nil } }
    }
    var cameraInfo: CameraInfoReport? {
        first { (e: TetherEvent) -> CameraInfoReport? in if case .cameraInfo(let r) = e { return r }; return nil }
    }
    func controls(count: Int) -> [ExposureControl]? {
        first { (e: TetherEvent) -> [ExposureControl]? in
            if case .controls(let c) = e, c.count == count { return c }
            return nil
        }
    }

    /// The `count`-th answer to `.readProperties`, from 1.
    func properties(count: Int) -> [PropertyReading]? {
        let all = lock.sync { events.compactMap { (e: TetherEvent) -> [PropertyReading]? in
            if case .properties(let list) = e { return list }
            return nil
        } }
        return all.count >= count ? all[count - 1] : nil
    }

    var problems: [String] {
        lock.sync { events.compactMap { (e: TetherEvent) -> String? in if case .problem(let m) = e { return m }; return nil } }
    }

    func first<T>(_ pick: (TetherEvent) -> T?) -> T? {
        lock.sync {
            for e in events { if let value = pick(e) { return value } }
            return nil
        }
    }
}
