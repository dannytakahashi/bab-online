import Foundation
import UserNotifications

/// The system's notification permission and APNs registration for game notifications
/// (`GamePushSettings`); the registration call itself is per platform (`PushCenter+iOS` /
/// `PushCenter+macOS`: UIApplication / NSApp).
@MainActor
final class SystemPushCenter: PushCenter {
    static let shared = SystemPushCenter()

    func authorization() async -> PushAuthorization {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        default: return .authorized
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func registerForRemoteNotifications() {
        Self.registerWithAPNs()
    }
}

/// What the app's notification delegate does with a notification (the iOS AppDelegate, the Mac's
/// MacNotificationClicks): a newGame notification shown while the app is in front shows nothing
/// (the main room lists the lobby); a tapped one goes to `NewGameTaps`.
enum NewGameNotificationRouting {
    /// `willPresent`: nothing for a newGame notification (and for the Mac's turn notifications,
    /// which never showed while the app was in front: the delegate had no `willPresent`).
    static func presentation(for content: UNNotificationContent) -> UNNotificationPresentationOptions { [] }

    /// `didReceive`: true when it was a newGame notification (handed to `NewGameTaps`).
    @MainActor
    @discardableResult
    static func received(_ content: UNNotificationContent) -> Bool {
        guard let tap = NewGameTap.from(userInfo: content.userInfo, body: content.body) else { return false }
        NewGameTaps.shared.tapped(tap)
        return true
    }
}
