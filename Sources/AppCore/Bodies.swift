// The camera bodies seen on this PC, their names, and which older history
// goes with which, ported from the Mac's Camera/BodyRegistry.swift.

import Foundation
import ImageKit
import PTPKit
import ToolKit

@CoreActor
public final class BodyRegistry: CorePart {
    public let partName = "bodies"
    public private(set) var directory = BodyDirectory()
    public private(set) var message: String?

    private static var file: URL { BodySalt.bodiesFile }

    init() { directory = BodySalt.loadBodies() }

    public func note(_ id: String?, model: String) {
        guard let id, !id.isEmpty else { return }
        var updated = directory
        if updated.note(id: id, model: model, at: Date()) {
            directory = updated
            save()
        }
    }

    public func link(_ other: String, to id: String) {
        var updated = directory
        updated.link(other, to: id)
        if updated != directory { directory = updated; save() }
    }

    public func setNickname(_ name: String, for id: String) {
        var updated = directory
        updated.setNickname(name, for: id)
        if updated != directory { directory = updated; save() }
    }

    public func setOlderHistoryOwner(_ id: String, model: String) {
        var updated = directory
        updated.olderHistoryOwner[HealthLog.bodyKey(model)] = updated.canonical(id)
        if updated != directory { directory = updated; save() }
    }

    public func groupKey(model: String, bodyID: String?) -> String { directory.groupKey(model: model, bodyID: bodyID) }
    public func name(model: String, bodyID: String?) -> String { directory.name(model: model, bodyID: bodyID) }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: BodySalt.folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            try encoder.encode(directory).write(to: Self.file, options: .atomic)
        } catch {
            message = "Couldn't save the camera list: \(error.localizedDescription)"
        }
        publish()
    }

    // MARK: Bridge

    struct BodyRow: Encodable {
        let id: String
        let model: String
        let nickname: String?
        let name: String
        let groupKey: String
        let firstSeen: Date
    }

    struct State: Encodable {
        let bodies: [BodyRow]
        let message: String?
    }

    public func handle(_ action: String, _ args: Args) {
        switch action {
        case "setNickname":
            if let id = args.string("id") { setNickname(args.string("name") ?? "", for: id) }
        case "setOlderHistoryOwner":
            if let id = args.string("id"), let model = args.string("model") { setOlderHistoryOwner(id, model: model) }
        case "link":
            if let other = args.string("other"), let id = args.string("id") { link(other, to: id) }
        default: break
        }
    }

    public func publish() {
        let rows = directory.bodies.map { body in
            BodyRow(id: body.id, model: body.model, nickname: body.nickname,
                    name: directory.name(model: body.model, bodyID: body.id),
                    groupKey: directory.groupKey(model: body.model, bodyID: body.id), firstSeen: body.firstSeen)
        }
        EventSink.shared.send("state", part: partName, value: State(bodies: rows, message: message))
    }
}
