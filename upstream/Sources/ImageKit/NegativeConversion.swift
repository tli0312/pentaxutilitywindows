import Foundation

/// Three channel values.
public struct RGBValue: Codable, Sendable, Equatable {
    public var r: Float
    public var g: Float
    public var b: Float

    public init(r: Float, g: Float, b: Float) {
        self.r = r; self.g = g; self.b = b
    }

    public subscript(channel: Int) -> Float {
        get { channel == 0 ? r : channel == 1 ? g : b }
        set {
            switch channel {
            case 0: r = newValue
            case 1: g = newValue
            default: b = newValue
            }
        }
    }
}

/// How each channel's densities map to the positive: `low` (the thinnest
/// part of the picture) becomes black and `high` (the densest) white.
/// Setting them per channel removes the orange mask and balances colour.
public struct NegativeLevels: Codable, Sendable, Equatable {
    public var low: RGBValue
    public var high: RGBValue

    public init(low: RGBValue, high: RGBValue) {
        self.low = low; self.high = high
    }
}

public enum FilmKind: String, Codable, CaseIterable, Sendable {
    case colour
    case blackAndWhite

    public var title: String {
        switch self {
        case .colour: return "Colour negative"
        case .blackAndWhite: return "Black and white negative"
        }
    }
}

/// Changes made after the automatic conversion, each from −1 to 1.
public struct NegativeAdjustments: Codable, Sendable, Equatable {
    public var brightness: Float
    public var contrast: Float
    /// Positive is warmer (more red, less blue).
    public var warmth: Float
    /// Positive is more magenta, negative more green.
    public var tint: Float

    public init(brightness: Float = 0, contrast: Float = 0, warmth: Float = 0, tint: Float = 0) {
        self.brightness = brightness; self.contrast = contrast; self.warmth = warmth; self.tint = tint
    }
}

/// Turns a scanned colour or black and white negative into a positive.
///
/// Works on linear light, as a RAW file gives it. Each channel is divided by
/// the film base (the clear, unexposed film, which carries the orange mask),
/// then turned into density: log10(base / value). Density rises with the
/// light the scene sent, so it is the positive's brightness. Each channel's
/// densities are stretched from black to white on their own, which removes
/// the mask's colour and balances the frame.
public enum NegativeConverter {
    /// Values below this are treated as this, so a black spot can't give an
    /// endless density.
    static let floorValue: Float = 1e-5
    /// Densities are counted in steps of this size for the percentiles.
    static let densityStep: Float = 0.002
    static let densityBins = 2500 // up to 5.0, more than any negative holds

    /// The film base: the brightest part of the negative in each channel,
    /// at the 99.5th percentile, so a few hot pixels or dust holes don't set
    /// it. `pixels` holds `stride` values per pixel (3 or 4), the first three
    /// red, green and blue.
    public static func estimateBase(_ pixels: [Float], stride: Int, percentile: Double = 0.995) -> RGBValue {
        var base = RGBValue(r: 1, g: 1, b: 1)
        let count = pixels.count / max(1, stride)
        guard count > 0, stride >= 3 else { return base }
        for c in 0..<3 {
            var values = [Float]()
            values.reserveCapacity(count)
            for i in 0..<count { values.append(pixels[i * stride + c]) }
            values.sort()
            let index = min(count - 1, max(0, Int((Double(count - 1) * percentile).rounded())))
            base[c] = max(floorValue * 10, values[index])
        }
        return base
    }

    /// The average of a small square around (x, y), for a base picked by hand.
    public static func sampleBase(_ pixels: [Float], stride: Int, width: Int, height: Int, x: Int, y: Int, radius: Int = 4) -> RGBValue? {
        guard width > 0, height > 0, stride >= 3, pixels.count >= width * height * stride else { return nil }
        var sum = [Double](repeating: 0, count: 3)
        var n = 0.0
        for yy in max(0, y - radius)...min(height - 1, y + radius) {
            for xx in max(0, x - radius)...min(width - 1, x + radius) {
                let i = (yy * width + xx) * stride
                for c in 0..<3 { sum[c] += Double(pixels[i + c]) }
                n += 1
            }
        }
        guard n > 0 else { return nil }
        return RGBValue(r: max(floorValue * 10, Float(sum[0] / n)),
                        g: max(floorValue * 10, Float(sum[1] / n)),
                        b: max(floorValue * 10, Float(sum[2] / n)))
    }

    /// Density of one value over the base.
    @inline(__always)
    static func density(_ value: Float, base: Float) -> Float {
        max(0, log10(base / max(floorValue, value)))
    }

    /// The densities that become black and white in each channel: the 0.2nd
    /// and 99.8th percentiles, so a few specks don't set them.
    public static func levels(_ pixels: [Float], stride: Int, base: RGBValue,
                              lowPercentile: Double = 0.002, highPercentile: Double = 0.998) -> NegativeLevels {
        let count = pixels.count / max(1, stride)
        var low = RGBValue(r: 0, g: 0, b: 0)
        var high = RGBValue(r: 1, g: 1, b: 1)
        guard count > 0, stride >= 3 else { return NegativeLevels(low: low, high: high) }
        for c in 0..<3 {
            var histogram = [Int](repeating: 0, count: densityBins)
            let b = base[c]
            for i in 0..<count {
                let d = density(pixels[i * stride + c], base: b)
                histogram[min(densityBins - 1, Int(d / densityStep))] += 1
            }
            low[c] = Float(percentileBin(histogram, total: count, percentile: lowPercentile)) * densityStep
            high[c] = Float(percentileBin(histogram, total: count, percentile: highPercentile) + 1) * densityStep
            if high[c] - low[c] < 0.05 { high[c] = low[c] + 0.05 }
        }
        return NegativeLevels(low: low, high: high)
    }

    static func percentileBin(_ histogram: [Int], total: Int, percentile: Double) -> Int {
        let target = Int((Double(total) * percentile).rounded(.down))
        var seen = 0
        for (bin, n) in histogram.enumerated() {
            seen += n
            if seen > target { return bin }
        }
        return histogram.count - 1
    }

    /// Everything needed to convert one pixel, worked out once per frame.
    public struct Recipe: Sendable {
        let logBase: (Float, Float, Float)
        let low: (Float, Float, Float)
        let scale: (Float, Float, Float)
        let gain: (Float, Float, Float)
        let contrast: Float
        let exponent: Float
        let monochrome: Bool

        public init(base: RGBValue, levels: NegativeLevels, kind: FilmKind, adjustments: NegativeAdjustments) {
            func clampBase(_ v: Float) -> Float { log10(max(NegativeConverter.floorValue * 10, v)) }
            logBase = (clampBase(base.r), clampBase(base.g), clampBase(base.b))
            low = (levels.low.r, levels.low.g, levels.low.b)
            func inverse(_ hi: Float, _ lo: Float) -> Float { 1 / max(0.05, hi - lo) }
            scale = (inverse(levels.high.r, levels.low.r), inverse(levels.high.g, levels.low.g), inverse(levels.high.b, levels.low.b))
            let w = max(-1, min(1, adjustments.warmth)) * 0.15
            let t = max(-1, min(1, adjustments.tint)) * 0.15
            gain = (1 + w + t / 2, 1 - t, 1 - w + t / 2)
            contrast = 1 + max(-1, min(1, adjustments.contrast)) * 0.6
            // Brightness bends the curve: +1 lifts the middle a stop or so.
            exponent = powf(2, -max(-1, min(1, adjustments.brightness)) * 0.8)
            monochrome = kind == .blackAndWhite
        }

        /// One linear pixel in, one positive pixel out, each channel 0 to 1.
        @inline(__always)
        public func apply(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
            var pr = (logBase.0 - log10(max(NegativeConverter.floorValue, r)) - low.0) * scale.0 * gain.0
            var pg = (logBase.1 - log10(max(NegativeConverter.floorValue, g)) - low.1) * scale.1 * gain.1
            var pb = (logBase.2 - log10(max(NegativeConverter.floorValue, b)) - low.2) * scale.2 * gain.2
            if monochrome {
                let y = 0.2126 * pr + 0.7152 * pg + 0.0722 * pb
                pr = y; pg = y; pb = y
            }
            return (finish(pr), finish(pg), finish(pb))
        }

        @inline(__always)
        func finish(_ v: Float) -> Float {
            let c = (v - 0.5) * contrast + 0.5
            return powf(max(0, min(1, c)), exponent)
        }
    }

    /// Converts a whole buffer. Returns 3 values per pixel, 0 to 1.
    public static func convert(_ pixels: [Float], stride: Int, recipe: Recipe) -> [Float] {
        let count = pixels.count / max(1, stride)
        var out = [Float](repeating: 0, count: count * 3)
        guard stride >= 3 else { return out }
        pixels.withUnsafeBufferPointer { p in
            out.withUnsafeMutableBufferPointer { o in
                for i in 0..<count {
                    let s = i * stride
                    let v = recipe.apply(p[s], p[s + 1], p[s + 2])
                    o[3 * i] = v.0; o[3 * i + 1] = v.1; o[3 * i + 2] = v.2
                }
            }
        }
        return out
    }

    /// sRGB-encoded 0 to 1 values back to linear light, for live view frames.
    public static func linearFromSRGB(_ v: Float) -> Float {
        v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
    }
}
