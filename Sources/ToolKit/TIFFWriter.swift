// Writes 16-bit RGB TIFF files, LZW compressed, for Film Scanning's
// positives and Pixel Shift's merged pictures. On the Mac, ImageIO writes
// them; Windows' own WIC can't be reached from Swift without COM, so this is
// a small writer of its own. The files open in Lightroom, Photoshop,
// Affinity, GIMP, darktable and Windows Photos.

import Foundation

public enum TIFFWriter {
    public struct WriteError: LocalizedError {
        public let errorDescription: String?
    }

    /// `rgb` is 3 values per pixel, top row first. `orientation` is the TIFF
    /// orientation tag (1 upright).
    public static func write16(_ rgb: [UInt16], width: Int, height: Int, to url: URL, orientation: Int = 1) throws {
        guard width > 0, height > 0, rgb.count >= width * height * 3 else {
            throw WriteError(errorDescription: "the picture couldn't be made")
        }
        let data = encode16(rgb, width: width, height: height, orientation: orientation)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw WriteError(errorDescription: "the file couldn't be written")
        }
    }

    /// The file's bytes.
    public static func encode16(_ rgb: [UInt16], width: Int, height: Int, orientation: Int = 1) -> Data {
        let rowBytes = width * 6
        let rowsPerStrip = max(1, min(height, 65536 / max(1, rowBytes)))
        let stripCount = (height + rowsPerStrip - 1) / rowsPerStrip

        var strips: [[UInt8]] = []
        strips.reserveCapacity(stripCount)
        rgb.withUnsafeBufferPointer { src in
            var raw = [UInt8](repeating: 0, count: rowsPerStrip * rowBytes)
            for s in 0..<stripCount {
                let first = s * rowsPerStrip
                let rows = min(rowsPerStrip, height - first)
                let count = rows * width * 3
                let start = first * width * 3
                // Horizontal differencing (predictor 2) on 16-bit samples, little-endian.
                var n = 0
                for row in 0..<rows {
                    let rowStart = start + row * width * 3
                    var prev: (UInt16, UInt16, UInt16) = (0, 0, 0)
                    for x in 0..<width {
                        let i = rowStart + 3 * x
                        let r = src[i], g = src[i + 1], b = src[i + 2]
                        let dr = r &- prev.0, dg = g &- prev.1, db = b &- prev.2
                        prev = (r, g, b)
                        raw[n] = UInt8(dr & 0xFF); raw[n + 1] = UInt8(dr >> 8)
                        raw[n + 2] = UInt8(dg & 0xFF); raw[n + 3] = UInt8(dg >> 8)
                        raw[n + 4] = UInt8(db & 0xFF); raw[n + 5] = UInt8(db >> 8)
                        n += 6
                    }
                }
                _ = count
                strips.append(LZW.encode(raw, count: n))
            }
        }

        // Layout: header, strips, then the directory and its values.
        var out = [UInt8]()
        out.reserveCapacity(strips.reduce(0) { $0 + $1.count } + 1024)
        out += [0x49, 0x49, 42, 0, 0, 0, 0, 0]
        var offsets: [UInt32] = []
        var counts: [UInt32] = []
        for strip in strips {
            offsets.append(UInt32(out.count))
            counts.append(UInt32(strip.count))
            out += strip
            if out.count % 2 == 1 { out.append(0) }
        }

        // Values too large for an entry go after the directory.
        struct Entry { let tag: UInt16; let type: UInt16; let count: UInt32; let inline: [UInt8]?; let data: [UInt8]? }
        func short(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), 0, 0] }
        func long(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }
        func longs(_ vs: [UInt32]) -> [UInt8] { vs.flatMap(long) }
        let software = Array("PentaxUtility".utf8) + [0]

        var entries: [Entry] = [
            Entry(tag: 256, type: 4, count: 1, inline: long(UInt32(width)), data: nil),
            Entry(tag: 257, type: 4, count: 1, inline: long(UInt32(height)), data: nil),
            Entry(tag: 258, type: 3, count: 3, inline: nil, data: [16, 0, 16, 0, 16, 0]),
            Entry(tag: 259, type: 3, count: 1, inline: short(5), data: nil),          // LZW
            Entry(tag: 262, type: 3, count: 1, inline: short(2), data: nil),          // RGB
            Entry(tag: 273, type: 4, count: UInt32(offsets.count),
                  inline: offsets.count == 1 ? long(offsets[0]) : nil, data: offsets.count == 1 ? nil : longs(offsets)),
            Entry(tag: 274, type: 3, count: 1, inline: short(max(1, min(8, orientation))), data: nil),
            Entry(tag: 277, type: 3, count: 1, inline: short(3), data: nil),
            Entry(tag: 278, type: 4, count: 1, inline: long(UInt32(rowsPerStrip)), data: nil),
            Entry(tag: 279, type: 4, count: UInt32(counts.count),
                  inline: counts.count == 1 ? long(counts[0]) : nil, data: counts.count == 1 ? nil : longs(counts)),
            Entry(tag: 284, type: 3, count: 1, inline: short(1), data: nil),          // chunky
            Entry(tag: 305, type: 2, count: UInt32(software.count), inline: nil, data: software),
            Entry(tag: 317, type: 3, count: 1, inline: short(2), data: nil),          // horizontal predictor
            Entry(tag: 339, type: 3, count: 3, inline: nil, data: [1, 0, 1, 0, 1, 0]), // unsigned
        ]
        if let icc = SRGBProfile.bytes {
            entries.append(Entry(tag: 34675, type: 7, count: UInt32(icc.count), inline: nil, data: icc))
        }
        entries.sort { $0.tag < $1.tag }

        let directoryOffset = out.count
        let directorySize = 2 + entries.count * 12 + 4
        var extra = [UInt8]()
        var directory = [UInt8]()
        directory += [UInt8(entries.count & 0xFF), UInt8(entries.count >> 8)]
        for e in entries {
            directory += [UInt8(e.tag & 0xFF), UInt8(e.tag >> 8), UInt8(e.type & 0xFF), UInt8(e.type >> 8)]
            directory += long(e.count)
            if let inline = e.inline {
                directory += inline
            } else if let data = e.data, data.count <= 4 {
                directory += data + [UInt8](repeating: 0, count: 4 - data.count)
            } else if let data = e.data {
                directory += long(UInt32(directoryOffset + directorySize + extra.count))
                extra += data
                if extra.count % 2 == 1 { extra.append(0) }
            }
        }
        directory += [0, 0, 0, 0]
        out += directory
        out += extra
        let d = UInt32(directoryOffset)
        out[4] = UInt8(d & 0xFF); out[5] = UInt8((d >> 8) & 0xFF); out[6] = UInt8((d >> 16) & 0xFF); out[7] = UInt8(d >> 24)
        return Data(out)
    }
}

/// TIFF's LZW: codes from 9 to 12 bits, most significant bit first, with
/// the "early change" TIFF readers expect.
enum LZW {
    static func encode(_ input: [UInt8], count: Int) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(count / 2 + 16)
        var bitBuffer: UInt32 = 0
        var bitCount = 0
        var codeWidth = 9
        func put(_ code: Int) {
            bitBuffer = (bitBuffer << UInt32(codeWidth)) | UInt32(code)
            bitCount += codeWidth
            while bitCount >= 8 {
                out.append(UInt8((bitBuffer >> UInt32(bitCount - 8)) & 0xFF))
                bitCount -= 8
            }
            bitBuffer &= (1 << UInt32(bitCount)) &- 1
        }
        let clear = 256, end = 257
        // The table, as (prefix code << 8 | byte) -> code.
        var table = [Int: Int]()
        table.reserveCapacity(4096)
        var next = 258
        put(clear)
        guard count > 0 else { put(end); if bitCount > 0 { out.append(UInt8((bitBuffer << UInt32(8 - bitCount)) & 0xFF)) }; return out }
        var prefix = Int(input[0])
        var i = 1
        while i < count {
            let byte = Int(input[i])
            let key = prefix << 8 | byte
            if let code = table[key] {
                prefix = code
            } else {
                put(prefix)
                table[key] = next
                next += 1
                // As libtiff: widen once the next entry needs more bits,
                // and start a new table just before it is full.
                if next == 4094 {
                    put(clear)
                    table.removeAll(keepingCapacity: true)
                    next = 258
                    codeWidth = 9
                } else if next == 512 { codeWidth = 10 } else if next == 1024 { codeWidth = 11 } else if next == 2048 { codeWidth = 12 }
                prefix = byte
            }
            i += 1
        }
        put(prefix)
        // The end code is written at the width after one more entry.
        next += 1
        if next == 512 { codeWidth = 10 } else if next == 1024 { codeWidth = 11 } else if next == 2048 { codeWidth = 12 }
        put(end)
        if bitCount > 0 { out.append(UInt8((bitBuffer << UInt32(8 - bitCount)) & 0xFF)) }
        return out
    }
}
