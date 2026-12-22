// Ported from the Mac's Tools/PixelShift/PixelShiftMerger.swift. LibRaw is
// the same; the TIFF goes through ToolKit's TIFFWriter.

import Foundation
import ImageKit
import ToolKit
import LibRawBridge
import ImagingBridge

/// What LibRaw says about a RAW file.
struct RawFileInfo: Sendable {
    var width: Int
    var height: Int
    var frameCount: Int
    var pattern: BayerPattern
    var black: [Float]
    var white: Float
    var whiteBalance: [Float]
    var matrix: [Float]
    var flip: Int
    var camera: String
    var iso: Float
    var shutter: Float
    var aperture: Float
}

/// The settings a merge is made with.
struct PixelShiftSettings: Codable, Equatable, Sendable {
    var motion: MotionCorrection = .normal
    /// Brightness in stops, applied when the TIFF is written.
    var exposure: Float = 0
}

/// One merged file, for the screen.
struct PixelShiftOutcome: Sendable {
    var error: String?
    /// True when the file isn't a Pixel Shift file at all, so a camera shot
    /// taken without Pixel Shift is passed over quietly.
    var notPixelShift = false
    var output: URL?
    var preview: PhotoPixelData?
    /// The merged picture, small and before white balance, so the preview
    /// can follow the exposure slider.
    var small: PixelShiftResult?
    var info: RawFileInfo?
    var offsets: [ShiftOffset] = []
    var offsetsFound = false
    var motionShare: Double = 0
    var seconds: Double = 0
}

/// Reading Pixel Shift files with LibRaw and merging them. Runs off the main
/// thread.
enum PixelShiftMerger {
    static let previewSide = 1400
    private static let errorSize = 256

    static func outputFolder(for source: URL) -> URL {
        source.deletingLastPathComponent().appendingPathComponent("Pixel Shift", isDirectory: true)
    }

    static func outputURL(for source: URL) -> URL {
        let name = source.deletingPathExtension().lastPathComponent
        return outputFolder(for: source).appendingPathComponent(name + "-pixelshift.tif")
    }

    static var libRawVersion: String { String(cString: lrb_version()) }

    static func info(_ url: URL) -> Result<RawFileInfo, MergeError> {
        var raw = LRBInfo()
        var error = [CChar](repeating: 0, count: errorSize)
        // Through ImagingBridge, which opens the file by its UTF-16 path.
        let status = url.withUnsafeFileSystemRepresentation { path in ib_raw_info(path, &raw, &error, errorSize) }
        guard status == 0 else { return .failure(MergeError(text: message(error))) }
        return .success(convert(raw))
    }

    static func readFrame(_ url: URL, frame: Int, info: RawFileInfo) -> Result<BayerFrame, MergeError> {
        let count = info.width * info.height
        var values = [UInt16](repeating: 0, count: count)
        var raw = LRBInfo()
        var error = [CChar](repeating: 0, count: errorSize)
        let status = url.withUnsafeFileSystemRepresentation { path in
            values.withUnsafeMutableBufferPointer { buffer in
                ib_raw_read_frame(path, Int32(frame), &raw, buffer.baseAddress, count, &error, errorSize)
            }
        }
        guard status == 0 else { return .failure(MergeError(text: message(error))) }
        guard Int(raw.width) == info.width, Int(raw.height) == info.height else {
            return .failure(MergeError(text: "frame \(frame + 1) is a different size from the first"))
        }
        return .success(BayerFrame(width: info.width, height: info.height, values: values))
    }

    struct MergeError: Error {
        let text: String
    }

    private static func message(_ error: [CChar]) -> String {
        let text = error.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return text.isEmpty ? "LibRaw couldn't read it" : text
    }

    private static func convert(_ raw: LRBInfo) -> RawFileInfo {
        let pattern = [raw.pattern.0, raw.pattern.1, raw.pattern.2, raw.pattern.3].map { Int($0) }
        let black = [raw.black.0, raw.black.1, raw.black.2, raw.black.3]
        let wb = [raw.whiteBalance.0, raw.whiteBalance.1, raw.whiteBalance.2]
        let m = raw.matrix
        let matrix = [m.0, m.1, m.2, m.3, m.4, m.5, m.6, m.7, m.8]
        var make = raw.make, model = raw.model
        let makeText = withUnsafeBytes(of: &make) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let modelText = withUnsafeBytes(of: &model) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let camera = modelText.lowercased().hasPrefix(makeText.lowercased()) || makeText.isEmpty
            ? modelText : "\(makeText) \(modelText)"
        return RawFileInfo(width: Int(raw.width), height: Int(raw.height), frameCount: Int(raw.frameCount),
                           pattern: BayerPattern(pattern), black: black, white: raw.white,
                           whiteBalance: wb, matrix: matrix, flip: Int(raw.flip),
                           camera: camera.trimmingCharacters(in: .whitespaces),
                           iso: raw.iso, shutter: raw.shutter, aperture: raw.aperture)
    }

    /// Merges one file and writes `<name>-pixelshift.tif` into a Pixel Shift
    /// folder beside it.
    static func merge(_ url: URL, settings: PixelShiftSettings) -> PixelShiftOutcome {
        let started = Date()
        var outcome = PixelShiftOutcome()
        let info: RawFileInfo
        switch self.info(url) {
        case .failure(let error):
            outcome.error = "\(url.lastPathComponent) couldn't be read: \(error.text)."
            return outcome
        case .success(let found):
            info = found
        }
        outcome.info = info
        guard info.frameCount == 4 else {
            outcome.notPixelShift = true
            outcome.error = "\(url.lastPathComponent) isn't a Pixel Shift file: it holds \(info.frameCount) frame\(info.frameCount == 1 ? "" : "s"), not 4."
            return outcome
        }
        guard info.pattern.isBayer, info.width >= 16, info.height >= 16 else {
            outcome.error = "\(url.lastPathComponent) doesn't have the sensor layout Pixel Shift needs."
            return outcome
        }
        var frames: [BayerFrame] = []
        for k in 0..<4 {
            switch readFrame(url, frame: k, info: info) {
            case .failure(let error):
                outcome.error = "Frame \(k + 1) of \(url.lastPathComponent) couldn't be read: \(error.text)."
                return outcome
            case .success(let frame):
                frames.append(frame)
            }
        }
        var offsets = PixelShift.pentaxDefaultOffsets
        if let found = PixelShift.detectOffsets(frames, pattern: info.pattern) {
            offsets = found
            outcome.offsetsFound = true
        }
        guard let merged = PixelShift.merge(frames, pattern: info.pattern, offsets: offsets,
                                            black: info.black, white: info.white, motion: settings.motion) else {
            outcome.error = "\(url.lastPathComponent) couldn't be merged."
            return outcome
        }
        frames.removeAll()
        outcome.offsets = offsets
        outcome.motionShare = merged.motionShare

        let rgb = PixelShift.render(merged, whiteBalance: info.whiteBalance, matrix: info.matrix,
                                    exposure: settings.exposure)
        let destination = outputURL(for: url)
        do {
            try FileManager.default.createDirectory(at: outputFolder(for: url), withIntermediateDirectories: true)
            try TIFFWriter.write16(rgb, width: merged.width, height: merged.height, to: destination,
                                        orientation: PixelShift.tiffOrientation(flip: info.flip))
            outcome.output = destination
        } catch {
            outcome.error = "The merged picture couldn't be saved: \(error.localizedDescription)."
        }

        // A small copy for the screen.
        let small = PixelShift.downsample(merged.rgb, width: merged.width, height: merged.height,
                                          channels: 3, maxSide: previewSide)
        var smallMotion: [UInt8] = []
        if !merged.motion.isEmpty {
            let wide = merged.motion.map { UInt16($0) }
            smallMotion = PixelShift.downsample(wide, width: merged.width, height: merged.height,
                                                channels: 1, maxSide: previewSide).values.map { UInt8(min(255, $0)) }
        }
        let smallResult = PixelShiftResult(width: small.width, height: small.height, rgb: small.values,
                                           motion: smallMotion, offsets: offsets, motionShare: merged.motionShare)
        outcome.small = smallResult
        outcome.preview = Self.preview(smallResult, info: info, exposure: settings.exposure, showMotion: false)
        outcome.seconds = Date().timeIntervalSince(started)
        return outcome
    }

    /// The small merged picture for the screen, turned upright, with the
    /// places filled from one frame tinted red when `showMotion` is on.
    static func preview(_ small: PixelShiftResult, info: RawFileInfo, exposure: Float, showMotion: Bool) -> PhotoPixelData? {
        let rgb16 = PixelShift.render(small, whiteBalance: info.whiteBalance, matrix: info.matrix, exposure: exposure)
        let count = small.width * small.height
        var rgb = [Float](repeating: 0, count: count * 3)
        for i in 0..<count {
            var r = Float(rgb16[3 * i]) / 65535, g = Float(rgb16[3 * i + 1]) / 65535, b = Float(rgb16[3 * i + 2]) / 65535
            if showMotion, small.motion.count == count, small.motion[i] > 0 {
                let t = Float(small.motion[i]) / 255 * 0.6
                r = r * (1 - t) + t
                g *= 1 - t
                b *= 1 - t
            }
            rgb[3 * i] = r
            rgb[3 * i + 1] = g
            rgb[3 * i + 2] = b
        }
        let turned = PixelShift.upright(rgb, width: small.width, height: small.height, channels: 3, flip: info.flip)
        return FilmConverter.image8(turned.values, width: turned.width, height: turned.height)
    }

    /// Every RAW file in a folder.
    static func rawFiles(in folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        return items.filter { ImageFormats.isCandidate($0) && ImageFormats.isRaw($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
