// Routes the app's JSON commands to the parts of the core: the session and
// each tool. See docs/BRIDGE.md.

import Foundation

@CoreActor
public final class Core {
    public static let shared = Core()
    private var parts: [String: CorePart] = [:]
    private var started = false

    private init() {}

    public func register(_ part: CorePart) { parts[part.partName] = part }

    /// Makes every part and starts looking for a camera.
    public func start() {
        guard !started else { return }
        started = true
        let session = Session.shared
        register(session)
        register(session.bodies)
        for part in ToolRegistry.makeAll(session) { register(part) }
        session.start()
        for part in parts.values where part !== session { part.publish() }
    }

    /// {"part": "...", "action": "...", "args": {...}}
    public func command(_ json: String) {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let partName = object["part"] as? String, let action = object["action"] as? String else {
            Session.shared.record("Couldn't read a command from the app: \(json.prefix(200))")
            return
        }
        let args = Args(object["args"] as? [String: Any] ?? [:])
        if partName == "core" {
            switch action {
            case "start": start()
            case "publishAll": parts.values.forEach { $0.publish() }
            default: break
            }
            return
        }
        guard let part = parts[partName] else {
            Session.shared.record("No part named \(partName) for \(action)")
            return
        }
        part.handle(action, args)
    }

    public func shutdown() async {
        await Session.shared.shutdown()
    }
}

/// Makes each tool's model. Filled in as the tools are ported.
@CoreActor
public enum ToolRegistry {
    public static func makeAll(_ session: Session) -> [CorePart] {
        ToolModels.all(session)
    }
}
