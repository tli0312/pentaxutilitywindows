// PhotoPixels for Windows: the same job as the Mac's ToolKit/PhotoPixels.swift
// (turning a photo into pixels for measuring) without Core Image or ImageIO.
// RAW files are rendered by LibRaw with no noise reduction or sharpening,
// JPEG and PNG files are decoded by stb_image, and EXIF comes from ExifReader.
//
// The Mac renders RAW files with Apple's RAW engine; LibRaw's numbers are close
// but not identical, so measurements can differ a little between the two apps
// (docs/PLAN.md, milestone 3).

import Foundation
import ImageKit
import ImagingBridge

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
                let r: Int = 299 * Int(p[4 * i])
                let g: Int = 587 * Int(p[4 * i + 1])
                let b: Int = 114 * Int(p[4 * i + 2])
                out[i] = UInt8((r + g + b) / 1000)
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
    /// Close to a camera's own rendering: the sRGB curve and LibRaw's automatic
    /// brightening, with no noise reduction or sharpening.
    case camera
    /// Values proportional to the light, with no curve or brightening, for
    /// Lens Test and Sensor Dust Check. They are still stored with the sRGB
    /// curve when rendered to 8 bits, as on the Mac, and the measuring code
    /// turns them back into linear light.
    case linear
}

/// A decoded photo, the Windows stand-in for the Mac's CIImage: 16-bit RGB,
/// three values a pixel, top row first, upright.
public struct PhotoImage: Sendable {
    public enum Encoding: Sendable {
        /// The sRGB curve is already applied (JPEG, PNG, camera-rendered RAW).
        case sRGB
        /// Linear light (a RAW file rendered with `.linear`).
        case linear
    }

    public let width: Int
    public let height: Int
    public let rgb: [UInt16]
    public let encoding: Encoding

    public init(width: Int, height: Int, rgb: [UInt16], encoding: Encoding) {
        self.width = width
        self.height = height
        self.rgb = rgb
        self.encoding = encoding
    }

    /// The picture's area in pixels, as CIImage.extent gives it on the Mac.
    public var extent: CGRect { CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)) }
}

/// Turns a photo into pixels for measuring.
public enum PhotoPixels {
    /// About 61 megapixels, a bit above the largest Pentax sensor.
    public static let maximumPixels = 64_000_000

    /// 16-bit linear value to 8-bit sRGB.
    static let linearToSRGB: [UInt8] = {
        var table = [UInt8](repeating: 0, count: 65536)
        for i in 0..<65536 {
            let v: Double = Double(i) / 65535.0
            var s: Double = 12.92 * v
            if v > 0.0031308 { s = 1.055 * Foundation.pow(v, 1.0 / 2.4) - 0.055 }
            let scaled: Double = (s * 255.0).rounded()
            table[i] = UInt8(Swift.max(0.0, Swift.min(255.0, scaled)))
        }
        return table
    }()

    /// Reads a photo. JPEG and PNG files are read as they are, whatever
    /// `rendering` says, and turned upright from their EXIF orientation.
    public static func image(_ url: URL, rendering: RawRendering = .camera, halfSize: Bool = false) -> PhotoImage? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), !data.isEmpty else { return nil }
        let bytes = [UInt8](data)
        if ImageFormats.isRaw(url) {
            return renderRaw(bytes, rendering: rendering, halfSize: halfSize)
        }
        return decodeImage(bytes)
    }

    /// Decodes JPEG, PNG or BMP bytes, turned upright.
    public static func decodeImage(_ bytes: [UInt8], applyOrientation: Bool = true) -> PhotoImage? {
        var width: Int32 = 0, height: Int32 = 0
        let decoded: UnsafeMutablePointer<UInt8>? = bytes.withUnsafeBufferPointer { b in
            ib_decode_image(b.baseAddress, b.count, &width, &height)
        }
        guard let decoded, width >= 1, height >= 1 else { return nil }
        defer { ib_free(decoded) }
        let w = Int(width), h = Int(height)
        guard w * h <= maximumPixels else { return nil }
        var rgb = [UInt16](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            rgb[3 * i] = UInt16(decoded[4 * i]) * 257
            rgb[3 * i + 1] = UInt16(decoded[4 * i + 1]) * 257
            rgb[3 * i + 2] = UInt16(decoded[4 * i + 2]) * 257
        }
        let image = PhotoImage(width: w, height: h, rgb: rgb, encoding: .sRGB)
        guard applyOrientation, let o = ExifReader.read(bytes)?.orientation, o > 1 else { return image }
        return oriented(image, o)
    }

    public static func renderRaw(_ bytes: [UInt8], rendering: RawRendering, halfSize: Bool) -> PhotoImage? {
        var out = IBRawImage()
        var error = [CChar](repeating: 0, count: 256)
        let result = bytes.withUnsafeBufferPointer { b in
            ib_render_raw(b.baseAddress, b.count, rendering == .linear ? 1 : 0, halfSize ? 1 : 0, &out, &error, error.count)
        }
        defer { ib_free_raw(&out) }
        guard result == 0, let pixels = out.rgb, out.width >= 1, out.height >= 1 else { return nil }
        let count = Int(out.width) * Int(out.height) * 3
        let rgb = Array(UnsafeBufferPointer(start: pixels, count: count))
        return PhotoImage(width: Int(out.width), height: Int(out.height), rgb: rgb,
                          encoding: rendering == .linear ? .linear : .sRGB)
    }

    /// Turns a picture upright for EXIF orientations 2 to 8.
    public static func oriented(_ image: PhotoImage, _ orientation: Int) -> PhotoImage {
        let w = image.width, h = image.height
        let swap = orientation >= 5
        let ow = swap ? h : w, oh = swap ? w : h
        var out = [UInt16](repeating: 0, count: ow * oh * 3)
        for y in 0..<oh {
            for x in 0..<ow {
                // Where this output pixel comes from in the stored picture.
                let (sx, sy): (Int, Int)
                switch orientation {
                case 2: (sx, sy) = (w - 1 - x, y)
                case 3: (sx, sy) = (w - 1 - x, h - 1 - y)
                case 4: (sx, sy) = (x, h - 1 - y)
                case 5: (sx, sy) = (y, x)
                case 6: (sx, sy) = (y, h - 1 - x)
                case 7: (sx, sy) = (w - 1 - y, h - 1 - x)
                case 8: (sx, sy) = (w - 1 - y, x)
                default: (sx, sy) = (x, y)
                }
                let s = 3 * (sy * w + sx), d = 3 * (y * ow + x)
                out[d] = image.rgb[s]; out[d + 1] = image.rgb[s + 1]; out[d + 2] = image.rgb[s + 2]
            }
        }
        return PhotoImage(width: ow, height: oh, rgb: out, encoding: image.encoding)
    }

    /// The pixels of `image`, or of the part `crop` covers, as 8-bit sRGB.
    /// `crop` is in fractions of the picture, measured from the top left.
    public static func render(_ image: PhotoImage, crop: CGRect? = nil) -> PhotoPixelData? {
        guard image.width >= 3, image.height >= 3 else { return nil }
        var area = CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height))
        if let crop {
            area = CGRect(x: crop.minX * CGFloat(image.width), y: crop.minY * CGFloat(image.height),
                          width: crop.width * CGFloat(image.width), height: crop.height * CGFloat(image.height))
                .integral.intersection(area)
        }
        let x0 = Int(area.minX), y0 = Int(area.minY), width = Int(area.width), height = Int(area.height)
        guard width >= 3, height >= 3, width * height <= maximumPixels else { return nil }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        let table = linearToSRGB
        image.rgb.withUnsafeBufferPointer { src in
            for y in 0..<height {
                for x in 0..<width {
                    let s = 3 * ((y0 + y) * image.width + x0 + x), d = 4 * (y * width + x)
                    if image.encoding == .linear {
                        bytes[d] = table[Int(src[s])]; bytes[d + 1] = table[Int(src[s + 1])]; bytes[d + 2] = table[Int(src[s + 2])]
                    } else {
                        bytes[d] = UInt8(src[s] >> 8); bytes[d + 1] = UInt8(src[s + 1] >> 8); bytes[d + 2] = UInt8(src[s + 2] >> 8)
                    }
                }
            }
        }
        return PhotoPixelData(width: width, height: height, rgba: bytes)
    }

    /// The whole picture rendered once, so measuring several places in a RAW
    /// file decodes it only once.
    public static func renderWhole(_ image: PhotoImage) -> PhotoPixelData? {
        guard image.width * image.height <= maximumPixels else { return nil }
        return render(image)
    }

    /// The pixels of the part of an already rendered picture that `crop`
    /// covers, in fractions of the picture from the top left.
    public static func pixels(of whole: PhotoPixelData, crop: CGRect) -> PhotoPixelData? {
        let w = CGFloat(whole.width), h = CGFloat(whole.height)
        let area = CGRect(x: crop.minX * w, y: crop.minY * h, width: crop.width * w, height: crop.height * h)
            .integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        let x0 = Int(area.minX), y0 = Int(area.minY), width = Int(area.width), height = Int(area.height)
        guard width >= 3, height >= 3 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        whole.rgba.withUnsafeBufferPointer { src in
            for y in 0..<height {
                let s = 4 * ((y0 + y) * whole.width + x0), d = 4 * y * width
                for i in 0..<(4 * width) { bytes[d + i] = src[s + i] }
            }
        }
        return PhotoPixelData(width: width, height: height, rgba: bytes)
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

    /// A smaller copy of an already rendered picture, for showing on screen
    /// (box-filtered, which is enough for a preview).
    public static func scaled(_ whole: PhotoPixelData, maxPixelSize: Int) -> PhotoPixelData? {
        let longest = max(whole.width, whole.height)
        guard longest > 0, maxPixelSize > 0 else { return nil }
        if longest <= maxPixelSize { return whole }
        let factor = Double(maxPixelSize) / Double(longest)
        let width = max(1, Int((Double(whole.width) * factor).rounded()))
        let height = max(1, Int((Double(whole.height) * factor).rounded()))
        var out = [UInt8](repeating: 0, count: width * height * 4)
        whole.rgba.withUnsafeBufferPointer { src in
            for y in 0..<height {
                let sy0 = y * whole.height / height, sy1 = max(sy0 + 1, (y + 1) * whole.height / height)
                for x in 0..<width {
                    let sx0 = x * whole.width / width, sx1 = max(sx0 + 1, (x + 1) * whole.width / width)
                    var sum = (0, 0, 0, 0), n = 0
                    for sy in sy0..<sy1 {
                        for sx in sx0..<sx1 {
                            let s = 4 * (sy * whole.width + sx)
                            sum.0 += Int(src[s]); sum.1 += Int(src[s + 1]); sum.2 += Int(src[s + 2]); sum.3 += Int(src[s + 3])
                            n += 1
                        }
                    }
                    let d = 4 * (y * width + x)
                    out[d] = UInt8(sum.0 / n); out[d + 1] = UInt8(sum.1 / n); out[d + 2] = UInt8(sum.2 / n); out[d + 3] = UInt8(sum.3 / n)
                }
            }
        }
        return PhotoPixelData(width: width, height: height, rgba: out)
    }

    public static func facts(_ url: URL) -> PhotoFacts {
        var facts = PhotoFacts()
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count < 400 * 1024 * 1024 else { return facts }
        let bytes = [UInt8](data)
        if let exif = ExifReader.read(bytes) {
            facts.model = exif.model
            if let seconds = exif.exposureSeconds, seconds > 0 {
                facts.exposure = seconds >= 1 ? String(format: "%g s", seconds) : "1/\(Int((1 / seconds).rounded())) s"
            }
            facts.iso = exif.iso
            facts.fNumber = exif.fNumber
            facts.focalLength = exif.focalLength
            facts.lens = exif.lens
            if let serial = exif.bodySerial, BodyIdentity.isPlausibleSerial(serial) {
                facts.bodyID = BodySalt.bodyID(CameraSerial(serial))
            }
        }
        let metadata = PentaxMetadataReader.read(bytes)
        facts.temperature = metadata?.pentax?.cameraTemperature
        facts.shutterCount = metadata?.pentax?.shutterCount.map { Int($0) }
        if facts.model == nil { facts.model = metadata?.model }
        if let serial = metadata?.serialNumber { facts.bodyID = BodySalt.bodyID(serial) }
        return facts
    }
}
