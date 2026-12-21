import Foundation

/// GetTransferCandidateFileInfo (0x900B) reply: format, quality and size codes,
/// then a UTF-16LE file name whose length (in characters) is in byte 3.
public struct PentaxCandidateInfo: Sendable {
    public var format: UInt8
    public var quality: UInt8
    public var sizeCode: UInt8
    public var fileName: String?
    public var raw: [UInt8]

    public init(_ bytes: [UInt8]) throws {
        guard bytes.count >= 4 else { throw PTPError.malformed("candidate info is \(bytes.count) bytes") }
        raw = bytes
        format = bytes[0]
        quality = bytes[1]
        sizeCode = bytes[2]
        let count = Int(bytes[3])
        var units: [UInt16] = []
        var i = 4
        while units.count < count, i + 1 < bytes.count {
            let unit = UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8
            if unit == 0 { break }
            units.append(unit)
            i += 2
        }
        fileName = FileNaming.safeCameraName(String(decoding: units, as: UTF16.self))
    }

    /// File extension implied by the format code (1 JPEG, 2 PEF, 3 DNG, 4 TIFF).
    public var formatExtension: String {
        switch format {
        case 1: return "JPG"
        case 2: return "PEF"
        case 3: return "DNG"
        case 4: return "TIF"
        default: return "bin"
        }
    }
}

/// One GetCamFileOperationCommand (0x900C) record: an operation byte and a
/// signed little-endian 32-bit value.
public struct PentaxFileOperation: Sendable, Equatable, CustomStringConvertible {
    public enum Kind: UInt8, Sendable {
        case begin = 1, end = 2, read = 3, seekFromStart = 4, seekFromCurrent = 5, seekFromEnd = 6
    }

    public var rawOperation: UInt8
    public var value: Int32

    public init(_ bytes: [UInt8]) throws {
        guard bytes.count >= 5 else { throw PTPError.malformed("file command is \(bytes.count) bytes") }
        rawOperation = bytes[0]
        value = Int32(bitPattern: ByteReader.u32(bytes, at: 1)!)
    }

    public init(_ kind: Kind, _ value: Int32 = 0) {
        rawOperation = kind.rawValue
        self.value = value
    }

    public var kind: Kind? { Kind(rawValue: rawOperation) }

    public var description: String {
        "\(kind.map { "\($0)" } ?? "op\(rawOperation)")(\(value))"
    }
}

/// Builds the file in memory from the camera's file commands. The camera can
/// seek before writing, so this is a growable buffer with a write position.
public struct TransferAssembler: Sendable {
    public static let maxFileSize = 2 * 1024 * 1024 * 1024 - 1

    public private(set) var data: [UInt8] = []
    public private(set) var position = 0
    public private(set) var began = false
    public private(set) var ended = false
    /// How many times the camera started the file over with a second begin.
    public private(set) var restarts = 0
    /// Where each seek left the write position, in order.
    public private(set) var seekTargets: [Int] = []

    public init() {}

    /// Applies a begin, end or seek command. Read commands are handled by the
    /// caller, which fetches the blocks and passes them to `write`.
    public mutating func apply(_ op: PentaxFileOperation) throws {
        guard let kind = op.kind else { throw PTPError.malformed("unknown file command \(op)") }
        switch kind {
        case .begin:
            // A KP that is still writing the file answers begin again, even
            // after sending part of it (seen on an AF shot taken just after
            // live view stopped). The camera starts over, so does the buffer.
            if began {
                restarts += 1
                data = []
                position = 0
                seekTargets = []
                ended = false
            }
            began = true
        case .end:
            guard began else { throw PTPError.malformed("end before begin") }
            ended = true
        case .read:
            guard began else { throw PTPError.malformed("read before begin") }
        case .seekFromStart, .seekFromCurrent, .seekFromEnd:
            guard began else { throw PTPError.malformed("seek before begin") }
            let base = kind == .seekFromStart ? 0 : (kind == .seekFromCurrent ? position : data.count)
            let target = base + Int(op.value)
            guard target >= 0, target <= Self.maxFileSize else { throw PTPError.malformed("seek to \(target)") }
            position = target
            seekTargets.append(target)
        }
    }

    /// After the end command: mends broken "next directory" links in a
    /// TIFF-based RAW (see `TIFFChain`). Returns one line per link mended,
    /// for the log; any other file is left as it is.
    public mutating func mendDirectoryLinks() -> [String] {
        guard ended else { return [] }
        return TIFFChain.mend(&data, writtenAt: seekTargets)
    }

    public mutating func write(_ block: ArraySlice<UInt8>) throws {
        guard began, !ended else { throw PTPError.malformed("data outside begin/end") }
        let end = position + block.count
        guard end <= Self.maxFileSize else { throw PTPError.malformed("file larger than 2 GB") }
        if position > data.count { data.append(contentsOf: repeatElement(0, count: position - data.count)) }
        let overlap = min(end, data.count) - position
        if overlap > 0 {
            data.replaceSubrange(position..<(position + overlap), with: block.prefix(overlap))
            data.append(contentsOf: block.dropFirst(overlap))
        } else {
            data.append(contentsOf: block)
        }
        position = end
    }
}

/// The chain of image directories (IFDs) in a TIFF-based RAW. Each directory
/// ends with the offset of the next one, and a reader such as LibRaw counts
/// Pixel Shift frames by following those links.
///
/// A K-3 Mark III sends a Pixel Shift DNG as four directories, each written
/// straight after a seek, and fills in the links at the end. It has been seen
/// to send a value far past the end of the file for the last link, so the
/// file read as three frames, while the same file copied from the card read
/// as four. The directories themselves arrive whole, so a broken link is
/// pointed at the next directory the camera wrote.
public enum TIFFChain {
    /// Most entries a directory is taken to have; real ones have under 100.
    static let maxEntries = 512
    /// Most directories followed, against loops.
    static let maxDirectories = 64

    /// Offsets of the directories in the chain, in order, stopping at the
    /// first link that is zero or doesn't lead to a directory.
    public static func directoryOffsets(_ d: [UInt8]) -> [Int] {
        guard let little = littleEndian(d), var offset = u32(d, 4, little) else { return [] }
        var found: [Int] = []
        while found.count < maxDirectories, !found.contains(offset), let n = entries(d, offset, little) {
            found.append(offset)
            guard let next = u32(d, offset + 2 + 12 * n, little), next != 0 else { break }
            offset = next
        }
        return found
    }

    /// Mends links that point past the end of the file, or to a place that
    /// is neither a directory nor somewhere the camera seeked to. `starts`
    /// are the camera's seek targets; the replacement is the first of them
    /// after the current directory that holds a directory not yet in the
    /// chain. A link is only changed when such a directory exists, so a file
    /// that can't be mended is left exactly as the camera sent it.
    public static func mend(_ d: inout [UInt8], writtenAt starts: [Int]) -> [String] {
        guard let little = littleEndian(d), var offset = u32(d, 4, little) else { return [] }
        let candidates = Set(starts).sorted()
        var visited: Set<Int> = []
        var notes: [String] = []
        while visited.count < maxDirectories, !visited.contains(offset), looksLikeDirectory(d, offset, little) {
            visited.insert(offset)
            let n = entries(d, offset, little)!
            let link = offset + 2 + 12 * n
            guard let next = u32(d, link, little), next != 0 else { break }
            let broken = next + 2 > d.count || (!candidates.contains(next) && !looksLikeDirectory(d, next, little))
            if !broken {
                offset = next
                continue
            }
            let current = offset
            guard let fix = candidates.first(where: { $0 > current && !visited.contains($0) && looksLikeDirectory(d, $0, little) }) else { break }
            put32(&d, link, fix, little)
            let why = next + 2 > d.count ? "past the end of the file" : "not an image directory"
            notes.append("mended the link after the image directory at \(offset): the camera sent \(next), \(why), so it now leads to the next directory the camera wrote, at \(fix)")
            offset = fix
        }
        return notes
    }

    static func littleEndian(_ d: [UInt8]) -> Bool? {
        guard d.count >= 8 else { return nil }
        if d[0] == 0x49, d[1] == 0x49, d[2] == 0x2A, d[3] == 0 { return true }
        if d[0] == 0x4D, d[1] == 0x4D, d[2] == 0, d[3] == 0x2A { return false }
        return nil
    }

    static func u16(_ d: [UInt8], _ at: Int, _ little: Bool) -> Int? {
        guard at >= 0, at + 2 <= d.count else { return nil }
        return little ? Int(d[at]) | Int(d[at + 1]) << 8 : Int(d[at]) << 8 | Int(d[at + 1])
    }

    static func u32(_ d: [UInt8], _ at: Int, _ little: Bool) -> Int? {
        guard at >= 0, at + 4 <= d.count else { return nil }
        let b = (0..<4).map { Int(d[at + $0]) }
        return little ? b[0] | b[1] << 8 | b[2] << 16 | b[3] << 24 : b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]
    }

    static func put32(_ d: inout [UInt8], _ at: Int, _ value: Int, _ little: Bool) {
        for i in 0..<4 {
            let shift = little ? 8 * i : 8 * (3 - i)
            d[at + i] = UInt8((value >> shift) & 0xFF)
        }
    }

    /// Entry count of a directory at `offset`, if one would fit there.
    static func entries(_ d: [UInt8], _ offset: Int, _ little: Bool) -> Int? {
        guard offset >= 8, let n = u16(d, offset, little), n >= 1, n <= maxEntries,
              offset + 2 + 12 * n + 4 <= d.count else { return nil }
        return n
    }

    /// A closer look: tags rising and every field type a known one.
    static func looksLikeDirectory(_ d: [UInt8], _ offset: Int, _ little: Bool) -> Bool {
        guard let n = entries(d, offset, little) else { return false }
        var last = -1
        for i in 0..<n {
            let e = offset + 2 + 12 * i
            guard let tag = u16(d, e, little), let type = u16(d, e + 2, little), tag > last, (1...13).contains(type) else { return false }
            last = tag
        }
        return true
    }
}

/// Simple checks on a finished file so the log can say whether it looks whole.
public enum FileCheck {
    public static func describe(_ data: [UInt8]) -> String {
        if data.count >= 4, data[0] == 0xFF, data[1] == 0xD8 {
            let tail = data.suffix(64)
            let ended = zip(tail, tail.dropFirst()).contains { $0 == 0xFF && $1 == 0xD9 }
            return ended ? "JPEG, end marker present" : "JPEG, END MARKER MISSING (file may be cut short)"
        }
        if data.count >= 4, (data[0] == 0x49 && data[1] == 0x49) || (data[0] == 0x4D && data[1] == 0x4D) {
            return "TIFF-based RAW (PEF/DNG)"
        }
        return "unrecognised start " + Hex.string(Array(data.prefix(8)))
    }

    /// Finds the first JPEG start marker, for live view frames that may carry a
    /// small header before the JPEG.
    public static func jpegStart(_ data: [UInt8]) -> Int? {
        guard data.count > 3 else { return nil }
        for i in 0..<(data.count - 2) where data[i] == 0xFF && data[i + 1] == 0xD8 && data[i + 2] == 0xFF {
            return i
        }
        return nil
    }
}
