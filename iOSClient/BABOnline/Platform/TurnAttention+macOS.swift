#if os(macOS)
import AppKit
import UserNotifications

extension TurnAttention {
    /// The Dock icon bounces once (informational) and shows the "!" badge, cancelled and cleared
    /// when the app activates, and the opt-in notification; nothing in a hosted unit-test run (an
    /// accessory test host, no Dock icon, no notification center prompt).
    static var platformOutput: Output {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return .none }
        return Output(isActive: { NSApp.isActive },
                      request: { NSApp.requestUserAttention(.informationalRequest) },
                      cancel: { NSApp.cancelUserAttentionRequest($0) },
                      setBadge: { NSApp.dockTile.badgeLabel = $0 ? TurnAttentionPolicy.badgeLabel : nil },
                      notify: { TurnNotifications.post($0) },
                      clearNotifications: { TurnNotifications.clear() },
                      post: { TurnNotifications.post(title: $0) })
    }

    static func observeActivation(_ activated: @escaping @MainActor () -> Void) {
        _ = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                                   queue: .main) { _ in
            MainActor.assumeIsolated { activated() }
        }
    }
}

/// The turn's notification (UNUserNotificationCenter): one at a time (a newer turn's replaces
/// the one delivered, by its identifier), no sound of its own (the table's chime plays per the
/// Sound setting); a click on it brings the app and its main window to the front, out of the Dock
/// (`MacNotificationClicks`). The permission is asked only when the user turns "Notify me when
/// the game needs me" on (Settings > Notifications).
enum TurnNotifications {
    static let identifier = "bab.turn"

    /// Asks for permission to show alerts (the system asks once; later calls answer at once).
    @MainActor
    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false
    }

    /// Whether the user has refused BAB Online's notifications in System Settings.
    @MainActor
    static func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    static func post(_ action: TurnAction) {
        post(title: TurnAttentionPolicy.notificationTitle(action))
    }

    /// Any of the app's notifications (a turn, my draw, my table, the cut's draw, the bot's
    /// notice): the same identifier, so the newest replaces the one delivered.
    static func post(title: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { print("[App] Turn notification not posted: \(error.localizedDescription)") }
        }
    }

    static func clear() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    /// System Settings > Notifications (the Notifications pane's link after a refusal).
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
}
#endif
