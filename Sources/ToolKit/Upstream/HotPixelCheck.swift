import Foundation
import ImageKit

/// One saved hot pixel check. Kept on this Mac only, without the camera's
/// serial number; the body ID is a salted hash of it.
/// (Moved from the app to ToolKit in 0.9.8; the saved JSON is unchanged.)
public struct HotPixelRecord: Codable, Identifiable, Sendable, Equatable {
    public var id: String { fileStem }
    public var fileStem: String
    public var date: Date
    public var model: String
    public var photoName: String
    public var width: Int
    public var height: Int
    public var exposure: String?
    public var iso: Int?
    public var temperature: Int?
    /// Added in 0.9.0, so older checks don't have it.
    public var shutterCount: Int?
    public var sensitivity: String
    public var threshold: Int
    public var backgroundMean: Double
    public var truncated: Bool
    public var pixels: [HotPixel]
    /// Which body, from 0.9.6. nil on older checks and photos without a serial.
    public var bodyID: String? = nil

    public init(fileStem: String, date: Date, model: String, photoName: String, width: Int, height: Int,
                exposure: String?, iso: Int?, temperature: Int?, shutterCount: Int?, sensitivity: String,
                threshold: Int, backgroundMean: Double, truncated: Bool, pixels: [HotPixel], bodyID: String? = nil) {
        self.fileStem = fileStem
        self.date = date
        self.model = model
        self.photoName = photoName
        self.width = width
        self.height = height
        self.exposure = exposure
        self.iso = iso
        self.temperature = temperature
        self.shutterCount = shutterCount
        self.sensitivity = sensitivity
        self.threshold = threshold
        self.backgroundMean = backgroundMean
        self.truncated = truncated
        self.pixels = pixels
        self.bodyID = bodyID
    }

    public var summaryLine: String {
        var parts = ["\(pixels.count)\(truncated ? "+" : "") hot pixels"]
        if let exposure { parts.append(exposure) }
        if let iso { parts.append("ISO \(iso)") }
        if let temperature { parts.append("\(temperature) °C") }
        return parts.joined(separator: " · ")
    }
}

/// How a check compares with the one before it.
public struct HotPixelComparison: Sendable, Equatable {
    public var previousDate: Date
    public var new: [HotPixel]
    public var still: [HotPixel]
    public var gone: [HotPixel]

    public init(previousDate: Date, new: [HotPixel], still: [HotPixel], gone: [HotPixel]) {
        self.previousDate = previousDate
        self.new = new
        self.still = still
        self.gone = gone
    }
}

/// Hot Pixel Check's work without any screen: measuring a dark frame,
/// making the record, and comparing it with an earlier check. Both apps on
/// this engine use it, so a fix here reaches each of them.
public enum HotPixelCheck {
    public struct Outcome: Sendable {
        public var scan: HotPixelScan?
        public var facts: PhotoFacts
        public var error: String?
    }

    /// Measures a dark frame file. Slow for big RAW files, so call it off
    /// the main thread.
    public static func measure(_ url: URL, sensitivity: HotPixelFinder.Sensitivity) -> Outcome {
        let facts = PhotoPixels.facts(url)
        guard let image = PhotoPixels.image(url) else {
            return Outcome(scan: nil, facts: facts, error: "Couldn't open \(url.lastPathComponent) as a photo.")
        }
        guard let pixels = PhotoPixels.render(image) else {
            return Outcome(scan: nil, facts: facts, error: "Couldn't read the pixels of \(url.lastPathComponent).")
        }
        let scan = HotPixelFinder.scan(rgba: pixels.rgba, width: pixels.width, height: pixels.height, sensitivity: sensitivity)
        return Outcome(scan: scan, facts: facts, error: nil)
    }

    /// The record for a finished scan.
    public static func record(scan: HotPixelScan, facts: PhotoFacts, photoName: String,
                              sensitivity: HotPixelFinder.Sensitivity, date: Date = Date()) -> HotPixelRecord {
        let model = facts.model?.isEmpty == false ? facts.model! : "Unknown camera"
        return HotPixelRecord(fileStem: stem(for: date), date: date, model: model,
                              photoName: photoName, width: scan.width, height: scan.height,
                              exposure: facts.exposure, iso: facts.iso,
                              temperature: facts.temperature, shutterCount: facts.shutterCount,
                              sensitivity: sensitivity.title,
                              threshold: scan.threshold, backgroundMean: scan.backgroundMean,
                              truncated: scan.truncated, pixels: scan.pixels, bodyID: facts.bodyID)
    }

    /// The newest check in `history` (newest first) that is of the same body
    /// and the same picture size as `record`, other than `record` itself.
    public static func previous(of record: HotPixelRecord, in history: [HotPixelRecord],
                                sameBody: (HotPixelRecord, HotPixelRecord) -> Bool) -> HotPixelRecord? {
        let older = history.drop(while: { $0.date >= record.date })
        return older.first { $0 != record && sameBody($0, record) && $0.width == record.width && $0.height == record.height }
    }

    public static func compare(_ record: HotPixelRecord, with previous: HotPixelRecord) -> HotPixelComparison {
        let result = HotPixelFinder.compare(record.pixels, with: previous.pixels)
        return HotPixelComparison(previousDate: previous.date, new: result.new, still: result.still, gone: result.gone)
    }

    /// Whether two checks are of the same body: by body ID, and older checks
    /// by the body their model's older history goes with.
    public static func sameBody(_ a: HotPixelRecord, _ b: HotPixelRecord, directory: BodyDirectory) -> Bool {
        directory.groupKey(model: a.model, bodyID: a.bodyID) == directory.groupKey(model: b.model, bodyID: b.bodyID)
    }

    public static func folderName(_ model: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let cleaned = model.unicodeScalars.map { allowed.contains($0) ? String($0) : "-" }.joined()
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "Unknown" : trimmed
    }

    public static func stem(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}

/// Saved hot pixel checks: one JSON file per check, in a folder per camera
/// model under `folder`.
public struct HotPixelHistoryStore: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// Application Support/PentaxUtility/HotPixels, where PentaxUtility keeps its checks.
    public static let pentaxUtility: HotPixelHistoryStore = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return HotPixelHistoryStore(folder: support.appendingPathComponent("PentaxUtility/HotPixels", isDirectory: true))
    }()

    public func url(for record: HotPixelRecord) -> URL {
        folder
            .appendingPathComponent(HotPixelCheck.folderName(record.model), isDirectory: true)
            .appendingPathComponent(record.fileStem + ".json")
    }

    public func save(_ record: HotPixelRecord) throws {
        let target = url(for: record)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(record).write(to: target, options: .atomic)
    }

    public func delete(_ record: HotPixelRecord) {
        try? FileManager.default.removeItem(at: url(for: record))
    }

    /// Every saved check, newest first.
    public func load() -> [HotPixelRecord] {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var records: [HotPixelRecord] = []
        let folders = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for sub in folders {
            let files = (try? fm.contentsOfDirectory(at: sub, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "json" {
                if let data = try? Data(contentsOf: file), let record = try? decoder.decode(HotPixelRecord.self, from: data) {
                    records.append(record)
                }
            }
        }
        return records.sorted { $0.date > $1.date }
    }
}
