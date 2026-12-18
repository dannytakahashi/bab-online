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

    /// Provisional (quiet delivery to Notification Center only), or alerts / banners turned off for
    /// the app (`alertSetting`, `alertStyle` none): an allowed notification would not show on screen.
    func showsAlerts() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if settings.authorizationStatus == .provisional { return false }
        return settings.alertSetting != .disabled && settings.alertStyle != .none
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
/// (the main room lists the lobby); a tapped one goes to `NewGameTaps`. The Settings button's test
/// (kind `test`) shows as a banner while the app is in front (the player is in Settings when it
/// arrives); a tap on it only opens the app (on the Mac a click leaves the windows as they are, so
/// Settings stays in front: `isTest`).
enum NewGameNotificationRouting {
    /// The Settings button's test notification (kind `test`).
    static func isTest(_ content: UNNotificationContent) -> Bool {
        content.userInfo["kind"] as? String == NewGamePush.testKind
    }

    /// `willPresent`: a banner (with its sound, kept in Notification Center) for the test; nothing
    /// for a newGame notification (and for the Mac's turn notifications, which never showed while
    /// the app was in front: the delegate had no `willPresent`).
    static func presentation(for content: UNNotificationContent) -> UNNotificationPresentationOptions {
        isTest(content) ? [.banner, .list, .sound] : []
    }

    /// `didReceive`: true when it was a newGame notification (handed to `NewGameTaps`).
    @MainActor
    @discardableResult
    static func received(_ content: UNNotificationContent) -> Bool {
        guard let tap = NewGameTap.from(userInfo: content.userInfo, body: content.body) else { return false }
        NewGameTaps.shared.tapped(tap)
        return true
    }
}
