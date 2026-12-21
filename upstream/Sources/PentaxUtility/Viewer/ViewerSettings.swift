import AppKit
import ImageKit

enum StartMode: String {
    /// Show the newest photo already in the folder.
    case newest
    /// Show nothing until a new photo arrives.
    case waitForNext
}

/// The viewer window's remembered choices, kept in the app's preferences
/// (UserDefaults). The keys start with "viewer." so they can't clash with the
/// rest of the app. The folder isn't kept here: the viewer always shows the
/// app's save folder.
struct ViewerSettings {
    private let defaults = UserDefaults.standard

    var startMode: StartMode {
        get { StartMode(rawValue: defaults.string(forKey: "viewer.startMode") ?? "") ?? .newest }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "viewer.startMode") }
    }

    var pairPreference: PairPreference {
        get { PairPreference(rawValue: defaults.string(forKey: "viewer.pairPreference") ?? "") ?? .jpeg }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "viewer.pairPreference") }
    }

    /// Off by default here: the viewer opens beside the main window, and goes
    /// full screen with F or Control-Command-F.
    var startInFullScreen: Bool {
        get { defaults.bool(forKey: "viewer.startInFullScreen") }
        nonmutating set { defaults.set(newValue, forKey: "viewer.startInFullScreen") }
    }

    var followNewShots: Bool {
        get { defaults.object(forKey: "viewer.followNewShots") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "viewer.followNewShots") }
    }

    var pinInfo: Bool {
        get { defaults.bool(forKey: "viewer.pinInfo") }
        nonmutating set { defaults.set(newValue, forKey: "viewer.pinInfo") }
    }

    var keepDisplayAwake: Bool {
        get { defaults.object(forKey: "viewer.keepDisplayAwake") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "viewer.keepDisplayAwake") }
    }

    /// The display the viewer was last shown on.
    var displayID: CGDirectDisplayID? {
        get { (defaults.object(forKey: "viewer.displayID") as? NSNumber)?.uint32Value }
        nonmutating set {
            if let newValue { defaults.set(NSNumber(value: newValue), forKey: "viewer.displayID") }
            else { defaults.removeObject(forKey: "viewer.displayID") }
        }
    }

    /// Display IDs can change after a restart, so the name is kept as a fallback.
    var displayName: String? {
        get { defaults.string(forKey: "viewer.displayName") }
        nonmutating set { defaults.set(newValue, forKey: "viewer.displayName") }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
