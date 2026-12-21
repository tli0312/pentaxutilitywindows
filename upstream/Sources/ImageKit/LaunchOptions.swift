import Foundation

/// Options given when the app is started from Terminal, so it can stand in for
/// fullscreen.sh:
///
///     open -a "Tether Viewer" --args ~/Pictures/Temp -w
///
///     FOLDER / --folder PATH   folder to watch for this run (not saved)
///     -w, --wait               show only photos that arrive after launch
///                              (a number after -w, fullscreen.sh's poll interval, is accepted and ignored)
///     -l, --loop, --follow     show the newest photo now, then each new one
///     --fullscreen / --windowed
///     --display N              start on display N (1 = first in the Display menu)
public struct LaunchOptions: Equatable, Sendable {
    public var folder: String?
    public var waitForNext: Bool?
    public var fullScreen: Bool?
    public var displayIndex: Int?

    public init(folder: String? = nil, waitForNext: Bool? = nil, fullScreen: Bool? = nil, displayIndex: Int? = nil) {
        self.folder = folder
        self.waitForNext = waitForNext
        self.fullScreen = fullScreen
        self.displayIndex = displayIndex
    }

    /// `arguments` excludes the program name.
    public static func parse(_ arguments: [String]) -> LaunchOptions {
        var options = LaunchOptions()
        var i = 0
        func next() -> String? { i + 1 < arguments.count ? arguments[i + 1] : nil }

        while i < arguments.count {
            let arg = arguments[i]
            switch arg {
            case "-w", "--wait":
                options.waitForNext = true
                if let n = next(), Double(n) != nil { i += 1 }
            case "-l", "--loop", "--follow":
                options.waitForNext = false
            case "--folder":
                if let n = next() { options.folder = expand(n); i += 1 }
            case "--fullscreen":
                options.fullScreen = true
            case "--windowed":
                options.fullScreen = false
            case "--display":
                if let n = next(), let value = Int(n), value >= 1 { options.displayIndex = value; i += 1 }
            default:
                if arg.hasPrefix("-psn_") {
                    // Process serial number some launchers add.
                } else if arg.hasPrefix("-NS") || arg.hasPrefix("-Apple") {
                    // AppKit defaults passed as "-Key value", e.g. by Xcode.
                    if let n = next(), !n.hasPrefix("-") { i += 1 }
                } else if !arg.hasPrefix("-") {
                    options.folder = expand(arg)
                }
                // Other unknown flags are ignored.
            }
            i += 1
        }
        return options
    }

    static func expand(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}
