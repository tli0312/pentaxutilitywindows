import CoreGraphics
import Foundation
import ImageIO
import ImageKit

/// Holds the newest live view frame and works out the histogram and focus
/// peaking from it. Frames arrive about 15 times a second; the analysis runs
/// off the main thread and skips frames while it is still busy.
@MainActor
final class LiveViewModel: ObservableObject {
    @Published private(set) var frame: CGImage?
    @Published private(set) var histogram: Histogram?
    @Published private(set) var peaking: CGImage?
    /// Share of the frame marked by focus peaking, as a rough sharpness number.
    @Published private(set) var sharpness: Double?
    @Published private(set) var framesPerSecond: Double = 0
    /// Where the focus check shot is looked at, from 0 to 1 across and down.
    @Published var focusPoint = CGPoint(x: 0.5, y: 0.5)

    private let settings: AppSettings
    private var analysing = false
    private var frameTimes: [Date] = []

    init(settings: AppSettings) {
        self.settings = settings
    }

    func receive(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        frame = image
        let now = Date()
        frameTimes.append(now)
        frameTimes.removeAll { now.timeIntervalSince($0) > 2 }
        if frameTimes.count > 1, let first = frameTimes.first {
            framesPerSecond = Double(frameTimes.count - 1) / max(0.001, now.timeIntervalSince(first))
        }

        let wantHistogram = settings.liveViewHistogram
        let level: FocusPeaking.Level? = settings.liveViewPeaking
            ? FocusPeaking.Level(rawValue: settings.liveViewPeakingLevel) ?? .medium
            : nil
        if !wantHistogram { histogram = nil }
        if level == nil { peaking = nil; sharpness = nil }
        guard !analysing, wantHistogram || level != nil else { return }
        analysing = true
        let box = SendableBox(image)
        Task.detached(priority: .userInitiated) {
            let result = LiveViewAnalyser.analyse(box.value, histogram: wantHistogram, peaking: level)
            await MainActor.run { self.apply(result) }
        }
    }

    private func apply(_ result: LiveViewAnalyser.Result) {
        analysing = false
        guard frame != nil else { return }
        histogram = settings.liveViewHistogram ? result.histogram : nil
        if settings.liveViewPeaking {
            peaking = result.peaking
            sharpness = result.sharpness
        } else {
            peaking = nil
            sharpness = nil
        }
    }

    func clear() {
        frame = nil
        histogram = nil
        peaking = nil
        sharpness = nil
        framesPerSecond = 0
        frameTimes = []
    }
}

/// Carries a value that is never changed after it is made (such as a
/// CGImage) into a background task.
struct SendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// The CoreGraphics half of the live view analysis: turning a frame into
/// RGBA bytes and the peaking mask back into an overlay picture. The counting
/// itself is in ImageKit, where the tests cover it.
enum LiveViewAnalyser {
    struct Result: @unchecked Sendable {
        var histogram: Histogram?
        var peaking: CGImage?
        var sharpness: Double?
    }

    static func analyse(_ image: CGImage, histogram wantHistogram: Bool, peaking level: FocusPeaking.Level?) -> Result {
        let width = image.width, height = image.height
        // Live view frames are 720 × 480; refuse anything absurd.
        guard width > 2, height > 2, width * height <= 4_000_000, let rgba = rgbaBytes(image) else { return Result() }
        var result = Result()
        if wantHistogram {
            result.histogram = Histogram.compute(rgba: rgba, width: width, height: height, step: 2)
        }
        if let level {
            let luma = FocusPeaking.luma(rgba: rgba, width: width, height: height)
            let mask = FocusPeaking.mask(luma: luma, width: width, height: height, threshold: level.threshold)
            result.sharpness = FocusPeaking.coverage(mask)
            result.peaking = overlay(mask, width: width, height: height)
        }
        return result
    }

    static func rgbaBytes(_ image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? bytes : nil
    }

    /// Red where the mask is set, clear elsewhere.
    static func overlay(_ mask: [UInt8], width: Int, height: Int) -> CGImage? {
        guard mask.count == width * height, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<mask.count where mask[i] != 0 {
            pixels[4 * i] = 255
            pixels[4 * i + 1] = 30
            pixels[4 * i + 2] = 30
            pixels[4 * i + 3] = 255
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
