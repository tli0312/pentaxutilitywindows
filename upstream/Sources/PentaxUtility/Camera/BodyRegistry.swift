import Foundation
import ImageKit
import PTPKit
import ToolKit

/// The camera bodies seen on this Mac, their names, and which older history
/// goes with which. Saved in Application Support/PentaxUtility/Bodies.json.
@MainActor
final class BodyRegistry: ObservableObject {
    @Published private(set) var directory = BodyDirectory()
    @Published private(set) var message: String?

    private static var file: URL { BodySalt.bodiesFile }

    init() {
        load()
    }

    /// Notes a body seen now, from the camera or a photo.
    func note(_ id: String?, model: String) {
        guard let id, !id.isEmpty else { return }
        var updated = directory
        if updated.note(id: id, model: model, at: Date()) {
            directory = updated
            save()
        }
    }

    /// Makes `other` a second ID of `id`'s body.
    func link(_ other: String, to id: String) {
        var updated = directory
        updated.link(other, to: id)
        if updated != directory {
            directory = updated
            save()
        }
    }

    func setNickname(_ name: String, for id: String) {
        var updated = directory
        updated.setNickname(name, for: id)
        if updated != directory {
            directory = updated
            save()
        }
    }

    /// Gives a model's history from before 0.9.6 to one of its bodies.
    func setOlderHistoryOwner(_ id: String, model: String) {
        var updated = directory
        updated.olderHistoryOwner[HealthLog.bodyKey(model)] = updated.canonical(id)
        if updated != directory {
            directory = updated
            save()
        }
    }

    func groupKey(model: String, bodyID: String?) -> String {
        directory.groupKey(model: model, bodyID: bodyID)
    }

    func name(model: String, bodyID: String?) -> String {
        directory.name(model: model, bodyID: bodyID)
    }

    // MARK: Saving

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
    }

    private func load() {
        directory = BodySalt.loadBodies()
    }
}
