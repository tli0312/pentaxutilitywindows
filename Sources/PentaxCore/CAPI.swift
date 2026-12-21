// PentaxCore.dll: the C functions the WinUI app calls (with P/Invoke).
//
//   pu_set_callback(callback)  events come back as UTF-8 JSON on any thread
//   pu_command(json)           a command for the session or a tool
//   pu_shutdown()              returns the camera to normal, at most 5 s
//   pu_version()               the engine's version text
//
// docs/BRIDGE.md lists the commands and events.

import AppCore
import Foundation

@_cdecl("pu_set_callback")
public func pu_set_callback(_ callback: EventCallback?) {
    EventSink.shared.setCallback(callback)
}

@_cdecl("pu_command")
public func pu_command(_ json: UnsafePointer<CChar>?) {
    guard let json else { return }
    let text = String(cString: json)
    Task { @CoreActor in Core.shared.command(text) }
}

@_cdecl("pu_set_app_version")
public func pu_set_app_version(_ version: UnsafePointer<CChar>?) {
    guard let version else { return }
    CoreInfo.setAppVersion(String(cString: version))
}

@_cdecl("pu_shutdown")
public func pu_shutdown() {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        await Core.shared.shutdown()
        done.signal()
    }
    _ = done.wait(timeout: .now() + 5)
}

private let versionText: UnsafeMutablePointer<CChar> = strdup(CoreInfo.engineVersion)!

@_cdecl("pu_version")
public func pu_version() -> UnsafePointer<CChar> {
    UnsafePointer(versionText)
}
