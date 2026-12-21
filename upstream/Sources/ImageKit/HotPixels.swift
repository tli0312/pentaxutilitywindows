import Foundation

/// One bright spot in a dark frame.
public struct HotPixel: Codable, Sendable, Equatable, Hashable {
    public var x: Int
    public var y: Int
    /// The brightest channel at that spot, 0 to 255.
    public var level: Int

    public init(x: Int, y: Int, level: Int) {
        self.x = x; self.y = y; self.level = level
    }
}

/// What a dark frame shows.
public struct HotPixelScan: Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var pixels: [HotPixel]
    /// Mean and spread of the background, on the 0 to 255 scale.
    public var backgroundMean: Double
    public var backgroundSpread: Double
    /// The level a spot had to reach.
    public var threshold: Int
    /// True when the search stopped at `HotPixelFinder.maximumCount`.
    public var truncated: Bool

    /// A frame this bright wasn't taken with the cap on.
    public var looksLit: Bool { backgroundMean > 25 }
}

/// Finds stuck bright pixels in a dark frame (a photo taken with the lens cap
/// on). A pixel counts when it is a local peak that stands well clear of the
/// background noise. RAW converters spread one hot photosite over a few
/// pixels, so only the brightest pixel of each spot is kept.
public enum HotPixelFinder {
    public static let maximumCount = 5000

    public enum Sensitivity: Int, CaseIterable, Sendable {
        case low, medium, high

        public var title: String {
            switch self {
            case .low: return "Low"
            case .medium: return "Medium"
            case .high: return "High"
            }
        }

        /// How many background spreads above the mean a spot must reach,
        /// and the lowest level that counts at all.
        var spreads: Double { [12, 8, 5][rawValue] }
        var floor: Int { [64, 40, 24][rawValue] }
    }

    /// `rgba` is 8-bit RGBA, row by row.
    public static func scan(rgba: [UInt8], width: Int, height: Int, sensitivity: Sensitivity = .medium) -> HotPixelScan {
        let n = width * height
        guard width >= 3, height >= 3, rgba.count >= n * 4 else {
            return HotPixelScan(width: width, height: height, pixels: [], backgroundMean: 0, backgroundSpread: 0, threshold: 255, truncated: false)
        }
        var value = [UInt8](repeating: 0, count: n)
        rgba.withUnsafeBufferPointer { p in
            for i in 0..<n {
                value[i] = max(p[4 * i], p[4 * i + 1], p[4 * i + 2])
            }
        }
        return scan(values: value, width: width, height: height, sensitivity: sensitivity)
    }

    /// `values` is the brightest channel of each pixel.
    public static func scan(values v: [UInt8], width: Int, height: Int, sensitivity: Sensitivity = .medium) -> HotPixelScan {
        let n = width * height
        guard width >= 3, height >= 3, v.count >= n else {
            return HotPixelScan(width: width, height: height, pixels: [], backgroundMean: 0, backgroundSpread: 0, threshold: 255, truncated: false)
        }
        // Background statistics from a sample, so a few hot pixels don't move them.
        var sum = 0.0, sumSquares = 0.0, count = 0.0
        let step = max(1, Int((Double(n) / 2_000_000).squareRoot().rounded(.up)))
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                let d = Double(v[y * width + x])
                sum += d; sumSquares += d * d; count += 1
                x += step
            }
            y += step
        }
        let mean = sum / max(1, count)
        let spread = max(0, sumSquares / max(1, count) - mean * mean).squareRoot()
        let threshold = min(255, max(sensitivity.floor, Int((mean + sensitivity.spreads * max(spread, 1)).rounded(.up))))

        var found: [HotPixel] = []
        var truncated = false
        v.withUnsafeBufferPointer { p in
            search: for y in 1..<(height - 1) {
                let row = y * width
                for x in 1..<(width - 1) {
                    let c = p[row + x]
                    guard Int(c) >= threshold else { continue }
                    // A local peak: brighter than the pixels before it, at
                    // least as bright as those after (so a flat spot counts once).
                    let up = row - width, down = row + width
                    if p[up + x - 1] >= c || p[up + x] >= c || p[up + x + 1] >= c || p[row + x - 1] >= c { continue }
                    if p[row + x + 1] > c || p[down + x - 1] > c || p[down + x] > c || p[down + x + 1] > c { continue }
                    found.append(HotPixel(x: x, y: y, level: Int(c)))
                    if found.count >= maximumCount { truncated = true; break search }
                }
            }
        }
        return HotPixelScan(width: width, height: height, pixels: found, backgroundMean: mean,
                            backgroundSpread: spread, threshold: threshold, truncated: truncated)
    }

    /// Compares two scans of the same sensor. Pixels within `radius` of each
    /// other count as the same, since a RAW converter can move a spot by one.
    public static func compare(_ now: [HotPixel], with before: [HotPixel], radius: Int = 2)
        -> (new: [HotPixel], still: [HotPixel], gone: [HotPixel]) {
        let cell = max(1, radius)
        func key(_ x: Int, _ y: Int) -> Int64 { Int64(x / cell) << 32 | Int64(y / cell) }
        func index(_ list: [HotPixel]) -> [Int64: [HotPixel]] {
            var grid: [Int64: [HotPixel]] = [:]
            for p in list { grid[key(p.x, p.y), default: []].append(p) }
            return grid
        }
        func near(_ p: HotPixel, in grid: [Int64: [HotPixel]]) -> Bool {
            let cx = p.x / cell, cy = p.y / cell
            for dx in -1...1 {
                for dy in -1...1 {
                    let k = Int64(cx + dx) << 32 | Int64(cy + dy)
                    if grid[k]?.contains(where: { abs($0.x - p.x) <= radius && abs($0.y - p.y) <= radius }) == true { return true }
                }
            }
            return false
        }
        let beforeGrid = index(before), nowGrid = index(now)
        var new: [HotPixel] = [], still: [HotPixel] = []
        for p in now { if near(p, in: beforeGrid) { still.append(p) } else { new.append(p) } }
        let gone = before.filter { !near($0, in: nowGrid) }
        return (new, still, gone)
    }
}

/// How sharp a patch of a photo is, for comparing shots of the same subject.
/// Uses the Tenengrad measure: the mean squared Sobel gradient, divided by the
/// patch's brightness spread so a small exposure change doesn't move it much.
public enum Sharpness {
    public static func score(luma: [UInt8], width: Int, height: Int) -> Double {
        let n = width * height
        guard width >= 3, height >= 3, luma.count >= n else { return 0 }
        var gradient = 0.0
        var sum = 0.0, sumSquares = 0.0
        luma.withUnsafeBufferPointer { p in
            for i in 0..<n {
                let d = Double(p[i]); sum += d; sumSquares += d * d
            }
            for y in 1..<(height - 1) {
                let up = (y - 1) * width, mid = y * width, down = (y + 1) * width
                for x in 1..<(width - 1) {
                    let a = Int(p[up + x - 1]), b = Int(p[up + x]), c = Int(p[up + x + 1])
                    let d = Int(p[mid + x - 1]), f = Int(p[mid + x + 1])
                    let g = Int(p[down + x - 1]), h = Int(p[down + x]), k = Int(p[down + x + 1])
                    let gx = (c + 2 * f + k) - (a + 2 * d + g)
                    let gy = (g + 2 * h + k) - (a + 2 * b + c)
                    gradient += Double(gx * gx + gy * gy)
                }
            }
        }
        let inner = Double((width - 2) * (height - 2))
        let mean = sum / Double(n)
        let variance = max(1, sumSquares / Double(n) - mean * mean)
        return gradient / inner / variance
    }

    /// Picks the best setting from scores per setting. Uses the average of
    /// each setting's shots, then fits a parabola through the best one and its
    /// neighbours to say where between settings the peak lies.
    public static func best(_ scores: [Int: [Double]]) -> (value: Int, peak: Double)? {
        let averages = scores.compactMapValues { list -> Double? in
            list.isEmpty ? nil : list.reduce(0, +) / Double(list.count)
        }
        guard let top = averages.max(by: { $0.value < $1.value || ($0.value == $1.value && abs($0.key) > abs($1.key)) }) else { return nil }
        var peak = Double(top.key)
        let keys = averages.keys.sorted()
        if let i = keys.firstIndex(of: top.key), i > 0, i < keys.count - 1 {
            let x0 = Double(keys[i - 1]), x1 = Double(keys[i]), x2 = Double(keys[i + 1])
            let y0 = averages[keys[i - 1]]!, y1 = top.value, y2 = averages[keys[i + 1]]!
            // Only when the three settings are evenly spaced.
            if x1 - x0 == x2 - x1 {
                let denominator = y0 - 2 * y1 + y2
                if denominator < 0 {
                    let offset = 0.5 * (y0 - y2) / denominator * (x1 - x0)
                    peak = x1 + max(-(x1 - x0) / 2, min((x1 - x0) / 2, offset))
                }
            }
        }
        return (top.key, peak)
    }
}

/// Hot pixels grouped by how bright they are. Only the bright ones show as
/// coloured dots in normal photos; faint ones hide in the noise unless the
/// picture is pushed hard.
public struct HotPixelBands: Sendable, Equatable {
    /// Level 200 and up.
    public var bright: Int
    /// Level 100 to 199.
    public var middle: Int
    /// Below 100.
    public var faint: Int

    public init(_ pixels: [HotPixel]) {
        var bright = 0, middle = 0, faint = 0
        for pixel in pixels {
            if pixel.level >= 200 { bright += 1 } else if pixel.level >= 100 { middle += 1 } else { faint += 1 }
        }
        self.bright = bright
        self.middle = middle
        self.faint = faint
    }
}
