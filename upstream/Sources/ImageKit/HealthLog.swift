import Foundation

/// One row in a camera's health history: what was known about the body at
/// one moment, from one source. Fields the source doesn't give are nil.
public struct HealthEntry: Codable, Sendable, Equatable, Identifiable {
    public enum Source: String, Codable, Sendable, CaseIterable {
        /// The camera was connected over USB (model and firmware).
        case connection
        /// Camera Info was read (firmware and battery level).
        case cameraInfo
        /// A photo's maker notes (shutter count and temperature).
        case photo
        /// A saved Hot Pixel Check.
        case hotPixelCheck
        /// A saved Sensor Dust Check.
        case dustCheck

        public var title: String {
            switch self {
            case .connection: return "Connected"
            case .cameraInfo: return "Camera Info"
            case .photo: return "Photo"
            case .hotPixelCheck: return "Hot Pixel Check"
            case .dustCheck: return "Dust Check"
            }
        }
    }

    public var id: String
    public var date: Date
    /// The model as the camera or the photo names it, like "PENTAX KP".
    public var model: String
    public var source: Source
    public var shutterCount: Int?
    /// The body's temperature in °C, from a photo's maker notes.
    public var temperature: Int?
    public var firmware: String?
    /// The battery level the camera reports over USB, as a percentage.
    public var batteryPercent: Int?
    public var hotPixels: Int?
    public var dustSpots: Int?
    /// Dust spots graded dark, the ones most likely to show in photos.
    public var darkDustSpots: Int?
    /// A short note, like the photo's name or the exposure of a dark frame.
    public var detail: String?
    /// Which body, as a salted hash of its serial number (see BodyIdentity).
    /// nil on entries from before 0.9.6 and when the serial couldn't be read.
    public var bodyID: String?

    public init(id: String = UUID().uuidString, date: Date, model: String, source: Source,
                shutterCount: Int? = nil, temperature: Int? = nil, firmware: String? = nil,
                batteryPercent: Int? = nil, hotPixels: Int? = nil, dustSpots: Int? = nil,
                darkDustSpots: Int? = nil, detail: String? = nil, bodyID: String? = nil) {
        self.id = id
        self.date = date
        self.model = model
        self.source = source
        self.shutterCount = shutterCount
        self.temperature = temperature
        self.firmware = firmware
        self.batteryPercent = batteryPercent
        self.hotPixels = hotPixels
        self.dustSpots = dustSpots
        self.darkDustSpots = darkDustSpots
        self.detail = detail
        self.bodyID = bodyID
    }

    /// True when the entry holds no reading at all.
    public var isEmpty: Bool {
        shutterCount == nil && temperature == nil && firmware == nil && batteryPercent == nil
            && hotPixels == nil && dustSpots == nil
    }
}

/// A reading and when it was taken.
public struct HealthReading<Value: Sendable & Equatable>: Sendable, Equatable {
    public var value: Value
    public var date: Date
    public var source: HealthEntry.Source
}

/// The newest value of each reading for one body, and how the shutter count
/// and the hot pixel count have moved.
public struct HealthSummary: Sendable, Equatable {
    /// The highest shutter count in the history. A body's count only goes up,
    /// so this is its latest count, even when an older photo was added later.
    public var shutterCount: HealthReading<Int>?
    /// The lowest shutter count in the history, to show how many shots since.
    public var firstShutterCount: HealthReading<Int>?
    public var temperature: HealthReading<Int>?
    /// The highest temperature in the history.
    public var warmest: HealthReading<Int>?
    public var firmware: HealthReading<String>?
    public var batteryPercent: HealthReading<Int>?
    public var hotPixels: HealthReading<Int>?
    public var previousHotPixels: HealthReading<Int>?
    public var dustSpots: HealthReading<Int>?
    public var darkDustSpots: Int?
    public var previousDustSpots: HealthReading<Int>?

    /// Shots since the lowest count in the history, or nil while the history
    /// holds only one count.
    public var shotsSinceFirst: Int? {
        guard let first = firstShutterCount, let last = shutterCount, last.value > first.value else { return nil }
        return last.value - first.value
    }
}

/// The plain logic behind the Camera Health Log: which body an entry belongs
/// to, the battery percentage, the summary and the CSV export.
public enum HealthLog {
    /// What the camera doesn't report over USB, shown and exported as is
    /// rather than guessed.
    public static let batteryHealthUnavailable = "Not reported over USB"

    /// "1 shot", "350 shots".
    public static func shots(_ count: Int) -> String {
        count == 1 ? "1 shot" : "\(count.formatted()) shots"
    }

    /// Groups the names a body goes by: "PENTAX KP" from the camera and
    /// "PENTAX KP " from a photo are the same body. Case and spacing are
    /// ignored, and the maker's name is left off.
    public static func bodyKey(_ model: String) -> String {
        var words = model.uppercased()
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .map(String.init)
        while let first = words.first, first == "PENTAX" || first == "RICOH" || first == "ASAHI" {
            words.removeFirst()
        }
        let key = words.joined(separator: " ")
        return key.isEmpty ? model.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() : key
    }

    /// The model name to show, without extra spaces.
    public static func displayName(_ model: String) -> String {
        let words = model.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
        return words.isEmpty ? "Unknown camera" : words.joined(separator: " ")
    }

    /// The camera's battery level (PTP BatteryLevel, 0x5001) as a percentage
    /// of the range the camera states for it.
    public static func batteryPercent(current: Int64, minimum: Int64, maximum: Int64) -> Int? {
        guard maximum > minimum else { return nil }
        let clamped = min(max(current, minimum), maximum)
        return Int((Double(clamped - minimum) * 100 / Double(maximum - minimum)).rounded())
    }

    /// Whether a new entry is worth keeping after the last one from the same
    /// source: when a reading changed, or after `minimumGap` seconds.
    public static func shouldAdd(_ entry: HealthEntry, after previous: HealthEntry?,
                                 minimumGap: TimeInterval = 6 * 3600) -> Bool {
        guard !entry.isEmpty else { return false }
        guard let previous else { return true }
        if entry.date.timeIntervalSince(previous.date) >= minimumGap { return true }
        return entry.shutterCount != previous.shutterCount || entry.firmware != previous.firmware
            || entry.batteryPercent != previous.batteryPercent || entry.temperature != previous.temperature
            || entry.hotPixels != previous.hotPixels || entry.dustSpots != previous.dustSpots
    }

    /// The newest of each reading. `entries` can be in any order. Shutter
    /// counts go by the count rather than by when they were added, since a
    /// photo taken earlier can be added after a later check.
    public static func summary(_ entries: [HealthEntry]) -> HealthSummary {
        let sorted = entries.sorted { $0.date < $1.date }
        var s = HealthSummary()
        for e in sorted {
            if let v = e.shutterCount {
                let reading = HealthReading(value: v, date: e.date, source: e.source)
                if s.firstShutterCount == nil || v < s.firstShutterCount!.value { s.firstShutterCount = reading }
                if s.shutterCount == nil || v >= s.shutterCount!.value { s.shutterCount = reading }
            }
            if let v = e.temperature {
                let reading = HealthReading(value: v, date: e.date, source: e.source)
                s.temperature = reading
                if s.warmest == nil || v > s.warmest!.value { s.warmest = reading }
            }
            if let v = e.firmware, !v.isEmpty { s.firmware = HealthReading(value: v, date: e.date, source: e.source) }
            if let v = e.batteryPercent { s.batteryPercent = HealthReading(value: v, date: e.date, source: e.source) }
            if let v = e.hotPixels {
                s.previousHotPixels = s.hotPixels
                s.hotPixels = HealthReading(value: v, date: e.date, source: e.source)
            }
            if let v = e.dustSpots {
                s.previousDustSpots = s.dustSpots
                s.dustSpots = HealthReading(value: v, date: e.date, source: e.source)
                s.darkDustSpots = e.darkDustSpots
            }
        }
        return s
    }

    public static let csvColumns = [
        "Date", "Camera", "Source", "Shutter count", "Temperature (°C)", "Firmware",
        "Battery level (%)", "Battery health", "Hot pixels", "Dust spots", "Dark dust spots", "Detail",
    ]

    /// The history as CSV, oldest first, with the date in local time as
    /// "2026-12-14 14:03:21". Empty cells mean the source didn't give that
    /// reading; battery health is named as not reported. `cameraName` names
    /// each row's camera, like a body's own name; the model by default.
    public static func csv(_ entries: [HealthEntry], timeZone: TimeZone = .current,
                           cameraName: ((HealthEntry) -> String)? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func cell(_ text: String?) -> String {
            guard let text, !text.isEmpty else { return "" }
            if text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
                return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return text
        }
        func number(_ value: Int?) -> String { value.map { String($0) } ?? "" }
        var lines = [csvColumns.map { cell($0) }.joined(separator: ",")]
        for e in entries.sorted(by: { $0.date < $1.date }) {
            let row: [String] = [
                cell(formatter.string(from: e.date)), cell(cameraName?(e) ?? displayName(e.model)), cell(e.source.title),
                number(e.shutterCount), number(e.temperature), cell(e.firmware), number(e.batteryPercent),
                cell(batteryHealthUnavailable), number(e.hotPixels), number(e.dustSpots), number(e.darkDustSpots),
                cell(e.detail),
            ]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
