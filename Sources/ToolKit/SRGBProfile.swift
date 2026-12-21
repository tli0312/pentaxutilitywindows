// A small sRGB ICC profile (version 2), made here rather than shipped as a
// file, for tagging the TIFF files the app writes the way ImageIO does on the
// Mac. The colorants are the usual D50-adapted sRGB values; the tone curve is
// the sRGB curve in 1024 steps.

import Foundation

public enum SRGBProfile {
    public static let bytes: [UInt8]? = make()

    static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    static func be16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
    static func s15(_ v: Double) -> [UInt8] { be32(UInt32(bitPattern: Int32((v * 65536).rounded()))) }
    static func sig(_ s: String) -> [UInt8] { Array(s.utf8.prefix(4)) }

    static func xyz(_ x: Double, _ y: Double, _ z: Double) -> [UInt8] {
        var out: [UInt8] = sig("XYZ ")
        out.append(contentsOf: [0, 0, 0, 0])
        out.append(contentsOf: s15(x))
        out.append(contentsOf: s15(y))
        out.append(contentsOf: s15(z))
        return out
    }

    static func make() -> [UInt8]? {
        let description = "sRGB IEC61966-2.1"
        var desc: [UInt8] = sig("desc")
        desc.append(contentsOf: [0, 0, 0, 0])
        desc.append(contentsOf: be32(UInt32(description.utf8.count + 1)))
        desc.append(contentsOf: Array(description.utf8))
        desc.append(0)
        desc.append(contentsOf: be32(0))
        desc.append(contentsOf: be32(0))
        desc.append(contentsOf: be16(0))
        desc.append(0)
        desc.append(contentsOf: [UInt8](repeating: 0, count: 67))

        let copyright = "No copyright, use freely"
        var cprt: [UInt8] = sig("text")
        cprt.append(contentsOf: [0, 0, 0, 0])
        cprt.append(contentsOf: Array(copyright.utf8))
        cprt.append(0)

        var curve: [UInt8] = sig("curv")
        curve.append(contentsOf: [0, 0, 0, 0])
        curve.append(contentsOf: be32(1024))
        for i in 0..<1024 {
            let v: Double = Double(i) / 1023.0
            var linear: Double = v / 12.92
            if v > 0.04045 { linear = Foundation.pow((v + 0.055) / 1.055, 2.4) }
            let scaled: Double = Swift.max(0.0, Swift.min(65535.0, (linear * 65535.0).rounded()))
            curve.append(contentsOf: be16(UInt16(scaled)))
        }

        let tags: [(String, [UInt8])] = [
            ("desc", desc),
            ("cprt", cprt),
            ("wtpt", xyz(0.9505, 1.0, 1.0891)),
            ("rXYZ", xyz(0.4361, 0.2225, 0.0139)),
            ("gXYZ", xyz(0.3851, 0.7169, 0.0971)),
            ("bXYZ", xyz(0.1431, 0.0606, 0.7141)),
            ("rTRC", curve),
        ]
        let shared = ["gTRC", "bTRC"]
        let tableSize = 4 + 12 * (tags.count + shared.count)
        var offset = 128 + tableSize
        var table: [UInt8] = be32(UInt32(tags.count + shared.count))
        var data: [UInt8] = []
        var curveOffset = 0
        for (name, body) in tags {
            table.append(contentsOf: sig(name))
            table.append(contentsOf: be32(UInt32(offset)))
            table.append(contentsOf: be32(UInt32(body.count)))
            if name == "rTRC" { curveOffset = offset }
            var padded = body
            while padded.count % 4 != 0 { padded.append(0) }
            data.append(contentsOf: padded)
            offset += padded.count
        }
        for name in shared {
            table.append(contentsOf: sig(name))
            table.append(contentsOf: be32(UInt32(curveOffset)))
            table.append(contentsOf: be32(UInt32(curve.count)))
        }
        let size = 128 + tableSize + data.count
        var header: [UInt8] = be32(UInt32(size))
        header.append(contentsOf: [0, 0, 0, 0])
        header.append(contentsOf: be32(0x0210_0000))
        header.append(contentsOf: sig("mntr"))
        header.append(contentsOf: sig("RGB "))
        header.append(contentsOf: sig("XYZ "))
        for v: UInt16 in [2026, 1, 1, 0, 0, 0] { header.append(contentsOf: be16(v)) }
        header.append(contentsOf: sig("acsp"))
        header.append(contentsOf: [UInt8](repeating: 0, count: 24))
        header.append(contentsOf: be32(0))
        header.append(contentsOf: s15(0.9642))
        header.append(contentsOf: s15(1.0))
        header.append(contentsOf: s15(0.8249))
        header.append(contentsOf: [UInt8](repeating: 0, count: 48))
        guard header.count == 128 else { return nil }
        var profile = header
        profile.append(contentsOf: table)
        profile.append(contentsOf: data)
        return profile
    }
}
