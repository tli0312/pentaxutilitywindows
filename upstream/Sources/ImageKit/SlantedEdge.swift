import Foundation

/// How sharp one edge measured.
public struct EdgeMeasurement: Sendable, Equatable {
    /// The frequency where contrast falls to half, in cycles per pixel.
    /// Multiply by the picture height for line pairs per picture height.
    public var mtf50: Double
    /// How far the edge leans off straight, in degrees.
    public var angle: Double
    /// The difference between the light and dark sides, 0 to 1.
    public var contrast: Double
    /// How far the edge strays from a straight line, in pixels.
    public var straightness: Double
    /// True for an edge that runs up and down (it measures left-to-right
    /// sharpness), false for one that runs across.
    public var vertical: Bool
}

/// The slanted-edge method (ISO 12233 style): a straight edge leaning a few
/// degrees crosses the pixel grid at every offset, so the pixels along it
/// sample the edge's profile four times finer than the pixels themselves.
/// That profile gives the contrast at each fineness of detail, and MTF50 is
/// where it falls to half.
public enum SlantedEdge {
    /// Bins per pixel in the edge profile.
    static let oversample = 4
    /// Edges leaning less than this don't sample finely enough; more than
    /// this and they are measuring a diagonal.
    static let minimumLean = tan(1.5 * Double.pi / 180)
    static let maximumLean = tan(25 * Double.pi / 180)
    /// The smallest step across an edge, in linear brightness, and as a share
    /// of the brighter side.
    static let minimumContrast = 0.01
    static let minimumRelativeContrast = 0.5

    struct Fit {
        var a: Double
        var b: Double
        var rms: Double
        var contrast: Double
        var sign: Float
        /// The rows that follow the edge; the rest are left out of the profile.
        var rows: [Bool]
        var score: Double { contrast / (rms + 0.05) }
    }

    /// The share of rows that may be left out of an edge, for a speck of
    /// dust, a flaw in the print or a burst of noise.
    static let looseRows = 8
    /// Slopes smaller than this many noise spreads count as noise.
    static let noiseSpreads: Float = 3
    /// The most an edge may bend, in pixels between its middle and its ends,
    /// and the most its rows may stray from the line on average.
    static let maximumBend = 1.0
    static let maximumStray = 1.5

    /// Finds one leaning, roughly up-and-down edge crossing a square window
    /// of `n` × `n` values. Returns nil when there isn't exactly one clean edge.
    ///
    /// Before 0.9.9 every row had to pass, with every rising slope in it
    /// counted. Sharp shots of the chart in linear light showed the paper's
    /// grain and the noise, which spoiled one row or another, so the sharpest
    /// places were the ones left without an edge. Now slopes within the noise
    /// are left out, a few stray rows are allowed, and straightness is judged
    /// by how much the edge bends rather than by how ragged its rows are.
    static func fit(_ w: [Float], n: Int) -> Fit? {
        guard n >= 16, w.count >= n * n else { return nil }
        var deriv = [Float](repeating: 0, count: n * n)
        var total: Float = 0
        for y in 0..<n {
            let row = y * n
            for x in 1..<(n - 1) {
                let d = (w[row + x + 1] - w[row + x - 1]) * 0.5
                deriv[row + x] = d
                total += d
            }
        }
        let sign: Float = total >= 0 ? 1 : -1
        // The noise in the slope: most of a window is plain paper or square,
        // so the middle slope of a sample is noise.
        var sample: [Float] = []
        sample.reserveCapacity(n * n / 5 + n)
        for y in 0..<n {
            let row = y * n
            var x = 1 + y % 5
            while x < n - 1 {
                sample.append(abs(deriv[row + x]))
                x += 5
            }
        }
        sample.sort()
        let cut = sample.isEmpty ? 0 : noiseSpreads * 1.4826 * sample[sample.count / 2]

        var centres = [Double](repeating: 0, count: n)
        var rows = [Bool](repeating: false, count: n)
        let allowed = n / looseRows
        var missing = 0
        var light = 0.0, dark = 0.0
        let side = max(2, n / 16)
        let reach = max(6, n / 8)
        for y in 0..<n {
            let row = y * n
            for x in 0..<side {
                dark += Double(w[row + x])
                light += Double(w[row + n - 1 - x])
            }
            var sum = 0.0, moment = 0.0
            for x in 1..<(n - 1) {
                let d = Double(max(0, deriv[row + x] * sign - cut))
                sum += d
                moment += d * Double(x)
            }
            var good = false
            if sum > 1e-9 {
                let c = moment / sum
                // Nearly all the change in this row must sit close to the edge,
                // or there is a second edge or texture in it.
                var near = 0.0
                let lo = max(1, Int(c) - reach), hi = min(n - 2, Int(c) + reach)
                if lo <= hi { for x in lo...hi { near += Double(max(0, deriv[row + x] * sign - cut)) } }
                if near >= 0.8 * sum {
                    centres[y] = c
                    rows[y] = true
                    good = true
                }
            }
            if !good {
                missing += 1
                if missing > allowed { return nil }
            }
        }
        // Least squares: centre = a + b·y, then again without rows far off it.
        guard let first = line(centres, rows) else { return nil }
        var offsets: [Double] = []
        for y in 0..<n where rows[y] { offsets.append(abs(centres[y] - (first.a + first.b * Double(y)))) }
        offsets.sort()
        let limit = max(1.5, 4 * 1.4826 * offsets[offsets.count / 2])
        for y in 0..<n where rows[y] && abs(centres[y] - (first.a + first.b * Double(y))) > limit {
            rows[y] = false
            missing += 1
        }
        guard missing <= allowed, let fitted = line(centres, rows) else { return nil }
        let a = fitted.a, b = fitted.b
        guard abs(b) >= minimumLean, abs(b) <= maximumLean else { return nil }
        // The edge must stay well inside the window, away from its sides.
        let count = Double(n)
        let top = a, bottom = a + b * (count - 1)
        guard min(top, bottom) >= 0.25 * count, max(top, bottom) <= 0.75 * count else { return nil }
        // How ragged the rows are, and how much the edge bends: a curve
        // through what's left after the line, with y from -1 to 1.
        var squares = 0.0, used = 0.0
        var m = [Double](repeating: 0, count: 9), v = [Double](repeating: 0, count: 3)
        let middle = (count - 1) / 2
        for y in 0..<n where rows[y] {
            let r = centres[y] - (a + b * Double(y))
            squares += r * r
            used += 1
            let t = (Double(y) - middle) / middle
            let f = [1, t, t * t]
            for i in 0..<3 {
                v[i] += f[i] * r
                for j in 0..<3 { m[i * 3 + j] += f[i] * f[j] }
            }
        }
        let rms = (squares / max(used, 1)).squareRoot()
        guard rms < maximumStray else { return nil }
        if let k = DustFinder.solve(m, v, size: 3) {
            guard abs(k[2]) < maximumBend else { return nil }
        }
        let contrast = abs(light - dark) / (count * Double(side))
        let brighter = max(light, dark) / (count * Double(side))
        // Contrast is judged against the brighter side, so an underexposed
        // chart still counts while faint texture on bright paper doesn't.
        guard contrast >= minimumContrast, brighter > 0, contrast / brighter >= minimumRelativeContrast else { return nil }
        return Fit(a: a, b: b, rms: rms, contrast: contrast, sign: sign, rows: rows)
    }

    /// The straight line through the rows in use: centre = a + b·y.
    static func line(_ centres: [Double], _ rows: [Bool]) -> (a: Double, b: Double)? {
        var count = 0.0, sumY = 0.0, sumC = 0.0
        for y in 0..<centres.count where rows[y] {
            count += 1
            sumY += Double(y)
            sumC += centres[y]
        }
        guard count >= 3 else { return nil }
        let meanY = sumY / count, meanC = sumC / count
        var sxy = 0.0, sxx = 0.0
        for y in 0..<centres.count where rows[y] {
            let dy = Double(y) - meanY
            sxy += dy * (centres[y] - meanC)
            sxx += dy * dy
        }
        guard sxx > 0 else { return nil }
        let b = sxy / sxx
        return (meanC - b * meanY, b)
    }

    /// Measures MTF50 for a window that `fit` accepted.
    static func mtf50(_ w: [Float], n: Int, fit: Fit) -> Double? {
        let q = oversample
        let theta = atan(fit.b)
        let cosine = cos(theta)
        let half = Double(n) / 2
        let bins = n * q
        var sums = [Double](repeating: 0, count: bins)
        var counts = [Int](repeating: 0, count: bins)
        for y in 0..<n where fit.rows[y] {
            let edge = fit.a + fit.b * Double(y)
            let row = y * n
            for x in 0..<n {
                let distance = (Double(x) - edge) * cosine
                let k = Int(((distance + half) * Double(q)).rounded(.down))
                if k >= 0 && k < bins {
                    sums[k] += Double(w[row + x])
                    counts[k] += 1
                }
            }
        }
        // The edge profile, with any empty bins filled from their neighbours.
        var esf = [Double](repeating: .nan, count: bins)
        for k in 0..<bins where counts[k] > 0 { esf[k] = sums[k] / Double(counts[k]) }
        guard let first = esf.firstIndex(where: { !$0.isNaN }), let last = esf.lastIndex(where: { !$0.isNaN }) else { return nil }
        for k in 0..<first { esf[k] = esf[first] }
        for k in (last + 1)..<bins { esf[k] = esf[last] }
        var k = first
        while k < last {
            if esf[k + 1].isNaN {
                var j = k + 1
                while j <= last && esf[j].isNaN { j += 1 }
                for m in (k + 1)..<j {
                    let t = Double(m - k) / Double(j - k)
                    esf[m] = esf[k] + (esf[j] - esf[k]) * t
                }
                k = j
            } else {
                k += 1
            }
        }
        // The line spread: how the edge's change is spread out.
        var lsf = [Double](repeating: 0, count: bins)
        for k in 1..<(bins - 1) { lsf[k] = (esf[k + 1] - esf[k - 1]) * 0.5 * Double(fit.sign) }
        var peak = 0
        for k in 0..<bins where lsf[k] > lsf[peak] { peak = k }
        let span = Double(bins) / 2
        for k in 0..<bins {
            let offset = Double(k - peak)
            lsf[k] *= abs(offset) < span ? 0.54 + 0.46 * cos(Double.pi * offset / span) : 0
        }
        let dc = lsf.reduce(0, +)
        guard dc > 1e-9 else { return nil }
        // Contrast at each frequency, up to four times the pixel pitch.
        var previous: (f: Double, m: Double)?
        for step in 0..<(bins / 2) {
            let f = Double(step) * Double(q) / Double(bins)
            var re = 0.0, im = 0.0
            let w0 = 2 * Double.pi * Double(step) / Double(bins)
            for j in 0..<bins where lsf[j] != 0 {
                re += lsf[j] * cos(w0 * Double(j))
                im += lsf[j] * sin(w0 * Double(j))
            }
            var m = (re * re + im * im).squareRoot() / dc
            // Undo the softening that the central difference itself adds.
            let x = 2 * Double.pi * f / Double(q)
            if x > 0 { m /= max(0.1, sin(x) / x) }
            if let previous, m < 0.5 {
                return previous.f + (previous.m - 0.5) * (f - previous.f) / (previous.m - m)
            }
            previous = (f, m)
        }
        return nil
    }

    /// Measures one window, `vertical` choosing which way the edge runs.
    public static func measure(_ luma: [Float], width: Int, height: Int, x: Int, y: Int, size n: Int,
                               vertical: Bool) -> EdgeMeasurement? {
        guard let window = window(luma, width: width, height: height, x: x, y: y, n: n, transpose: !vertical),
              let fit = fit(window, n: n), let value = mtf50(window, n: n, fit: fit) else { return nil }
        return EdgeMeasurement(mtf50: value, angle: atan(abs(fit.b)) * 180 / Double.pi, contrast: fit.contrast,
                               straightness: fit.rms, vertical: vertical)
    }

    static func window(_ luma: [Float], width: Int, height: Int, x: Int, y: Int, n: Int, transpose: Bool) -> [Float]? {
        guard x >= 0, y >= 0, x + n <= width, y + n <= height, luma.count >= width * height else { return nil }
        var out = [Float](repeating: 0, count: n * n)
        for j in 0..<n {
            let source = (y + j) * width + x
            for i in 0..<n {
                if transpose { out[i * n + j] = luma[source + i] } else { out[j * n + i] = luma[source + i] }
            }
        }
        return out
    }

    /// The best edge running each way in an area: windows of `size` are tried
    /// across it, the cleanest few measured, and the first that measures kept.
    public static func bestEdges(_ luma: [Float], width: Int, height: Int, size n: Int = 64)
        -> (vertical: EdgeMeasurement?, horizontal: EdgeMeasurement?) {
        guard width >= n, height >= n else { return (nil, nil) }
        let stride = max(8, n / 2)
        var found: [Bool: [(Fit, [Float])]] = [true: [], false: []]
        var y = 0
        while y + n <= height {
            var x = 0
            while x + n <= width {
                for vertical in [true, false] {
                    guard let w = window(luma, width: width, height: height, x: x, y: y, n: n, transpose: !vertical),
                          let fit = fit(w, n: n) else { continue }
                    var list = found[vertical] ?? []
                    list.append((fit, w))
                    list.sort { $0.0.score > $1.0.score }
                    if list.count > 3 { list.removeLast() }
                    found[vertical] = list
                }
                x += stride
            }
            y += stride
        }
        func best(_ vertical: Bool) -> EdgeMeasurement? {
            for (fit, w) in found[vertical] ?? [] {
                if let value = mtf50(w, n: n, fit: fit) {
                    return EdgeMeasurement(mtf50: value, angle: atan(abs(fit.b)) * 180 / Double.pi,
                                           contrast: fit.contrast, straightness: fit.rms, vertical: vertical)
                }
            }
            return nil
        }
        return (best(true), best(false))
    }

    /// Linear brightness from 8-bit sRGB RGBA, for measuring.
    public static func linearLuma(rgba: [UInt8], width: Int, height: Int) -> [Float] {
        var table = [Float](repeating: 0, count: 256)
        for i in 0..<256 {
            let v = Float(i) / 255
            table[i] = v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
        }
        let count = width * height
        var out = [Float](repeating: 0, count: count)
        guard rgba.count >= count * 4 else { return out }
        for i in 0..<count {
            out[i] = 0.2126 * table[Int(rgba[4 * i])] + 0.7152 * table[Int(rgba[4 * i + 1])] + 0.0722 * table[Int(rgba[4 * i + 2])]
        }
        return out
    }
}

/// Where Lens Test measures: the centre, four places halfway to the corners,
/// and the four corners.
public enum LensZone: String, CaseIterable, Sendable, Codable {
    case centre
    case topLeftMiddle, topRightMiddle, bottomLeftMiddle, bottomRightMiddle
    case topLeft, topRight, bottomLeft, bottomRight

    public enum Ring: String, Sendable, CaseIterable { case centre, middle, corner }

    public var ring: Ring {
        switch self {
        case .centre: return .centre
        case .topLeftMiddle, .topRightMiddle, .bottomLeftMiddle, .bottomRightMiddle: return .middle
        default: return .corner
        }
    }

    /// The zone's centre, as fractions of the picture from the top left.
    /// Corner zones are pulled inside the picture by `PhotoPixels.patch`.
    public var point: (x: Double, y: Double) {
        switch self {
        case .centre: return (0.5, 0.5)
        case .topLeftMiddle: return (0.25, 0.25)
        case .topRightMiddle: return (0.75, 0.25)
        case .bottomLeftMiddle: return (0.25, 0.75)
        case .bottomRightMiddle: return (0.75, 0.75)
        case .topLeft: return (0, 0)
        case .topRight: return (1, 0)
        case .bottomLeft: return (0, 1)
        case .bottomRight: return (1, 1)
        }
    }

    /// Light falloff in stops: how much darker `value` is than `centre`.
    public static func falloff(centre: Double, value: Double) -> Double? {
        guard centre > 0, value > 0 else { return nil }
        return log2(value / centre)
    }
}

/// Planning a focus stack: how far apart the shots are, and the focus moves
/// broken into steps the camera accepts in one command.
public enum FocusStackPlan {
    /// The most focus steps the camera takes in one command.
    public static let maximumPerCommand = 7

    /// The moves for `steps` focus steps, none larger than the camera takes,
    /// split as evenly as possible: a small leftover part could be refused
    /// (the KP refuses a single step), so 8 goes as 4 and 4, not 7 and 1.
    public static func moves(_ steps: Int) -> [Int] {
        guard steps != 0 else { return [] }
        let sign = steps > 0 ? 1 : -1
        let total = abs(steps)
        let parts = (total + maximumPerCommand - 1) / maximumPerCommand
        let base = total / parts
        let extra = total % parts
        return (0..<parts).map { ($0 < extra ? base + 1 : base) * sign }
    }

    /// The moves for one gap between shots: `step` focus steps toward
    /// `sign`. The focus buttons and the series use these same commands, so
    /// a range measured with the buttons is the range the series covers,
    /// however the lens answers commands of different sizes.
    public static func shotStep(_ step: Int, sign: Int) -> [Int] {
        moves(max(0, step) * (sign < 0 ? -1 : 1))
    }

    /// Moves before the first shot that take up the slack in the lens's
    /// focus drive: one gap against the series' direction, then one gap
    /// with it, so the last move before the first shot already runs the
    /// way the series does.
    public static func takeUp(_ step: Int, sign: Int) -> [Int] {
        shotStep(step, sign: -sign) + shotStep(step, sign: sign)
    }

    /// Moves back over `gaps` gaps, in the same commands the series made.
    public static func back(_ step: Int, sign: Int, gaps: Int) -> [Int] {
        guard gaps > 0 else { return [] }
        return (0..<gaps).flatMap { _ in shotStep(step, sign: -sign) }
    }

    /// Shots needed to cover `range` focus steps at `step` apart, ends included.
    public static func shots(range: Int, step: Int) -> Int {
        guard step > 0 else { return 1 }
        let r = abs(range)
        return r / step + (r % step == 0 ? 1 : 2)
    }
}

/// What live view showed around one gap of a focus stack: how sharp the
/// picture was before the focus move, after it, and after the shot that
/// followed. Used to find out whether the camera keeps the new focus
/// through a shot, or puts the lens back (or refocuses) when it shoots.
public struct FocusGapCheck: Equatable, Sendable {
    public var beforeMove: Double
    public var afterMove: Double
    public var afterShot: Double

    public init(beforeMove: Double, afterMove: Double, afterShot: Double) {
        self.beforeMove = beforeMove
        self.afterMove = afterMove
        self.afterShot = afterShot
    }

    /// The move changed the picture's sharpness by more than live view's
    /// own frame-to-frame noise (on the KP well under 1% between frames).
    public var moveShowed: Bool {
        abs(afterMove - beforeMove) > 0.01 * max(beforeMove, afterMove, 1e-9)
    }

    /// After the shot the sharpness was back near where it was before the
    /// move, instead of where the move took it.
    public var cameBack: Bool {
        guard moveShowed else { return false }
        return abs(afterShot - beforeMove) < 0.4 * abs(afterMove - beforeMove)
    }

    public enum Verdict: Equatable, Sendable {
        /// Too few gaps with a visible change to say.
        case unclear
        /// The moves showed in live view and stayed through the shots.
        case held
        /// Most gaps went back to the old focus after the shot.
        case cameBack
        /// The moves made no visible change in live view.
        case noVisibleMove
    }

    public static func verdict(_ checks: [FocusGapCheck]) -> Verdict {
        guard checks.count >= 2 else { return .unclear }
        let shown = checks.filter { $0.moveShowed }
        if shown.count * 4 < checks.count { return .noVisibleMove }
        guard shown.count >= 2 else { return .unclear }
        let back = shown.filter { $0.cameBack }.count
        if back * 2 > shown.count { return .cameBack }
        if back * 4 <= shown.count { return .held }
        return .unclear
    }
}

