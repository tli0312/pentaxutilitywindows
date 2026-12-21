import Foundation

/// The Pentax vendor commands, one method per transaction. Not thread-safe on
/// its own: TetherEngine makes sure only one transaction runs at a time.
public final class PentaxCamera: @unchecked Sendable {
    public let transport: PTPTransport
    public var defaultTimeout: TimeInterval = 10

    public init(transport: PTPTransport) {
        self.transport = transport
    }

    @discardableResult
    public func run(_ op: PTPOperation, dataOut: [UInt8]? = nil, timeout: TimeInterval? = nil) async throws -> PTPResult {
        try await transport.transact(op, dataOut: dataOut, timeout: timeout ?? defaultTimeout)
    }

    /// Runs a transaction and throws unless the camera answers OK.
    @discardableResult
    public func ok(_ op: PTPOperation, dataOut: [UInt8]? = nil, timeout: TimeInterval? = nil) async throws -> PTPResult {
        let result = try await run(op, dataOut: dataOut, timeout: timeout)
        guard result.isOK else { throw PTPError.response(result.code, PTPCode.operationName(op.code)) }
        return result
    }

    // MARK: Standard PTP

    public func deviceInfoBytes() async throws -> [UInt8] {
        try await ok(PTPOperation(PTPCode.getDeviceInfo)).data
    }

    public func storageIDsBytes() async throws -> [UInt8] {
        try await ok(PTPOperation(PTPCode.getStorageIDs)).data
    }

    public func storageInfoBytes(_ id: UInt32) async throws -> [UInt8] {
        try await ok(PTPOperation(PTPCode.getStorageInfo, [id])).data
    }

    public func propDescBytes(_ code: UInt16) async throws -> [UInt8] {
        try await ok(PTPOperation(PTPCode.getDevicePropDesc, [UInt32(code)])).data
    }

    public func propDesc(_ code: UInt16) async throws -> DevicePropDesc {
        try DevicePropDesc(try await propDescBytes(code))
    }

    public func setProp(_ code: UInt16, bytes: [UInt8]) async throws -> PTPResult {
        try await run(PTPOperation(PTPCode.setDevicePropValue, [UInt32(code)]), dataOut: bytes)
    }

    public func propValueBytes(_ code: UInt16) async throws -> [UInt8] {
        try await ok(PTPOperation(PTPCode.getDevicePropValue, [UInt32(code)])).data
    }

    /// The camera's clock as its own text (DateTime, 0x5011).
    public func dateTimeText() async throws -> String {
        var r = ByteReader(try await propValueBytes(PTPCode.dateTime))
        return try r.ptpString()
    }

    /// Sets the camera's clock to `text`, in the form "YYYYMMDDThhmmss".
    public func setDateTime(_ text: String) async throws -> PTPResult {
        var w = ByteWriter()
        w.ptpString(text)
        return try await setProp(PTPCode.dateTime, bytes: w.bytes)
    }

    // MARK: Pentax vendor commands

    /// SetVendorMode (0x9001), no data, parameters [13, model number, 1 on / 0 off,
    /// extension version, 0]. The second response parameter is a flags word.
    public func setVendorMode(_ model: PentaxModel, enabled: Bool) async throws -> PTPResult {
        try await run(PTPOperation(PentaxOp.setVendorMode,
                                   [PentaxOp.vendorID, model.modelNumber, enabled ? 1 : 0, model.extensionVersion, 0]))
    }

    /// GetAllConditions (0x900F), no parameters, status block in the data phase.
    public func conditions() async throws -> PentaxConditions {
        try PentaxConditions(try await ok(PTPOperation(PentaxOp.getAllConditions)).data)
    }

    /// InitiateCapture (0x9011): release mode, focus mode (1 = focus only,
    /// 2 = release without AF, 3 = AF then release), manual-WB mode, sync mode,
    /// aperture reset.
    public func initiateCapture(releaseMode: UInt32 = 0, focusMode: UInt32) async throws -> PTPResult {
        try await run(PTPOperation(PentaxOp.initiateCapture, [releaseMode, focusMode, 0, 0, 0]))
    }

    public func candidateInfo() async throws -> PentaxCandidateInfo {
        try PentaxCandidateInfo(try await ok(PTPOperation(PentaxOp.getTransferCandidateFileInfo, [0])).data)
    }

    public func fileOperation() async throws -> PentaxFileOperation {
        try PentaxFileOperation(try await ok(PTPOperation(PentaxOp.getCamFileOperationCommand)).data)
    }

    /// GetTransferFileDataBlock (0x900D) with the requested byte count. The
    /// number of valid bytes comes back in response parameter 1.
    public func dataBlock(requested: Int, timeout: TimeInterval) async throws -> ArraySlice<UInt8> {
        let result = try await ok(PTPOperation(PentaxOp.getTransferFileDataBlock, [UInt32(requested)]), timeout: timeout)
        let valid = result.params.first.map(Int.init) ?? result.data.count
        guard valid <= result.data.count, valid <= requested else {
            throw PTPError.malformed("block says \(valid) valid bytes, got \(result.data.count), asked \(requested)")
        }
        return result.data.prefix(valid)
    }

    /// DeleteTransferCandidate (0x900E): tells the camera the file has been
    /// received. It has a data phase that is read and ignored. The photo stays
    /// on the memory card.
    public func finalizeCandidate() async throws {
        try await ok(PTPOperation(PentaxOp.deleteTransferCandidate))
    }

    public func focusOld(amount: UInt32, direction: UInt32) async throws -> PTPResult {
        try await run(PTPOperation(PentaxOp.focusControl, [amount, direction]))
    }

    public func focusNew(displacement: Int32) async throws -> PTPResult {
        try await run(PTPOperation(PentaxOp.focusControlNew, [UInt32(bitPattern: displacement)]))
    }

    public func liveViewFrame() async throws -> PTPResult {
        try await run(PTPOperation(PentaxOp.getLiveViewFrame), timeout: 5)
    }
}

/// Wraps a transport and writes every transaction to the log. Repeated
/// identical status polls are counted instead of printed, unless verbose.
public final class LoggingTransport: PTPTransport, @unchecked Sendable {
    private let inner: PTPTransport
    private let log: @Sendable (String) -> Void
    private let lock = NSLock()
    private var lastConditions: [UInt8] = []
    private var repeatedConditions = 0
    /// Last descriptor seen per property, so unchanged re-reads aren't logged.
    private var lastDescriptors: [UInt32: [UInt8]] = [:]
    private var liveFrames = 0
    private var liveFrameBytes = 0
    public var verbose: Bool {
        get { lock.sync { _verbose } }
        set { lock.sync { _verbose = newValue } }
    }
    private var _verbose = false

    public init(_ inner: PTPTransport, log: @escaping @Sendable (String) -> Void) {
        self.inner = inner
        self.log = log
    }

    public func transact(_ operation: PTPOperation, dataOut: [UInt8]?, timeout: TimeInterval) async throws -> PTPResult {
        let started = Date()
        do {
            let result = try await inner.transact(operation, dataOut: dataOut, timeout: timeout)
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            if operation.code == PentaxOp.getAllConditions && !verbose && result.isOK {
                let (same, repeats) = lock.sync { () -> (Bool, Int) in
                    let same = result.data == lastConditions
                    if same { repeatedConditions += 1 } else { lastConditions = result.data }
                    let repeats = repeatedConditions
                    if !same { repeatedConditions = 0 }
                    return (same, repeats)
                }
                if same { return result }
                if repeats > 0 { log("    (\(repeats) identical status polls)") }
                let summary = (try? PentaxConditions(result.data))?.summary ?? "unparsed"
                log("PTP \(operation) -> \(PTPCode.responseName(result.code)) \(ms)ms data=\(result.data.count)B \(summary)")
                return result
            }
            if !verbose && result.isOK && operation.code == PTPCode.getDevicePropDesc, let prop = operation.params.first {
                let unchanged = lock.sync { () -> Bool in
                    if lastDescriptors[prop] == result.data { return true }
                    lastDescriptors[prop] = result.data
                    return false
                }
                if unchanged { return result }
            }
            if !verbose && result.isOK && operation.code == PentaxOp.getLiveViewFrame {
                // Live view runs at about 15 frames a second: log the first frame,
                // then one line per 150 frames.
                let (count, bytes) = lock.sync { () -> (Int, Int) in
                    liveFrames += 1
                    liveFrameBytes += result.data.count
                    return (liveFrames, liveFrameBytes)
                }
                if count > 1 {
                    if count % 150 == 0 {
                        log("    (\(count) live view frames so far, average \(bytes / count / 1024) KB, last took \(ms)ms)")
                    }
                    return result
                }
            }
            var line = "PTP \(operation)"
            if let dataOut { line += " out=[\(Hex.string(dataOut, limit: 32))]" }
            line += " -> \(PTPCode.responseName(result.code)) \(ms)ms"
            if !result.params.isEmpty { line += " params=" + result.params.map { String(format: "0x%x", $0) }.joined(separator: ",") }
            if !result.data.isEmpty {
                let limit = (operation.code == PentaxOp.getTransferFileDataBlock || operation.code == PentaxOp.getLiveViewFrame) ? 16 : 96
                line += " data=\(result.data.count)B [\(Hex.string(result.data, limit: verbose ? 256 : limit))]"
            }
            log(line)
            return result
        } catch {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            log("PTP \(operation) FAILED after \(ms)ms: \(error)")
            throw error
        }
    }
}
