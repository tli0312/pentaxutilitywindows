import CameraKitWin
import Foundation

public enum CoreInfo {
    /// The Mac version this engine was built from, from upstream/UPSTREAM.lock.
    public static let engineVersion = "PentaxUtility engine 1.0.2 (Mac v1.0.2)"

    /// The LibRaw version the engine reads RAW files with.
    public static var libRawVersion: String { PixelShiftMerger.libRawVersion }

    public static func setAppVersion(_ version: String) {
        SystemInfo.appVersion = version
    }
}
