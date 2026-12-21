import CoreGraphics
import Foundation
import ImageIO
import ImageKit

/// Immutable once made, so it can be handed between threads.
struct LoadedImage: @unchecked Sendable {
    let image: CGImage
    /// Size of the full-resolution photo, already turned upright.
    let fullPixelSize: CGSize
    let isFullResolution: Bool
}

/// Decoding with ImageIO, the same engine Preview and Photos use, so PEF, DNG and
/// other RAW files open without extra software.
enum ImageDecoder {
    static func decode(url: URL, maxPixelSize: Int?) -> LoadedImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }

        let full = uprightPixelSize(source)
        let fullMax = full.map { Int(max($0.width, $0.height)) }
        let limit = maxPixelSize ?? fullMax ?? 16384
        let target = fullMax.map { min($0, limit) } ?? limit

        if ImageFormats.isRaw(url), maxPixelSize != nil,
           let preview = thumbnail(source, maxPixel: target, fromFullImage: false),
           max(preview.width, preview.height) >= min(target, 1600) {
            // Fast path for RAW: the camera's embedded JPEG preview, when it is big enough
            // for the screen. Full RAW decoding happens for 100% zoom.
            return LoadedImage(image: preview, fullPixelSize: full ?? size(of: preview), isFullResolution: false)
        }

        guard let image = thumbnail(source, maxPixel: target, fromFullImage: true) else { return nil }
        let isFull = fullMax.map { max(image.width, image.height) >= $0 } ?? (maxPixelSize == nil)
        return LoadedImage(image: image, fullPixelSize: full ?? size(of: image), isFullResolution: isFull)
    }

    private static func thumbnail(_ source: CGImageSource, maxPixel: Int, fromFullImage: Bool) -> CGImage? {
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true, // apply the camera's orientation
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true, // decode now, on this background thread
        ]
        if fromFullImage {
            options[kCGImageSourceCreateThumbnailFromImageAlways] = true
        } else {
            options[kCGImageSourceCreateThumbnailFromImageIfAbsent] = true
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func uprightPixelSize(_ source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        // EXIF orientations 5-8 are rotated by 90 degrees.
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    private static func size(of image: CGImage) -> CGSize {
        CGSize(width: image.width, height: image.height)
    }
}

/// Decodes off the main thread, two at a time, and keeps recent results so
/// stepping back and forth is instant.
final class ImageLoader {
    private final class Entry {
        let value: LoadedImage
        init(_ value: LoadedImage) { self.value = value }
    }

    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "PentaxUtility.Viewer.decode"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = 1_500_000_000 // bytes of decoded pixels
        return cache
    }()

    /// `completion` runs on the main queue. A new primary load drops queued work
    /// that hasn't started yet (for example prefetches of photos skipped past).
    func load(_ url: URL, maxPixelSize: Int?, primary: Bool = true, completion: @escaping (LoadedImage?) -> Void) {
        let key = cacheKey(url, maxPixelSize)
        if let hit = cache.object(forKey: key) {
            completion(hit.value)
            return
        }
        if primary { queue.cancelAllOperations() }
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let result = ImageDecoder.decode(url: url, maxPixelSize: maxPixelSize)
            if let result {
                self?.cache.setObject(Entry(result), forKey: key, cost: result.image.width * result.image.height * 4)
            }
            DispatchQueue.main.async { completion(result) }
        }
        operation.queuePriority = primary ? .veryHigh : .low
        queue.addOperation(operation)
    }

    func prefetch(_ url: URL, maxPixelSize: Int?) {
        guard cache.object(forKey: cacheKey(url, maxPixelSize)) == nil else { return }
        load(url, maxPixelSize: maxPixelSize, primary: false) { _ in }
    }

    /// Includes size and modification time, so a rewritten file is decoded again.
    private func cacheKey(_ url: URL, _ maxPixelSize: Int?) -> NSString {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let scale = maxPixelSize.map(String.init) ?? "full"
        return "\(url.path)|\(modified)|\(size)|\(scale)" as NSString
    }
}
