import CryptoKit
import Foundation

/// A camera's serial number, read from the camera or a photo. Its text never
/// shows when the value is printed, logged or dumped, so it can't slip into a
/// log or a report; read `value` only to make a body ID.
public struct CameraSerial: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let value: String

    public init(_ value: String) { self.value = value }

    public var description: String { "(serial number hidden)" }
    public var debugDescription: String { "(serial number hidden)" }
    public var customMirror: Mirror { Mirror(self, children: [Mirror.Child]()) }
}

/// Tells camera bodies of the same model apart without keeping the serial
/// number. The serial goes through a keyed hash (HMAC-SHA256) whose key is a
/// random salt made once on each Mac and kept there. The ID can't be turned
/// back into the serial, and the same camera gets another ID on another Mac.
public enum BodyIdentity {
    /// The serial as the hash sees it: letters and digits only, in capitals,
    /// without leading zeros, so "0001234567 " from one source and "1234567"
    /// from another give the same ID. nil when nothing usable is left, like a
    /// blank or all-zero serial.
    public static func normalizedSerial(_ serial: String) -> String? {
        let kept = serial.uppercased().unicodeScalars.filter {
            $0.isASCII && CharacterSet.alphanumerics.contains($0)
        }
        var text = String(String.UnicodeScalarView(kept))
        while text.hasPrefix("0") { text.removeFirst() }
        guard text.count >= 3, text.count <= 32 else { return nil }
        return text
    }

    /// True when a serial read from a file looks like one: printable ASCII
    /// that leaves a usable serial.
    public static func isPlausibleSerial(_ text: String) -> Bool {
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7F }) else { return false }
        return normalizedSerial(text) != nil
    }

    /// The body ID: the first 12 hex digits (48 bits) of HMAC-SHA256 of the
    /// normalized serial, keyed with `salt`. Plenty to tell one owner's bodies
    /// apart. nil without a usable serial or salt.
    public static func bodyID(serial: String, salt: Data) -> String? {
        guard !salt.isEmpty, let normalized = normalizedSerial(serial) else { return nil }
        let code = HMAC<SHA256>.authenticationCode(for: Data(normalized.utf8), using: SymmetricKey(data: salt))
        return Array(code).prefix(6).map { byte -> String in
            let hex = String(byte, radix: 16)
            return hex.count == 1 ? "0" + hex : hex
        }.joined()
    }

    /// A new random salt, 32 bytes.
    public static func makeSalt() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }
}

/// One camera body the app has seen, known by its body ID.
public struct CameraBody: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// The model as the camera or a photo names it, like "PENTAX K-1".
    public var model: String
    /// A name you give it, like "Main K-1". nil until you do.
    public var nickname: String?
    public var firstSeen: Date

    public init(id: String, model: String, nickname: String? = nil, firstSeen: Date) {
        self.id = id
        self.model = model
        self.nickname = nickname
        self.firstSeen = firstSeen
    }
}

/// The bodies the app has seen, and which history belongs to which. Saved
/// histories carry the body ID; entries from before 0.9.6 carry only the
/// model, and go with the body chosen as their owner, at first the first body
/// of that model seen.
public struct BodyDirectory: Codable, Sendable, Equatable {
    public var bodies: [CameraBody] = []
    /// A second ID for a body, pointing at its main one. Used when the camera
    /// reports its serial over USB differently from how it writes it in photos.
    public var aliases: [String: String] = [:]
    /// The owner of each model's older history, by model key
    /// (`HealthLog.bodyKey`) to body ID.
    public var olderHistoryOwner: [String: String] = [:]

    public init() {}

    /// The main ID for `id`.
    public func canonical(_ id: String) -> String { aliases[id] ?? id }

    public func body(_ id: String) -> CameraBody? {
        let main = canonical(id)
        return bodies.first { $0.id == main }
    }

    /// Bodies of one model, by model key, in the order they were first seen.
    public func bodies(ofModel modelKey: String) -> [CameraBody] {
        bodies.filter { HealthLog.bodyKey($0.model) == modelKey }.sorted { $0.firstSeen < $1.firstSeen }
    }

    /// Notes a body. The first body of a model becomes the owner of that
    /// model's older history. Returns true when anything changed.
    @discardableResult
    public mutating func note(id: String, model: String, at date: Date) -> Bool {
        let main = canonical(id)
        if let index = bodies.firstIndex(where: { $0.id == main }) {
            if bodies[index].model.trimmingCharacters(in: .whitespaces).isEmpty, !model.isEmpty {
                bodies[index].model = model
                return true
            }
            return false
        }
        bodies.append(CameraBody(id: main, model: model, firstSeen: date))
        let key = HealthLog.bodyKey(model)
        if olderHistoryOwner[key] == nil { olderHistoryOwner[key] = main }
        return true
    }

    /// Makes `other` a second ID of `id`, as when the photos of a camera give
    /// one ID and its USB connection another. A body noted under `other` is
    /// folded into `id`'s, keeping its name if `id`'s has none.
    public mutating func link(_ other: String, to id: String) {
        let main = canonical(id)
        guard other != main, canonical(other) != main else { return }
        aliases[other] = main
        for (key, value) in aliases where value == other { aliases[key] = main }
        if let index = bodies.firstIndex(where: { $0.id == other }) {
            let folded = bodies.remove(at: index)
            if let target = bodies.firstIndex(where: { $0.id == main }) {
                if bodies[target].nickname == nil { bodies[target].nickname = folded.nickname }
                bodies[target].firstSeen = min(bodies[target].firstSeen, folded.firstSeen)
            } else {
                bodies.append(CameraBody(id: main, model: folded.model, nickname: folded.nickname, firstSeen: folded.firstSeen))
            }
        }
        for (key, value) in olderHistoryOwner where value == other { olderHistoryOwner[key] = main }
    }

    /// Names a body; an empty name takes the name away.
    public mutating func setNickname(_ name: String, for id: String) {
        let main = canonical(id)
        guard let index = bodies.firstIndex(where: { $0.id == main }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        bodies[index].nickname = trimmed.isEmpty ? nil : String(trimmed.prefix(40))
    }

    /// Which history something belongs to: "body:<id>" for a body, or
    /// "model:<key>" for older entries of a model with no body seen yet.
    public func groupKey(model: String, bodyID: String?) -> String {
        if let bodyID, !bodyID.isEmpty { return "body:" + canonical(bodyID) }
        let key = HealthLog.bodyKey(model)
        if let owner = olderHistoryOwner[key] { return "body:" + canonical(owner) }
        return "model:" + key
    }

    /// The body a group key stands for, if it is one.
    public func body(forGroup key: String) -> CameraBody? {
        guard key.hasPrefix("body:") else { return nil }
        return body(String(key.dropFirst(5)))
    }

    /// The name to show for a group: the body's own name, else the model, with
    /// a number when there are two or more bodies of that model.
    public func name(forGroup key: String, model: String) -> String {
        guard let body = body(forGroup: key) else { return HealthLog.displayName(model) }
        if let nickname = body.nickname, !nickname.isEmpty { return nickname }
        let name = HealthLog.displayName(body.model.isEmpty ? model : body.model)
        let same = bodies(ofModel: HealthLog.bodyKey(body.model))
        if same.count > 1, let index = same.firstIndex(where: { $0.id == body.id }) {
            return "\(name) (\(index + 1))"
        }
        return name
    }

    public func name(model: String, bodyID: String?) -> String {
        name(forGroup: groupKey(model: model, bodyID: bodyID), model: model)
    }
}
