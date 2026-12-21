import Foundation

/// What Camera Info reads from a Pentax photo's maker notes. The tag numbers and
/// the shutter count encoding are as documented by ExifTool's Pentax module
/// (Phil Harvey): ShutterCount 0x005D, CameraTemperature 0x0047, and the
/// maker note Date 0x0006 and Time 0x0007 that the count is encoded with.
public struct PentaxMakerNotes: Sendable, Equatable {
    /// Mechanical shutter releases, as the camera recorded it. Doesn't count
    /// live view or video, and may be reset when the camera is serviced.
    public var shutterCount: UInt32?
    /// The camera body's temperature in °C when the photo was taken.
    public var cameraTemperature: Int?
    /// The camera's own clock when the photo was taken, as "2026-12-13 14:30:05".
    public var cameraDateTime: String?
    /// The Pentax model ID (tag 0x0005), useful for checking the file is Pentax.
    public var modelID: UInt32?
    /// The body's serial number (tag 0x0229), only for making a body ID.
    public var serialNumber: CameraSerial?
}

/// What the file says about the camera, read straight from its EXIF.
public struct PhotoMetadata: Sendable, Equatable {
    public var make: String?
    public var model: String?
    /// nil when the file has no Pentax maker notes we can read.
    public var pentax: PentaxMakerNotes?
    /// The EXIF BodySerialNumber (0xA431), when the camera writes it.
    public var bodySerialNumber: CameraSerial?

    public init(make: String? = nil, model: String? = nil, pentax: PentaxMakerNotes? = nil,
                bodySerialNumber: CameraSerial? = nil) {
        self.make = make
        self.model = model
        self.pentax = pentax
        self.bodySerialNumber = bodySerialNumber
    }

    /// The serial to make a body ID from: EXIF's when there, else the maker
    /// notes'.
    public var serialNumber: CameraSerial? { bodySerialNumber ?? pentax?.serialNumber }
}

/// Reads EXIF and Pentax maker notes from JPEG, PEF and DNG files. Every read
/// is bounds-checked, because the bytes come from a file.
public enum PentaxMetadataReader {
    public static func read(_ bytes: [UInt8]) -> PhotoMetadata? {
        if bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 {
            guard let tiff = exifTIFFStart(inJPEG: bytes) else { return nil }
            return readTIFF(bytes, at: tiff)
        }
        return readTIFF(bytes, at: 0)
    }

    /// Finds the TIFF header inside a JPEG's "Exif" APP1 segment.
    static func exifTIFFStart(inJPEG b: [UInt8]) -> Int? {
        var i = 2
        while i + 4 <= b.count {
            guard b[i] == 0xFF else { return nil }
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }          // fill byte
            if marker == 0xD9 || marker == 0xDA { return nil } // end, or image data starts
            if (0xD0...0xD7).contains(marker) || marker == 0x01 { i += 2; continue }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard length >= 2 else { return nil }
            let payload = i + 4
            if marker == 0xE1, payload + 6 <= b.count,
               Array(b[payload..<(payload + 6)]) == Array("Exif\0\0".utf8) {
                return payload + 6
            }
            i += 2 + length
        }
        return nil
    }

    static func readTIFF(_ b: [UInt8], at base: Int) -> PhotoMetadata? {
        guard base + 8 <= b.count else { return nil }
        let order: TIFF.Order
        switch (b[base], b[base + 1]) {
        case (0x49, 0x49): order = .little
        case (0x4D, 0x4D): order = .big
        default: return nil
        }
        let tiff = TIFF(bytes: b, base: base, order: order)
        guard tiff.u16(at: base + 2) == 42, let ifd0 = tiff.u32(at: base + 4) else { return nil }
        let entries0 = tiff.entries(ifdAt: base + Int(ifd0))
        var meta = PhotoMetadata()
        meta.make = entries0.first { $0.tag == 0x010F }.flatMap { tiff.string($0) }
        meta.model = entries0.first { $0.tag == 0x0110 }.flatMap { tiff.string($0) }

        // DNG: Pentax puts its maker notes in DNGPrivateData in IFD0.
        if let privateData = entries0.first(where: { $0.tag == 0xC634 }), let range = tiff.valueRange(privateData) {
            meta.pentax = makerNotes(b, range: range, tiff: tiff, valueBases: [])
        }
        if let exif = entries0.first(where: { $0.tag == 0x8769 }), let exifOffset = tiff.number(exif) {
            let exifEntries = tiff.entries(ifdAt: base + Int(exifOffset))
            if meta.pentax == nil, let note = exifEntries.first(where: { $0.tag == 0x927C }), let range = tiff.valueRange(note) {
                meta.pentax = makerNotes(b, range: range, tiff: tiff, valueBases: [base])
            }
            if let serial = exifEntries.first(where: { $0.tag == 0xA431 }).flatMap({ tiff.string($0) }),
               BodyIdentity.isPlausibleSerial(serial) {
                meta.bodySerialNumber = CameraSerial(serial)
            }
        }
        return meta
    }

    /// Recognises the Pentax maker note headers ExifTool lists: "AOC\0" plus a
    /// byte order (JPEG and PEF), "PENTAX \0" plus a byte order (newer bodies
    /// and DNG private data), and Adobe's "Adobe\0MakN" wrapper in converted
    /// DNG files. The tags read here are all stored inside their IFD entries,
    /// so the offset base, which varies between bodies, doesn't matter. The
    /// serial number is the one value stored elsewhere: "PENTAX \0" notes
    /// count its offset from the note's start, "AOC\0" notes from the file's
    /// TIFF header (`valueBases`), so both are tried and only a serial that
    /// reads as one is kept.
    static func makerNotes(_ b: [UInt8], range: Range<Int>, tiff: TIFF, valueBases: [Int]) -> PentaxMakerNotes? {
        let start = range.lowerBound
        func has(_ text: String, at offset: Int) -> Bool {
            let bytes = Array(text.utf8)
            return offset + bytes.count <= range.upperBound && Array(b[offset..<(offset + bytes.count)]) == bytes
        }
        func orderAt(_ offset: Int) -> TIFF.Order? {
            guard offset + 2 <= b.count else { return nil }
            switch (b[offset], b[offset + 1]) {
            case (0x4D, 0x4D): return .big
            case (0x49, 0x49): return .little
            default: return nil
            }
        }
        if has("Adobe\0MakN", at: start) {
            // Adobe wrapper: count (4, big-endian), byte order (2), original offset (4), then the maker note.
            let inner = start + 20
            guard inner < range.upperBound else { return nil }
            // Offsets inside count from the original file's TIFF header,
            // which was this many bytes before the note.
            var bases: [Int] = []
            if start + 20 <= b.count {
                let original = b[(start + 16)..<(start + 20)].reduce(0) { $0 << 8 | Int($1) }
                if inner - original >= 0 { bases.append(inner - original) }
            }
            return makerNotes(b, range: inner..<range.upperBound, tiff: tiff, valueBases: bases)
        }
        let ifdStart: Int
        let declared: TIFF.Order?
        let serialBases: [Int]
        if has("PENTAX \0", at: start) {
            ifdStart = start + 10
            declared = orderAt(start + 8)
            serialBases = [start]
        } else if has("AOC\0", at: start) {
            ifdStart = start + 6
            declared = orderAt(start + 4)
            serialBases = valueBases + [start]
        } else {
            return nil
        }
        // Use the stated byte order; when it is blank, take the one that reads
        // as a sensible IFD.
        let orders: [TIFF.Order] = declared.map { [$0] } ?? [tiff.order, tiff.order == .big ? .little : .big]
        for order in orders {
            let note = TIFF(bytes: b, base: start, order: order)
            let entries = note.entries(ifdAt: ifdStart, limit: range.upperBound)
            guard !entries.isEmpty, entries.count < 500 else { continue }
            var result = PentaxMakerNotes()
            let date = entries.first { $0.tag == 0x0006 }.flatMap { note.inlineBytes($0) }
            let time = entries.first { $0.tag == 0x0007 }.flatMap { note.inlineBytes($0) }
            if let raw = entries.first(where: { $0.tag == 0x005D }).flatMap({ note.inlineBytes($0) }), raw.count == 4,
               let date, let time {
                result.shutterCount = decodeShutterCount(raw: raw, date: date, time: time)
            }
            if let t = entries.first(where: { $0.tag == 0x0047 }).flatMap({ note.inlineBytes($0) }), let first = t.first {
                result.cameraTemperature = Int(Int8(bitPattern: first))
            }
            if let date, date.count == 4, let time, time.count >= 3 {
                let year = Int(date[0]) << 8 | Int(date[1])
                result.cameraDateTime = String(format: "%04d-%02d-%02d %02d:%02d:%02d", year, Int(date[2]), Int(date[3]), Int(time[0]), Int(time[1]), Int(time[2]))
            }
            if let id = entries.first(where: { $0.tag == 0x0005 }) {
                result.modelID = note.number(id)
            }
            if let entry = entries.first(where: { $0.tag == 0x0229 }) {
                for base in serialBases {
                    if let text = TIFF(bytes: b, base: base, order: order).string(entry), BodyIdentity.isPlausibleSerial(text) {
                        result.serialNumber = CameraSerial(text)
                        break
                    }
                }
            }
            return result
        }
        return nil
    }

    /// The count is stored big-endian, XOR-ed with the maker note Date and
    /// Time read as big-endian numbers (Time padded with a zero byte):
    /// count = raw ^ date ^ (0xFFFFFFFF - time). The same step encodes it.
    public static func decodeShutterCount(raw: [UInt8], date: [UInt8], time: [UInt8]) -> UInt32? {
        guard raw.count == 4, date.count == 4, time.count >= 3 else { return nil }
        func be(_ a: [UInt8]) -> UInt32 { a.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }
        let t = be(Array(time.prefix(3)) + [0])
        return be(raw) ^ be(date) ^ (0xFFFF_FFFF - t)
    }
}

/// Just enough TIFF to walk IFDs.
struct TIFF {
    enum Order { case little, big }

    struct Entry {
        var tag: UInt16
        var type: UInt16
        var count: UInt32
        /// Where the entry's 4-byte value field starts.
        var valueField: Int
    }

    let bytes: [UInt8]
    /// Offsets in IFD entries count from here.
    let base: Int
    let order: Order

    func u16(at o: Int) -> UInt16? {
        guard o >= 0, o + 2 <= bytes.count else { return nil }
        let a = UInt16(bytes[o]), b = UInt16(bytes[o + 1])
        return order == .little ? a | b << 8 : a << 8 | b
    }

    func u32(at o: Int) -> UInt32? {
        guard o >= 0, o + 4 <= bytes.count else { return nil }
        let v = bytes[o..<(o + 4)].map(UInt32.init)
        return order == .little ? v[0] | v[1] << 8 | v[2] << 16 | v[3] << 24 : v[0] << 24 | v[1] << 16 | v[2] << 8 | v[3]
    }

    func entries(ifdAt o: Int, limit: Int? = nil) -> [Entry] {
        let end = min(limit ?? bytes.count, bytes.count)
        guard let count = u16(at: o), count > 0, count < 1000, o + 2 + Int(count) * 12 <= end else { return [] }
        var out: [Entry] = []
        for i in 0..<Int(count) {
            let e = o + 2 + i * 12
            guard let tag = u16(at: e), let type = u16(at: e + 2), let n = u32(at: e + 4) else { break }
            out.append(Entry(tag: tag, type: type, count: n, valueField: e + 8))
        }
        return out
    }

    static func typeSize(_ type: UInt16) -> Int {
        switch type {
        case 1, 2, 6, 7: return 1        // BYTE, ASCII, SBYTE, UNDEFINED
        case 3, 8: return 2              // SHORT, SSHORT
        case 4, 9, 11, 13: return 4      // LONG, SLONG, FLOAT, IFD
        case 5, 10, 12: return 8         // RATIONAL, SRATIONAL, DOUBLE
        default: return 1
        }
    }

    /// Where the value's bytes are: in the entry when they fit in 4 bytes,
    /// otherwise at base + offset.
    func valueRange(_ e: Entry) -> Range<Int>? {
        let size = Int(e.count) * TIFF.typeSize(e.type)
        guard size >= 0, size < 64 * 1024 * 1024 else { return nil }
        let start: Int
        if size <= 4 {
            start = e.valueField
        } else {
            guard let offset = u32(at: e.valueField) else { return nil }
            start = base + Int(offset)
        }
        guard start >= 0, start + size <= bytes.count else { return nil }
        return start..<(start + size)
    }

    /// The value bytes of an entry stored inside the entry itself.
    func inlineBytes(_ e: Entry) -> [UInt8]? {
        let size = Int(e.count) * TIFF.typeSize(e.type)
        guard size > 0, size <= 4, e.valueField + size <= bytes.count else { return nil }
        return Array(bytes[e.valueField..<(e.valueField + size)])
    }

    func number(_ e: Entry) -> UInt32? {
        switch e.type {
        case 3: return u16(at: e.valueField).map(UInt32.init)
        case 4, 13: return u32(at: e.valueField)
        default: return nil
        }
    }

    func string(_ e: Entry) -> String? {
        guard e.type == 2, let range = valueRange(e) else { return nil }
        let raw = bytes[range].prefix { $0 != 0 }
        let text = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}
