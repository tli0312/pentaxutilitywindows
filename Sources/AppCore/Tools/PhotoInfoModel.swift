// Camera Info's "From a photo" part, ported from the Mac's
// Tools/CameraInfo/PhotoInfoModel.swift. ImageIO's EXIF read is replaced by
// ToolKit's ExifReader, LibRaw for a RAW file's size, and stb for a JPEG's.

import Foundation
import ImageKit
import ImagingBridge
import ToolKit

struct PhotoDetails: Sendable {
    let url: URL
    let metadata: PhotoMetadata?
    let lens: String?
    let dateTaken: String?
    let pixelSize: String?
}

@CoreActor
public final class PhotoInfoModel: CorePart {
    public let partName = "photoInfo"
    private(set) var details: PhotoDetails?
    private(set) var loading = false
    private(set) var message: String?
    private(set) var pinned = false
    private var task: Task<Void, Never>?
    private weak var session: Session?

    init(session: Session) {
        self.session = session
        session.photoListeners.append { [weak self] _ in self?.loadNewestInSaveFolder() }
    }

    func load(_ url: URL, pinned: Bool) {
        self.pinned = pinned
        task?.cancel()
        loading = true
        message = nil
        publish()
        task = Task { @CoreActor in
            let result = await Task.detached(priority: .userInitiated) { PhotoInfoModel.read(url) }.value
            guard !Task.isCancelled else { return }
            self.loading = false
            switch result {
            case .success(let details): self.details = details
            case .failure(let error): self.details = nil; self.message = error.text
            }
            self.publish()
        }
    }

    func loadNewestInSaveFolder(force: Bool = false) {
        guard let session else { return }
        loadNewest(in: session.settings.folderURL, force: force)
    }

    func loadNewest(in folder: URL, force: Bool = false) {
        guard force || !pinned else { return }
        pinned = false
        Task { @CoreActor in
            let newest = await Task.detached(priority: .utility) { PhotoInfoModel.newestPhoto(in: folder) }.value
            if let newest {
                if newest != self.details?.url { self.load(newest, pinned: false) }
            } else {
                self.details = nil
                self.message = "No photos in the save folder yet."
                self.publish()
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
        let bytes = [UInt8](data)
        let metadata = PentaxMetadataReader.read(bytes)
        let exif = ExifReader.read(bytes)
        var lens = exif?.lens?.trimmingCharacters(in: .whitespaces)
        if lens?.isEmpty == true { lens = nil }
        var pixelSize: String?
        if ImageFormats.isRaw(url) {
            var w: Int32 = 0, h: Int32 = 0
            if ib_raw_size(bytes, bytes.count, &w, &h) == 0, w > 0, h > 0 { pixelSize = "\(w) × \(h)" }
        } else {
            var w: Int32 = 0, h: Int32 = 0
            if ib_image_size(bytes, bytes.count, &w, &h) != 0, w > 0, h > 0 { pixelSize = "\(w) × \(h)" }
        }
        if pixelSize == nil, let w = exif?.pixelWidth, let h = exif?.pixelHeight { pixelSize = "\(w) × \(h)" }
        return .success(PhotoDetails(url: url, metadata: metadata, lens: lens, dateTaken: exif?.dateTaken, pixelSize: pixelSize))
    }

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

    // MARK: Bridge

    struct State: Encodable {
        let loading: Bool
        let message: String?
        let pinned: Bool
        let file: String?
        let path: String?
        let camera: String?
        let taken: String?
        let lens: String?
        let size: String?
        let hasMakerNotes: Bool
        let shutterCount: UInt32?
        let temperature: Int?
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "load": if let url = args.url("path") { load(url, pinned: true) }
        case "showNewest": loadNewestInSaveFolder(force: true)
        case "refresh": loadNewestInSaveFolder()
        default: break
        }
    }

    public func publish() {
        let d = details
        let camera = [d?.metadata?.make, d?.metadata?.model].compactMap { $0 }.joined(separator: " ")
        EventSink.shared.send("state", part: partName, value: State(
            loading: loading, message: message, pinned: pinned, file: d?.url.lastPathComponent, path: d?.url.path,
            camera: d == nil ? nil : (camera.isEmpty ? "Not recorded" : camera),
            taken: d?.dateTaken ?? d?.metadata?.pentax?.cameraDateTime, lens: d?.lens, size: d?.pixelSize,
            hasMakerNotes: d?.metadata?.pentax != nil, shutterCount: d?.metadata?.pentax?.shutterCount,
            temperature: d?.metadata?.pentax?.cameraTemperature))
    }
}
