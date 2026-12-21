import Foundation
import ImageKit
import PTPKit

/// The key for body IDs: 32 random bytes made the first time they are
/// needed and kept in Application Support/PentaxUtility/BodySalt, readable
/// only by you. The serial number itself is never saved; only the ID made
/// from it with this key is. Deleting the file gives every camera a new ID,
/// so their histories start again under the new one.
///
/// Every app on this engine uses the same key, so a body has the same ID in
/// each of them. (Moved from the app to ToolKit in 0.9.8.)
public enum BodySalt {
    public static let value: Data = load()

    /// Application Support/PentaxUtility, where the key and the camera list are kept.
    public static let folder: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("PentaxUtility", isDirectory: true)
    }()

    public static var file: URL { folder.appendingPathComponent("BodySalt") }

    /// The camera list (names and nicknames) PentaxUtility keeps.
    public static var bodiesFile: URL { folder.appendingPathComponent("Bodies.json") }

    private static func load() -> Data {
        if let data = try? Data(contentsOf: file), data.count >= 16 { return data }
        let salt = BodyIdentity.makeSalt()
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Made readable by you alone before the key goes in.
        if fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) {
            try? salt.write(to: file)
        }
        return salt
    }

    /// The body ID for a serial read from a photo.
    public static func bodyID(_ serial: CameraSerial?) -> String? {
        serial.flatMap { BodyIdentity.bodyID(serial: $0.value, salt: value) }
    }

    /// The body ID for a serial the camera gave over USB.
    public static func bodyID(_ serial: USBSerialNumber?) -> String? {
        serial.flatMap { BodyIdentity.bodyID(serial: $0.value, salt: value) }
    }

    /// The saved camera list, read only. Empty when there is none yet.
    public static func loadBodies() -> BodyDirectory {
        guard let data = try? Data(contentsOf: bodiesFile) else { return BodyDirectory() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(BodyDirectory.self, from: data)) ?? BodyDirectory()
    }
}
