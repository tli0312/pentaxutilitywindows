import Foundation
import ImageKit

/// The files of one test shot, as they come from the camera. With RAW+JPEG
/// the camera sends two files of the same name, the JPEG first and the RAW a
/// few seconds later (about 3.5 s for a K-1 DNG), so a tool that moves on
/// after the first file takes the late RAW for its next shot. In 0.9.9 Star
/// Focus Meter did just that: each reading went to the wrong focus position.
public struct ShotFiles: Sendable {
    /// What the camera is set to save, from its writing format.
    public enum Expect: Sendable, Equatable {
        case one
        case pair
        /// The camera didn't say: wait a little for a partner.
        case unknown
    }

    public enum Outcome: Sendable, Equatable {
        /// The file belongs to an earlier shot, or isn't this shot's.
        case ignored
        /// More of this shot is still to come.
        case waiting
        /// Every file of this shot is in.
        case complete
    }

    public let expect: Expect
    public private(set) var files: [URL] = []
    /// The camera's name for the shot, without the extension.
    public private(set) var name: String?
    /// Names of shots already finished, whose late files are passed over.
    public private(set) var earlier: Set<String>

    public init(expect: Expect, earlier: Set<String> = []) {
        self.expect = expect
        self.earlier = earlier
    }

    /// From the camera's writing format: 0 JPEG, 1 RAW, 2 RAW+JPEG.
    public static func expect(writingFormat: UInt32?) -> Expect {
        switch writingFormat {
        case 0?, 1?: return .one
        case 2?: return .pair
        default: return .unknown
        }
    }

    public static func name(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent.uppercased()
    }

    /// Adds a file of the shot. `cameraName` is the name the camera gave
    /// it, for a file that was renamed when it was moved into a series
    /// folder (IMGP0001-2.JPG); by default, the file's own name.
    public mutating func add(_ url: URL, cameraName: URL? = nil) -> Outcome {
        let base = Self.name(of: cameraName ?? url)
        if earlier.contains(base) { return .ignored }
        if let name, name != base { return .ignored }
        name = base
        if !files.contains(url) { files.append(url) }
        return isComplete ? .complete : .waiting
    }

    public var hasRaw: Bool { files.contains { ImageFormats.isRaw($0) } }
    public var hasOther: Bool { files.contains { !ImageFormats.isRaw($0) } }

    public var isComplete: Bool {
        switch expect {
        case .one: return !files.isEmpty
        case .pair: return hasRaw && hasOther
        case .unknown: return hasRaw && hasOther
        }
    }

    /// The file to measure: the JPEG when there is one, since it opens much
    /// faster, or else the first file.
    public var forMeasuring: URL? {
        files.first { !ImageFormats.isRaw($0) } ?? files.first
    }

    /// The RAW file when there is one, for measuring detail the JPEG's
    /// sharpening and compression would change, or else the first file.
    public var rawFirst: URL? {
        files.first { ImageFormats.isRaw($0) } ?? files.first
    }

    /// Starts the next shot, passing over any late file of this one.
    public func next(expect: Expect) -> ShotFiles {
        var done = earlier
        if let name { done.insert(name) }
        return ShotFiles(expect: expect, earlier: done)
    }
}
