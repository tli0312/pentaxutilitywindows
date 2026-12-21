// Film Scanning's conversion, ported from the Mac's
// Tools/FilmScan/FilmConverter.swift. Core Image is replaced by PhotoPixels
// (LibRaw in linear light for RAW files, stb for JPEG) and the TIFF goes
// through ToolKit's TIFFWriter. The arithmetic is ImageKit's
// NegativeConverter, shared with the Mac.

import Foundation
import ImageKit
import ToolKit

/// A small linear copy of a photo, 3 values per pixel, top row first.
struct LinearImage: Sendable {
    let width: Int
    let height: Int
    let rgb: [Float]
}

/// How one roll is converted.
struct FilmRecipe: Codable, Sendable, Equatable {
    var kind: FilmKind = .colour
    var base: RGBValue?
    var lockedLevels: NegativeLevels?
    var adjustments = NegativeAdjustments()
    /// Quarter turns clockwise.
    var rotation = 0
    var mirror = false
}

struct FilmResult: Sendable {
    var output: URL?
    var preview: PhotoPixelData?
    var small: LinearImage?
    var base: RGBValue?
    var levels: NegativeLevels?
    var error: String?
}

enum FilmConverter {
    static let previewSide = 1400
    static let stripRows = 512

    static func outputFolder(for source: URL) -> URL {
        source.deletingLastPathComponent().appendingPathComponent("Positives", isDirectory: true)
    }

    static func outputURL(for source: URL) -> URL {
        let name = source.deletingPathExtension().lastPathComponent
        return outputFolder(for: source).appendingPathComponent(name + "-positive.tif")
    }

    /// 16-bit sRGB value to linear, as a table.
    static let linearFromSRGB16: [Float] = {
        var table = [Float](repeating: 0, count: 65536)
        for i in 0..<65536 { table[i] = NegativeConverter.linearFromSRGB(Float(i) / 65535) }
        return table
    }()

    /// The photo in linear light, turned as the recipe says. RAW files are
    /// developed with the tone curve off, so values stay proportional to the
    /// light through the film.
    static func linearImage(_ url: URL, recipe: FilmRecipe) -> PhotoImage? {
        guard var image = PhotoPixels.image(url, rendering: .linear) else { return nil }
        if recipe.mirror { image = PhotoPixels.oriented(image, 2) }
        switch ((recipe.rotation % 4) + 4) % 4 {
        case 1: image = PhotoPixels.oriented(image, 6)
        case 2: image = PhotoPixels.oriented(image, 3)
        case 3: image = PhotoPixels.oriented(image, 8)
        default: break
        }
        return image
    }

    /// Rows `first..<first+rows` as linear floats, `stride` values per pixel.
    static func linearRows(_ image: PhotoImage, first: Int, rows: Int, stride: Int) -> [Float] {
        let width = image.width
        var out = [Float](repeating: 1, count: width * rows * stride)
        let table = linearFromSRGB16
        let isLinear = image.encoding == .linear
        image.rgb.withUnsafeBufferPointer { src in
            for y in 0..<rows {
                for x in 0..<width {
                    let s = 3 * ((first + y) * width + x), d = stride * (y * width + x)
                    for c in 0..<3 {
                        let v = src[s + c]
                        out[d + c] = isLinear ? Float(v) / 65535 : table[Int(v)]
                    }
                }
            }
        }
        return out
    }

    /// A copy no longer than `side` pixels on its long edge (box filtered).
    static func makeSmall(_ image: PhotoImage, side: Int = previewSide) -> LinearImage? {
        guard image.width >= 1, image.height >= 1 else { return nil }
        let scale = min(1, Double(side) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let table = linearFromSRGB16
        let isLinear = image.encoding == .linear
        var rgb = [Float](repeating: 0, count: width * height * 3)
        image.rgb.withUnsafeBufferPointer { src in
            for y in 0..<height {
                let sy0 = y * image.height / height, sy1 = max(sy0 + 1, (y + 1) * image.height / height)
                for x in 0..<width {
                    let sx0 = x * image.width / width, sx1 = max(sx0 + 1, (x + 1) * image.width / width)
                    var r: Float = 0, g: Float = 0, b: Float = 0
                    var n: Float = 0
                    for sy in sy0..<sy1 {
                        for sx in sx0..<sx1 {
                            let s = 3 * (sy * image.width + sx)
                            if isLinear {
                                r += Float(src[s]) / 65535; g += Float(src[s + 1]) / 65535; b += Float(src[s + 2]) / 65535
                            } else {
                                r += table[Int(src[s])]; g += table[Int(src[s + 1])]; b += table[Int(src[s + 2])]
                            }
                            n += 1
                        }
                    }
                    let d = 3 * (y * width + x)
                    rgb[d] = r / n; rgb[d + 1] = g / n; rgb[d + 2] = b / n
                }
            }
        }
        return LinearImage(width: width, height: height, rgb: rgb)
    }

    static func settle(_ small: LinearImage, recipe: FilmRecipe) -> (RGBValue, NegativeLevels) {
        let base = recipe.base ?? NegativeConverter.estimateBase(small.rgb, stride: 3)
        let levels = recipe.lockedLevels ?? NegativeConverter.levels(small.rgb, stride: 3, base: base)
        return (base, levels)
    }

    static func preview(_ small: LinearImage, base: RGBValue, levels: NegativeLevels, recipe: FilmRecipe) -> PhotoPixelData? {
        let converter = NegativeConverter.Recipe(base: base, levels: levels, kind: recipe.kind, adjustments: recipe.adjustments)
        let positive = NegativeConverter.convert(small.rgb, stride: 3, recipe: converter)
        return image8(positive, width: small.width, height: small.height)
    }

    /// 3 values per pixel, 0 to 1, as an 8-bit picture for the screen.
    static func image8(_ rgb: [Float], width: Int, height: Int) -> PhotoPixelData? {
        guard width > 0, height > 0, rgb.count >= width * height * 3 else { return nil }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            bytes[4 * i] = UInt8(max(0, min(255, rgb[3 * i] * 255 + 0.5)))
            bytes[4 * i + 1] = UInt8(max(0, min(255, rgb[3 * i + 1] * 255 + 0.5)))
            bytes[4 * i + 2] = UInt8(max(0, min(255, rgb[3 * i + 2] * 255 + 0.5)))
        }
        return PhotoPixelData(width: width, height: height, rgba: bytes)
    }

    /// Converts one scan and writes `<name>-positive.tif` into a Positives
    /// folder beside it.
    static func convert(_ url: URL, recipe: FilmRecipe) -> FilmResult {
        var result = FilmResult()
        guard let image = linearImage(url, recipe: recipe) else {
            result.error = "Couldn't open \(url.lastPathComponent) as a photo."
            return result
        }
        guard let small = makeSmall(image) else {
            result.error = "Couldn't read the pixels of \(url.lastPathComponent)."
            return result
        }
        let (base, levels) = settle(small, recipe: recipe)
        result.small = small
        result.base = base
        result.levels = levels
        result.preview = preview(small, base: base, levels: levels, recipe: recipe)

        let width = image.width, height = image.height
        guard width > 0, height > 0, width * height <= PhotoPixels.maximumPixels else {
            result.error = "\(url.lastPathComponent) is too large to convert."
            return result
        }
        let converter = NegativeConverter.Recipe(base: base, levels: levels, kind: recipe.kind, adjustments: recipe.adjustments)
        var output = [UInt16](repeating: 0, count: width * height * 3)
        var row = 0
        while row < height {
            let rows = min(stripRows, height - row)
            let strip = linearRows(image, first: row, rows: rows, stride: 4)
            let positive = NegativeConverter.convert(strip, stride: 4, recipe: converter)
            let start = row * width * 3
            output.withUnsafeMutableBufferPointer { o in
                for i in 0..<positive.count {
                    o[start + i] = UInt16(max(0, min(65535, positive[i] * 65535 + 0.5)))
                }
            }
            row += rows
        }

        let target = outputURL(for: url)
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try TIFFWriter.write16(output, width: width, height: height, to: target)
            result.output = target
        } catch {
            result.error = "Couldn't save \(target.lastPathComponent): \(error.localizedDescription)"
        }
        return result
    }

    // MARK: Live view

    /// A live view frame shown as a positive: a guide for framing and focus.
    static func livePositive(_ jpeg: [UInt8], previous: NegativeLevels?, recipe: FilmRecipe) -> (PhotoPixelData?, NegativeLevels?) {
        guard let frame = PhotoPixels.decodeImage(jpeg, applyOrientation: false) else { return (nil, previous) }
        let count = frame.width * frame.height
        var table = [Float](repeating: 0, count: 256)
        for i in 0..<256 { table[i] = NegativeConverter.linearFromSRGB(Float(i) / 255) }
        var rgb = [Float](repeating: 0, count: count * 3)
        for i in 0..<(count * 3) { rgb[i] = table[Int(frame.rgb[i] >> 8)] }
        let base = NegativeConverter.estimateBase(rgb, stride: 3)
        var levels = NegativeConverter.levels(rgb, stride: 3, base: base)
        if let previous {
            func ease(_ a: RGBValue, _ b: RGBValue) -> RGBValue {
                RGBValue(r: a.r * 0.7 + b.r * 0.3, g: a.g * 0.7 + b.g * 0.3, b: a.b * 0.7 + b.b * 0.3)
            }
            levels = NegativeLevels(low: ease(previous.low, levels.low), high: ease(previous.high, levels.high))
        }
        let converter = NegativeConverter.Recipe(base: base, levels: levels, kind: recipe.kind, adjustments: recipe.adjustments)
        let positive = NegativeConverter.convert(rgb, stride: 3, recipe: converter)
        guard var picture = image8(positive, width: frame.width, height: frame.height) else { return (nil, levels) }
        if recipe.mirror || recipe.rotation % 4 != 0 {
            picture = turned(picture, mirror: recipe.mirror, rotation: recipe.rotation)
        }
        return (picture, levels)
    }

    /// An 8-bit picture mirrored and turned like `linearImage` turns a photo.
    static func turned(_ p: PhotoPixelData, mirror: Bool, rotation: Int) -> PhotoPixelData {
        var image = PhotoImage(width: p.width, height: p.height,
                               rgb: (0..<(p.width * p.height * 3)).map { i in UInt16(p.rgba[4 * (i / 3) + i % 3]) * 257 },
                               encoding: .sRGB)
        if mirror { image = PhotoPixels.oriented(image, 2) }
        switch ((rotation % 4) + 4) % 4 {
        case 1: image = PhotoPixels.oriented(image, 6)
        case 2: image = PhotoPixels.oriented(image, 3)
        case 3: image = PhotoPixels.oriented(image, 8)
        default: break
        }
        var out = [UInt8](repeating: 255, count: image.width * image.height * 4)
        for i in 0..<(image.width * image.height) {
            out[4 * i] = UInt8(image.rgb[3 * i] >> 8); out[4 * i + 1] = UInt8(image.rgb[3 * i + 1] >> 8); out[4 * i + 2] = UInt8(image.rgb[3 * i + 2] >> 8)
        }
        return PhotoPixelData(width: image.width, height: image.height, rgba: out)
    }
}
