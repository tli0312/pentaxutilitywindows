import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ImageKit
import ToolKit
import UniformTypeIdentifiers

/// A small linear copy of a photo, 3 values per pixel, top row first. Kept so
/// the preview can be redrawn at once when a slider moves.
struct LinearImage: Sendable {
    let width: Int
    let height: Int
    let rgb: [Float]
}

/// How one roll is converted.
struct FilmRecipe: Codable, Sendable, Equatable {
    var kind: FilmKind = .colour
    /// Picked by hand on a frame; nil means found in each frame.
    var base: RGBValue?
    /// Kept from one frame for the whole roll; nil means worked out per frame.
    var lockedLevels: NegativeLevels?
    var adjustments = NegativeAdjustments()
    /// Quarter turns clockwise.
    var rotation = 0
    var mirror = false
}

/// What a conversion produced.
struct FilmResult: @unchecked Sendable {
    var output: URL?
    var preview: CGImage?
    var small: LinearImage?
    var base: RGBValue?
    var levels: NegativeLevels?
    var error: String?
}

/// Reads a scan in linear light, converts it and writes a 16-bit TIFF.
enum FilmConverter {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let linear = CGColorSpace(name: CGColorSpace.linearSRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    static let previewSide = 1400
    static let stripRows = 512

    static func outputFolder(for source: URL) -> URL {
        source.deletingLastPathComponent().appendingPathComponent("Positives", isDirectory: true)
    }

    static func outputURL(for source: URL) -> URL {
        let name = (source.lastPathComponent as NSString).deletingPathExtension
        return outputFolder(for: source).appendingPathComponent(name + "-positive.tif")
    }

    /// The photo in linear light. RAW files are read with the tone curve off,
    /// so values stay proportional to the light through the film.
    static func linearImage(_ url: URL, recipe: FilmRecipe) -> CIImage? {
        var image: CIImage?
        if ImageFormats.isRaw(url), let raw = CIRAWFilter(imageURL: url) {
            raw.boostAmount = 0
            if raw.isLocalToneMapSupported { raw.localToneMapAmount = 0 }
            image = raw.outputImage
        }
        if image == nil {
            image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        }
        guard var result = image else { return nil }
        if recipe.mirror { result = result.oriented(.upMirrored) }
        switch ((recipe.rotation % 4) + 4) % 4 {
        case 1: result = result.oriented(.right)
        case 2: result = result.oriented(.down)
        case 3: result = result.oriented(.left)
        default: break
        }
        // Move the picture back to the origin after turning it.
        return result.transformed(by: CGAffineTransform(translationX: -result.extent.minX, y: -result.extent.minY))
    }

    /// Renders `rect` (Core Image coordinates) as linear RGBA floats, top row first.
    static func renderRGBA(_ image: CIImage, rect: CGRect) -> [Float]? {
        let width = Int(rect.width), height = Int(rect.height)
        guard width > 0, height > 0,
              let cg = context.createCGImage(image, from: rect, format: .RGBAf, colorSpace: linear) else { return nil }
        var buffer = [Float](repeating: 0, count: width * height * 4)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        let drawn: Bool = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let bitmap = CGContext(data: base, width: width, height: height, bitsPerComponent: 32,
                                         bytesPerRow: width * 16, space: linear, bitmapInfo: info) else { return false }
            bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? buffer : nil
    }

    /// A copy no longer than `side` pixels on its long edge.
    static func makeSmall(_ image: CIImage, side: Int = previewSide) -> LinearImage? {
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        let scale = min(1, CGFloat(side) / max(extent.width, extent.height))
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rect = scaled.extent.integral
        guard let rgba = renderRGBA(scaled, rect: rect) else { return nil }
        let count = Int(rect.width) * Int(rect.height)
        var rgb = [Float](repeating: 0, count: count * 3)
        for i in 0..<count {
            rgb[3 * i] = rgba[4 * i]; rgb[3 * i + 1] = rgba[4 * i + 1]; rgb[3 * i + 2] = rgba[4 * i + 2]
        }
        return LinearImage(width: Int(rect.width), height: Int(rect.height), rgb: rgb)
    }

    /// The base and levels the recipe asks for, found in the small copy where
    /// the recipe doesn't fix them.
    static func settle(_ small: LinearImage, recipe: FilmRecipe) -> (RGBValue, NegativeLevels) {
        let base = recipe.base ?? NegativeConverter.estimateBase(small.rgb, stride: 3)
        let levels = recipe.lockedLevels ?? NegativeConverter.levels(small.rgb, stride: 3, base: base)
        return (base, levels)
    }

    static func preview(_ small: LinearImage, base: RGBValue, levels: NegativeLevels, recipe: FilmRecipe) -> CGImage? {
        let converter = NegativeConverter.Recipe(base: base, levels: levels, kind: recipe.kind, adjustments: recipe.adjustments)
        let positive = NegativeConverter.convert(small.rgb, stride: 3, recipe: converter)
        return image8(positive, width: small.width, height: small.height)
    }

    /// 3 values per pixel, 0 to 1, as an 8-bit sRGB picture for the screen.
    static func image8(_ rgb: [Float], width: Int, height: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            bytes[4 * i] = UInt8(max(0, min(255, rgb[3 * i] * 255 + 0.5)))
            bytes[4 * i + 1] = UInt8(max(0, min(255, rgb[3 * i + 1] * 255 + 0.5)))
            bytes[4 * i + 2] = UInt8(max(0, min(255, rgb[3 * i + 2] * 255 + 0.5)))
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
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

        let extent = image.extent.integral
        let width = Int(extent.width), height = Int(extent.height)
        guard width > 0, height > 0, width * height <= PhotoPixels.maximumPixels else {
            result.error = "\(url.lastPathComponent) is too large to convert."
            return result
        }
        let converter = NegativeConverter.Recipe(base: base, levels: levels, kind: recipe.kind, adjustments: recipe.adjustments)
        var output = [UInt16](repeating: 0, count: width * height * 3)
        var row = 0
        while row < height {
            let rows = min(stripRows, height - row)
            // Core Image counts rows from the bottom.
            let rect = CGRect(x: extent.minX, y: extent.maxY - CGFloat(row + rows), width: CGFloat(width), height: CGFloat(rows))
            guard let strip = renderRGBA(image, rect: rect) else {
                result.error = "Couldn't read part of \(url.lastPathComponent)."
                return result
            }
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
            try writeTIFF(output, width: width, height: height, to: target)
            result.output = target
        } catch {
            result.error = "Couldn't save \(target.lastPathComponent): \(error.localizedDescription)"
        }
        return result
    }

    struct WriteError: LocalizedError {
        let errorDescription: String?
    }

    /// 16 bits per channel RGB, LZW compressed, tagged sRGB. `orientation`
    /// is the TIFF orientation tag (1 upright).
    static func writeTIFF(_ rgb: [UInt16], width: Int, height: Int, to url: URL, orientation: Int = 1) throws {
        let data = rgb.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 48,
                                  bytesPerRow: width * 6, space: sRGB,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw WriteError(errorDescription: "the picture couldn't be made")
        }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil) else {
            throw WriteError(errorDescription: "the file couldn't be created")
        }
        var properties: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5], // LZW
        ]
        if orientation != 1 { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw WriteError(errorDescription: "the file couldn't be written")
        }
    }

    // MARK: Live view

    /// A live view frame shown as a positive. The frame is the camera's
    /// processed JPEG, so this is a guide for framing and focus; the colours
    /// of the saved positives come from the RAW file.
    static func livePositive(_ frame: CGImage, previous: NegativeLevels?, recipe: FilmRecipe) -> (CGImage?, NegativeLevels?) {
        guard let rgba = LiveViewAnalyser.rgbaBytes(frame) else { return (nil, previous) }
        let count = frame.width * frame.height
        var table = [Float](repeating: 0, count: 256)
        for i in 0..<256 { table[i] = NegativeConverter.linearFromSRGB(Float(i) / 255) }
        var rgb = [Float](repeating: 0, count: count * 3)
        for i in 0..<count {
            rgb[3 * i] = table[Int(rgba[4 * i])]
            rgb[3 * i + 1] = table[Int(rgba[4 * i + 1])]
            rgb[3 * i + 2] = table[Int(rgba[4 * i + 2])]
        }
        let base = NegativeConverter.estimateBase(rgb, stride: 3)
        var levels = NegativeConverter.levels(rgb, stride: 3, base: base)
        if let previous {
            // Ease towards the new levels, so the picture doesn't flicker.
            func ease(_ a: RGBValue, _ b: RGBValue) -> RGBValue {
                RGBValue(r: a.r * 0.7 + b.r * 0.3, g: a.g * 0.7 + b.g * 0.3, b: a.b * 0.7 + b.b * 0.3)
            }
            levels = NegativeLevels(low: ease(previous.low, levels.low), high: ease(previous.high, levels.high))
        }
        let converter = NegativeConverter.Recipe(base: base, levels: levels, kind: recipe.kind, adjustments: recipe.adjustments)
        let positive = NegativeConverter.convert(rgb, stride: 3, recipe: converter)
        var picture = image8(positive, width: frame.width, height: frame.height)
        if let p = picture, recipe.mirror || recipe.rotation % 4 != 0 {
            var ci = CIImage(cgImage: p)
            if recipe.mirror { ci = ci.oriented(.upMirrored) }
            switch ((recipe.rotation % 4) + 4) % 4 {
            case 1: ci = ci.oriented(.right)
            case 2: ci = ci.oriented(.down)
            case 3: ci = ci.oriented(.left)
            default: break
            }
            picture = context.createCGImage(ci, from: ci.extent)
        }
        return (picture, levels)
    }
}
