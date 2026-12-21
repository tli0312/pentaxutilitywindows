import Foundation

/// The standard PTP DeviceInfo dataset (GetDeviceInfo, 0x1001).
public struct DeviceInfo: Sendable {
    public var standardVersion: UInt16
    public var vendorExtensionID: UInt32
    public var vendorExtensionVersion: UInt16
    public var vendorExtensionDesc: String
    public var functionalMode: UInt16
    public var operations: [UInt16]
    public var events: [UInt16]
    public var properties: [UInt16]
    public var captureFormats: [UInt16]
    public var imageFormats: [UInt16]
    public var manufacturer: String
    public var model: String
    public var deviceVersion: String
    /// Kept out of logs and reports on purpose; it identifies one camera.
    public var serialNumber: String

    public init(_ bytes: [UInt8]) throws {
        var r = ByteReader(bytes)
        standardVersion = try r.u16()
        vendorExtensionID = try r.u32()
        vendorExtensionVersion = try r.u16()
        vendorExtensionDesc = try r.ptpString()
        functionalMode = try r.u16()
        operations = try r.u16Array()
        events = try r.u16Array()
        properties = try r.u16Array()
        captureFormats = try r.u16Array()
        imageFormats = try r.u16Array()
        manufacturer = try r.ptpString()
        model = try r.ptpString()
        deviceVersion = (try? r.ptpString()) ?? ""
        serialNumber = (try? r.ptpString()) ?? ""
    }

    /// A readable summary for the diagnostics report (no serial number).
    public var report: String {
        func list(_ codes: [UInt16], _ name: (UInt16) -> String) -> String {
            codes.map { String(format: "0x%04X", $0) + " " + name($0) }.joined(separator: "\n    ")
        }
        return """
        Manufacturer: \(manufacturer)
        Model: \(model)
        Firmware: \(deviceVersion)
        PTP version: \(standardVersion), vendor extension 0x\(String(vendorExtensionID, radix: 16)) v\(vendorExtensionVersion) "\(vendorExtensionDesc)"
        Functional mode: \(functionalMode)
        Operations (\(operations.count)):
            \(list(operations, PTPCode.operationName))
        Events (\(events.count)): \(events.map { String(format: "0x%04X", $0) }.joined(separator: " "))
        Properties (\(properties.count)):
            \(list(properties, PTPCode.propertyName))
        Capture formats: \(captureFormats.map { String(format: "0x%04X", $0) }.joined(separator: " "))
        Image formats: \(imageFormats.map { String(format: "0x%04X", $0) }.joined(separator: " "))
        """
    }
}

/// PTP data type codes for device property values.
public enum PTPDataType: UInt16, Sendable {
    case int8 = 0x0001, uint8 = 0x0002, int16 = 0x0003, uint16 = 0x0004
    case int32 = 0x0005, uint32 = 0x0006, int64 = 0x0007, uint64 = 0x0008
    case string = 0xFFFF

    public var byteCount: Int? {
        switch self {
        case .int8, .uint8: return 1
        case .int16, .uint16: return 2
        case .int32, .uint32: return 4
        case .int64, .uint64: return 8
        case .string: return nil
        }
    }

    public var isSigned: Bool { self == .int8 || self == .int16 || self == .int32 || self == .int64 }

    /// Reads one integer value of this type. Signed values are sign-extended into
    /// the Int64 bit pattern so that they compare and print correctly.
    func read(_ r: inout ByteReader) throws -> Int64 {
        switch self {
        case .int8: return Int64(Int8(bitPattern: try r.u8()))
        case .uint8: return Int64(try r.u8())
        case .int16: return Int64(Int16(bitPattern: try r.u16()))
        case .uint16: return Int64(try r.u16())
        case .int32: return Int64(Int32(bitPattern: try r.u32()))
        case .uint32: return Int64(try r.u32())
        case .int64: return Int64(bitPattern: try r.u64())
        case .uint64: return Int64(bitPattern: try r.u64())
        case .string: throw PTPError.notSupported("string property")
        }
    }

    /// Encodes a value of this type for SetDevicePropValue.
    public func encode(_ value: Int64) -> [UInt8] {
        var w = ByteWriter()
        switch self {
        case .int8, .uint8: w.u8(UInt8(truncatingIfNeeded: value))
        case .int16, .uint16: w.u16(UInt16(truncatingIfNeeded: value))
        case .int32, .uint32: w.u32(UInt32(truncatingIfNeeded: value))
        case .int64, .uint64: w.u64(UInt64(bitPattern: value))
        case .string: break
        }
        return w.bytes
    }
}

/// The standard PTP DevicePropDesc dataset (GetDevicePropDesc, 0x1014), for
/// integer properties. The allowed values come from the camera, so the app
/// never has to guess which shutter speeds or apertures exist.
public struct DevicePropDesc: Sendable {
    public enum Form: Sendable {
        case none
        case range(min: Int64, max: Int64, step: Int64)
        case enumeration([Int64])
    }

    public var code: UInt16
    public var dataType: PTPDataType
    public var writable: Bool
    public var factoryDefault: Int64
    public var current: Int64
    public var form: Form

    public init(_ bytes: [UInt8]) throws {
        var r = ByteReader(bytes)
        code = try r.u16()
        let rawType = try r.u16()
        guard let type = PTPDataType(rawValue: rawType), type != .string else {
            throw PTPError.notSupported(String(format: "property 0x%04X has data type 0x%04X", code, rawType))
        }
        dataType = type
        writable = try r.u8() == 1
        factoryDefault = try type.read(&r)
        current = try type.read(&r)
        switch try r.u8() {
        case 1:
            form = .range(min: try type.read(&r), max: try type.read(&r), step: try type.read(&r))
        case 2:
            let count = Int(try r.u16())
            var values: [Int64] = []
            for _ in 0..<count { values.append(try type.read(&r)) }
            form = .enumeration(values)
        default:
            form = .none
        }
    }

    /// The values a picker can offer. Ranges are expanded only when small.
    public var allowedValues: [Int64] {
        switch form {
        case .enumeration(let values): return values
        case .range(let lo, let hi, let step):
            guard step > 0, (hi - lo) / step <= 400 else { return [current] }
            return Array(stride(from: lo, through: hi, by: Int64.Stride(step)))
        case .none: return [current]
        }
    }
}

/// The standard PTP StorageInfo dataset (GetStorageInfo, 0x1005): one memory
/// card slot. The volume label can carry a name the owner gave the card, so it
/// is kept out of logs and reports.
public struct StorageInfo: Sendable, Equatable {
    public var id: UInt32
    public var storageType: UInt16
    public var filesystemType: UInt16
    public var accessCapability: UInt16
    public var maxCapacity: UInt64
    public var freeBytes: UInt64
    /// How many more photos the camera thinks fit, or nil when it doesn't say
    /// (PTP uses 0xFFFFFFFF for "not reported").
    public var freeImages: UInt32?
    public var storageDescription: String
    public var volumeLabel: String

    public init(id: UInt32, _ bytes: [UInt8]) throws {
        var r = ByteReader(bytes)
        self.id = id
        storageType = try r.u16()
        filesystemType = try r.u16()
        accessCapability = try r.u16()
        maxCapacity = try r.u64()
        freeBytes = try r.u64()
        let images = try r.u32()
        freeImages = images == 0xFFFF_FFFF ? nil : images
        storageDescription = (try? r.ptpString()) ?? ""
        volumeLabel = (try? r.ptpString()) ?? ""
    }

    /// The slot number the camera uses: storage IDs are 0x0001_0001 for slot 1,
    /// 0x0002_0001 for slot 2 on the K-1 and other two-slot bodies.
    public var slot: Int { Int(id >> 16) }

    /// Storage IDs whose low half is zero name an empty slot (PTP standard).
    public static func hasMedia(_ id: UInt32) -> Bool { id & 0xFFFF != 0 }

    /// 0 read-write, 1 read-only without delete, 2 read-only with delete.
    public var isReadOnly: Bool { accessCapability != 0 }

    /// True for an entry the camera lists that is not a real card. The K-1
    /// lists four storage IDs for its two slots and the KP two for its one;
    /// the extra ones answer GetStorageInfo with about 70 TB free of 70 TB
    /// (0x3FFF_FFFF_C000 bytes), 0 free shots and a description of stray
    /// bytes. No SD card is anywhere near that size.
    public var isPlaceholder: Bool {
        if maxCapacity >= StorageInfo.largestPlausibleCard || freeBytes > maxCapacity { return true }
        return storageDescription.unicodeScalars.contains { $0.value < 0x20 || $0.value > 0x7E }
    }

    /// 16 TB: eight times the largest SDXC card.
    public static let largestPlausibleCard: UInt64 = 16_000_000_000_000

    /// How many more photos fit, from the camera when its count makes sense,
    /// otherwise estimated from the free space and a typical RAW file.
    public enum PhotosLeft: Sendable, Equatable {
        case camera(Int)
        case estimate(Int)
    }

    /// The camera's free shot count is only trusted when it works out to a
    /// sensible size per photo. A K-1 reported 886,474 shots for 122 GB free
    /// (about 140 KB each) and a KP 1,321,121 for 5 GB (about 4 KB each),
    /// while the same K-1 reported 1,107 for 60 GB (about 55 MB each).
    public func photosLeft(typicalPhotoBytes: UInt64?) -> PhotosLeft? {
        if let images = freeImages {
            if images == 0 {
                if freeBytes < StorageInfo.smallestPlausiblePhoto * 100 { return .camera(0) }
            } else {
                let average = freeBytes / UInt64(images)
                if average >= StorageInfo.smallestPlausiblePhoto && average <= StorageInfo.largestPlausiblePhoto {
                    return .camera(Int(images))
                }
            }
        }
        guard let typical = typicalPhotoBytes, typical > 0 else { return nil }
        return .estimate(Int(clamping: freeBytes / typical))
    }

    /// 2 MB: below even a small JPEG from these cameras.
    public static let smallestPlausiblePhoto: UInt64 = 2_000_000
    /// 300 MB: above a Pixel Shift RAW+JPEG from a 36 MP body.
    public static let largestPlausiblePhoto: UInt64 = 300_000_000
}

/// Battery level from the standard BatteryLevel property (0x5001). The PTP
/// standard leaves the scale to the camera: a range (often 0 to 100) or a short
/// list of levels. What Pentax bodies report hasn't been checked against the
/// camera's own display yet.
public struct BatteryReading: Sendable, Equatable {
    public var current: Int64
    public var minimum: Int64
    public var maximum: Int64

    public init(_ desc: DevicePropDesc) {
        current = desc.current
        switch desc.form {
        case .range(let lo, let hi, _):
            minimum = lo; maximum = hi
        case .enumeration(let values) where !values.isEmpty:
            minimum = values.min() ?? 0; maximum = values.max() ?? 0
        default:
            minimum = 0; maximum = 100
        }
    }

    public init(current: Int64, minimum: Int64, maximum: Int64) {
        self.current = current
        self.minimum = minimum
        self.maximum = maximum
    }

    /// The level as a percentage of the camera's own scale.
    public var percent: Int? {
        guard maximum > minimum, current >= minimum, current <= maximum else { return nil }
        return Int((Double(current - minimum) / Double(maximum - minimum) * 100).rounded())
    }
}
