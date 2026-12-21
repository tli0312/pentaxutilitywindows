// Moved from the app to ToolKit in 0.9.8, so PentaxUtility and other apps on
// the same engine render and read photos the same way.

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ImageKit

/// 8-bit RGBA pixels, top row first.
public struct PhotoPixelData: Sendable {
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]

    public init(width: Int, height: Int, rgba: [UInt8]) {
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    /// Brightness of each pixel, 0 to 255.
    public var luma: [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height)
        rgba.withUnsafeBufferPointer { p in
            for i in 0..<(width * height) {
                let r = Int(p[4 * i]), g = Int(p[4 * i + 1]), b = Int(p[4 * i + 2])
                out[i] = UInt8((299 * r + 587 * g + 114 * b) / 1000)
            }
        }
        return out
    }
}

/// What the measuring tools need to know about a photo besides its pixels.
public struct PhotoFacts: Sendable {
    public var model: String?
    public var exposure: String?
    public var iso: Int?
    public var temperature: Int?
    /// The shutter count from the Pentax maker notes.
    public var shutterCount: Int?
    public var fNumber: Double?
    public var focalLength: Double?
    public var lens: String?
    /// Which body took it: a salted hash of the serial number in the file,
    /// never the serial itself. nil when the file has no serial.
    public var bodyID: String?

    public init() {}

    /// The aperture as the camera shows it, like f/5.6.
    public var apertureLabel: String? {
        guard let fNumber, fNumber > 0 else { return nil }
        return fNumber >= 10 ? String(format: "f/%.0f", fNumber) : String(format: "f/%g", (fNumber * 10).rounded() / 10)
    }
}

/// How a RAW file is rendered for measuring.
public enum RawRendering: String, Sendable {
    /// Apple's usual rendering (tone curve, local tone map and lens corrections
    /// as macOS applies them), less noise reduction and sharpening. Hot Pixel
    /// Check's brightness bands and saved history were set on it, and AF
    /// Fine-Tune and Star Focus only compare shots within one series.
    case camera
    /// Values proportional to the light, with the lens's own faults left in:
    /// tone curve, local tone map and lens corrections off, as well as noise
    /// reduction and sharpening. For Lens Test and Sensor Dust Check.
    case linear
}

/// Turns a photo into pixels for measuring. RAW files are rendered with noise
/// reduction and sharpening turned off, so a single bright pixel isn't
/// smoothed away and sharpness isn't faked.
public enum PhotoPixels {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    /// About 61 megapixels, a bit above the largest Pentax sensor.
    public static let maximumPixels = 64_000_000

    /// JPEG and TIFF files are read as they are, whatever `rendering` says.
    public static func image(_ url: URL, rendering: RawRendering = .camera) -> CIImage? {
        if ImageFormats.isRaw(url), let raw = CIRAWFilter(imageURL: url) {
            if raw.isLuminanceNoiseReductionSupported { raw.luminanceNoiseReductionAmount = 0 }
            if raw.isColorNoiseReductionSupported { raw.colorNoiseReductionAmount = 0 }
            if raw.isSharpnessSupported { raw.sharpnessAmount = 0 }
            if raw.isDetailSupported { raw.detailAmount = 0 }
            if raw.isMoireReductionSupported { raw.moireReductionAmount = 0 }
            if rendering == .linear {
                // As FilmConverter.linearImage does: no tone curve and no local
                // tone map, so values stay proportional to the light.
                raw.boostAmount = 0
                if raw.isLocalToneMapSupported { raw.localToneMapAmount = 0 }
                // Keep vignetting, distortion and corner softness in the
                // picture: Lens Test measures them, and Dust Check removes the
                // falloff itself.
                if raw.isLensCorrectionSupported { raw.isLensCorrectionEnabled = false }
            }
            if let output = raw.outputImage { return output }
        }
        return CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
    }

    /// The pixels of `image`, or of the part `crop` covers. `crop` is in
    /// fractions of the picture, measured from the top left.
    public static func render(_ image: CIImage, crop: CGRect? = nil) -> PhotoPixelData? {
        let extent = image.extent
        guard extent.width.isFinite, extent.height.isFinite, extent.width >= 3, extent.height >= 3 else { return nil }
        var area = extent
        if let crop {
            // Core Image measures from the bottom left.
            area = CGRect(x: extent.minX + crop.minX * extent.width,
                          y: extent.minY + (1 - crop.maxY) * extent.height,
                          width: crop.width * extent.width,
                          height: crop.height * extent.height).intersection(extent)
        }
        area = area.integral
        let width = Int(area.width), height = Int(area.height)
        guard width >= 3, height >= 3, width * height <= maximumPixels,
              let cg = context.createCGImage(image, from: area, format: .RGBA8, colorSpace: sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress,
                  let bitmap = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: width * 4, space: sRGB,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? PhotoPixelData(width: width, height: height, rgba: bytes) : nil
    }

    /// The whole picture rendered once, so measuring several places in a RAW
    /// file decodes it only once.
    public static func renderWhole(_ image: CIImage) -> CGImage? {
        let extent = image.extent.integral
        guard extent.width.isFinite, extent.height.isFinite, extent.width >= 3, extent.height >= 3,
              Int(extent.width) * Int(extent.height) <= maximumPixels else { return nil }
        return context.createCGImage(image, from: extent, format: .RGBA8, colorSpace: sRGB)
    }

    /// The pixels of the part of an already rendered picture that `crop`
    /// covers, in fractions of the picture from the top left.
    public static func pixels(of whole: CGImage, crop: CGRect) -> PhotoPixelData? {
        let w = CGFloat(whole.width), h = CGFloat(whole.height)
        let area = CGRect(x: crop.minX * w, y: crop.minY * h, width: crop.width * w, height: crop.height * h)
            .integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        let width = Int(area.width), height = Int(area.height)
        guard width >= 3, height >= 3, let part = whole.cropping(to: area) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress,
                  let bitmap = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: width * 4, space: sRGB,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            bitmap.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? PhotoPixelData(width: width, height: height, rgba: bytes) : nil
    }

    /// A square patch around `point` (fractions from the top left), its side
    /// `fraction` of the photo's longer edge, as fractions of the photo.
    public static func patch(around point: CGPoint, in extent: CGRect, fraction: CGFloat) -> CGRect {
        let w = max(1, extent.width), h = max(1, extent.height)
        let side = max(w, h) * fraction
        let fw = min(1, side / w), fh = min(1, side / h)
        let x = min(max(0, point.x - fw / 2), 1 - fw)
        let y = min(max(0, point.y - fh / 2), 1 - fh)
        return CGRect(x: x, y: y, width: fw, height: fh)
    }

    /// A smaller copy of an already rendered picture, for showing on screen.
    public static func scaled(_ whole: CGImage, maxPixelSize: Int) -> CGImage? {
        let longest = max(whole.width, whole.height)
        guard longest > 0 else { return nil }
        let factor = min(1, Double(maxPixelSize) / Double(longest))
        let width = max(1, Int((Double(whole.width) * factor).rounded()))
        let height = max(1, Int((Double(whole.height) * factor).rounded()))
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.interpolationQuality = .high
        bitmap.draw(whole, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bitmap.makeImage()
    }

    public static func facts(_ url: URL) -> PhotoFacts {
        var facts = PhotoFacts()
        if let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            facts.model = (tiff?[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces)
            if let seconds = (exif?[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue, seconds > 0 {
                facts.exposure = seconds >= 1 ? String(format: "%g s", seconds) : "1/\(Int((1 / seconds).rounded())) s"
            }
            if let list = exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber], let first = list.first {
                facts.iso = first.intValue
            }
            facts.fNumber = (exif?[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
            facts.focalLength = (exif?[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
            facts.lens = (exif?[kCGImagePropertyExifLensModel] as? String)?.trimmingCharacters(in: .whitespaces)
            if let serial = exif?[kCGImagePropertyExifBodySerialNumber] as? String, BodyIdentity.isPlausibleSerial(serial) {
                facts.bodyID = BodySalt.bodyID(CameraSerial(serial))
            }
        }
        if let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count < 400 * 1024 * 1024 {
            let metadata = PentaxMetadataReader.read([UInt8](data))
            facts.temperature = metadata?.pentax?.cameraTemperature
            facts.shutterCount = metadata?.pentax?.shutterCount.map { Int($0) }
            if facts.model == nil { facts.model = metadata?.model }
            if let serial = metadata?.serialNumber { facts.bodyID = BodySalt.bodyID(serial) }
        }
        return facts
    }
}
