import AppKit
import SwiftUI

@main
struct NTSRadioPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No windows: the app lives in the pill. LSUIElement keeps it out of
        // the Dock and the app switcher.
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mediaControls: MediaControls?
    private var pillController: PillController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests use the app as their host; keep the pill off screen.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return
        }

        let player = RadioPlayerService.shared
        mediaControls = MediaControls(service: player)
        pillController = PillController(player: player)
        player.refreshNowPlaying()
    }
}
