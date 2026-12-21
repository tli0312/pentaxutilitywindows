import Foundation

/// Brightness and colour counts for one live view frame. Works on plain RGBA
/// bytes (8 bits a channel, 4 bytes a pixel), so it can be tested without
/// any image framework.
public struct Histogram: Sendable, Equatable {
    public var luma: [Int]
    public var red: [Int]
    public var green: [Int]
    public var blue: [Int]
    public var pixelCount: Int
    /// Share of pixels with any channel at 255.
    public var clippedHighlights: Double
    /// Share of pixels with brightness 0 to 2.
    public var clippedShadows: Double

    /// Counts every `step`th pixel in each direction (1 counts them all).
    public static func compute(rgba: [UInt8], width: Int, height: Int, step: Int = 1) -> Histogram {
        var luma = [Int](repeating: 0, count: 256)
        var red = luma, green = luma, blue = luma
        var count = 0, bright = 0, dark = 0
        let step = max(1, step)
        guard width > 0, height > 0, rgba.count >= width * height * 4 else {
            return Histogram(luma: luma, red: red, green: green, blue: blue, pixelCount: 0, clippedHighlights: 0, clippedShadows: 0)
        }
        rgba.withUnsafeBufferPointer { p in
            var y = 0
            while y < height {
                var i = y * width * 4
                let rowEnd = i + width * 4
                while i < rowEnd {
                    let r = Int(p[i]), g = Int(p[i + 1]), b = Int(p[i + 2])
                    let l = FocusPeaking.lumaValue(r, g, b)
                    luma[l] += 1; red[r] += 1; green[g] += 1; blue[b] += 1
                    if r == 255 || g == 255 || b == 255 { bright += 1 }
                    if l <= 2 { dark += 1 }
                    count += 1
                    i += 4 * step
                }
                y += step
            }
        }
        let n = Double(max(1, count))
        return Histogram(luma: luma, red: red, green: green, blue: blue, pixelCount: count,
                         clippedHighlights: Double(bright) / n, clippedShadows: Double(dark) / n)
    }
}

/// Marks the edges with the strongest local contrast, which are the parts of
/// the frame in sharp focus. Live view frames are small (720 × 480 on the K-1
/// and KP), so this shows roughly where focus lies, not critical sharpness:
/// the focus check shot is for that.
public enum FocusPeaking {
    public enum Level: Int, CaseIterable, Sendable {
        case low, medium, high

        public var title: String {
            switch self {
            case .low: return "Low"
            case .medium: return "Medium"
            case .high: return "High"
            }
        }

        /// Sobel edge strength (|gx| + |gy|, 0 to 2040) a pixel must reach.
        /// High sensitivity marks more of the frame.
        public var threshold: Int {
            switch self {
            case .low: return 260
            case .medium: return 180
            case .high: return 120
            }
        }
    }

    /// Rec. 601 brightness, in integers.
    @inline(__always)
    public static func lumaValue(_ r: Int, _ g: Int, _ b: Int) -> Int {
        (r * 299 + g * 587 + b * 114) / 1000
    }

    public static func luma(rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        let n = width * height
        guard n > 0, rgba.count >= n * 4 else { return [] }
        var out = [UInt8](repeating: 0, count: n)
        rgba.withUnsafeBufferPointer { p in
            for i in 0..<n {
                out[i] = UInt8(lumaValue(Int(p[4 * i]), Int(p[4 * i + 1]), Int(p[4 * i + 2])))
            }
        }
        return out
    }

    /// 255 where the edge strength reaches `threshold`, 0 elsewhere. The
    /// one-pixel border is always 0.
    public static func mask(luma: [UInt8], width: Int, height: Int, threshold: Int) -> [UInt8] {
        let n = width * height
        var out = [UInt8](repeating: 0, count: max(0, n))
        guard width >= 3, height >= 3, luma.count >= n else { return out }
        luma.withUnsafeBufferPointer { p in
            for y in 1..<(height - 1) {
                let up = (y - 1) * width, mid = y * width, down = (y + 1) * width
                for x in 1..<(width - 1) {
                    let a = Int(p[up + x - 1]), b = Int(p[up + x]), c = Int(p[up + x + 1])
                    let d = Int(p[mid + x - 1]), f = Int(p[mid + x + 1])
                    let g = Int(p[down + x - 1]), h = Int(p[down + x]), k = Int(p[down + x + 1])
                    let gx = (c + 2 * f + k) - (a + 2 * d + g)
                    let gy = (g + 2 * h + k) - (a + 2 * b + c)
                    if abs(gx) + abs(gy) >= threshold { out[mid + x] = 255 }
                }
            }
        }
        return out
    }

    /// Share of the frame that is marked: a rough sharpness number that rises
    /// as more of the scene comes into focus.
    public static func coverage(_ mask: [UInt8]) -> Double {
        guard !mask.isEmpty else { return 0 }
        return Double(mask.reduce(0) { $0 + ($1 != 0 ? 1 : 0) }) / Double(mask.count)
    }
}

/// Where the focus check crop sits in the full photo.
public enum FocusCheckCrop {
    /// A `cropWidth` × `cropHeight` rectangle centred on `point` (0 to 1 in each
    /// direction, from the top left), moved inward so it stays inside the
    /// photo. Returns x, y, width, height in pixels.
    public static func rect(point: (x: Double, y: Double), imageWidth: Int, imageHeight: Int,
                            cropWidth: Int, cropHeight: Int) -> (x: Int, y: Int, width: Int, height: Int) {
        let w = min(cropWidth, imageWidth), h = min(cropHeight, imageHeight)
        let px = min(max(point.x, 0), 1), py = min(max(point.y, 0), 1)
        let cx = Int((px * Double(imageWidth)).rounded()), cy = Int((py * Double(imageHeight)).rounded())
        let x = min(max(cx - w / 2, 0), imageWidth - w)
        let y = min(max(cy - h / 2, 0), imageHeight - h)
        return (x, y, w, h)
    }
}
