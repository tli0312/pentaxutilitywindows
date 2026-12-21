import Foundation

/// Reads little-endian values from a byte array. Every read is bounds-checked
/// and throws instead of trapping, because the bytes come from a camera.
public struct ByteReader {
    public let bytes: [UInt8]
    public private(set) var offset: Int

    public init(_ bytes: [UInt8], offset: Int = 0) {
        self.bytes = bytes
        self.offset = offset
    }

    public var remaining: Int { max(0, bytes.count - offset) }

    private mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, offset + count <= bytes.count else {
            throw PTPError.malformed("needed \(count) bytes at offset \(offset), have \(bytes.count)")
        }
        defer { offset += count }
        return bytes[offset..<(offset + count)]
    }

    public mutating func skip(_ count: Int) throws { _ = try take(count) }

    public mutating func u8() throws -> UInt8 { try take(1).first! }

    public mutating func u16() throws -> UInt16 {
        let s = try take(2)
        return UInt16(s[s.startIndex]) | UInt16(s[s.startIndex + 1]) << 8
    }

    public mutating func u32() throws -> UInt32 {
        let s = try take(4)
        var v: UInt32 = 0
        for (i, b) in s.enumerated() { v |= UInt32(b) << (8 * UInt32(i)) }
        return v
    }

    public mutating func u64() throws -> UInt64 {
        let s = try take(8)
        var v: UInt64 = 0
        for (i, b) in s.enumerated() { v |= UInt64(b) << (8 * UInt64(i)) }
        return v
    }

    public mutating func bytes(_ count: Int) throws -> [UInt8] { Array(try take(count)) }

    /// PTP string: one byte with the number of UTF-16 code units (including the
    /// terminating zero), then the code units little-endian. Zero means empty.
    public mutating func ptpString() throws -> String {
        let count = Int(try u8())
        guard count > 0 else { return "" }
        var units: [UInt16] = []
        units.reserveCapacity(count)
        for _ in 0..<count { units.append(try u16()) }
        while let last = units.last, last == 0 { units.removeLast() }
        // The K-1 sends its vendor extension text big-endian while in vendor
        // mode ("pentax.jp: 1.0;" arrives as 0x7000 0x6500 ...). When every unit
        // has a zero low byte, the units are byte-swapped ASCII.
        if !units.isEmpty && units.allSatisfy({ $0 & 0x00FF == 0 && $0 >> 8 != 0 }) {
            units = units.map { $0.byteSwapped }
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// PTP array of UINT16: a UINT32 element count, then the elements.
    public mutating func u16Array(limit: Int = 4096) throws -> [UInt16] {
        let count = Int(try u32())
        guard count <= limit else { throw PTPError.malformed("array of \(count) elements") }
        var out: [UInt16] = []
        out.reserveCapacity(count)
        for _ in 0..<count { out.append(try u16()) }
        return out
    }

    /// PTP array of UINT32: a UINT32 element count, then the elements.
    public mutating func u32Array(limit: Int = 4096) throws -> [UInt32] {
        let count = Int(try u32())
        guard count <= limit else { throw PTPError.malformed("array of \(count) elements") }
        var out: [UInt32] = []
        out.reserveCapacity(count)
        for _ in 0..<count { out.append(try u32()) }
        return out
    }

    /// Reads the UINT32 at an absolute offset without moving the cursor.
    public static func u32(_ bytes: [UInt8], at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }
}

/// Builds little-endian byte arrays.
public struct ByteWriter {
    public private(set) var bytes: [UInt8] = []
    public init() {}

    public mutating func u8(_ v: UInt8) { bytes.append(v) }
    public mutating func u16(_ v: UInt16) { bytes.append(UInt8(v & 0xff)); bytes.append(UInt8(v >> 8)) }
    public mutating func u32(_ v: UInt32) { for i in 0..<4 { bytes.append(UInt8((v >> (8 * UInt32(i))) & 0xff)) } }
    public mutating func u64(_ v: UInt64) { for i in 0..<8 { bytes.append(UInt8((v >> (8 * UInt64(i))) & 0xff)) } }

    /// PTP string: the number of UTF-16 code units including a terminating
    /// zero, then the units little-endian. An empty string is a single zero.
    public mutating func ptpString(_ s: String) {
        if s.isEmpty { u8(0); return }
        let units = Array(s.utf16.prefix(254)) + [0]
        u8(UInt8(units.count))
        units.forEach { u16($0) }
    }
}

public enum Hex {
    /// "01 02 ff …" for logs, cut after `limit` bytes.
    public static func string(_ bytes: [UInt8], limit: Int = 64) -> String {
        let shown = bytes.prefix(limit).map { String(format: "%02x", $0) }.joined(separator: " ")
        return bytes.count > limit ? shown + " … (\(bytes.count) bytes)" : shown
    }

    /// A classic 16-bytes-per-line dump with offsets, for diagnostic reports.
    public static func dump(_ bytes: [UInt8], limit: Int = 4096) -> String {
        var lines: [String] = []
        let shown = Array(bytes.prefix(limit))
        var offset = 0
        while offset < shown.count {
            let row = shown[offset..<min(offset + 16, shown.count)]
            let hex = row.map { String(format: "%02x", $0) }.joined(separator: " ")
            lines.append(String(format: "%04x  ", offset) + hex)
            offset += 16
        }
        if bytes.count > limit { lines.append("… \(bytes.count - limit) more bytes not shown") }
        return lines.joined(separator: "\n")
    }
}

extension NSLock {
    /// Runs `body` with the lock held. Safe to call from async code, unlike
    /// calling lock() and unlock() directly there.
    public func sync<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
