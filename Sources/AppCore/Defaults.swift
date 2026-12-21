// A small stand-in for UserDefaults, kept as JSON in the app's settings
// folder, so the tool models keep the Mac's keys and code as they are.

import CameraKitWin
import Foundation

public final class Defaults: @unchecked Sendable {
    public static let standard = Defaults(file: AppFolders.support.appendingPathComponent("defaults.json"))

    private let file: URL
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    public init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            values = object
        }
    }

    public func object(forKey key: String) -> Any? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    public func set(_ value: Any?, forKey key: String) {
        lock.lock()
        if let value { values[key] = value } else { values.removeValue(forKey: key) }
        let snapshot = values
        lock.unlock()
        save(snapshot)
    }

    public func removeObject(forKey key: String) { set(nil, forKey: key) }

    public func string(forKey key: String) -> String? { object(forKey: key) as? String }
    public func bool(forKey key: String) -> Bool { (object(forKey: key) as? NSNumber)?.boolValue ?? (object(forKey: key) as? Bool) ?? false }
    public func integer(forKey key: String) -> Int { (object(forKey: key) as? NSNumber)?.intValue ?? (object(forKey: key) as? Int) ?? 0 }
    public func double(forKey key: String) -> Double { (object(forKey: key) as? NSNumber)?.doubleValue ?? (object(forKey: key) as? Double) ?? 0 }
    public func data(forKey key: String) -> Data? {
        (object(forKey: key) as? String).flatMap { Data(base64Encoded: $0) }
    }
    public func set(data: Data, forKey key: String) { set(data.base64EncodedString(), forKey: key) }

    private func save(_ snapshot: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(snapshot),
              let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
