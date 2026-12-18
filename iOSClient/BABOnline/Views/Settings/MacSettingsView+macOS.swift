#if os(macOS)
import SwiftUI

/// The Mac's Settings window (Cmd-, from the app menu; plan §3.7): BABOnlineApp's `Settings`
/// scene, built through `AppGraph.inject` like the main window, so every pane reads the same
/// state objects. Five panes that each say one thing (owner 2026-12-18): Profile (my picture and
/// record), Account (password, blocked users, legal, leaving), Table (cards), Sound & Voice and
/// Notifications; Advanced (DEBUG builds only) holds the server override. Every pane is a
/// grouped Form of system controls, and the window takes the system's accent colour: no tint of
/// the app's own, so the selected toolbar item and the controls look as in any Mac app.
struct MacSettingsView: View {
    enum Pane: CaseIterable {
        case profile, account, table, sound, notifications
        #if DEBUG
        case advanced
        #endif

        var title: String {
            switch self {
            case .profile: return "Profile"
            case .account: return "Account"
            case .table: return "Table"
            case .sound: return "Sound & Voice"
            case .notifications: return "Notifications"
            #if DEBUG
            case .advanced: return "Advanced"
            #endif
            }
        }

        /// Monochrome SF Symbols, outlines of one weight, as the system's own Settings toolbars.
        var symbol: String {
            switch self {
            case .profile: return "person.crop.circle"
            case .account: return "key"
            case .table: return "suit.spade"
            case .sound: return "speaker.wave.2"
            case .notifications: return "bell"
            #if DEBUG
            case .advanced: return "gearshape.2"
            #endif
            }
        }

        /// Each tab's window size (Settings windows take their content's size, per tab). Profile
        /// is something to read and may scroll; the others fit.
        var size: CGSize {
            switch self {
            case .profile: return CGSize(width: 600, height: 640)
            case .account: return CGSize(width: 560, height: 370)
            case .table: return CGSize(width: 560, height: 180)
            case .sound: return CGSize(width: 560, height: 520)
            case .notifications: return CGSize(width: 560, height: 380)
            #if DEBUG
            case .advanced: return CGSize(width: 560, height: 320)
            #endif
            }
        }
    }

    /// The tab shown (remembered), under `paneKey`.
    @AppStorage(MacSettingsView.paneKey) private var pane: Pane = .profile

    /// The UserDefaults key of the tab shown.
    static let paneKey = "macSettingsPane"

    /// Shows `pane` the next time Settings opens, and at once in a Settings window already open
    /// (its `@AppStorage` follows the write): the main room's gear selects Profile, then opens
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
        // no tint: the system's accent colour (the selected toolbar item, every control)
        // the app is dark only (ContentView)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func content(_ p: Pane) -> some View {
        switch p {
        case .profile: ProfileSettingsTab()
        case .account: AccountSettingsTab()
        case .table: TableSettingsTab()
        case .sound: SoundVoiceSettingsTab()
        case .notifications: NotificationsSettingsTab()
        #if DEBUG
        case .advanced: AdvancedSettingsTab()
        #endif
        }
    }
}

/// The stored pane (`macSettingsPane`). "account", "sound" and "table" are the names the window
/// has always written; "voice" (the Voice pane until 2026-12-18) reads as Sound & Voice, where
/// its rows are. Any other old or unknown value falls back to the `@AppStorage` default.
extension MacSettingsView.Pane: RawRepresentable {
    init?(rawValue: String) {
        switch rawValue {
        case "profile": self = .profile
        case "account": self = .account
        case "table": self = .table
        case "sound", "voice": self = .sound
        case "notifications": self = .notifications
        #if DEBUG
        case "advanced": self = .advanced
        #endif
        default: return nil
        }
    }

    var rawValue: String {
        switch self {
        case .profile: return "profile"
        case .account: return "account"
        case .table: return "table"
        case .sound: return "sound"
        case .notifications: return "notifications"
        #if DEBUG
        case .advanced: return "advanced"
        #endif
        }
    }
}

/// Profile: my picture and name with Choose Photo… and Choose Avatar…, Game History in its own
/// window, then my statistics, tournaments and badges (ProfilePane, AccountPane+macOS). The main
/// room's gear opens it.
struct ProfileSettingsTab: View {
    @EnvironmentObject var authState: AuthState

    var body: some View {
        if authState.isAuthenticated {
            ProfilePane()
        } else {
            ContentUnavailableView("Not Signed In", systemImage: "person.crop.circle",
                                   description: Text("Sign in to see your profile and change your picture."))
                .accessibilityIdentifier("settings.profile.signedOut")
        }
    }
}

/// Account: the Mac's own grouped Form (AccountPane+macOS: Sign Out…, Change Password…, Blocked
/// Users…, the legal links, Delete Account…), from the iOS Settings sheet's state and rules. It
/// has no Admin row: the main room's toolbar shield is the Mac's one Admin entry (Settings opens
/// on any screen; the panel opens only in the main room).
struct AccountSettingsTab: View {
    @EnvironmentObject var authState: AuthState

    var body: some View {
        if authState.isAuthenticated {
            AccountPane()
        } else {
            ContentUnavailableView("Not Signed In", systemImage: "key",
                                   description: Text("Sign in to change your password or your account."))
                .accessibilityIdentifier("settings.account.signedOut")
        }
    }
}
#endif
