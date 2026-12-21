// Everything the app shows reaches the WinUI side as JSON events through one
// C callback, and everything it asks for comes back as JSON commands. The
// formats are listed in docs/BRIDGE.md.

import Foundation

public typealias EventCallback = @convention(c) (UnsafePointer<CChar>?) -> Void

public final class EventSink: @unchecked Sendable {
    public static let shared = EventSink()
    private let lock = NSLock()
    private var callback: EventCallback?
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return e
    }()
    /// Events sent before the app set its callback (tests read these).
    public private(set) var unsent: [String] = []

    public func setCallback(_ callback: EventCallback?) {
        lock.lock()
        self.callback = callback
        lock.unlock()
    }

    public func send(json: String) {
        lock.lock()
        let cb = callback
        if cb == nil {
            unsent.append(json)
            if unsent.count > 200 { unsent.removeFirst(unsent.count - 200) }
        }
        lock.unlock()
        json.withCString { cb?($0) }
    }

    /// {"event": name, "part": part, "value": value}
    public func send<T: Encodable>(_ event: String, part: String? = nil, value: T) {
        struct Envelope<V: Encodable>: Encodable {
            let event: String
            let part: String?
            let value: V
        }
        guard let data = try? encoder.encode(Envelope(event: event, part: part, value: value)),
              let text = String(data: data, encoding: .utf8) else { return }
        send(json: text)
    }

    public func log(_ line: String) { send("log", value: line) }
}

/// The arguments of a command, from JSON.
public struct Args: @unchecked Sendable {
    public let values: [String: Any]

    public init(_ values: [String: Any] = [:]) { self.values = values }

    public func string(_ key: String) -> String? { values[key] as? String }
    public func bool(_ key: String) -> Bool? { (values[key] as? NSNumber)?.boolValue ?? values[key] as? Bool }
    public func int(_ key: String) -> Int? { (values[key] as? NSNumber)?.intValue ?? values[key] as? Int }
    public func double(_ key: String) -> Double? { (values[key] as? NSNumber)?.doubleValue ?? values[key] as? Double }
    public func strings(_ key: String) -> [String] { (values[key] as? [Any])?.compactMap { $0 as? String } ?? [] }
    public func doubles(_ key: String) -> [Double] { (values[key] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? [] }
    public func url(_ key: String) -> URL? { string(key).map { URL(fileURLWithPath: $0) } }
    public func urls(_ key: String) -> [URL] { strings(key).map { URL(fileURLWithPath: $0) } }
    public func point(_ x: String = "x", _ y: String = "y") -> CGPoint? {
        guard let px = double(x), let py = double(y) else { return nil }
        return CGPoint(x: px, y: py)
    }
}

/// A part of the app that takes commands and publishes its state.
@CoreActor
public protocol CorePart: AnyObject {
    var partName: String { get }
    func handle(_ action: String, _ args: Args)
    func publish()
}
