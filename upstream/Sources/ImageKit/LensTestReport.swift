import Foundation

extension LensZone {
    /// The place in words, for messages and the log.
    public var title: String {
        switch self {
        case .centre: return "centre"
        case .topLeftMiddle: return "upper left middle"
        case .topRightMiddle: return "upper right middle"
        case .bottomLeftMiddle: return "lower left middle"
        case .bottomRightMiddle: return "lower right middle"
        case .topLeft: return "top left corner"
        case .topRight: return "top right corner"
        case .bottomLeft: return "bottom left corner"
        case .bottomRight: return "bottom right corner"
        }
    }
}

/// What Lens Test found in one photo, in words: one line for the log and a
/// short note for the results table.
public struct LensTestReport: Equatable, Sendable {
    public var name: String
    public var aperture: String?
    public var seconds: Double
    /// MTF50 in lp/ph for each ring, when any place in it was measured.
    public var centre: Double?
    public var middle: Double?
    public var corner: Double?
    /// Places with a clean edge, out of `total`.
    public var found: Int
    public var total: Int
    /// Places whose pixels couldn't be read at all.
    public var unreadable: [LensZone]
    /// Places that were read but had no clean edge.
    public var noEdge: [LensZone]
    /// The file holds the camera's four Pixel Shift frames.
    public var pixelShift: Bool
    /// Linear brightness of the white paper in the centre, 0 to 1.
    public var paper: Double?
    /// Why nothing could be measured, when that happened.
    public var failure: String?
    /// The ISO the photo was taken at, when the file says.
    public var iso: Int?

    public init(name: String, aperture: String?, seconds: Double, centre: Double? = nil, middle: Double? = nil,
                corner: Double? = nil, found: Int = 0, total: Int = LensZone.allCases.count,
                unreadable: [LensZone] = [], noEdge: [LensZone] = [], pixelShift: Bool = false, paper: Double? = nil,
                failure: String? = nil, iso: Int? = nil) {
        self.name = name
        self.aperture = aperture
        self.seconds = seconds
        self.centre = centre
        self.middle = middle
        self.corner = corner
        self.found = found
        self.total = total
        self.unreadable = unreadable
        self.noEdge = noEdge
        self.pixelShift = pixelShift
        self.paper = paper
        self.failure = failure
        self.iso = iso
    }

    /// Above this ISO the noise lowers the measured sharpness and can hide
    /// edges, so a lens test is best at ISO 100 to 400 with a longer shutter.
    public static let highISO = 400

    public var isHighISO: Bool { (iso ?? 0) > Self.highISO }

    /// White paper darker than this, in linear brightness, means the shot is
    /// well underexposed: a normal exposure puts it at about half or more.
    public static let darkPaper = 0.12

    public var isTooDark: Bool { (paper ?? 1) < Self.darkPaper }

    private var paperPercent: String {
        guard let paper else { return "" }
        return "\(Int((paper * 100).rounded()))%"
    }

    private var shot: String {
        guard let aperture, !aperture.isEmpty else { return name }
        return "\(name) (\(aperture))"
    }

    private static func number(_ value: Double?) -> String {
        guard let value else { return "none" }
        return String(Int(value.rounded()))
    }

    private static func places(_ zones: [LensZone]) -> String {
        zones.map { $0.title }.joined(separator: ", ")
    }

    /// One line for the session log.
    public var logLine: String {
        let time = String(format: "%.1f s", seconds)
        var parts: [String] = []
        if let failure {
            parts.append("Lens test couldn't measure \(shot) after \(time): \(failure)")
        } else {
            let values = "centre \(Self.number(centre)), middle \(Self.number(middle)), corners \(Self.number(corner)) lp/ph"
            parts.append("Lens test measured \(shot) in \(time): \(values), clean edges in \(found) of \(total) places")
        }
        if !noEdge.isEmpty { parts.append("no clean edge at the \(Self.places(noEdge))") }
        if !unreadable.isEmpty { parts.append("pixels unreadable at the \(Self.places(unreadable))") }
        if paper != nil { parts.append("white paper at \(paperPercent) brightness" + (isTooDark ? ", underexposed" : "")) }
        if pixelShift { parts.append("Pixel Shift file") }
        if isHighISO, let iso { parts.append("ISO \(iso), high for a lens test") }
        return parts.joined(separator: "; ")
    }

    /// A short note for the results table, or nil when every place was measured.
    public var note: String? {
        if let failure { return pixelShift ? "Pixel Shift file. \(failure)" : failure }
        var parts: [String] = []
        if isTooDark { parts.append("underexposed: the white paper is at \(paperPercent) brightness") }
        if isHighISO, let iso { parts.append("ISO \(iso): noise can hide edges, so use ISO 100 to 400 and a longer shutter") }
        if pixelShift { parts.append("Pixel Shift file") }
        if !unreadable.isEmpty {
            parts.append("couldn't read \(unreadable.count) of \(total) places")
        }
        if !noEdge.isEmpty {
            parts.append("no clean edge in \(noEdge.count) of \(total) places")
        }
        guard !parts.isEmpty else { return nil }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// Keeping the exposure the same across apertures in manual mode: the
/// shutter speed follows each change of aperture.
public enum ExposureMatch {
    /// Stops of light lost going from f-number `from` to `to`.
    public static func stops(from: Double, to: Double) -> Double {
        guard from > 0, to > 0 else { return 0 }
        return 2 * log2(to / from)
    }

    /// The shutter speed among `choices` (seconds) nearest to `start` made
    /// `stops` longer, and how many stops it is off from that. Bulb (0) and
    /// unknown speeds are skipped.
    public static func shutter(start: Double, stops: Double, choices: [Double]) -> (index: Int, offBy: Double)? {
        guard start > 0 else { return nil }
        let target = start * pow(2, stops)
        var best: (index: Int, offBy: Double)?
        for (i, seconds) in choices.enumerated() where seconds > 0 {
            let off = log2(seconds / target)
            if let current = best, abs(current.offBy) <= abs(off) { continue }
            best = (index: i, offBy: off)
        }
        return best
    }
}
