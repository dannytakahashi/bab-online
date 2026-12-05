#if os(macOS)
import SwiftUI

/// Table: how a click plays a card (HandNode's stored activation policy: "Click to play" or
/// "Click to lift, click again to play"), the hover's raise, and what the game does when it
/// needs me while BAB Online is not in front (TurnAttentionPolicy: the Dock bounce, and the
/// opt-in notification, which asks for the system's permission when turned on; my turn, my draw
/// at a game's start, my tournament table, my Cut for a buck draw, a bot taking my seat).
struct TableSettingsTab: View {
    @ObservedObject private var settings = MacSettings.shared
    /// The notification permission was refused (the switch went back off).
    @State private var notificationsDenied = false
    @State private var asking = false

    var body: some View {
        Form {
            Section {
                Picker("A click on a card", selection: $settings.activationPolicy) {
                    Text(TableSettingsCopy.title(.clickPlays)).tag(HandNode.ActivationPolicy.clickPlays)
                    Text(TableSettingsCopy.title(.liftThenConfirm)).tag(HandNode.ActivationPolicy.liftThenConfirm)
                }
                .pickerStyle(.radioGroup)
                .accessibilityIdentifier("settings.cardActivation")
                Toggle("Raise a card under the pointer", isOn: $settings.hoverLifts)
                    .accessibilityIdentifier("settings.hoverLift")
            } header: {
                Text("Cards")
            } footer: {
                Text("Return or Space plays the card in focus either way.")
            }
            Section {
                Toggle(TableSettingsCopy.bounce, isOn: $settings.bouncesOnTurn)
                    .accessibilityIdentifier("settings.bounceOnTurn")
                Toggle(TableSettingsCopy.notify, isOn: notifyBinding)
                    .disabled(asking)
                    .accessibilityIdentifier("settings.notifyOnTurn")
                if notificationsDenied {
                    HStack {
                        Text("Notifications are off for BAB Online.")
                            .foregroundStyle(Theme.error)
                        Link("Open System Settings…", destination: TurnNotifications.settingsURL)
                    }
                    .font(.callout)
                    .accessibilityIdentifier("settings.notifyDenied")
                }
            } header: {
                Text("When BAB Online isn't in front")
            } footer: {
                Text(TableSettingsCopy.attentionFooter)
            }
        }
        .formStyle(.grouped)
        .task {
            // a refusal made in System Settings since: say so beside the switch
            if settings.notifiesOnTurn, !MacAppDelegate.underXCTest, await TurnNotifications.isDenied() {
                notificationsDenied = true
            }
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

enum TableSettingsCopy {
    /// The attention section's words (audit item 4, 2026-12-04: not only my turn any more).
    static let bounce = "Bounce the Dock icon when the game needs me"
    static let notify = "Notify me when the game needs me"
    static let attentionFooter = "Your turn, your draw, your tournament table, or a bot taking your seat. The Dock icon shows ! until you come back."

    static func title(_ policy: HandNode.ActivationPolicy) -> String {
        switch policy {
        case .clickPlays: return "Click to play"
        case .liftThenConfirm: return "Click to lift, click again to play"
        }
    }
}
#endif
