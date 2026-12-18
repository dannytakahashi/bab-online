#if os(macOS)
import SwiftUI

/// Table: how the table answers the pointer. How a click plays a card (HandNode's stored
/// activation policy: "Click to play" or "Click to lift, click again to play") and the hover's
/// raise. What the game does when it needs me is Settings > Notifications.
struct TableSettingsTab: View {
    @ObservedObject private var settings = MacSettings.shared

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
        }
        .formStyle(.grouped)
    }
}

enum TableSettingsCopy {
    /// The attention section's words (audit item 4, 2026-12-04: not only my turn any more), in
    /// Settings > Notifications.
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
