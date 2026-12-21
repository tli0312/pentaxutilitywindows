// Reads the EXIF fields the measuring tools show (model, exposure, ISO,
// aperture, focal length, lens, body serial, orientation) from JPEG, PEF and
// DNG files. On the Mac, ImageIO does this; Windows has no ImageIO, so this
// walks the TIFF directories itself. Every read is bounds-checked, because the
// bytes come from a file.

import Foundation
import ImageKit

public struct ExifFields: Sendable, Equatable {
    public var make: String?
    public var model: String?
    /// 1 to 8, as in the EXIF Orientation tag.
    public var orientation: Int?
    public var exposureSeconds: Double?
    public var iso: Int?
    public var fNumber: Double?
    public var focalLength: Double?
    public var lens: String?
    public var bodySerial: String?
    /// DateTimeOriginal, as "2026:12:13 14:30:05".
    public var dateTaken: String?
    /// PixelXDimension and PixelYDimension from the Exif directory.
    public var pixelWidth: Int?
    public var pixelHeight: Int?

    public init() {}
}

public enum ExifReader {
    public static func read(_ bytes: [UInt8]) -> ExifFields? {
        var start = 0
        if bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 {
            guard let tiff = tiffStartInJPEG(bytes) else { return nil }
            start = tiff
        }
        guard start + 8 <= bytes.count else { return nil }
        let little: Bool
        if bytes[start] == 0x49, bytes[start + 1] == 0x49 { little = true }
        else if bytes[start] == 0x4D, bytes[start + 1] == 0x4D { little = false }
        else { return nil }
        let reader = TIFFReader(bytes: bytes, base: start, little: little)
        guard reader.u16(2) == 42 || reader.u16(2) == 0x55 || reader.u16(2) == 0x4F52, let first = reader.u32(4) else { return nil }
        var fields = ExifFields()
        var visited = Set<Int>()
        reader.walk(Int(first), into: &fields, visited: &visited, depth: 0)
        return fields
    }

    static func tiffStartInJPEG(_ b: [UInt8]) -> Int? {
        var i = 2
        while i + 4 <= b.count {
            guard b[i] == 0xFF else { return nil }
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }
            if marker == 0xD9 || marker == 0xDA { return nil }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard length >= 2, i + 2 + length <= b.count else { return nil }
            if marker == 0xE1, length >= 8, b[i + 4] == 0x45, b[i + 5] == 0x78, b[i + 6] == 0x69, b[i + 7] == 0x66,
               b[i + 8] == 0, b[i + 9] == 0 {
                return i + 10
            }
            i += 2 + length
        }
        return nil
    }

    struct TIFFReader {
        let bytes: [UInt8]
        let base: Int
        let little: Bool

        func u16(_ offset: Int) -> Int? {
            let at = base + offset
            guard offset >= 0, at + 2 <= bytes.count else { return nil }
            return little ? Int(bytes[at]) | Int(bytes[at + 1]) << 8 : Int(bytes[at]) << 8 | Int(bytes[at + 1])
        }

        func u32(_ offset: Int) -> UInt32? {
            let at = base + offset
            guard offset >= 0, at + 4 <= bytes.count else { return nil }
            let b = (0..<4).map { UInt32(bytes[at + $0]) }
            return little ? b[0] | b[1] << 8 | b[2] << 16 | b[3] << 24 : b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]
        }

        static let typeSizes = [0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4]

        /// Where an entry's value starts, and how many items it holds.
        func value(_ entry: Int) -> (offset: Int, type: Int, count: Int)? {
            guard let type = u16(entry + 2), let count = u32(entry + 4), type >= 1, type < Self.typeSizes.count else { return nil }
            let size = Self.typeSizes[type] * Int(count)
            guard size >= 0, size < 1 << 24 else { return nil }
            if size <= 4 { return (entry + 8, type, Int(count)) }
            guard let offset = u32(entry + 8) else { return nil }
            return (Int(offset), type, Int(count))
        }

        func string(_ entry: Int) -> String? {
            guard let v = value(entry), v.type == 2, v.count > 0, base + v.offset + v.count <= bytes.count else { return nil }
            let raw = bytes[(base + v.offset)..<(base + v.offset + v.count)]
            let text = String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : text
        }

        func number(_ entry: Int) -> Double? {
            guard let v = value(entry), v.count >= 1 else { return nil }
            switch v.type {
            case 3: return u16(v.offset).map(Double.init)
            case 4: return u32(v.offset).map(Double.init)
            case 5:
                guard let n = u32(v.offset), let d = u32(v.offset + 4), d != 0 else { return nil }
                return Double(n) / Double(d)
            case 10:
                guard let n = u32(v.offset), let d = u32(v.offset + 4), d != 0 else { return nil }
                return Double(Int32(bitPattern: n)) / Double(Int32(bitPattern: d))
            default: return nil
            }
        }

        func walk(_ ifd: Int, into f: inout ExifFields, visited: inout Set<Int>, depth: Int) {
            guard depth < 4, !visited.contains(ifd), let n = u16(ifd), n > 0, n < 1000 else { return }
            visited.insert(ifd)
            for i in 0..<n {
                let entry = ifd + 2 + 12 * i
                guard let tag = u16(entry) else { return }
                switch tag {
                case 0x010F: if f.make == nil { f.make = string(entry) }
                case 0x0110: if f.model == nil { f.model = string(entry) }
                case 0x0112: if f.orientation == nil, let o = number(entry) { f.orientation = Int(o) }
                case 0x829A: if f.exposureSeconds == nil { f.exposureSeconds = number(entry) }
                case 0x829D: if f.fNumber == nil { f.fNumber = number(entry) }
                case 0x8827: if f.iso == nil, let iso = number(entry) { f.iso = Int(iso) }
                case 0x920A: if f.focalLength == nil { f.focalLength = number(entry) }
                case 0xA434: if f.lens == nil { f.lens = string(entry) }
                case 0xA431: if f.bodySerial == nil { f.bodySerial = string(entry) }
                case 0x9003: if f.dateTaken == nil { f.dateTaken = string(entry) }
                case 0xA002: if f.pixelWidth == nil, let w = number(entry) { f.pixelWidth = Int(w) }
                case 0xA003: if f.pixelHeight == nil, let h = number(entry) { f.pixelHeight = Int(h) }
                case 0x8769:
                    if let exif = u32(entry + 8) { walk(Int(exif), into: &f, visited: &visited, depth: depth + 1) }
                default: break
                }
            }
        }
    }
}
