import Foundation

/// Which files count as photos. Decoding is done by macOS (ImageIO), which reads
/// Pentax PEF and DNG as well as the common RAW formats of other makers.
public enum ImageFormats {
    public static let rawExtensions: Set<String> = [
        "pef", "dng",                       // Pentax
        "cr2", "cr3", "nef", "nrw", "arw", "srw", "raf", "orf", "rw2", "rwl", "3fr", "iiq", "erf", "mrw",
    ]

    public static let standardExtensions: Set<String> = [
        "jpg", "jpeg", "png", "tif", "tiff", "heic", "heif", "webp", "bmp", "gif", "avif", "jxl",
    ]

    public static let allExtensions: Set<String> = rawExtensions.union(standardExtensions)

    public static func isRaw(_ url: URL) -> Bool {
        rawExtensions.contains(url.pathExtension.lowercased())
    }

    /// True for a photo file we should show. Hidden files are skipped, which also
    /// skips macOS "._name" metadata files and most temporary download files.
    public static func isCandidate(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard !name.hasPrefix(".") else { return false }
        return allExtensions.contains(url.pathExtension.lowercased())
    }

    /// True when `url` lies inside `folder` and no folder in between is hidden
    /// (for example a ".thumbnails" folder another app keeps).
    public static func isVisible(_ url: URL, inside folder: URL) -> Bool {
        let base = folder.standardizedFileURL.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > base.count, Array(parts.prefix(base.count)) == base else { return false }
        return !parts.dropFirst(base.count).contains { $0.hasPrefix(".") }
    }
}
