import Foundation

/// One PTP operation request: an operation code and up to five UINT32 parameters.
public struct PTPOperation: Sendable, CustomStringConvertible {
    public var code: UInt16
    public var params: [UInt32]

    public init(_ code: UInt16, _ params: [UInt32] = []) {
        precondition(params.count <= 5, "PTP allows at most five parameters")
        self.code = code
        self.params = params
    }

    public var description: String {
        let p = params.map { String(format: "0x%x", $0) }.joined(separator: ", ")
        return "\(PTPCode.operationName(code)) [\(p)]"
    }

    /// The USB PTP command container (ISO 15740 / PIMA 15740, USB transport):
    /// UINT32 length, UINT16 type (1 = command), UINT16 code, UINT32 transaction ID,
    /// then the parameters. ImageCaptureCore takes this block as its command.
    public func commandContainer(transactionID: UInt32) -> [UInt8] {
        var w = ByteWriter()
        w.u32(UInt32(12 + 4 * params.count))
        w.u16(1)
        w.u16(code)
        w.u32(transactionID)
        for p in params { w.u32(p) }
        return w.bytes
    }
}

/// What came back from one transaction: the response code and parameters, and
/// the data phase from the camera (empty when there was none).
public struct PTPResult: Sendable {
    public var code: UInt16
    public var params: [UInt32]
    public var data: [UInt8]

    public init(code: UInt16, params: [UInt32] = [], data: [UInt8] = []) {
        self.code = code
        self.params = params
        self.data = data
    }

    public var isOK: Bool { code == PTPCode.ok }

    /// Parses a USB PTP response container (type 3). Returns nil if it isn't one.
    public static func parseResponseContainer(_ bytes: [UInt8]) -> (code: UInt16, params: [UInt32])? {
        guard bytes.count >= 12 else { return nil }
        var r = ByteReader(bytes)
        guard let length = try? r.u32(), let type = try? r.u16(), let code = try? r.u16(),
              (try? r.u32()) != nil else { return nil }
        guard type == 3 else { return nil }
        let declared = min(Int(length), bytes.count)
        let count = max(0, (declared - 12) / 4)
        var params: [UInt32] = []
        for _ in 0..<min(count, 5) {
            guard let p = try? r.u32() else { break }
            params.append(p)
        }
        return (code, params)
    }

    /// Some transports hand back the data phase with its 12-byte data container
    /// header still on. Strip it when it is plainly there (type 2, matching code
    /// and length); otherwise return the bytes unchanged.
    public static func stripDataContainerHeader(_ bytes: [UInt8], opcode: UInt16) -> (data: [UInt8], stripped: Bool) {
        guard bytes.count >= 12,
              let length = ByteReader.u32(bytes, at: 0), Int(length) == bytes.count,
              bytes[4] == 2, bytes[5] == 0,
              UInt16(bytes[6]) | UInt16(bytes[7]) << 8 == opcode
        else { return (bytes, false) }
        return (Array(bytes[12...]), true)
    }
}

public enum PTPError: Error, CustomStringConvertible, Sendable {
    case transport(String)
    case timeout(String)
    case response(UInt16, String)
    case malformed(String)
    case notSupported(String)
    case cancelled

    public var description: String {
        switch self {
        case .transport(let s): return "USB error: \(s)"
        case .timeout(let s): return "The camera did not answer in time (\(s))"
        case .response(let code, let op): return "\(op) answered \(PTPCode.responseName(code))"
        case .malformed(let s): return "Unexpected data from the camera: \(s)"
        case .notSupported(let s): return s
        case .cancelled: return "Cancelled"
        }
    }
}

/// Anything that can carry PTP transactions to the camera: ImageCaptureCore on
/// the Mac, or a scripted fake camera in the tests.
public protocol PTPTransport: AnyObject, Sendable {
    /// Runs one transaction. `dataOut` is the payload of a host-to-camera data
    /// phase (nil for none). Throws only for transport failures; a camera
    /// response other than OK comes back in `PTPResult.code`.
    func transact(_ operation: PTPOperation, dataOut: [UInt8]?, timeout: TimeInterval) async throws -> PTPResult
}

/// Standard PTP codes used here, and readable names for logs.
public enum PTPCode {
    // Responses
    public static let ok: UInt16 = 0x2001
    public static let generalError: UInt16 = 0x2002
    public static let deviceBusy: UInt16 = 0x2019

    // Standard operations
    public static let getDeviceInfo: UInt16 = 0x1001
    public static let openSession: UInt16 = 0x1002
    public static let closeSession: UInt16 = 0x1003
    public static let getStorageIDs: UInt16 = 0x1004
    public static let getStorageInfo: UInt16 = 0x1005
    public static let initiateCapture: UInt16 = 0x100E
    public static let getDevicePropDesc: UInt16 = 0x1014
    public static let getDevicePropValue: UInt16 = 0x1015
    public static let setDevicePropValue: UInt16 = 0x1016

    // Standard properties
    public static let batteryLevel: UInt16 = 0x5001
    public static let dateTime: UInt16 = 0x5011

    public static func operationName(_ code: UInt16) -> String {
        let names: [UInt16: String] = [
            0x1001: "GetDeviceInfo", 0x1002: "OpenSession", 0x1003: "CloseSession",
            0x1004: "GetStorageIDs", 0x1005: "GetStorageInfo", 0x1007: "GetObjectHandles",
            0x1008: "GetObjectInfo", 0x1009: "GetObject", 0x100E: "InitiateCapture",
            0x1014: "GetDevicePropDesc", 0x1015: "GetDevicePropValue", 0x1016: "SetDevicePropValue",
            0x9001: "Pentax.SetVendorMode", 0x9002: "Pentax.CameraShutdown",
            0x9003: "Pentax.ReceivedCreatedObject", 0x9004: "Pentax.SetCardWritingMode",
            0x9006: "Pentax.GetLiveViewFrame", 0x9007: "Pentax.GetSubImage", 0x9008: "Pentax.GetMainImage",
            0x900B: "Pentax.GetTransferCandidateFileInfo", 0x900C: "Pentax.GetCamFileOperationCommand",
            0x900D: "Pentax.GetTransferFileDataBlock", 0x900E: "Pentax.DeleteTransferCandidate",
            0x900F: "Pentax.GetAllConditions", 0x9011: "Pentax.InitiateCapture",
            0x9012: "Pentax.TerminateCapture", 0x9013: "Pentax.InterruptFunction",
            0x9016: "Pentax.FocusControl", 0x9017: "Pentax.FocusControlNew",
        ]
        return names[code] ?? String(format: "Op0x%04X", code)
    }

    public static func responseName(_ code: UInt16) -> String {
        let names: [UInt16: String] = [
            0x2001: "OK", 0x2002: "GeneralError", 0x2003: "SessionNotOpen",
            0x2004: "InvalidTransactionID", 0x2005: "OperationNotSupported",
            0x2006: "ParameterNotSupported", 0x2007: "IncompleteTransfer",
            0x2009: "InvalidObjectHandle", 0x200A: "DevicePropNotSupported",
            0x200F: "AccessDenied", 0x2019: "DeviceBusy", 0x201C: "InvalidDevicePropFormat",
            0x201D: "InvalidDevicePropValue", 0x201E: "InvalidParameter",
            0x201F: "SessionAlreadyOpen", 0x2020: "TransactionCancelled",
            0xA00C: "Pentax.0xA00C",
        ]
        return names[code].map { "\($0) (0x\(String(format: "%04X", code)))" } ?? String(format: "0x%04X", code)
    }

    public static func propertyName(_ code: UInt16) -> String {
        let names: [UInt16: String] = [
            0x5001: "BatteryLevel", 0x5005: "WhiteBalance", 0x5007: "FNumber",
            0x500A: "FocusMode", 0x500B: "ExposureMeteringMode", 0x500E: "ExposureProgramMode", 0x500F: "ExposureIndex(ISO)", 0x5010: "ExposureBiasCompensation",
            0x5011: "DateTime",
            0xD00F: "Pentax.ShutterSpeed", 0xD013: "Pentax.DriveMode", 0xD01B: "Pentax.WritingFileFormat",
            0xD01E: "Pentax.ExtendedISO", 0xD035: "Pentax.UsbLiveViewMode",
        ]
        return names[code] ?? String(format: "Prop0x%04X", code)
    }
}
