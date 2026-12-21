import Foundation
import ImageKit

/// A finished test series, saved so other apps on this engine (such as
/// PentaxAI) can show it, compare it with earlier runs and explain it.
/// Each run is one JSON file; nothing in it names a file on disk, a serial
/// number or a place.
public protocol SavedTestRun: Codable, Sendable, Identifiable where ID == String {
    /// The folder the runs of this test are kept in, under TestRuns.
    static var folderName: String { get }
    /// When the run finished, as "20261215-201503"; also the file's name.
    var fileStem: String { get }
    var date: Date { get }
    /// The model as the photo names it, like "PENTAX K-1".
    var model: String { get }
    /// Which body, as a salted hash of its serial number (see BodyIdentity).
    var bodyID: String? { get }
}

extension SavedTestRun {
    public var id: String { fileStem }
}

/// The camera and lens a run was taken with, from the photo's facts.
public struct RunGear: Codable, Sendable, Equatable {
    public var model: String
    public var bodyID: String?
    /// The lens as the photo names it. Older and manual lenses often give none.
    public var lens: String?
    public var focalLength: Double?

    public init(model: String, bodyID: String? = nil, lens: String? = nil, focalLength: Double? = nil) {
        self.model = model
        self.bodyID = bodyID
        self.lens = lens
        self.focalLength = focalLength
    }

    public init(_ facts: PhotoFacts) {
        let model = facts.model?.trimmingCharacters(in: .whitespaces) ?? ""
        self.model = model.isEmpty ? "Unknown camera" : model
        bodyID = facts.bodyID
        let lens = facts.lens?.trimmingCharacters(in: .whitespaces) ?? ""
        self.lens = lens.isEmpty ? nil : lens
        focalLength = facts.focalLength
    }

    /// Whether two runs used the same lens at the same focal length, so their
    /// results can be compared. Two runs with no lens name match only when
    /// their focal lengths do.
    public func sameLens(as other: RunGear) -> Bool {
        guard lens == other.lens else { return false }
        switch (focalLength, other.focalLength) {
        case (nil, nil): return true
        case let (a?, b?): return abs(a - b) < 0.5
        default: return false
        }
    }
}

// MARK: AF Fine-Tune

/// One AF Fine-Tune series: the sharpness of each shot at each setting.
/// Scores are the Tenengrad measure (see Sharpness); only their ratios mean
/// anything, and only within one series.
public struct FineTuneRun: SavedTestRun, Equatable {
    public static let folderName = "AFFineTune"

    public struct Setting: Codable, Sendable, Equatable {
        /// The AF Fine Adjustment value, −10 to +10.
        public var value: Int
        /// The score of each shot at this value, in the order taken.
        public var scores: [Double]

        public init(value: Int, scores: [Double]) {
            self.value = value
            self.scores = scores
        }
    }

    public var fileStem: String
    public var date: Date
    public var gear: RunGear
    public var settings: [Setting]
    public var shotsPerValue: Int
    /// Focus was turned away before each shot, so the camera focused from scratch.
    public var defocusFirst: Bool
    /// Where the sharpness was measured, as fractions of the picture from the top left.
    public var measureX: Double
    public var measureY: Double

    public var model: String { gear.model }
    public var bodyID: String? { gear.bodyID }

    public init(fileStem: String, date: Date, gear: RunGear, settings: [Setting], shotsPerValue: Int,
                defocusFirst: Bool, measureX: Double = 0.5, measureY: Double = 0.5) {
        self.fileStem = fileStem
        self.date = date
        self.gear = gear
        self.settings = settings.sorted { $0.value < $1.value }
        self.shotsPerValue = shotsPerValue
        self.defocusFirst = defocusFirst
        self.measureX = measureX
        self.measureY = measureY
    }

    /// The best setting and where between settings the peak lies, as
    /// AF Fine-Tune Helper shows it.
    public var best: (value: Int, peak: Double)? {
        var scores: [Int: [Double]] = [:]
        for setting in settings where !setting.scores.isEmpty { scores[setting.value] = setting.scores }
        return Sharpness.best(scores)
    }
}

// MARK: Lens Test

/// One Lens Test series: the sharpness and light falloff of each shot.
public struct LensTestRun: SavedTestRun, Equatable {
    public static let folderName = "LensTest"

    public struct Zone: Codable, Sendable, Equatable {
        public var zone: LensZone
        /// MTF50 in line pairs per picture height, the average of the edges
        /// found; nil when no clean edge was found there.
        public var mtf50: Double?
        /// Linear brightness of the white paper, 0 to 1.
        public var brightness: Double

        public init(zone: LensZone, mtf50: Double?, brightness: Double) {
            self.zone = zone
            self.mtf50 = mtf50
            self.brightness = brightness
        }
    }

    public struct Shot: Codable, Sendable, Equatable {
        /// The aperture as the camera labels it, like "f/5.6".
        public var aperture: String?
        public var fNumber: Double?
        /// The picture's height in pixels; MTF50 in lp/ph depends on it.
        public var pictureHeight: Int
        public var zones: [Zone]
        public var pixelShift: Bool
        /// Linear brightness of the white paper in the centre.
        public var paper: Double?
        /// Why nothing could be measured, when that happened.
        public var failure: String?

        public init(aperture: String?, fNumber: Double?, pictureHeight: Int, zones: [Zone], pixelShift: Bool,
                    paper: Double?, failure: String?) {
            self.aperture = aperture
            self.fNumber = fNumber
            self.pictureHeight = pictureHeight
            self.zones = zones
            self.pixelShift = pixelShift
            self.paper = paper
            self.failure = failure
        }

        public var isTooDark: Bool { (paper ?? 1) < LensTestReport.darkPaper }
    }

    public var fileStem: String
    public var date: Date
    public var gear: RunGear
    /// In the order measured.
    public var shots: [Shot]

    public var model: String { gear.model }
    public var bodyID: String? { gear.bodyID }

    public init(fileStem: String, date: Date, gear: RunGear, shots: [Shot]) {
        self.fileStem = fileStem
        self.date = date
        self.gear = gear
        self.shots = shots
    }
}

// MARK: Star Focus

/// One Star Focus sweep: star size at each focus position, and the best focus.
public struct StarFocusRun: SavedTestRun, Equatable {
    public static let folderName = "StarFocus"

    public struct Point: Codable, Sendable, Equatable {
        /// Focus steps from where the position was last set to zero. Only
        /// meaningful within one sweep: zero is wherever focus was then.
        public var position: Int
        /// Median half-flux radius of the stars, in pixels: smaller is sharper.
        public var hfr: Double
        public var stars: Int

        public init(position: Int, hfr: Double, stars: Int) {
            self.position = position
            self.hfr = hfr
            self.stars = stars
        }
    }

    public var fileStem: String
    public var date: Date
    public var gear: RunGear
    public var exposure: String?
    public var iso: Int?
    /// Focus steps between shots.
    public var stepSize: Int
    /// Shots planned; fewer points mean the sweep was stopped or shots had no stars.
    public var plannedShots: Int
    public var points: [Point]

    public var model: String { gear.model }
    public var bodyID: String? { gear.bodyID }

    public init(fileStem: String, date: Date, gear: RunGear, exposure: String?, iso: Int?, stepSize: Int,
                plannedShots: Int, points: [Point]) {
        self.fileStem = fileStem
        self.date = date
        self.gear = gear
        self.exposure = exposure
        self.iso = iso
        self.stepSize = stepSize
        self.plannedShots = plannedShots
        self.points = points
    }

    /// The best focus, as Star Focus Meter works it out.
    public var best: FocusCurve.Best? {
        FocusCurve.best(points.map { (position: $0.position, hfr: $0.hfr) })
    }
}

// MARK: Storing runs

/// Saved runs of every test: one JSON file per run, in a folder per test
/// and camera model under `folder`.
public struct TestRunStore: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// Application Support/PentaxUtility/TestRuns, shared by the apps on this engine.
    public static let pentaxUtility: TestRunStore = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return TestRunStore(folder: support.appendingPathComponent("PentaxUtility/TestRuns", isDirectory: true))
    }()

    public func url<Run: SavedTestRun>(for run: Run) -> URL {
        folder
            .appendingPathComponent(Run.folderName, isDirectory: true)
            .appendingPathComponent(HotPixelCheck.folderName(run.model), isDirectory: true)
            .appendingPathComponent(run.fileStem + ".json")
    }

    /// Saves a run, replacing an earlier save of the same run.
    public func save<Run: SavedTestRun>(_ run: Run) throws {
        let target = url(for: run)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(run).write(to: target, options: .atomic)
    }

    public func delete<Run: SavedTestRun>(_ run: Run) {
        try? FileManager.default.removeItem(at: url(for: run))
    }

    /// Every saved run of one test, newest first.
    public func load<Run: SavedTestRun>(_ type: Run.Type) -> [Run] {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let base = folder.appendingPathComponent(Run.folderName, isDirectory: true)
        var runs: [Run] = []
        let folders = (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        for sub in folders {
            let files = (try? fm.contentsOfDirectory(at: sub, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "json" {
                if let data = try? Data(contentsOf: file), let run = try? decoder.decode(Run.self, from: data) {
                    runs.append(run)
                }
            }
        }
        return runs.sorted { $0.date > $1.date }
    }

    /// A new file stem for a run finishing now.
    public static func stem(for date: Date = Date()) -> String {
        HotPixelCheck.stem(for: date)
    }
}

// MARK: The health log

/// Camera Health Log's saved history, read only. PentaxUtility writes it.
public enum HealthLogFile {
    /// Application Support/PentaxUtility/HealthLog/history.json.
    public static let url: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("PentaxUtility/HealthLog/history.json")
    }()

    /// Every entry, oldest first; empty when there is no log yet.
    public static func load(from file: URL = url) -> [HealthEntry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return ((try? decoder.decode([HealthEntry].self, from: data)) ?? []).sorted { $0.date < $1.date }
    }
}
