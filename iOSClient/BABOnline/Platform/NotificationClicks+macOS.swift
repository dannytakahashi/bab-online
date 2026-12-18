#if os(macOS)
import AppKit
import UserNotifications

/// A click on any of BAB Online's notifications (a turn, my draw, my table, the cut's draw, the
/// bot's notice, someone starting a game) brings the app and its main window to the front, out of the Dock when it was
/// minimized (audit item 4, 2026-12-04: the system activates the app, but leaves a minimized
/// window in the Dock). The app's notification center delegate, set before launch finishes
/// (`MacAppDelegate.applicationWillFinishLaunching`; never in a hosted unit-test run).
final class MacNotificationClicks: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MacNotificationClicks()

    private let reveal: @MainActor () -> Void

    /// `reveal`: the main window forward (tests count it).
    init(reveal: @escaping @MainActor () -> Void = { MacNotificationClicks.showMainWindow() }) {
        self.reveal = reveal
        super.init()
    }

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        clicked(completionHandler) { _ = NewGameNotificationRouting.received(content) }
    }

    /// A notification shown while the app is in front: nothing (a game notification: the main
    /// room lists the lobby; the turn notifications never showed in front).
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(NewGameNotificationRouting.presentation(for: notification.request.content))
    }

    /// A notification was clicked (or opened from Notification Center): the window forward on the
    /// main queue, then `then` (a game notification opens its lobby: `NewGameTaps`), then the
    /// system is told it was handled.
    func clicked(_ done: @escaping () -> Void, then: @escaping @MainActor () -> Void = {}) {
        DispatchQueue.main.async { [reveal] in
            MainActor.assumeIsolated {
                reveal()
                then()
            }
            done()
        }
    }

    /// The app unhidden and active, the main window out of the Dock and key (as the Leave sheet's
    /// reveal, plus the window in front of a Settings or Stats window).
    @MainActor
    static func showMainWindow() {
        MacAppDelegate.revealMainWindow()
        mainWindow(in: NSApp.windows)?.makeKeyAndOrderFront(nil)
    }

    /// The app's main window among `windows` (SwiftUI's `Window(id: "main")`), nil when none.
    @MainActor
    static func mainWindow(in windows: [NSWindow]) -> NSWindow? {
        windows.first(where: MacWindowCloseGuard.isMainWindow)
    }
}
#endif
