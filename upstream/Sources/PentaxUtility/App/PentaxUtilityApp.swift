import AppKit
import SwiftUI

@main
struct PentaxUtilityApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var session = CameraSession.shared

    var body: some Scene {
        Window("PentaxUtility", id: "main") {
            MainView(session: session, settings: session.settings)
        }
        .defaultSize(width: 820, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose Save Folder…") { session.chooseFolder() }
                    .keyboardShortcut("o")
            }
            CommandMenu("Camera") {
                Button("Take Photo") { session.takePhoto() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!session.canShoot)
                Divider()
                Button("Reconnect") { session.reconnect() }
                    .keyboardShortcut("r")
                    .disabled(!session.hasCamera)
                Button("Disconnect") { session.disconnect() }
                    .disabled(!session.hasCamera)
                Divider()
                Button("Run Camera Check") { session.runCameraCheck() }
                Button("Discard Stuck Photo") { session.discardStuckPhoto() }
                    .disabled(!session.stuckPhoto)
                Divider()
                Button("Show Log Files") { session.revealLogs() }
            }
            CommandGroup(before: .windowList) {
                Button("Open Viewer") { session.openViewer() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Divider()
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            CameraSession.shared.shutdown {
                NSApp.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }
}
