#if os(macOS)
import AppKit

extension SystemPushCenter {
    /// APNs registration (the token comes back through MacAppDelegate).
    static func registerWithAPNs() {
        NSApp.registerForRemoteNotifications()
    }

    /// System Settings > Notifications, for the refused line's link.
    static var settingsURL: URL? { TurnNotifications.settingsURL }

    /// The app is in front (a tapped notification's join waits for it: `NewGameTaps`).
    static var appIsFront: Bool { NSApp.isActive }
    nonisolated static let cameToFront = NSApplication.didBecomeActiveNotification
}
#endif
