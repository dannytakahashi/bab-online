#if os(macOS)
import SwiftUI

/// The Mac's Settings window (Cmd-, from the app menu; plan §3.7): BABOnlineApp's `Settings`
/// scene, built through `AppGraph.inject` like the main window, so every tab reads the same
/// state objects. Account is the iOS Account sheet's own view; Sound, Voice and Table hold the
/// Mac's preferences (MacSettings, SoundPlayer); Advanced (DEBUG builds only) the server
/// override. Every pane is a grouped Form (Account: AccountPane+macOS).
struct MacSettingsView: View {
    enum Pane: String, CaseIterable {
        case account, sound, voice, table
        #if DEBUG
        case advanced
        #endif

        var title: String {
            switch self {
            case .account: return "Account"
            case .sound: return "Sound"
            case .voice: return "Voice"
            case .table: return "Table"
            #if DEBUG
            case .advanced: return "Advanced"
            #endif
            }
        }

        var symbol: String {
            switch self {
            case .account: return "person.crop.circle"
            case .sound: return "speaker.wave.2"
            case .voice: return "mic"
            case .table: return "suit.spade"
            #if DEBUG
            case .advanced: return "gearshape.2"
            #endif
            }
        }

        /// Each tab's window size (Settings windows take their content's size, per tab).
        var size: CGSize {
            switch self {
            case .account: return CGSize(width: 600, height: 640)
            case .sound: return CGSize(width: 560, height: 300)
            case .voice: return CGSize(width: 560, height: 470)
            case .table: return CGSize(width: 560, height: 380)
            #if DEBUG
            case .advanced: return CGSize(width: 560, height: 320)
            #endif
            }
        }
    }

    /// The tab shown (remembered), under `paneKey`.
    @AppStorage(MacSettingsView.paneKey) private var pane: Pane = .account

    /// The UserDefaults key of the tab shown.
    static let paneKey = "macSettingsPane"

    /// Shows `pane` the next time Settings opens, and at once in a Settings window already open
    /// (its `@AppStorage` follows the write): the main room's gear selects Account, then opens
    /// Settings (MainRoomView.openAccount, Mac PR4b).
    static func select(_ pane: Pane) {
        UserDefaults.standard.set(pane.rawValue, forKey: paneKey)
    }

    /// A tab's height: its `size`, or in Debug builds `-uiSettingsHeight <h>` (agents' snapshots
    /// of a whole pane, MacProbes).
    static func height(_ p: Pane) -> CGFloat {
        #if DEBUG
        let tall = UserDefaults.standard.double(forKey: "uiSettingsHeight")
        if tall > 0 { return tall }
        #endif
        return p.size.height
    }

    var body: some View {
        TabView(selection: $pane) {
            ForEach(Pane.allCases, id: \.self) { p in
                Tab(p.title, systemImage: p.symbol, value: p) {
                    content(p)
                        .frame(width: p.size.width, height: Self.height(p))
                }
            }
        }
        .tint(Theme.primary)
        // the app is dark only (ContentView)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func content(_ p: Pane) -> some View {
        switch p {
        case .account: AccountSettingsTab()
        case .sound: SoundSettingsTab()
        case .voice: VoiceSettingsTab()
        case .table: TableSettingsTab()
        #if DEBUG
        case .advanced: AdvancedSettingsTab()
        #endif
        }
    }
}

/// Account: the Mac's own grouped Form (AccountPane+macOS: my picture, statistics, tournaments,
/// badges, Game History in its own window, Change Password…, Blocked Users…, Sign Out…, Delete
/// Account…), from the iOS Account sheet's state and rules. The main room's gear opens it (Mac
/// PR4b). It has no Admin row: the main room's toolbar shield is the Mac's one Admin entry
/// (Settings opens on any screen; the panel opens only in the main room).
struct AccountSettingsTab: View {
    @EnvironmentObject var authState: AuthState

    var body: some View {
        if authState.isAuthenticated {
            AccountPane()
        } else {
            ContentUnavailableView("Not Signed In", systemImage: "person.crop.circle",
                                   description: Text("Sign in to change your picture, your password or your account."))
                .accessibilityIdentifier("settings.account.signedOut")
        }
    }
}

/// Sound: the table's sounds and the bid clock's tune (SoundPlayer, as the Account sheet's
/// Sound section), and whether they play while another app is in front (MacSoundPolicy).
struct SoundSettingsTab: View {
    @ObservedObject private var settings = MacSettings.shared

    var body: some View {
        Form {
            Section {
                SoundVolumeRows()
            } footer: {
                Text("Card, turn and trick sounds, and the bid clock's tune. The speaker in the game's inspector is the same switch.")
            }
            Section {
                Toggle("Play table sounds when BAB Online isn't the active app", isOn: $settings.playsSoundsWhenInactive)
                    .accessibilityIdentifier("settings.soundsWhenInactive")
            } footer: {
                Text("Off, sounds play only while BAB Online is in front. The Mac's sleep and screen lock always silence them.")
            }
        }
        .formStyle(.grouped)
    }
}
#endif
