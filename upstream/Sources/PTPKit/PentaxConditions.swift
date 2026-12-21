import Foundation

/// The camera status block returned by GetAllConditions (0x900F). Only the
/// fields whose offsets have been published are read; everything is kept raw
/// so the diagnostics log can show what the camera really sent.
public struct PentaxConditions: Sendable, Equatable {
    public static let minimumSize = 508

    public var raw: [UInt8]
    public var operationState: UInt32      // offset 24, low byte
    public var candidateFlag: UInt32       // offset 32: 1 = a captured file is waiting
    public var candidateHandle: UInt32     // offset 36
    public var userMode: UInt32            // offset 40
    public var activity: UInt32            // offset 104
    public var whiteBalance: UInt32        // offset 120
    public var exposureStep: UInt32        // offset 168
    public var exposureMode: UInt32        // offset 184
    public var afMode: UInt32              // offset 196: 0 = MF
    public var bulbTimerNumerator: UInt32  // offset 272
    public var bulbTimerDenominator: UInt32 // offset 276
    public var apertureNumerator: UInt32   // offset 280
    public var apertureDenominator: UInt32 // offset 284
    public var exposureCompNumerator: Int32 // offset 288
    public var exposureCompDenominator: UInt32 // offset 292
    public var iso: UInt32                 // offset 312
    public var openAvNum: UInt32           // offset 328, used for the KP focus step
    public var driveMode: UInt32           // offset 492
    public var changeable: UInt32          // offset 504
    public var writingFormat: UInt32?      // offset 524 (0 JPEG, 1 RAW, 2 RAW+JPEG), if present

    // Activity bits (offset 104)
    public static let activityShooting: UInt32 = 0x0000_0001
    public static let activityProcessing: UInt32 = 0x0000_0002
    public static let activityMovieMode: UInt32 = 0x0000_0100
    public static let activityMovieRecording: UInt32 = 0x0000_0200
    public static let activityIntervalMode: UInt32 = 0x0000_1000
    public static let activitySelfTimer: UInt32 = 0x0010_0000

    // Changeability bits (offset 504)
    public static let canChangeAperture: UInt32 = 0x01
    public static let canChangeShutter: UInt32 = 0x02
    public static let canChangeISO: UInt32 = 0x04
    public static let canChangeEV: UInt32 = 0x08
    public static let taskChanging: UInt32 = 0x20
    public static let bulbTimerOn: UInt32 = 0x40

    public init(_ bytes: [UInt8]) throws {
        guard bytes.count >= Self.minimumSize else {
            throw PTPError.malformed("conditions block is \(bytes.count) bytes, expected at least \(Self.minimumSize)")
        }
        func u(_ o: Int) -> UInt32 { ByteReader.u32(bytes, at: o) ?? 0 }
        raw = bytes
        operationState = u(24) & 0xff
        candidateFlag = u(32)
        candidateHandle = u(36)
        userMode = u(40)
        activity = u(104)
        whiteBalance = u(120)
        exposureStep = u(168)
        exposureMode = u(184)
        afMode = u(196)
        bulbTimerNumerator = u(272)
        bulbTimerDenominator = u(276)
        apertureNumerator = u(280)
        apertureDenominator = u(284)
        exposureCompNumerator = Int32(bitPattern: u(288))
        exposureCompDenominator = u(292)
        iso = u(312)
        openAvNum = u(328)
        driveMode = u(492)
        changeable = u(504)
        writingFormat = bytes.count >= 528 ? u(524) : nil
    }

    /// A captured file is waiting to be downloaded.
    public var hasCandidate: Bool { candidateFlag == 1 && candidateHandle != 0 }

    public var isBusy: Bool {
        activity & (Self.activityShooting | Self.activityProcessing) != 0 || changeable & Self.taskChanging != 0
    }

    public var isMovieMode: Bool { activity & Self.activityMovieMode != 0 }

    /// Exposure modes 9 (B), 12 (lens B) and 20 (Astrotracer) without the
    /// camera's own Bulb timer need a held release, which this version doesn't do.
    public var needsHeldBulb: Bool {
        [9, 12, 20].contains(exposureMode) && changeable & Self.bulbTimerOn == 0
    }

    /// Drive modes 4, 5 and 6 are the continuous modes.
    public var isContinuousDrive: Bool { [4, 5, 6].contains(driveMode) }

    public var exposureModeName: String {
        let names: [UInt32: String] = [
            8: "M", 9: "B", 12: "B (lens)", 20: "Astrotracer",
        ]
        return names[exposureMode] ?? "mode \(exposureMode)"
    }

    public var apertureText: String? {
        guard apertureDenominator != 0, apertureNumerator != 0 else { return nil }
        return PentaxFormat.aperture(Double(apertureNumerator) / Double(apertureDenominator))
    }

    public var exposureCompText: String? {
        guard exposureCompDenominator != 0 else { return nil }
        return PentaxFormat.ev(Double(exposureCompNumerator) / Double(exposureCompDenominator))
    }

    /// One line for the log: the fields that matter for capture.
    public var summary: String {
        let fmt = writingFormat.map { String($0) } ?? "-"
        return String(format: "state=%u candidate=%u/0x%x activity=0x%08x expmode=%u drive=%u changeable=0x%08x iso=%u av=%u/%u ev=%d/%u openAv=%u af=%u",
                      operationState, candidateFlag, candidateHandle, activity, exposureMode, driveMode, changeable,
                      iso, apertureNumerator, apertureDenominator, exposureCompNumerator, exposureCompDenominator,
                      openAvNum, afMode) + " fmt=" + fmt
    }
}

/// Readable labels for exposure values.
public enum PentaxFormat {
    public static func aperture(_ f: Double) -> String {
        if f >= 10 || abs(f - f.rounded()) < 0.05 { return String(format: "f/%.0f", f) }
        return String(format: "f/%.1f", f)
    }

    public static func ev(_ ev: Double) -> String {
        if abs(ev) < 0.05 { return "±0.0" }
        return String(format: "%+.1f", ev)
    }

    /// Shutter speed from the 0xD00F UINT64: numerator in the low 32 bits,
    /// denominator in the high 32 bits (1/125 s is 01 00 00 00 7d 00 00 00).
    public static func shutter(_ raw: Int64) -> String {
        let bits = UInt64(bitPattern: raw)
        let num = UInt32(bits & 0xffff_ffff)
        let den = UInt32(bits >> 32)
        guard den != 0 else { return "raw \(bits)" }
        if num == 0 { return "B" }
        if den == 1 { return "\(num)\"" }
        if num == 1 { return "1/\(den)" }
        let seconds = Double(num) / Double(den)
        if seconds >= 0.3 {
            return seconds == seconds.rounded() ? String(format: "%.0f\"", seconds) : String(format: "%.1f\"", seconds)
        }
        return "1/\(Int((1 / seconds).rounded()))"
    }

    public static func shutterSeconds(_ raw: Int64) -> Double? {
        let bits = UInt64(bitPattern: raw)
        let num = Double(bits & 0xffff_ffff), den = Double(bits >> 32)
        return den == 0 ? nil : num / den
    }

    /// 0 is Auto ISO: the K-1, KP and K-3 III all list 0 first, before 100.
    public static func iso(_ v: Int64) -> String { v > 0 ? "ISO \(v)" : "ISO Auto" }

    /// ExposureBiasCompensation is in 1/1000 EV in the PTP standard. If every
    /// value the camera offers is small, it is more likely in tenths; the
    /// diagnostics log records the raw values either way.
    public static func evRaw(_ v: Int64, allowed: [Int64]) -> String {
        let maxAbs = allowed.map { abs($0) }.max() ?? abs(v)
        let divisor: Double = (maxAbs > 0 && maxAbs <= 50) ? 10 : 1000
        return ev(Double(v) / divisor)
    }
}
