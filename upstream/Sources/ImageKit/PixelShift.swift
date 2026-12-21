import Foundation

/// One frame of raw sensor values, the visible area only, top row first.
public struct BayerFrame: Sendable {
    public var width: Int
    public var height: Int
    public var values: [UInt16]

    public init(width: Int, height: Int, values: [UInt16]) {
        self.width = width
        self.height = height
        self.values = values
    }
}

/// The colour filter layout: the colour (0 red, 1 green, 2 blue) of each of
/// the four pixels in a 2 × 2 cell, in the order top left, top right, bottom
/// left, bottom right.
public struct BayerPattern: Equatable, Sendable {
    public var cells: [Int]

    public init(_ cells: [Int]) { self.cells = cells }

    public static let rggb = BayerPattern([0, 1, 1, 2])
    public static let bggr = BayerPattern([2, 1, 1, 0])
    public static let grbg = BayerPattern([1, 0, 2, 1])
    public static let gbrg = BayerPattern([1, 2, 0, 1])

    @inline(__always) public func color(x: Int, y: Int) -> Int { cells[(y & 1) * 2 + (x & 1)] }

    /// True for a usable Bayer layout: one red, one blue and two greens.
    public var isBayer: Bool { cells.count == 4 && cells.sorted() == [0, 1, 1, 2] }
}

/// Where a frame sees a point of the scene, relative to the first frame: the
/// point the first frame sees at pixel (x, y) is at (x + dx, y + dy).
public struct ShiftOffset: Equatable, Hashable, Sendable, CustomStringConvertible {
    public var dx: Int
    public var dy: Int
    public init(_ dx: Int, _ dy: Int) { self.dx = dx; self.dy = dy }
    public var description: String { "(\(dx),\(dy))" }
}

/// How strongly to look for movement between the four frames.
public enum MotionCorrection: String, CaseIterable, Sendable, Codable {
    case off, low, normal, high

    /// How many times the expected noise two green samples may differ by
    /// before the place counts as moving.
    var threshold: Float? {
        switch self {
        case .off: return nil
        case .low: return 7
        case .normal: return 5
        case .high: return 3.5
        }
    }
}

/// A merged Pixel Shift picture in the camera's own colours, before white
/// balance: red, green and blue for every pixel, 0 to 65535 from black to
/// the sensor's white.
public struct PixelShiftResult: Sendable {
    public var width: Int
    public var height: Int
    /// Red, green, blue for each pixel, top row first.
    public var rgb: [UInt16]
    /// How much of each pixel came from the first frame alone because of
    /// movement, 0 to 255.
    public var motion: [UInt8]
    public var offsets: [ShiftOffset]
    /// The share of the picture that was filled from one frame.
    public var motionShare: Double

    public init(width: Int, height: Int, rgb: [UInt16], motion: [UInt8], offsets: [ShiftOffset], motionShare: Double) {
        self.width = width
        self.height = height
        self.rgb = rgb
        self.motion = motion
        self.offsets = offsets
        self.motionShare = motionShare
    }
}

/// Pixel Shift merging. The camera takes four frames, moving the sensor one
/// pixel between them, so every point of the scene is seen once through a
/// red filter, once through a blue one and twice through green ones. Putting
/// those together gives full colour at every pixel with no demosaicing.
/// Where something moved between the frames, the two green samples disagree
/// by more than noise; those places are filled from the first frame alone.
public enum PixelShift {
    /// Every set of frame offsets (one pixel or less, the first frame fixed)
    /// that gives each point red, blue and two greens.
    public static func candidates(pattern: BayerPattern) -> [[ShiftOffset]] {
        guard pattern.isBayer else { return [] }
        var steps: [ShiftOffset] = []
        for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 { steps.append(ShiftOffset(dx, dy)) } }
        var out: [[ShiftOffset]] = []
        for a in steps {
            for b in steps {
                for c in steps {
                    let set = [ShiftOffset(0, 0), a, b, c]
                    if roles(pattern: pattern, offsets: set) != nil { out.append(set) }
                }
            }
        }
        return out
    }

    /// For each of the four kinds of position in a 2 × 2 cell, which frame
    /// gives red, blue and the two greens. Nil when the offsets don't give
    /// every position all three colours.
    static func roles(pattern: BayerPattern, offsets: [ShiftOffset]) -> [(red: Int, green1: Int, green2: Int, blue: Int)]? {
        guard offsets.count == 4 else { return nil }
        var out: [(red: Int, green1: Int, green2: Int, blue: Int)] = []
        for py in 0..<2 {
            for px in 0..<2 {
                var red = -1, blue = -1
                var greens: [Int] = []
                for (k, d) in offsets.enumerated() {
                    switch pattern.color(x: px + d.dx + 2, y: py + d.dy + 2) {
                    case 0: if red < 0 { red = k } else { return nil }
                    case 2: if blue < 0 { blue = k } else { return nil }
                    default: greens.append(k)
                    }
                }
                guard red >= 0, blue >= 0, greens.count == 2 else { return nil }
                out.append((red, greens[0], greens[1], blue))
            }
        }
        return out
    }

    /// Finds how the frames were shifted by trying every possibility on part
    /// of the picture and keeping the one that gives the cleanest result: the
    /// two greens agree and no colour shows a one-pixel zigzag.
    /// Returns nil when the picture is too small or too flat to tell.
    public static func detectOffsets(_ frames: [BayerFrame], pattern: BayerPattern) -> [ShiftOffset]? {
        guard frames.count == 4, let first = frames.first,
              frames.allSatisfy({ $0.width == first.width && $0.height == first.height && $0.values.count >= $0.width * $0.height }),
              first.width >= 16, first.height >= 16 else { return nil }
        let w = first.width, h = first.height
        // A central area, at most 384 pixels square.
        let side = min(384, w - 8, h - 8)
        let x0 = ((w - side) / 2) & ~1, y0 = ((h - side) / 2) & ~1
        var best: (score: Double, offsets: [ShiftOffset])?
        var second = Double.infinity
        for set in candidates(pattern: pattern) {
            guard let roles = roles(pattern: pattern, offsets: set) else { continue }
            let s = score(frames, pattern: pattern, offsets: set, roles: roles, x0: x0, y0: y0, side: side)
            if let b = best, s >= b.score {
                second = min(second, s)
            } else {
                if let b = best { second = min(second, b.score) }
                best = (s, set)
            }
        }
        guard let best, best.score > 0, second.isFinite else { return nil }
        // Too close to call: a flat or featureless area.
        guard second > best.score * 1.02 else { return nil }
        return best.offsets
    }

    private static func score(_ frames: [BayerFrame], pattern: BayerPattern, offsets: [ShiftOffset],
                              roles: [(red: Int, green1: Int, green2: Int, blue: Int)],
                              x0: Int, y0: Int, side: Int) -> Double {
        let w = frames[0].width
        func value(_ k: Int, _ x: Int, _ y: Int) -> Float {
            Float(frames[k].values[(y + offsets[k].dy) * w + x + offsets[k].dx])
        }
        // The merged area, one pixel larger on each side, as three planes.
        let n = side + 2
        var planes = [[Float]](repeating: [Float](repeating: 0, count: n * n), count: 3)
        var disagreement = 0.0
        for j in 0..<n {
            let y = y0 - 1 + j
            for i in 0..<n {
                let x = x0 - 1 + i
                let r = roles[(y & 1) * 2 + (x & 1)]
                let g1 = value(r.green1, x, y), g2 = value(r.green2, x, y)
                planes[0][j * n + i] = value(r.red, x, y)
                planes[1][j * n + i] = (g1 + g2) * 0.5
                planes[2][j * n + i] = value(r.blue, x, y)
                if i > 0, j > 0, i < n - 1, j < n - 1 { disagreement += Double(abs(g1 - g2)) }
            }
        }
        var roughness = 0.0
        for c in 0..<3 {
            let p = planes[c]
            for j in 1..<(n - 1) {
                for i in 1..<(n - 1) {
                    let v = p[j * n + i]
                    roughness += Double(abs(v - (p[j * n + i - 1] + p[j * n + i + 1]) * 0.5))
                    roughness += Double(abs(v - (p[(j - 1) * n + i] + p[(j + 1) * n + i]) * 0.5))
                }
            }
        }
        return (disagreement + roughness) / Double(side * side)
    }

    /// Merges four frames. `black` is the black level for each position of
    /// the 2 × 2 cell and `white` the sensor's white level, in raw values.
    public static func merge(_ frames: [BayerFrame], pattern: BayerPattern, offsets: [ShiftOffset],
                             black: [Float], white: Float, motion: MotionCorrection) -> PixelShiftResult? {
        guard frames.count == 4, let first = frames.first, black.count == 4,
              frames.allSatisfy({ $0.width == first.width && $0.height == first.height && $0.values.count >= $0.width * $0.height }),
              first.width >= 4, first.height >= 4,
              let roles = roles(pattern: pattern, offsets: offsets) else { return nil }
        let w = first.width, h = first.height
        let scale = black.map { 65535 / max(1, white - $0) }
        let cellOf: (Int, Int) -> Int = { x, y in (y & 1) * 2 + (x & 1) }

        // 1. Noise: how much two green samples differ at each brightness
        //    where nothing moved, from a sample of the picture.
        let noise = motion.threshold == nil ? nil : estimateNoise(frames, offsets: offsets, roles: roles,
                                                                  black: black, scale: scale)

        // 2. Merge, and mark where the greens disagree too much.
        var rgb = [UInt16](repeating: 0, count: w * h * 3)
        var raw = [UInt8](repeating: 0, count: motion.threshold == nil ? 0 : w * h)
        let threshold = motion.threshold ?? 0
        rgb.withUnsafeMutableBufferPointer { outBuffer in
            raw.withUnsafeMutableBufferPointer { flagBuffer in
                let out = outBuffer, flags = flagBuffer
                let f = frames.map { $0.values }
                let rows = h
                let bands = max(1, min(64, rows / 32))
                DispatchQueue.concurrentPerform(iterations: bands) { band in
                    let start = rows * band / bands, end = rows * (band + 1) / bands
                    for y in start..<end {
                        for x in 0..<w {
                            let r = roles[(y & 1) * 2 + (x & 1)]
                            @inline(__always) func sample(_ k: Int) -> Float {
                                let sx = min(w - 1, max(0, x + offsets[k].dx))
                                let sy = min(h - 1, max(0, y + offsets[k].dy))
                                let c = cellOf(sx, sy)
                                return max(0, (Float(f[k][sy * w + sx]) - black[c]) * scale[c])
                            }
                            let red = sample(r.red), blue = sample(r.blue)
                            let g1 = sample(r.green1), g2 = sample(r.green2)
                            let o = (y * w + x) * 3
                            out[o] = UInt16(min(65535, red + 0.5))
                            out[o + 1] = UInt16(min(65535, (g1 + g2) * 0.5 + 0.5))
                            out[o + 2] = UInt16(min(65535, blue + 0.5))
                            // The outermost pixels borrow clamped samples, so they aren't judged.
                            if let noise, flags.count > 0, x > 0, y > 0, x < w - 1, y < h - 1 {
                                let level = (g1 + g2) * 0.5 / 65535
                                let sigma = (noise.a * level + noise.b).squareRoot() * 65535
                                if abs(g1 - g2) > threshold * sigma { flags[y * w + x] = 1 }
                            }
                        }
                    }
                }
            }
        }

        // 3. Clean the marks and fill the moving places from the first frame.
        var weights = [UInt8](repeating: 0, count: motion.threshold == nil ? 0 : w * h)
        var share = 0.0
        if motion.threshold != nil {
            weights = motionWeights(raw, width: w, height: h)
            var moving = 0
            for v in weights where v > 0 { moving += 1 }
            share = Double(moving) / Double(w * h)
            if moving > 0 {
                let f0 = frames[0].values
                rgb.withUnsafeMutableBufferPointer { outBuffer in
                    weights.withUnsafeBufferPointer { wt in
                        let out = outBuffer
                        let bands = max(1, min(64, h / 32))
                        DispatchQueue.concurrentPerform(iterations: bands) { band in
                            let start = h * band / bands, end = h * (band + 1) / bands
                            for y in start..<end {
                                for x in 0..<w where wt[y * w + x] > 0 {
                                    let single = demosaic(f0, width: w, height: h, x: x, y: y, pattern: pattern,
                                                          black: black, scale: scale)
                                    let t = Float(wt[y * w + x]) / 255
                                    let o = (y * w + x) * 3
                                    for c in 0..<3 {
                                        let v = Float(out[o + c]) * (1 - t) + single[c] * t
                                        out[o + c] = UInt16(min(65535, max(0, v + 0.5)))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return PixelShiftResult(width: w, height: h, rgb: rgb, motion: weights, offsets: offsets, motionShare: share)
    }

    /// Noise as variance = a × level + b, with level 0 to 1, from how much the
    /// two green samples differ at each brightness. Medians keep moving
    /// places from counting.
    static func estimateNoise(_ frames: [BayerFrame], offsets: [ShiftOffset],
                              roles: [(red: Int, green1: Int, green2: Int, blue: Int)],
                              black: [Float], scale: [Float]) -> (a: Float, b: Float) {
        let w = frames[0].width, h = frames[0].height
        let bins = 32
        var diffs = [[Float]](repeating: [], count: bins)
        let step = max(1, Int((Double(w * h) / 400_000).squareRoot()))
        var y = 1
        while y < h - 1 {
            var x = 1 + (y / step) % 2
            while x < w - 1 {
                let r = roles[(y & 1) * 2 + (x & 1)]
                func sample(_ k: Int) -> Float {
                    let sx = min(w - 1, max(0, x + offsets[k].dx)), sy = min(h - 1, max(0, y + offsets[k].dy))
                    let c = (sy & 1) * 2 + (sx & 1)
                    return max(0, (Float(frames[k].values[sy * w + sx]) - black[c]) * scale[c]) / 65535
                }
                let g1 = sample(r.green1), g2 = sample(r.green2)
                let level = (g1 + g2) * 0.5
                if level < 0.97 {
                    let bin = min(bins - 1, Int(level * Float(bins)))
                    diffs[bin].append(abs(g1 - g2))
                }
                x += step
            }
            y += step
        }
        // The median of |g1 - g2| is 0.954 σ for two samples each with noise σ.
        var points: [(x: Float, y: Float, n: Float)] = []
        for (i, list) in diffs.enumerated() where list.count >= 30 {
            let sorted = list.sorted()
            let sigma = sorted[sorted.count / 2] / 0.954
            points.append(((Float(i) + 0.5) / Float(bins), sigma * sigma, Float(list.count)))
        }
        let floor: Float = 1e-10
        guard points.count >= 2 else {
            let v = points.first?.y ?? 1e-6
            return (0, max(floor, v))
        }
        // Weighted least squares for variance = a × level + b.
        var sw: Float = 0, sx: Float = 0, sy: Float = 0, sxx: Float = 0, sxy: Float = 0
        for p in points {
            sw += p.n; sx += p.n * p.x; sy += p.n * p.y; sxx += p.n * p.x * p.x; sxy += p.n * p.x * p.y
        }
        let d = sw * sxx - sx * sx
        var a: Float = 0, b = sy / sw
        if abs(d) > 1e-12 {
            a = (sw * sxy - sx * sy) / d
            b = (sy - a * sx) / sw
        }
        if a < 0 { a = 0; b = sy / sw }
        let smallest = points.map { $0.y }.min() ?? floor
        return (a, max(b, smallest * 0.25, floor))
    }

    /// Turns single marked pixels into areas: a mark counts only with
    /// another one next to it, areas grow by two pixels, and their edges are
    /// softened so the fill blends in.
    static func motionWeights(_ marks: [UInt8], width w: Int, height h: Int) -> [UInt8] {
        guard marks.count == w * h else { return [] }
        // Keep marks with at least one marked neighbour.
        var kept = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w where marks[y * w + x] != 0 {
                var neighbours = 0
                for j in max(0, y - 1)...min(h - 1, y + 1) {
                    for i in max(0, x - 1)...min(w - 1, x + 1) where (i != x || j != y) && marks[j * w + i] != 0 {
                        neighbours += 1
                    }
                }
                if neighbours >= 1 { kept[y * w + x] = 1 }
            }
        }
        // Grow by two pixels (a 5 × 5 square).
        let grown = grow(kept, width: w, height: h, by: 2)
        // Soften: the share of marked pixels in a 5 × 5 square, but full
        // strength wherever a pixel itself was marked.
        let near = grow(grown, width: w, height: h, by: 2)
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w where near[y * w + x] != 0 {
                if grown[y * w + x] != 0 { out[y * w + x] = 255; continue }
                var count = 0, total = 0
                for j in max(0, y - 2)...min(h - 1, y + 2) {
                    for i in max(0, x - 2)...min(w - 1, x + 2) {
                        total += 1
                        if grown[j * w + i] != 0 { count += 1 }
                    }
                }
                if count > 0 { out[y * w + x] = UInt8(min(254, 255 * count / total)) }
            }
        }
        return out
    }

    /// Marks every pixel within `r` pixels (a square) of a marked one.
    static func grow(_ marks: [UInt8], width w: Int, height h: Int, by r: Int) -> [UInt8] {
        var rows = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            var last = -1_000_000
            for x in 0..<w {
                if marks[y * w + x] != 0 { last = x }
                if x - last <= r { rows[y * w + x] = 1 }
            }
            last = 1_000_000
            for x in stride(from: w - 1, through: 0, by: -1) {
                if marks[y * w + x] != 0 { last = x }
                if last - x <= r { rows[y * w + x] = 1 }
            }
        }
        var out = [UInt8](repeating: 0, count: w * h)
        for x in 0..<w {
            var last = -1_000_000
            for y in 0..<h {
                if rows[y * w + x] != 0 { last = y }
                if y - last <= r { out[y * w + x] = 1 }
            }
            last = 1_000_000
            for y in stride(from: h - 1, through: 0, by: -1) {
                if rows[y * w + x] != 0 { last = y }
                if last - y <= r { out[y * w + x] = 1 }
            }
        }
        return out
    }

    /// Red, green and blue at one pixel of a single frame, from the nearest
    /// samples of each colour (bilinear demosaicing).
    static func demosaic(_ values: [UInt16], width w: Int, height h: Int, x: Int, y: Int,
                         pattern: BayerPattern, black: [Float], scale: [Float]) -> [Float] {
        var sums: [Float] = [0, 0, 0]
        var counts: [Float] = [0, 0, 0]
        let here = pattern.color(x: x, y: y)
        for j in max(0, y - 1)...min(h - 1, y + 1) {
            for i in max(0, x - 1)...min(w - 1, x + 1) {
                let c = pattern.color(x: i, y: j)
                // The pixel's own colour comes from the pixel alone.
                if c == here && (i != x || j != y) { continue }
                let cell = (j & 1) * 2 + (i & 1)
                sums[c] += max(0, (Float(values[j * w + i]) - black[cell]) * scale[cell])
                counts[c] += 1
            }
        }
        return (0..<3).map { counts[$0] > 0 ? sums[$0] / counts[$0] : 0 }
    }

    /// Converts a merged picture to 16-bit sRGB: white balance (multipliers
    /// for red, green and blue), the camera's colour matrix to linear sRGB
    /// (row by row, nine values), exposure in stops, then the sRGB curve.
    public static func render(_ result: PixelShiftResult, whiteBalance: [Float], matrix: [Float]?,
                              exposure: Float = 0) -> [UInt16] {
        let count = result.width * result.height
        var out = [UInt16](repeating: 0, count: count * 3)
        guard result.rgb.count >= count * 3, whiteBalance.count == 3 else { return out }
        let m = (matrix?.count == 9) ? matrix! : [1, 0, 0, 0, 1, 0, 0, 0, 1]
        let gain = powf(2, exposure)
        // The sRGB curve as a table over 0...1 in 4096 steps.
        let steps = 4096
        let curve: [Float] = (0...steps).map { i in
            let v = Float(i) / Float(steps)
            return v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055
        }
        let wb = whiteBalance
        let rows = result.height, w = result.width
        out.withUnsafeMutableBufferPointer { buffer in
            result.rgb.withUnsafeBufferPointer { src in
                let o = buffer
                let bands = max(1, min(64, rows / 32))
                DispatchQueue.concurrentPerform(iterations: bands) { band in
                    for y in (rows * band / bands)..<(rows * (band + 1) / bands) {
                        for x in 0..<w {
                            let i = (y * w + x) * 3
                            let r = min(1, Float(src[i]) / 65535 * wb[0] * gain)
                            let g = min(1, Float(src[i + 1]) / 65535 * wb[1] * gain)
                            let b = min(1, Float(src[i + 2]) / 65535 * wb[2] * gain)
                            for c in 0..<3 {
                                let v = m[c * 3] * r + m[c * 3 + 1] * g + m[c * 3 + 2] * b
                                let t = min(1, max(0, v)) * Float(steps)
                                let lo = Int(t), hi = min(steps, lo + 1)
                                let f = t - Float(lo)
                                let s = curve[lo] * (1 - f) + curve[hi] * f
                                o[i + c] = UInt16(s * 65535 + 0.5)
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    /// The offsets LibRaw uses for Pentax Pixel Shift files, for when they
    /// can't be found from the picture itself.
    public static let pentaxDefaultOffsets = [ShiftOffset(0, 0), ShiftOffset(0, 1), ShiftOffset(1, 1), ShiftOffset(1, 0)]

    /// A smaller copy of a picture with `channels` values per pixel, each
    /// pixel the average of the block it covers, at most `maxSide` pixels on
    /// its longer side.
    public static func downsample(_ values: [UInt16], width w: Int, height h: Int, channels: Int,
                                  maxSide: Int) -> (values: [UInt16], width: Int, height: Int) {
        guard w > 0, h > 0, channels > 0, values.count >= w * h * channels else { return ([], 0, 0) }
        let factor = max(1, Int((Double(max(w, h)) / Double(max(1, maxSide))).rounded(.up)))
        if factor == 1 { return (Array(values.prefix(w * h * channels)), w, h) }
        let ow = max(1, w / factor), oh = max(1, h / factor)
        var out = [UInt16](repeating: 0, count: ow * oh * channels)
        let area = UInt32(factor * factor)
        for oy in 0..<oh {
            for ox in 0..<ow {
                for c in 0..<channels {
                    var sum: UInt32 = 0
                    for y in (oy * factor)..<(oy * factor + factor) {
                        let row = y * w
                        for x in (ox * factor)..<(ox * factor + factor) {
                            sum += UInt32(values[(row + x) * channels + c])
                        }
                    }
                    out[(oy * ow + ox) * channels + c] = UInt16(sum / area)
                }
            }
        }
        return (out, ow, oh)
    }

    /// Turns a picture upright, from LibRaw's flip value: 3 half a turn,
    /// 5 a quarter turn anticlockwise, 6 a quarter turn clockwise, anything
    /// else unchanged.
    public static func upright<T>(_ values: [T], width w: Int, height h: Int, channels: Int,
                                  flip: Int) -> (values: [T], width: Int, height: Int) {
        guard values.count >= w * h * channels, [3, 5, 6].contains(flip) else { return (values, w, h) }
        let ow = flip == 3 ? w : h, oh = flip == 3 ? h : w
        var out = values
        for y in 0..<h {
            for x in 0..<w {
                let (nx, ny): (Int, Int)
                switch flip {
                case 3: (nx, ny) = (w - 1 - x, h - 1 - y)
                case 6: (nx, ny) = (h - 1 - y, x)
                default: (nx, ny) = (y, w - 1 - x)
                }
                let from = (y * w + x) * channels, to = (ny * ow + nx) * channels
                for c in 0..<channels { out[to + c] = values[from + c] }
            }
        }
        return (out, ow, oh)
    }

    /// The TIFF orientation tag for LibRaw's flip value.
    public static func tiffOrientation(flip: Int) -> Int {
        switch flip {
        case 3: return 3
        case 5: return 8
        case 6: return 6
        default: return 1
        }
    }
}
