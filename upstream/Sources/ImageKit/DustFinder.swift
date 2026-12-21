import Foundation

/// One dust shadow, in full-size pixels from the top left of the photo.
public struct DustSpot: Codable, Sendable, Equatable, Hashable {
    public var x: Int
    public var y: Int
    /// About how far the shadow reaches from its centre.
    public var radius: Int
    /// How much darker the middle of the spot is than the sky or wall around
    /// it, in percent.
    public var depth: Double

    public init(x: Int, y: Int, radius: Int, depth: Double) {
        self.x = x; self.y = y; self.radius = radius; self.depth = depth
    }

    public var grade: DustGrade { DustGrade(depth: depth) }
}

/// How easily a dust spot shows in a photo.
public enum DustGrade: Int, Sendable, CaseIterable, Comparable {
    /// Below 15 % of the light: shows only in smooth sky at small apertures.
    case faint
    /// 15 to 25 %: shows in sky from about f/11.
    case noticeable
    /// 25 % and more: shows in sky even at middle apertures.
    case dark

    /// Limits from 0.9.8, for depths as a share of the light, measured at
    /// f/16 to f/22. Spots of 7 to 16 % at f/22 on a K-1 didn't show at f/8.
    public init(depth: Double) {
        if depth >= 25 {
            self = .dark
        } else if depth >= 15 {
            self = .noticeable
        } else {
            self = .faint
        }
    }

    public var title: String {
        switch self {
        case .faint: return "Faint"
        case .noticeable: return "Noticeable"
        case .dark: return "Dark"
        }
    }

    public static func < (a: DustGrade, b: DustGrade) -> Bool { a.rawValue < b.rawValue }
}

/// A rule of thumb for whether the sensor is worth cleaning.
public enum DustVerdict: Sendable, Equatable {
    /// Nothing that would show in a normal photo.
    case clean
    /// One to three noticeable spots and no dark ones.
    case light
    /// A dark spot, or four or more noticeable ones.
    case cleanSoon

    public init(_ spots: [DustSpot]) {
        var noticeable = 0, dark = 0
        for spot in spots {
            switch spot.grade {
            case .dark: dark += 1
            case .noticeable: noticeable += 1
            case .faint: break
            }
        }
        if dark > 0 || noticeable >= 4 {
            self = .cleanSoon
        } else if noticeable > 0 {
            self = .light
        } else {
            self = .clean
        }
    }
}

/// What a photo of a plain sky or wall shows.
public struct DustScan: Sendable, Equatable {
    public var width: Int
    public var height: Int
    /// Darkest first.
    public var spots: [DustSpot]
    /// How much darker a spot had to be to count, in percent.
    public var threshold: Double
    /// Mean brightness of the photo in linear light, 0 to 255.
    public var brightness: Double
    /// How uneven the photo is once the shading is taken out, in percent.
    /// A plain sky or wall gives well under 1.
    public var texture: Double
    /// Dark areas too big to be dust, such as a cloud, a shadow or an edge.
    public var largeAreas: Int
    /// True when the search stopped at `DustFinder.maximumCount`.
    public var truncated: Bool
    /// The photo with the shading taken out and the contrast raised a lot,
    /// so dust stands out. Grey levels, `enhancedWidth` × `enhancedHeight`.
    public var enhanced: [UInt8]
    public var enhancedWidth: Int
    public var enhancedHeight: Int

    /// In linear light: 8 is about 50 and 233 about 245 in 8-bit sRGB values,
    /// the limits builds before 0.9.7 used on encoded values.
    public var looksTooDark: Bool { brightness < 8 }
    public var looksClipped: Bool { brightness > 233 }
    /// The photo isn't plain enough for a fair count.
    public var looksBusy: Bool { texture > 2 || largeAreas > 0 }
    /// Whether the result is fair enough to keep in the history.
    public var usable: Bool { !looksTooDark && !looksClipped && !looksBusy }
}

/// Finds dust shadows in a photo of a plain bright sky or wall taken at a
/// small aperture (f/16 to f/22). Dust on the sensor's filter casts a soft
/// shadow a few percent darker than its surroundings. The finder works on a
/// smaller copy (dust shadows are many pixels across, so nothing is lost),
/// takes out the lens's falloff and any gradient in the sky, then looks for
/// small patches darker than the area around them.
public enum DustFinder {
    public static let maximumCount = 500
    /// The longer edge of the working copy, in pixels.
    public static let workingSize = 1600
    /// Spot depths are a share of the light from 0.9.7. Builds before it
    /// measured them on 8-bit sRGB values, where a spot that blocks 10 % of
    /// the light near white reads only about 4 to 5 % darker.
    public static let depthScale = "light"

    /// 8-bit sRGB value to linear light, 0 to 1.
    static let linearTable: [Float] = (0..<256).map { (i: Int) -> Float in
        let v = Float(i) / 255
        return v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
    }

    public enum Sensitivity: Int, CaseIterable, Sendable {
        case low, medium, high

        public var title: String {
            switch self {
            case .low: return "Low"
            case .medium: return "Medium"
            case .high: return "High"
            }
        }

        /// The least a spot must be darker, in percent of the light, and how
        /// many noise spreads it must reach. Doubled in 0.9.8, when depths
        /// became a share of the light, to count the same spots as before.
        var minimumDepth: Double { [8, 5, 3][rawValue] }
        var spreads: Double { [6, 5, 4][rawValue] }
    }

    /// `rgba` is 8-bit sRGB RGBA, row by row. It is turned back into linear
    /// light before measuring, so a spot's depth is the share of light it
    /// blocks.
    public static func scan(rgba: [UInt8], width: Int, height: Int, sensitivity: Sensitivity = .medium) -> DustScan {
        let factor = binFactor(width: width, height: height)
        let bw = width / factor, bh = height / factor
        guard width >= 16, height >= 16, bw >= 16, bh >= 16, rgba.count >= width * height * 4 else {
            return empty(width: width, height: height)
        }
        var binned = [Float](repeating: 0, count: bw * bh)
        // Linear luma on the 0 to 255 scale the search expects.
        let scale = 255 / Float(factor * factor)
        let lin = linearTable
        rgba.withUnsafeBufferPointer { p in
            lin.withUnsafeBufferPointer { t in
                for by in 0..<bh {
                    for bx in 0..<bw {
                        var sum: Float = 0
                        for y in (by * factor)..<(by * factor + factor) {
                            var i = (y * width + bx * factor) * 4
                            for _ in 0..<factor {
                                sum += 0.2126 * t[Int(p[i])] + 0.7152 * t[Int(p[i + 1])] + 0.0722 * t[Int(p[i + 2])]
                                i += 4
                            }
                        }
                        binned[by * bw + bx] = sum * scale
                    }
                }
            }
        }
        return scan(binned: binned, binnedWidth: bw, binnedHeight: bh, factor: factor,
                    width: width, height: height, sensitivity: sensitivity)
    }

    /// `values` is the brightness of each pixel, row by row, already in
    /// linear light (proportional to the light, 0 to 255).
    public static func scan(values: [UInt8], width: Int, height: Int, sensitivity: Sensitivity = .medium) -> DustScan {
        let factor = binFactor(width: width, height: height)
        let bw = width / factor, bh = height / factor
        guard width >= 16, height >= 16, bw >= 16, bh >= 16, values.count >= width * height else {
            return empty(width: width, height: height)
        }
        var binned = [Float](repeating: 0, count: bw * bh)
        let scale = 1 / Float(factor * factor)
        values.withUnsafeBufferPointer { p in
            for by in 0..<bh {
                for bx in 0..<bw {
                    var sum = 0
                    for y in (by * factor)..<(by * factor + factor) {
                        let start = y * width + bx * factor
                        for i in start..<(start + factor) { sum += Int(p[i]) }
                    }
                    binned[by * bw + bx] = Float(sum) * scale
                }
            }
        }
        return scan(binned: binned, binnedWidth: bw, binnedHeight: bh, factor: factor,
                    width: width, height: height, sensitivity: sensitivity)
    }

    static func binFactor(width: Int, height: Int) -> Int {
        let longer = max(width, height)
        return max(1, (longer + workingSize - 1) / workingSize)
    }

    private static func empty(width: Int, height: Int) -> DustScan {
        DustScan(width: width, height: height, spots: [], threshold: 0, brightness: 0, texture: 0,
                 largeAreas: 0, truncated: false, enhanced: [], enhancedWidth: 0, enhancedHeight: 0)
    }

    // MARK: The search

    static func scan(binned b: [Float], binnedWidth w: Int, binnedHeight h: Int, factor: Int,
                     width: Int, height: Int, sensitivity: Sensitivity) -> DustScan {
        let n = w * h
        var total = 0.0
        for value in b { total += Double(value) }
        let brightness = total / Double(n)

        // 1. Take out the lens falloff and any gradient with a smooth surface.
        let shade = shading(b, width: w, height: h)
        var flat = [Float](repeating: 1, count: n)
        for i in 0..<n { flat[i] = b[i] / max(shade[i], 0.5) }

        // 2. The local background: a wide blur, done twice, the second time
        // with the darker patches filled in so dust doesn't pull it down.
        let radius = max(2, min(w, h) / 24)
        let first = blur(flat, width: w, height: h, radius: radius)
        let fillBelow = Float(1 - sensitivity.minimumDepth / 200)
        var filled = flat
        for i in 0..<n where flat[i] < first[i] * fillBelow { filled[i] = first[i] }
        let background = blur(filled, width: w, height: h, radius: radius)

        var depth = [Float](repeating: 0, count: n)
        for i in 0..<n { depth[i] = 1 - flat[i] / max(background[i], 1e-3) }

        // 3. The noise, from a sample of the middle of the frame.
        let marginX = max(2, w / 50), marginY = max(2, h / 50)
        var sample: [Float] = []
        let step = max(1, Int((Double(n) / 200_000).squareRoot().rounded(.up)))
        var sy = marginY
        while sy < h - marginY {
            var sx = marginX
            while sx < w - marginX {
                sample.append(abs(depth[sy * w + sx]))
                sx += step
            }
            sy += step
        }
        // The spread, leaving out the top 1 % so dust doesn't count as noise.
        sample.sort()
        let kept = sample.prefix(max(1, sample.count * 99 / 100))
        var squares = 0.0
        for value in kept { squares += Double(value) * Double(value) }
        let spread = sample.isEmpty ? 0 : (squares / Double(kept.count)).squareRoot()
        let threshold = max(sensitivity.minimumDepth / 100, sensitivity.spreads * spread)
        let grow = Float(threshold * 0.6)

        // 4. Patches of darker pixels, away from the edges.
        var seen = [Bool](repeating: false, count: n)
        var spots: [DustSpot] = []
        var largeAreas = 0
        let largest = max(60, n / 300)
        var stack: [Int] = []
        var truncated = false
        search: for y in marginY..<(h - marginY) {
            for x in marginX..<(w - marginX) {
                let start = y * w + x
                if seen[start] || depth[start] < grow { continue }
                seen[start] = true
                stack.removeAll(keepingCapacity: true)
                stack.append(start)
                var area = 0
                var weight = 0.0, sumX = 0.0, sumY = 0.0
                var deepest: Float = 0
                while let i = stack.popLast() {
                    let px = i % w, py = i / w
                    let d = depth[i]
                    area += 1
                    weight += Double(d); sumX += Double(d) * Double(px); sumY += Double(d) * Double(py)
                    deepest = max(deepest, d)
                    for (nx, ny) in [(px - 1, py), (px + 1, py), (px, py - 1), (px, py + 1)] {
                        if nx < marginX || ny < marginY || nx >= w - marginX || ny >= h - marginY { continue }
                        let j = ny * w + nx
                        if !seen[j] && depth[j] >= grow {
                            seen[j] = true
                            stack.append(j)
                        }
                    }
                }
                if area > largest {
                    largeAreas += 1
                    continue
                }
                guard area >= 3, Double(deepest) >= threshold, weight > 0 else { continue }
                let cx = (sumX / weight + 0.5) * Double(factor)
                let cy = (sumY / weight + 0.5) * Double(factor)
                let r = max(1, Int(((Double(area) / Double.pi).squareRoot() * Double(factor)).rounded()))
                let percent = (Double(deepest) * 1000).rounded() / 10
                spots.append(DustSpot(x: Int(cx), y: Int(cy), radius: r, depth: percent))
                if spots.count >= maximumCount * 4 { truncated = true; break search }
            }
        }
        spots.sort { $0.depth > $1.depth }
        if spots.count > maximumCount {
            spots = Array(spots.prefix(maximumCount))
            truncated = true
        }

        // 5. A picture with the contrast raised: 0 % darker is light grey,
        // 16 % less light is near black (about 8 % darker in sRGB values,
        // as before 0.9.7).
        var enhanced = [UInt8](repeating: 0, count: n)
        for i in 0..<n {
            let v = 200 - depth[i] * 1000
            enhanced[i] = UInt8(max(0, min(255, v)))
        }

        return DustScan(width: width, height: height, spots: spots, threshold: (threshold * 1000).rounded() / 10,
                        brightness: brightness, texture: (spread * 1000).rounded() / 10,
                        largeAreas: largeAreas, truncated: truncated,
                        enhanced: enhanced, enhancedWidth: w, enhancedHeight: h)
    }

    // MARK: Comparing

    /// How far apart, in full-size pixels, two spots can be and still count
    /// as the same dust.
    public static func tolerance(width: Int, height: Int) -> Int {
        max(6, max(width, height) / 200)
    }

    /// Compares two checks of the same sensor. Spots closer than `tolerance`,
    /// or than the bigger spot's radius, count as the same dust.
    public static func compare(_ now: [DustSpot], with before: [DustSpot], tolerance: Int)
        -> (new: [DustSpot], still: [DustSpot], gone: [DustSpot]) {
        func same(_ a: DustSpot, _ b: DustSpot) -> Bool {
            let limit = Double(max(tolerance, max(a.radius, b.radius)))
            let dx = Double(a.x - b.x), dy = Double(a.y - b.y)
            return dx * dx + dy * dy <= limit * limit
        }
        var new: [DustSpot] = [], still: [DustSpot] = []
        for spot in now {
            if before.contains(where: { same(spot, $0) }) { still.append(spot) } else { new.append(spot) }
        }
        let gone = before.filter { old in !now.contains(where: { same($0, old) }) }
        return (new, still, gone)
    }

    // MARK: Helpers

    /// A smooth surface through the frame: terms up to the fourth power,
    /// which follows lens falloff and a sky that gets lighter to one side.
    static func shading(_ b: [Float], width w: Int, height h: Int) -> [Float] {
        let terms = 9
        func basis(_ x: Double, _ y: Double) -> [Double] {
            let x2 = x * x, y2 = y * y
            return [1, x, y, x2, x * y, y2, x2 * x2, x2 * y2, y2 * y2]
        }
        func coordinate(_ i: Int, _ size: Int) -> Double { size > 1 ? Double(i) / Double(size - 1) * 2 - 1 : 0 }

        var a = [Double](repeating: 0, count: terms * terms)
        var rhs = [Double](repeating: 0, count: terms)
        let step = max(1, Int((Double(w * h) / 40_000).squareRoot().rounded(.up)))
        var y = 0
        while y < h {
            var x = 0
            while x < w {
                let v = Double(b[y * w + x])
                let f = basis(coordinate(x, w), coordinate(y, h))
                for r in 0..<terms {
                    rhs[r] += f[r] * v
                    for c in 0..<terms { a[r * terms + c] += f[r] * f[c] }
                }
                x += step
            }
            y += step
        }
        var mean = 0.0
        for v in b { mean += Double(v) }
        mean /= Double(max(1, b.count))
        guard let k = solve(a, rhs, size: terms) else {
            return [Float](repeating: Float(mean), count: w * h)
        }
        var out = [Float](repeating: 0, count: w * h)
        for yy in 0..<h {
            let cy = coordinate(yy, h)
            let cy2 = cy * cy
            // The terms that depend only on y, then x is added in.
            let base = k[0] + k[2] * cy + k[5] * cy2 + k[8] * cy2 * cy2
            for xx in 0..<w {
                let cx = coordinate(xx, w)
                let cx2 = cx * cx
                let v = base + k[1] * cx + k[3] * cx2 + k[4] * cx * cy + k[6] * cx2 * cx2 + k[7] * cx2 * cy2
                out[yy * w + xx] = Float(v)
            }
        }
        return out
    }

    /// Solves a square system by elimination, or nil when it has no single answer.
    static func solve(_ matrix: [Double], _ vector: [Double], size: Int) -> [Double]? {
        var m = matrix
        var v = vector
        for col in 0..<size {
            var pivot = col
            for row in (col + 1)..<size where abs(m[row * size + col]) > abs(m[pivot * size + col]) { pivot = row }
            if abs(m[pivot * size + col]) < 1e-12 { return nil }
            if pivot != col {
                for c in 0..<size { m.swapAt(col * size + c, pivot * size + c) }
                v.swapAt(col, pivot)
            }
            let p = m[col * size + col]
            for row in 0..<size where row != col {
                let f = m[row * size + col] / p
                if f == 0 { continue }
                for c in col..<size { m[row * size + c] -= f * m[col * size + c] }
                v[row] -= f * v[col]
            }
        }
        var out = [Double](repeating: 0, count: size)
        for i in 0..<size { out[i] = v[i] / m[i * size + i] }
        return out
    }

    /// A box blur run twice, which is close to a Gaussian. Near the edges it
    /// averages only the pixels that exist.
    static func blur(_ source: [Float], width w: Int, height h: Int, radius: Int) -> [Float] {
        var out = boxBlur(source, width: w, height: h, radius: radius)
        out = boxBlur(out, width: w, height: h, radius: radius)
        return out
    }

    static func boxBlur(_ source: [Float], width w: Int, height h: Int, radius r: Int) -> [Float] {
        var across = [Float](repeating: 0, count: w * h)
        var prefix = [Double](repeating: 0, count: max(w, h) + 1)
        for y in 0..<h {
            let row = y * w
            for x in 0..<w { prefix[x + 1] = prefix[x] + Double(source[row + x]) }
            for x in 0..<w {
                let lo = max(0, x - r), hi = min(w - 1, x + r)
                across[row + x] = Float((prefix[hi + 1] - prefix[lo]) / Double(hi - lo + 1))
            }
        }
        var out = [Float](repeating: 0, count: w * h)
        for x in 0..<w {
            for y in 0..<h { prefix[y + 1] = prefix[y] + Double(across[y * w + x]) }
            for y in 0..<h {
                let lo = max(0, y - r), hi = min(h - 1, y + r)
                out[y * w + x] = Float((prefix[hi + 1] - prefix[lo]) / Double(hi - lo + 1))
            }
        }
        return out
    }
}
