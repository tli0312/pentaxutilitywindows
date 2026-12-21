// User settings, as the Mac's App/AppSettings.swift keeps them, saved as JSON
// in %APPDATA%\PentaxUtility\settings.json. The keys and defaults match the
// Mac app's.

import CameraKitWin
import Foundation

public struct SettingsValues: Codable, Sendable, Equatable {
    public var folderPath: String
    public var autofocusOnCapture = true
    public var reverseFocus = false
    public var verboseLogging = false
    public var blockSizeKB = 2048
    public var intervalSeconds = 10
    public var intervalCount = 10
    /// Live View: "off", "thirds" or "fine".
    public var liveViewGrid = "thirds"
    public var liveViewPeaking = false
    /// FocusPeaking.Level raw value: 0 low, 1 medium, 2 high.
    public var liveViewPeakingLevel = 1
    public var liveViewHistogram = true
    /// Focus check magnification: 1 or 2.
    public var focusCheckZoom = 1
    /// Set the camera's clock to the PC's each time a camera connects.
    public var setClockOnConnect = false
    /// The viewer's choices (Viewer/ViewerSettings.swift on the Mac).
    public var viewerFollowNewest = true
    public var viewerPreferRaw = false
    public var viewerShowInfo = true
    public var viewerKeepAwake = true
    /// Focus Stacking's stacking app, as a path to its .exe.
    public var stackingAppPath: String?

    public init(folderPath: String) { self.folderPath = folderPath }

    /// Reads what is there and keeps the defaults for anything missing.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = SettingsValues(folderPath: AppSettings.defaultFolder())
        func value<T: Decodable>(_ key: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? def }
        folderPath = value(.folderPath, fallback.folderPath)
        autofocusOnCapture = value(.autofocusOnCapture, fallback.autofocusOnCapture)
        reverseFocus = value(.reverseFocus, fallback.reverseFocus)
        verboseLogging = value(.verboseLogging, fallback.verboseLogging)
        blockSizeKB = value(.blockSizeKB, fallback.blockSizeKB)
        intervalSeconds = value(.intervalSeconds, fallback.intervalSeconds)
        intervalCount = value(.intervalCount, fallback.intervalCount)
        liveViewGrid = value(.liveViewGrid, fallback.liveViewGrid)
        liveViewPeaking = value(.liveViewPeaking, fallback.liveViewPeaking)
        liveViewPeakingLevel = value(.liveViewPeakingLevel, fallback.liveViewPeakingLevel)
        liveViewHistogram = value(.liveViewHistogram, fallback.liveViewHistogram)
        focusCheckZoom = value(.focusCheckZoom, fallback.focusCheckZoom) == 2 ? 2 : 1
        setClockOnConnect = value(.setClockOnConnect, fallback.setClockOnConnect)
        viewerFollowNewest = value(.viewerFollowNewest, fallback.viewerFollowNewest)
        viewerPreferRaw = value(.viewerPreferRaw, fallback.viewerPreferRaw)
        viewerShowInfo = value(.viewerShowInfo, fallback.viewerShowInfo)
        viewerKeepAwake = value(.viewerKeepAwake, fallback.viewerKeepAwake)
        stackingAppPath = try? c.decodeIfPresent(String.self, forKey: .stackingAppPath)
    }
}

@CoreActor
public final class AppSettings {
    public private(set) var values: SettingsValues
    private let file: URL

    public init(file: URL = AppFolders.support.appendingPathComponent("settings.json")) {
        self.file = file
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(SettingsValues.self, from: data) {
            values = saved
        } else {
            values = SettingsValues(folderPath: AppSettings.defaultFolder())
        }
    }

    public var folderURL: URL { URL(fileURLWithPath: values.folderPath, isDirectory: true) }

    public func update(_ change: (inout SettingsValues) -> Void) {
        change(&values)
        save()
    }

    /// Applies settings sent by the app as JSON, keeping anything not sent.
    public func apply(_ args: Args) {
        update { v in
            if let s = args.string("folderPath"), !s.isEmpty { v.folderPath = s }
            if let b = args.bool("autofocusOnCapture") { v.autofocusOnCapture = b }
            if let b = args.bool("reverseFocus") { v.reverseFocus = b }
            if let b = args.bool("verboseLogging") { v.verboseLogging = b }
            if let i = args.int("blockSizeKB") { v.blockSizeKB = max(64, i) }
            if let i = args.int("intervalSeconds") { v.intervalSeconds = max(2, i) }
            if let i = args.int("intervalCount") { v.intervalCount = max(1, i) }
            if let s = args.string("liveViewGrid") { v.liveViewGrid = s }
            if let b = args.bool("liveViewPeaking") { v.liveViewPeaking = b }
            if let i = args.int("liveViewPeakingLevel") { v.liveViewPeakingLevel = min(2, max(0, i)) }
            if let b = args.bool("liveViewHistogram") { v.liveViewHistogram = b }
            if let i = args.int("focusCheckZoom") { v.focusCheckZoom = i == 2 ? 2 : 1 }
            if let b = args.bool("setClockOnConnect") { v.setClockOnConnect = b }
            if let b = args.bool("viewerFollowNewest") { v.viewerFollowNewest = b }
            if let b = args.bool("viewerPreferRaw") { v.viewerPreferRaw = b }
            if let b = args.bool("viewerShowInfo") { v.viewerShowInfo = b }
            if let b = args.bool("viewerKeepAwake") { v.viewerKeepAwake = b }
            if let s = args.string("stackingAppPath") { v.stackingAppPath = s.isEmpty ? nil : s }
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(values) { try? data.write(to: file, options: .atomic) }
    }

    /// Pictures\Temp in the user's folder, as on the Mac (~/Pictures/Temp).
    nonisolated public static func defaultFolder() -> String {
        let home = ProcessInfo.processInfo.environment["USERPROFILE"] ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Pictures", isDirectory: true)
            .appendingPathComponent("Temp", isDirectory: true).path
    }
}
