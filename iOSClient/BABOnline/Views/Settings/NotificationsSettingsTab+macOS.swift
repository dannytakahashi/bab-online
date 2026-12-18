#if os(macOS)
import SwiftUI

/// Notifications: what the game does when it needs me while BAB Online is not in front
/// (TurnAttentionPolicy: the Dock bounce, and the opt-in notification, which asks for the
/// system's permission when turned on; my turn, my draw at a game's start, my tournament table,
/// my Cut for a buck draw, a bot taking my seat), and New games, the device's game notifications
/// ("Notify me when someone starts a game", GamePushSettings: APNs, asks for the permission when
/// turned on). Both notification switches need the one system permission, so a refusal shows as
/// ONE line at the top of the pane, with the link to System Settings. While New games is on (on a
/// server that answers it) "Send Test Notification" sends one to this Mac, the answer as the
/// row's secondary text (`GamePushSettings.sendTestNotification`).
struct NotificationsSettingsTab: View {
    @ObservedObject private var settings = MacSettings.shared
    /// Game notifications ("Notify me when someone starts a game", GamePushSettings).
    @ObservedObject private var push: GamePushSettings
    /// The notification permission was refused for the turn notification (its switch went back off).
    @State private var notificationsDenied = false
    @State private var asking = false

    init(push: GamePushSettings = .shared) {
        _push = ObservedObject(wrappedValue: push)
    }

    var body: some View {
        Form {
            if NotificationSettingsCopy.showsDenied(turn: notificationsDenied, newGames: push.denied) {
                Section {
                    LabeledContent {
                        Link("Open System Settings\u{2026}", destination: TurnNotifications.settingsURL)
                    } label: {
                        Label(NotificationSettingsCopy.denied, systemImage: "bell.slash")
                            .foregroundStyle(Theme.error)
                    }
                    .accessibilityIdentifier("settings.notifyDenied")
                }
            }
            Section {
                Toggle(TableSettingsCopy.bounce, isOn: $settings.bouncesOnTurn)
                    .accessibilityIdentifier("settings.bounceOnTurn")
                Toggle(TableSettingsCopy.notify, isOn: notifyBinding)
                    .disabled(asking)
                    .accessibilityIdentifier("settings.notifyOnTurn")
            } header: {
                Text("When BAB Online isn't in front")
            } footer: {
                Text(TableSettingsCopy.attentionFooter)
            }
            Section {
                // on while the permission prompt is up (showsOn), so it does not snap back under it
                Toggle(GamePushCopy.toggle, isOn: Binding(get: { push.showsOn }, set: { on in
                    Task { @MainActor in await push.set(on) }
                }))
                .disabled(push.asking)
                .accessibilityIdentifier("settings.newGamePush")
                if push.showsTestButton {
                    // the test: a native button, the answer as the row's secondary text
                    LabeledContent {
                        HStack(spacing: 8) {
                            if push.testing {
                                ProgressView().controlSize(.small)
                                    .accessibilityLabel(GamePushCopy.testSending)
                            }
                            Button(NotificationSettingsCopy.testButton) {
                                Task { @MainActor in await push.sendTestNotification() }
                            }
                            .disabled(push.testing)
                            .accessibilityIdentifier("settings.testPush")
                        }
                    } label: {
                        Text(NotificationSettingsCopy.testLabel)
                        if let result = push.testResult, !push.testing {
                            Text(GamePushCopy.result(result, device: .mac))
                                .accessibilityIdentifier("settings.testPushResult")
                        }
                    }
                    if push.testResult == .systemOff, !push.testing {
                        LabeledContent {
                            Link("Open System Settings\u{2026}", destination: TurnNotifications.settingsURL)
                                .accessibilityIdentifier("settings.testPushOpenSettings")
                        } label: {
                            EmptyView()
                        }
                    }
                }
            } header: {
                Text("New games")
            } footer: {
                Text(GamePushCopy.footer)
            }
        }
        .formStyle(.grouped)
        .task {
            // a refusal made in System Settings since: say so at the top of the pane
            if settings.notifiesOnTurn, !MacAppDelegate.underXCTest, await TurnNotifications.isDenied() {
                notificationsDenied = true
            }
            // the same for game notifications: the switch goes off, with the line
            if !MacAppDelegate.underXCTest { await push.recheckPermission() }
        }
    }

    /// On asks for the permission first; refused, it goes back off with the note.
    private var notifyBinding: Binding<Bool> {
        Binding(get: { settings.notifiesOnTurn }, set: { on in
            guard on else {
                settings.notifiesOnTurn = false
                notificationsDenied = false
                return
            }
            asking = true
            Task { @MainActor in
                let granted = await settings.enableTurnNotifications(authorize: TurnNotifications.requestAuthorization)
                notificationsDenied = !granted
                asking = false
            }
        })
    }
}

enum NotificationSettingsCopy {
    /// The one refused line for both notification switches.
    static let denied = "Notifications are off for BAB Online."

    /// The test row's title and its button (title case, as macOS buttons).
    static let testLabel = "Test notification"
    static let testButton = "Send Test Notification"

    /// Either switch's refusal shows the line (one system permission serves both).
    static func showsDenied(turn: Bool, newGames: Bool) -> Bool { turn || newGames }
}
#endif
