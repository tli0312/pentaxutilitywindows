import Foundation
import ImageIO
import ImageKit

/// What Camera Info shows about one photo.
struct PhotoDetails: Sendable {
    let url: URL
    let metadata: PhotoMetadata?
    let lens: String?
    let dateTaken: String?
    let pixelSize: String?
}

/// Reads the newest photo in the save folder, or one you choose or drop.
@MainActor
final class PhotoInfoModel: ObservableObject {
    @Published private(set) var details: PhotoDetails?
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    /// True while showing a photo you chose, so new shots don't replace it.
    @Published private(set) var pinned = false

    private var task: Task<Void, Never>?

    func load(_ url: URL, pinned: Bool) {
        self.pinned = pinned
        task?.cancel()
        loading = true
        message = nil
        task = Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { PhotoInfoModel.read(url) }.value
            guard !Task.isCancelled else { return }
            self.loading = false
            switch result {
            case .success(let details): self.details = details
            case .failure(let error): self.details = nil; self.message = error.text
            }
        }
    }

    /// Shows the newest photo in `folder`, unless a chosen photo is pinned.
    func loadNewest(in folder: URL, force: Bool = false) {
        guard force || !pinned else { return }
        pinned = false
        Task { @MainActor in
            let newest = await Task.detached(priority: .utility) { PhotoInfoModel.newestPhoto(in: folder) }.value
            if let newest {
                if newest != self.details?.url { self.load(newest, pinned: false) }
            } else {
                self.details = nil
                self.message = "No photos in the save folder yet."
            }
        }
    }

    struct ReadError: Error { let text: String }

    nonisolated static func read(_ url: URL) -> Result<PhotoDetails, ReadError> {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else {
            return .failure(ReadError(text: "Couldn't open \(url.lastPathComponent)."))
        }
        guard data.count < 400 * 1024 * 1024 else {
            return .failure(ReadError(text: "\(url.lastPathComponent) is too large to read."))
        }
        let metadata = PentaxMetadataReader.read([UInt8](data))
        var lens: String?
        var dateTaken: String?
        var pixelSize: String?
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any]
            lens = (exif?[kCGImagePropertyExifLensModel] as? String) ?? (aux?[kCGImagePropertyExifAuxLensModel] as? String)
            lens = lens?.trimmingCharacters(in: .whitespaces)
            if lens?.isEmpty == true { lens = nil }
            dateTaken = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
            if let w = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
               let h = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue {
                pixelSize = "\(w) × \(h)"
            }
        }
        return .success(PhotoDetails(url: url, metadata: metadata, lens: lens, dateTaken: dateTaken, pixelSize: pixelSize))
    }

    /// The most recently changed photo directly inside `folder`.
    nonisolated static func newestPhoto(in folder: URL) -> URL? {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                         options: [.skipsHiddenFiles]) else { return nil }
        var best: (URL, Date)?
        for url in items where ImageFormats.isCandidate(url) {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let date = values.contentModificationDate ?? .distantPast
            if best == nil || date > best!.1 { best = (url, date) }
        }
        return best?.0
    }
}
