import Foundation

/// The camera's date and time, PTP property DateTime (0x5011). PTP sends it
/// as text, "YYYYMMDDThhmmss", sometimes with tenths of a second (".s") and a
/// time zone ("Z" or "+hhmm"). Without a zone it is the camera's local time.
public enum PTPDateTime {
    /// The Mac's time as the camera's local time, to the second.
    public static func format(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0,
                      c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    /// Reads the camera's text. A time without a zone is taken as local time
    /// in `timeZone`.
    public static func parse(_ text: String, timeZone: TimeZone = .current) -> Date? {
        let s = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard s.count >= 15, s[8] == UInt8(ascii: "T") else { return nil }
        func number(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= s.count else { return nil }
            var v = 0
            for b in s[from..<(from + count)] {
                guard b >= 48, b <= 57 else { return nil }
                v = v * 10 + Int(b - 48)
            }
            return v
        }
        guard let year = number(0, 4), let month = number(4, 2), let day = number(6, 2),
              let hour = number(9, 2), let minute = number(11, 2), let second = number(13, 2),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61 else { return nil }
        var i = 15
        var tenths = 0.0
        if i < s.count, s[i] == UInt8(ascii: ".") {
            i += 1
            var scale = 0.1
            while i < s.count, s[i] >= 48, s[i] <= 57 {
                tenths += Double(s[i] - 48) * scale
                scale /= 10
                i += 1
            }
        }
        var zone = timeZone
        if i < s.count {
            if s[i] == UInt8(ascii: "Z") {
                zone = TimeZone(secondsFromGMT: 0) ?? timeZone
            } else if s[i] == UInt8(ascii: "+") || s[i] == UInt8(ascii: "-") {
                guard let hh = number(i + 1, 2) else { return nil }
                let mm = number(i + 3, 2) ?? 0
                let offset = (hh * 3600 + mm * 60) * (s[i] == UInt8(ascii: "-") ? -1 : 1)
                zone = TimeZone(secondsFromGMT: offset) ?? timeZone
            } else {
                return nil
            }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let date = calendar.date(from: components) else { return nil }
        return date.addingTimeInterval(tenths)
    }
}

/// What the camera's clock said, read or just set.
public struct CameraClockReading: Sendable, Equatable {
    /// The camera's own text, or nil when it couldn't be read.
    public var text: String?
    /// The camera's time, when the text could be read.
    public var date: Date?
    /// When it was read, by the Mac's clock.
    public var readAt: Date
    /// Whether the camera lists DateTime among its properties.
    public var listed: Bool
    /// Whether the camera says the property can be changed; nil if unknown.
    public var writable: Bool?
    /// What went wrong, in a sentence, when reading or setting failed.
    public var problem: String?
    /// True when this reading follows setting the clock.
    public var justSet: Bool

    public init(text: String?, date: Date?, readAt: Date, listed: Bool, writable: Bool?, problem: String?, justSet: Bool) {
        self.text = text
        self.date = date
        self.readAt = readAt
        self.listed = listed
        self.writable = writable
        self.problem = problem
        self.justSet = justSet
    }

    /// Camera time minus Mac time, in seconds.
    public var offset: TimeInterval? { date.map { $0.timeIntervalSince(readAt) } }
}
