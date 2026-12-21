import Foundation

/// User settings, stored in this app's own preferences.
@MainActor
final class AppSettings: ObservableObject {
    /// Where PentaxTether and Tether Viewer kept their settings. Read once, so
    /// the first launch of PentaxUtility saves to the same folder as before.
    static let pentaxTetherDomain = "local.pentaxtether.PentaxTether"
    static let tetherViewerDomain = "local.pentaxtether.TetherViewer"

    private let defaults = UserDefaults.standard

    @Published var folderPath: String { didSet { defaults.set(folderPath, forKey: "saveFolderPath") } }
    @Published var autofocusOnCapture: Bool { didSet { defaults.set(autofocusOnCapture, forKey: "autofocusOnCapture") } }
    @Published var reverseFocus: Bool { didSet { defaults.set(reverseFocus, forKey: "reverseFocus") } }
    @Published var verboseLogging: Bool { didSet { defaults.set(verboseLogging, forKey: "verboseLogging") } }
    @Published var blockSizeKB: Int { didSet { defaults.set(blockSizeKB, forKey: "blockSizeKB") } }
    @Published var intervalSeconds: Int { didSet { defaults.set(intervalSeconds, forKey: "intervalSeconds") } }
    @Published var intervalCount: Int { didSet { defaults.set(intervalCount, forKey: "intervalCount") } }
    /// Live View: "off", "thirds" or "fine".
    @Published var liveViewGrid: String { didSet { defaults.set(liveViewGrid, forKey: "liveViewGrid") } }
    @Published var liveViewPeaking: Bool { didSet { defaults.set(liveViewPeaking, forKey: "liveViewPeaking") } }
    /// FocusPeaking.Level raw value: 0 low, 1 medium, 2 high.
    @Published var liveViewPeakingLevel: Int { didSet { defaults.set(liveViewPeakingLevel, forKey: "liveViewPeakingLevel") } }
    @Published var liveViewHistogram: Bool { didSet { defaults.set(liveViewHistogram, forKey: "liveViewHistogram") } }
    /// Focus check magnification: 1 (one photo pixel per screen point) or 2.
    @Published var focusCheckZoom: Int { didSet { defaults.set(focusCheckZoom, forKey: "focusCheckZoom") } }
    /// Set the camera's clock to the Mac's each time a camera connects.
    @Published var setClockOnConnect: Bool { didSet { defaults.set(setClockOnConnect, forKey: "setClockOnConnect") } }

    init() {
        folderPath = defaults.string(forKey: "saveFolderPath") ?? AppSettings.earlierFolder()
        autofocusOnCapture = defaults.object(forKey: "autofocusOnCapture") as? Bool ?? true
        reverseFocus = defaults.bool(forKey: "reverseFocus")
        verboseLogging = defaults.bool(forKey: "verboseLogging")
        let kb = defaults.integer(forKey: "blockSizeKB")
        blockSizeKB = kb > 0 ? kb : 2048
        let seconds = defaults.integer(forKey: "intervalSeconds")
        intervalSeconds = seconds > 0 ? seconds : 10
        let count = defaults.integer(forKey: "intervalCount")
        intervalCount = count > 0 ? count : 10
        liveViewGrid = defaults.string(forKey: "liveViewGrid") ?? "thirds"
        liveViewPeaking = defaults.bool(forKey: "liveViewPeaking")
        liveViewPeakingLevel = defaults.object(forKey: "liveViewPeakingLevel") as? Int ?? 1
        liveViewHistogram = defaults.object(forKey: "liveViewHistogram") as? Bool ?? true
        let zoom = defaults.integer(forKey: "focusCheckZoom")
        focusCheckZoom = zoom == 2 ? 2 : 1
        setClockOnConnect = defaults.bool(forKey: "setClockOnConnect")
    }

    var folderURL: URL { URL(fileURLWithPath: (folderPath as NSString).expandingTildeInPath, isDirectory: true) }

    /// The save folder from PentaxTether, or else the folder Tether Viewer
    /// watched, or else ~/Pictures/Temp.
    static func earlierFolder() -> String {
        if let path = UserDefaults(suiteName: pentaxTetherDomain)?.string(forKey: "saveFolderPath"), !path.isEmpty {
            return path
        }
        if let path = UserDefaults(suiteName: tetherViewerDomain)?.string(forKey: "folderPath"), !path.isEmpty {
            return path
        }
        return (NSHomeDirectory() as NSString).appendingPathComponent("Pictures/Temp")
    }
}
