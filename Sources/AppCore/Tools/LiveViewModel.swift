// The live view picture and what is worked out from it (histogram, focus
// peaking), ported from the Mac's Tools/LiveView/LiveViewModel.swift. Frames
// go to the app as JPEG, as the camera sends them; the analysis runs off the
// core actor and skips frames while it is still busy.

import Foundation
import PTPKit
import ImageKit
import ToolKit

@CoreActor
public final class LiveViewModel: CorePart {
    public let partName = "liveView"
    private let session: Session
    private var analysing = false
    private var frameTimes: [Date] = []
    public private(set) var framesPerSecond: Double = 0
    public private(set) var histogram: Histogram?
    public private(set) var sharpness: Double?
    private var peakingPNG: String?
    /// Where the focus check shot is looked at, from 0 to 1 across and down.
    public var focusPoint = CGPoint(x: 0.5, y: 0.5)
    /// The newest frame, decoded, for tools that measure it (Star Focus, Film Scanning).
    public private(set) var lastFrame: PhotoPixelData?

    init(session: Session) {
        self.session = session
        session.liveViewListeners.append { [weak self] data in self?.receive(data) }
        session.liveViewActiveListeners.append { [weak self] on in if !on { self?.clear() } }
    }

    func receive(_ data: Data) {
        let bytes = [UInt8](data)
        let start = FileCheck.jpegStart(bytes) ?? 0
        let jpeg = start == 0 ? data : Data(bytes[start...])
        let now = Date()
        frameTimes.append(now)
        frameTimes.removeAll { now.timeIntervalSince($0) > 2 }
        if frameTimes.count > 1, let first = frameTimes.first {
            framesPerSecond = Double(frameTimes.count - 1) / max(0.001, now.timeIntervalSince(first))
        }
        EventSink.shared.send("liveViewFrame", value: Frame(jpeg: jpeg.base64EncodedString(), framesPerSecond: framesPerSecond))

        let values = session.settings.values
        let wantHistogram = values.liveViewHistogram
        let level: FocusPeaking.Level? = values.liveViewPeaking ? FocusPeaking.Level(rawValue: values.liveViewPeakingLevel) ?? .medium : nil
        guard !analysing else { return }
        analysing = true
        let box = SendableBox([UInt8](jpeg))
        Task.detached(priority: .userInitiated) {
            let result = LiveViewAnalyser.analyse(box.value, histogram: wantHistogram, peaking: level)
            await self.apply(result)
        }
    }

    private func apply(_ result: LiveViewAnalyser.Result) {
        analysing = false
        guard session.liveViewActive else { return }
        lastFrame = result.pixels
        let values = session.settings.values
        histogram = values.liveViewHistogram ? result.histogram : nil
        if values.liveViewPeaking {
            peakingPNG = result.peakingPNG
            sharpness = result.sharpness
        } else {
            peakingPNG = nil
            sharpness = nil
        }
        publish()
    }

    func clear() {
        histogram = nil
        peakingPNG = nil
        sharpness = nil
        framesPerSecond = 0
        frameTimes = []
        lastFrame = nil
        publish()
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "focusPoint":
            if let p = args.point() { focusPoint = CGPoint(x: min(1, max(0, p.x)), y: min(1, max(0, p.y))) }
            publish()
        default:
            session.record("Unknown Live View command \(action)")
        }
    }

    struct Frame: Encodable {
        let jpeg: String
        let framesPerSecond: Double
    }

    struct State: Encodable {
        let framesPerSecond: Double
        let histogram: HistogramState?
        let sharpness: Double?
        let peakingPNG: String?
        let focusPointX: Double
        let focusPointY: Double
    }

    struct HistogramState: Encodable {
        let luma: [Int]
        let red: [Int]
        let green: [Int]
        let blue: [Int]
        let clippedHighlights: Double
        let clippedShadows: Double
    }

    public func publish() {
        let h = histogram.map {
            HistogramState(luma: $0.luma, red: $0.red, green: $0.green, blue: $0.blue,
                           clippedHighlights: $0.clippedHighlights, clippedShadows: $0.clippedShadows)
        }
        EventSink.shared.send("state", part: partName,
                              value: State(framesPerSecond: framesPerSecond, histogram: h, sharpness: sharpness,
                                           peakingPNG: peakingPNG, focusPointX: Double(focusPoint.x), focusPointY: Double(focusPoint.y)))
    }
}

/// The counting is in ImageKit, where the Mac's tests cover it; this turns a
/// frame into RGBA and the peaking mask into a picture.
enum LiveViewAnalyser {
    struct Result: Sendable {
        var pixels: PhotoPixelData?
        var histogram: Histogram?
        var peakingPNG: String?
        var sharpness: Double?
    }

    static func analyse(_ jpeg: [UInt8], histogram wantHistogram: Bool, peaking level: FocusPeaking.Level?) -> Result {
        guard let image = PhotoPixels.decodeImage(jpeg, applyOrientation: false),
              image.width > 2, image.height > 2, image.width * image.height <= 4_000_000,
              let pixels = PhotoPixels.render(image) else { return Result() }
        var result = Result(pixels: pixels)
        let width = pixels.width, height = pixels.height
        if wantHistogram {
            result.histogram = Histogram.compute(rgba: pixels.rgba, width: width, height: height, step: 2)
        }
        if let level {
            let luma = FocusPeaking.luma(rgba: pixels.rgba, width: width, height: height)
            let mask = FocusPeaking.mask(luma: luma, width: width, height: height, threshold: level.threshold)
            result.sharpness = FocusPeaking.coverage(mask)
            var overlay = [UInt8](repeating: 0, count: width * height * 4)
            for i in 0..<mask.count where mask[i] != 0 {
                overlay[4 * i] = 255; overlay[4 * i + 1] = 30; overlay[4 * i + 2] = 30; overlay[4 * i + 3] = 255
            }
            result.peakingPNG = Preview.base64(PhotoPixelData(width: width, height: height, rgba: overlay), png: true)
        }
        return result
    }
}
