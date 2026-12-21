import Foundation

/// Pentax vendor PTP operation and property codes (vendor extension 0x0000000D).
public enum PentaxOp {
    public static let setVendorMode: UInt16 = 0x9001
    public static let getLiveViewFrame: UInt16 = 0x9006
    public static let getTransferCandidateFileInfo: UInt16 = 0x900B
    public static let getCamFileOperationCommand: UInt16 = 0x900C
    public static let getTransferFileDataBlock: UInt16 = 0x900D
    public static let deleteTransferCandidate: UInt16 = 0x900E
    public static let getAllConditions: UInt16 = 0x900F
    public static let initiateCapture: UInt16 = 0x9011
    public static let terminateCapture: UInt16 = 0x9012
    public static let focusControl: UInt16 = 0x9016
    public static let focusControlNew: UInt16 = 0x9017

    /// The vendor identifier sent as the first SetVendorMode parameter.
    public static let vendorID: UInt32 = 13
}

public enum PentaxProp {
    public static let shutterSpeed: UInt16 = 0xD00F     // UINT64: numerator (low 32) / denominator (high 32)
    public static let fNumber: UInt16 = 0x5007          // UINT16, f-number × 100 (standard PTP)
    public static let extendedISO: UInt16 = 0xD01E      // UINT32 ISO
    public static let standardISO: UInt16 = 0x500F      // UINT16 ISO, fallback
    public static let exposureBias: UInt16 = 0x5010     // INT16 (standard PTP)
    public static let usbLiveViewMode: UInt16 = 0xD035  // UINT8, 1 = PC live view on
}

/// Which focus-drive command a body uses.
public enum PentaxFocusFamily: String, Sendable {
    /// 0x9016 with (amount, direction).
    case old
    /// 0x9017 with one signed displacement.
    case new
}

/// A Pentax body known to speak the vendor protocol over USB in PTP mode.
public struct PentaxModel: Sendable, Equatable {
    public var name: String
    /// Prefix of the DeviceInfo model string. Longer prefixes are checked first.
    public var modelPrefix: String
    public var usbProductID: Int
    /// Number sent as SetVendorMode parameter 2 (the same ID pktriggercord uses).
    public var modelNumber: UInt32
    public var extensionVersion: UInt32
    public var focusFamily: PentaxFocusFamily
    /// Whether this body has been seen working with PentaxTether itself.
    public var testedWithPentaxTether: Bool

    public static let usbVendorID = 0x25FB

    /// About how big one RAW file from this body is, for estimating how many
    /// more photos fit on a card: roughly 1.4 MB per megapixel, the top of what
    /// K-1 (46 to 51 MB), KP (31 to 33 MB) and K-3 Mark III (33 to 35 MB) files
    /// measured. nil for a body without a figure.
    public var typicalRawBytes: UInt64? {
        guard let megapixels = PentaxModel.megapixels[name] else { return nil }
        return UInt64(megapixels * 1_400_000)
    }

    static let megapixels: [String: Double] = [
        "K-1 Mark II": 36.4, "K-1": 36.4, "KP": 24.3, "K-3 Mark III Monochrome": 25.7,
        "K-3 Mark III": 25.7, "K-70": 24.2, "KF": 24.2, "645Z": 51.4, "K-3": 24.3,
    ]

    /// Model numbers and focus families as published by the libgphoto2 Pentax
    /// research fork (docs/pentax). The K-1, KP and K-3 Mark III rows were
    /// confirmed on hardware with PentaxTether 0.1.1 on 12 December 2026
    /// (vendor mode, capture, download); the others are still unconfirmed.
    public static let all: [PentaxModel] = [
        PentaxModel(name: "K-1 Mark II", modelPrefix: "PENTAX K-1 Mark II", usbProductID: 0x0183, modelNumber: 78400, extensionVersion: 1, focusFamily: .old, testedWithPentaxTether: false),
        PentaxModel(name: "K-1", modelPrefix: "PENTAX K-1", usbProductID: 0x0179, modelNumber: 77970, extensionVersion: 1, focusFamily: .old, testedWithPentaxTether: true),
        PentaxModel(name: "KP", modelPrefix: "PENTAX KP", usbProductID: 0x017F, modelNumber: 78380, extensionVersion: 1, focusFamily: .new, testedWithPentaxTether: true),
        PentaxModel(name: "K-3 Mark III Monochrome", modelPrefix: "PENTAX K-3 Mark III Monochrome", usbProductID: 0x018F, modelNumber: 78550, extensionVersion: 1, focusFamily: .new, testedWithPentaxTether: false),
        PentaxModel(name: "K-3 Mark III", modelPrefix: "PENTAX K-3 Mark III", usbProductID: 0x0189, modelNumber: 78420, extensionVersion: 1, focusFamily: .new, testedWithPentaxTether: true),
        PentaxModel(name: "K-70", modelPrefix: "PENTAX K-70", usbProductID: 0x017D, modelNumber: 78370, extensionVersion: 1, focusFamily: .old, testedWithPentaxTether: false),
        PentaxModel(name: "KF", modelPrefix: "PENTAX KF", usbProductID: 0x018E, modelNumber: 78520, extensionVersion: 1, focusFamily: .old, testedWithPentaxTether: false),
        PentaxModel(name: "645Z", modelPrefix: "PENTAX 645Z", usbProductID: 0x0167, modelNumber: 77840, extensionVersion: 1, focusFamily: .old, testedWithPentaxTether: false),
        PentaxModel(name: "K-3", modelPrefix: "PENTAX K-3", usbProductID: 0x0165, modelNumber: 77760, extensionVersion: 1, focusFamily: .old, testedWithPentaxTether: false),
    ]

    /// Whether the body a photo or the camera names, like "PENTAX K10D", is
    /// one of the bodies above, which connect to the app over USB.
    public static func connectsOverUSB(model: String) -> Bool {
        var name = model.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).joined(separator: " ")
        if name.uppercased().hasPrefix("RICOH ") { name = String(name.dropFirst(6)) }
        if !name.uppercased().hasPrefix("PENTAX ") { name = "PENTAX " + name }
        let lower = name.lowercased()
        return all.contains { candidate in
            let prefix = candidate.modelPrefix.lowercased()
            guard lower.hasPrefix(prefix) else { return false }
            let rest = lower.dropFirst(prefix.count)
            return rest.isEmpty || (rest.first == " " && !rest.dropFirst().hasPrefix("ii") && !rest.dropFirst().hasPrefix("mark"))
        }
    }

    /// Whether a device's name looks like a Pentax camera: "PENTAX K-5",
    /// "K10D", "K-x", "*ist DS", "645D".
    public static func looksLikePentax(deviceName: String?) -> Bool {
        guard let name = deviceName?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), !name.isEmpty else { return false }
        if name.contains("PENTAX") || name.contains("RICOH") { return true }
        return name.range(of: #"^(K-?[0-9]|K-[A-Z0-9]{1,2}( |$)|\*IST|645[A-Z]?( |$))"#, options: .regularExpression) != nil
    }

    /// The log line for a device that isn't a camera this app opens over USB.
    /// A Pentax body the app doesn't speak to (the K10D shows up with no USB
    /// vendor ID at all) gets a note that its files still work.
    public static func ignoredDeviceNote(name: String?, usbVendorID: Int) -> String {
        let shown = name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? "\"\(name!.trimmingCharacters(in: .whitespacesAndNewlines))\"" : "This device"
        if looksLikePentax(deviceName: name) {
            return "\(shown) looks like a Pentax camera that this app can't connect to over USB. Its photos can still be dropped on Camera Info, Hot Pixel Check, Sensor Dust Check and Camera Health Log."
        }
        if usbVendorID == 0 {
            return "\(shown) gave no USB maker ID, so it isn't a camera this app can connect to. If it is an older Pentax, its photos can still be dropped on Camera Info, Hot Pixel Check, Sensor Dust Check and Camera Health Log."
        }
        return "Not a Pentax/Ricoh camera; ignoring it"
    }

    /// Finds the body from the DeviceInfo model string (as IMAGE Transmitter 2
    /// does), falling back to the USB product ID when the string is unknown.
    /// "PENTAX K-3 II" must not match "PENTAX K-3", so a prefix only counts when
    /// the next character is the end of the string or a space that isn't
    /// followed by a generation suffix we don't know.
    public static func identify(deviceModel: String?, usbProductID: Int?) -> PentaxModel? {
        if let model = deviceModel?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
            let sorted = all.sorted { $0.modelPrefix.count > $1.modelPrefix.count }
            for candidate in sorted where model.hasPrefix(candidate.modelPrefix) {
                let rest = model.dropFirst(candidate.modelPrefix.count)
                if rest.isEmpty { return candidate }
                if rest.first == " " && !rest.dropFirst().hasPrefix("II") && !rest.dropFirst().hasPrefix("Mark") {
                    return candidate
                }
            }
            // An unfamiliar model string: product IDs are unique per body, so trust
            // the ID only when the string doesn't name a different listed body.
            guard let pid = usbProductID, let byID = all.first(where: { $0.usbProductID == pid }) else { return nil }
            let namesOther = all.contains { $0.usbProductID != pid && model.hasPrefix($0.modelPrefix) }
            return namesOther ? nil : byID
        }
        if let pid = usbProductID { return all.first { $0.usbProductID == pid } }
        return nil
    }
}
