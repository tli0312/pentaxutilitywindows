import Foundation

/// One star found in a picture.
public struct Star: Equatable, Sendable {
    /// The star's centre, in pixels from the top left of the measured area.
    public var x: Double
    public var y: Double
    /// Half-flux radius in pixels: smaller is sharper.
    public var hfr: Double
    /// The brightest pixel above the sky, 0 to 1.
    public var peak: Float
    /// True when the brightest pixel is at the top of the scale, so the star
    /// is clipped and reads larger than it is.
    public var saturated: Bool
}

/// The stars in one picture and their typical size.
public struct StarReading: Sendable {
    public var stars: [Star]
    /// The median half-flux radius of the stars that aren't clipped (or of
    /// all of them when fewer than three aren't), in pixels. Nil when no
    /// star was found.
    public var hfr: Double?
    /// The sky level and its noise, 0 to 1.
    public var background: Float
    public var noise: Float

    public init(stars: [Star], hfr: Double?, background: Float, noise: Float) {
        self.stars = stars
        self.hfr = hfr
        self.background = background
        self.noise = noise
    }
}

/// Finds stars and measures how large they are, for focusing at night.
///
/// The size is the half-flux radius (HFR): the average distance of the star's
/// light from its centre, weighted by that light, with the sky subtracted. It
/// falls as focus gets better and doesn't depend on how bright the star is.
/// For a round Gaussian star of width σ it is σ × √(π/2), about 1.25 σ.
public enum StarMeasure {
    /// Measures `values` (linear light, 0 to 1, top row first).
    /// `maxStars` caps how many stars are measured, brightest first;
    /// `maxRadius` is the largest radius in pixels a star may have.
    public static func measure(_ values: [Float], width w: Int, height h: Int,
                               maxStars: Int = 40, maxRadius: Int = 20,
                               saturation: Float = 0.98) -> StarReading {
        guard w >= 8, h >= 8, values.count >= w * h else {
            return StarReading(stars: [], hfr: nil, background: 0, noise: 0)
        }
        let (background, noise) = sky(values, width: w, height: h)
        let threshold = background + 5 * noise
        let near = background + 3 * noise

        // Candidates: bright local maxima with at least two bright neighbours,
        // so a single hot pixel doesn't count.
        var candidates: [(value: Float, x: Int, y: Int)] = []
        for y in 2..<(h - 2) {
            for x in 2..<(w - 2) {
                let v = values[y * w + x]
                guard v > threshold else { continue }
                var isPeak = true
                var bright = 0
                for j in -1...1 {
                    for i in -1...1 where i != 0 || j != 0 {
                        let n = values[(y + j) * w + x + i]
                        // Ties go to the first pixel in reading order.
                        if n > v || (n == v && (j < 0 || (j == 0 && i < 0))) { isPeak = false }
                        if n > near { bright += 1 }
                    }
                }
                if isPeak && bright >= 2 { candidates.append((v, x, y)) }
            }
        }
        candidates.sort { $0.value > $1.value }

        var stars: [Star] = []
        var apertures: [(x: Int, y: Int, r: Int)] = []
        for candidate in candidates {
            if stars.count >= maxStars { break }
            let x = candidate.x, y = candidate.y
            // How far the star reaches: the first ring that is down to the sky.
            var reach = maxRadius
            for r in 1...maxRadius {
                let count = max(8, Int(2 * Double.pi * Double(r)))
                var sum: Float = 0
                var n = 0
                for k in 0..<count {
                    let a = 2 * Double.pi * Double(k) / Double(count)
                    let xx = Int((Double(x) + Double(r) * cos(a)).rounded())
                    let yy = Int((Double(y) + Double(r) * sin(a)).rounded())
                    if xx >= 0, xx < w, yy >= 0, yy < h { sum += values[yy * w + xx]; n += 1 }
                }
                if n > 0 && sum / Float(n) < background + 2 * noise { reach = r; break }
            }
            let radius = min(maxRadius, max(3, Int(1.5 * Double(reach)) + 1))
            guard x - radius >= 0, y - radius >= 0, x + radius < w, y + radius < h else { continue }
            // Skip a star that overlaps a brighter one already measured.
            let crowded = apertures.contains { a in
                let dx = a.x - x, dy = a.y - y
                return dx * dx + dy * dy < (a.r + radius) * (a.r + radius)
            }
            if crowded { continue }
            guard let star = measureStar(values, width: w, x: x, y: y, radius: radius,
                                         background: background, peak: candidate.value,
                                         saturation: saturation) else { continue }
            stars.append(star)
            apertures.append((x, y, radius))
        }

        let unclipped = stars.filter { !$0.saturated }.map { $0.hfr }
        let pool = unclipped.count >= 3 ? unclipped : stars.map { $0.hfr }
        return StarReading(stars: stars, hfr: median(pool), background: background, noise: noise)
    }

    private static func measureStar(_ values: [Float], width w: Int, x: Int, y: Int, radius: Int,
                                    background: Float, peak: Float, saturation: Float) -> Star? {
        var cx = Double(x), cy = Double(y)
        let r2 = Double(radius * radius)
        // The centre, weighted by light above the sky, found twice.
        for _ in 0..<2 {
            var sw = 0.0, sx = 0.0, sy = 0.0
            for j in (y - radius)...(y + radius) {
                for i in (x - radius)...(x + radius) {
                    let dx = Double(i) - cx, dy = Double(j) - cy
                    guard dx * dx + dy * dy <= r2 else { continue }
                    let f = Double(max(0, values[j * w + i] - background))
                    sw += f; sx += f * Double(i); sy += f * Double(j)
                }
            }
            guard sw > 0 else { return nil }
            cx = sx / sw
            cy = sy / sw
        }
        // The half-flux radius. Light below the sky isn't clipped to zero, so
        // the sky's noise averages out rather than making stars look larger.
        var flux = 0.0, moment = 0.0
        for j in (y - radius)...(y + radius) {
            for i in (x - radius)...(x + radius) {
                let dx = Double(i) - cx, dy = Double(j) - cy
                let d2 = dx * dx + dy * dy
                guard d2 <= r2 else { continue }
                let f = Double(values[j * w + i] - background)
                flux += f
                moment += f * d2.squareRoot()
            }
        }
        guard flux > 0 else { return nil }
        let hfr = moment / flux
        guard hfr > 0.3, hfr < Double(radius) else { return nil }
        return Star(x: cx, y: cy, hfr: hfr, peak: peak - background, saturated: peak >= saturation)
    }

    /// The sky level (median) and its noise (from the median deviation), from
    /// a sample of the picture.
    static func sky(_ values: [Float], width w: Int, height h: Int) -> (Float, Float) {
        let step = max(1, Int((Double(w * h) / 50_000).squareRoot()))
        var sample: [Float] = []
        sample.reserveCapacity((w / step + 1) * (h / step + 1))
        var y = 0
        while y < h {
            var x = 0
            while x < w { sample.append(values[y * w + x]); x += step }
            y += step
        }
        sample.sort()
        let background = sample[sample.count / 2]
        var deviations = sample.map { abs($0 - background) }
        deviations.sort()
        let noise = max(1.4826 * deviations[deviations.count / 2], 0.0005)
        return (background, noise)
    }

    static func median(_ list: [Double]) -> Double? {
        guard !list.isEmpty else { return nil }
        let sorted = list.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    /// From 8-bit sRGB values to linear light, 0 to 1.
    public static let linearTable: [Float] = (0..<256).map { i in
        let v = Float(i) / 255
        return v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
    }

    /// Linear brightness of 8-bit RGBA pixels (red, green, blue, alpha).
    public static func linearLuma(rgba: [UInt8], width w: Int, height h: Int) -> [Float] {
        var out = [Float](repeating: 0, count: w * h)
        guard rgba.count >= w * h * 4 else { return out }
        let t = linearTable
        for i in 0..<(w * h) {
            out[i] = 0.2126 * t[Int(rgba[4 * i])] + 0.7152 * t[Int(rgba[4 * i + 1])] + 0.0722 * t[Int(rgba[4 * i + 2])]
        }
        return out
    }
}

/// Finding best focus from star sizes measured at several focus positions.
public enum FocusCurve {
    public struct Best: Equatable, Sendable {
        /// The focus position, in focus steps, where stars should be smallest.
        public var position: Double
        /// The smallest star size measured, in pixels.
        public var hfr: Double
        /// True when the smallest stars were at one end of the range, so the
        /// best focus may lie beyond it.
        public var atEdge: Bool
        /// True when the smallest stars were at the shot next to an end, so
        /// only one shot shows them growing again on that side.
        public var nearEdge: Bool = false
    }

    /// Positions for a sweep of `shots` shots `step` focus steps apart,
    /// centred on where focus is now (0).
    public static func sweep(shots: Int, step: Int) -> [Int] {
        guard shots > 0 else { return [] }
        let first = -step * ((shots - 1) / 2)
        return (0..<shots).map { first + $0 * step }
    }

    /// The focus moves from the end of a sweep to `target`, arriving the way
    /// the sweep ran (toward higher positions), so play in the focus drive
    /// leaves the lens where the readings were taken: past the target by
    /// `backlash` steps against the sweep, then `backlash` steps back.
    /// When the target is where the sweep ended, focus is already there and
    /// was reached the same way, so nothing moves.
    public static func returnMoves(from position: Int, to target: Int, backlash: Int) -> [Int] {
        guard target != position else { return [] }
        let slack = max(0, backlash)
        return [target - slack - position, slack].filter { $0 != 0 }
    }

    /// The best position from (position, star size) points: the bottom of a
    /// curve through the smallest reading and its neighbours.
    public static func best(_ points: [(position: Int, hfr: Double)]) -> Best? {
        let usable = points.filter { $0.hfr.isFinite && $0.hfr > 0 }
        guard !usable.isEmpty else { return nil }
        // One reading per position: the average.
        var byPosition: [Int: [Double]] = [:]
        for p in usable { byPosition[p.position, default: []].append(p.hfr) }
        let sorted = byPosition.keys.sorted().map { (position: $0, hfr: byPosition[$0]!.reduce(0, +) / Double(byPosition[$0]!.count)) }
        guard let low = sorted.indices.min(by: { sorted[$0].hfr < sorted[$1].hfr }) else { return nil }
        let atEdge = sorted.count >= 3 && (low == 0 || low == sorted.count - 1)
        let lowest = sorted[low]
        guard sorted.count >= 3, !atEdge else {
            return Best(position: Double(lowest.position), hfr: lowest.hfr, atEdge: atEdge)
        }
        let nearEdge = sorted.count >= 5 && (low == 1 || low == sorted.count - 2)
        // A parabola through up to two points either side.
        let window = sorted[max(0, low - 2)...min(sorted.count - 1, low + 2)]
        let x0 = Double(lowest.position)
        var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0, s4 = 0.0, t0 = 0.0, t1 = 0.0, t2 = 0.0
        for p in window {
            let x = Double(p.position) - x0, y = p.hfr
            s0 += 1; s1 += x; s2 += x * x; s3 += x * x * x; s4 += x * x * x * x
            t0 += y; t1 += x * y; t2 += x * x * y
        }
        // Solve [s4 s3 s2; s3 s2 s1; s2 s1 s0] [a b c] = [t2 t1 t0].
        let det = s4 * (s2 * s0 - s1 * s1) - s3 * (s3 * s0 - s1 * s2) + s2 * (s3 * s1 - s2 * s2)
        guard abs(det) > 1e-12 else { return Best(position: x0, hfr: lowest.hfr, atEdge: false, nearEdge: nearEdge) }
        let a = (t2 * (s2 * s0 - s1 * s1) - s3 * (t1 * s0 - s1 * t0) + s2 * (t1 * s1 - s2 * t0)) / det
        let b = (s4 * (t1 * s0 - s1 * t0) - t2 * (s3 * s0 - s1 * s2) + s2 * (s3 * t0 - t1 * s2)) / det
        guard a > 0 else { return Best(position: x0, hfr: lowest.hfr, atEdge: false, nearEdge: nearEdge) }
        let lo = Double(sorted[low - 1].position) - x0, hi = Double(sorted[low + 1].position) - x0
        let vertex = min(hi, max(lo, -b / (2 * a)))
        return Best(position: x0 + vertex, hfr: lowest.hfr, atEdge: false, nearEdge: nearEdge)
    }
}
