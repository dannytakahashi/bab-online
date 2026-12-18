#if os(iOS)
import UIKit

extension SystemPushCenter {
    /// APNs registration (the token comes back through AppDelegate).
    static func registerWithAPNs() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// The app's page in Settings (its Notifications row), for the refused line's button.
    static var settingsURL: URL? {
        URL(string: UIApplication.openSettingsURLString)
    }

    /// The app is in front (a tapped notification's join waits for it: `NewGameTaps`).
    static var appIsFront: Bool { UIApplication.shared.applicationState == .active }
    nonisolated static let cameToFront = UIApplication.didBecomeActiveNotification
}
#endif
