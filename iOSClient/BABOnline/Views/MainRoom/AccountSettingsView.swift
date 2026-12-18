import SwiftUI
import PhotosUI

#if os(iOS)
/// The gear's sheet, titled "Settings" (owner 2026-12-18: the account settings pass). One short
/// top level in five groups, always in this order: me (my profile's row, Game History), this
/// device (`DeviceSettingsSection`), the account (Change Password, Blocked Users), About (the
/// legal links), then leaving (Sign Out, which asks first, and Delete Account, App Store
/// Guideline 5.1.1(v)). Profile, Change Password, Blocked Users and Delete Account are pages
/// pushed over it (AccountSettingsPages.swift); Game History's pages push in the same stack.
/// It has no Admin row: the main room's shield is the one Admin entry.
///
/// iOS only: the Mac's gear opens the Settings window (Views/Settings).
struct AccountSettingsView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var mainRoomState: MainRoomState
    @EnvironmentObject var lobbyState: LobbyState
    @EnvironmentObject var gameState: GameState
    @EnvironmentObject var tournamentState: TournamentState
    @EnvironmentObject var safetyState: SafetyState
    /// This sheet's entry in `ProfileSheets` (the surfaces under it hold their Safety alert back).
    @State private var sheetId = UUID()
    @EnvironmentObject var profileState: ProfileState
    @EnvironmentObject var socketService: SocketService
    @Environment(\.dismiss) private var dismiss

    // My picture (the Profile page's rows set these; OwnProfileHost on the stack acts on them)
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showsAvatarPicker = false

    /// The pages pushed over the list: this sheet's own (SettingsPage) and Game History's.
    @State private var path = NavigationPath()
    @State private var confirmsSignOut = false
    /// Change Password was left with its request still out (the page sets it), and the answer
    /// that then arrived: it shows as an alert, since the page's own row is gone.
    @State private var passwordLeftPending = false
    @State private var latePasswordAnswer: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                meSection
                DeviceSettingsSection()
                accountSection
                aboutSection
                leavingSection
            }
            .groupedInsetList()
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationDestination(for: GameHistoryRoute.self) { route in
                route.page { path.append($0) }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .profile: OwnProfilePage(pickedPhoto: $pickedPhoto, showsAvatarPicker: $showsAvatarPicker)
                case .changePassword: ChangePasswordPage(leftPending: $passwordLeftPending)
                case .blockedUsers: BlockedUsersPage()
                case .deleteAccount: DeleteAccountPage()
                }
            }
            .navigationTitle(SettingsSheetCopy.title)
            .inlineNavigationTitle()
            .toolbar {
                // the profile sheets' close button: on the closed Duo iOS 27 minimizes this
                // sheet's navigation bar while the list is scrolled, which took a text Done with
                // it; this one sits in the vertical bar there and stays in reach
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton(identifier: "account.close") { dismiss() } }
            }
            // a destructive action is confirmed by a centred alert (the UI rule); the Mac asks too
            .alert(SettingsSheetCopy.signOutQuestion, isPresented: $confirmsSignOut) {
                Button("Sign Out", role: .destructive, action: signOut)
                Button("Cancel", role: .cancel) {}
            }
        }
        // on the stack, alive under every page: the first `getProfile` (the top row's picture, the
        // Profile page's numbers), the picked photo's upload and the avatar picker sheet
        .modifier(OwnProfileHost(pickedPhoto: $pickedPhoto, showsAvatarPicker: $showsAvatarPicker))
        // An unblock's answer, on the stack so it shows over the Blocked Users page and over
        // wherever Back led before it arrived. The chat surfaces under the sheet hold their copy
        // back while it is up (ProfileSheets), and closing the sheet clears the message.
        .alert(
            "Safety",
            isPresented: Binding(
                get: { safetyState.feedbackMessage != nil },
                set: { if !$0 { safetyState.feedbackMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                safetyState.feedbackMessage = nil
            }
        } message: {
            Text(safetyState.feedbackMessage ?? "")
        }
        // Change Password's answer when the player left its page before it came
        .onChange(of: authState.changePasswordResult) { _, result in
            guard passwordLeftPending, let result else { return }
            passwordLeftPending = false
            latePasswordAnswer = result.message
        }
        .alert(
            "Change Password",
            isPresented: Binding(
                get: { latePasswordAnswer != nil },
                set: { if !$0 { latePasswordAnswer = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(latePasswordAnswer ?? "")
        }
        // a reconnect while Game History is up: what its old socket never answered is asked again
        // (a publisher, so SocketService's other changes never redraw the sheet for it)
        .onReceive(SocketService.shared.$isSessionReady.removeDuplicates().dropFirst()) { ready in
            if ready { DispatchQueue.main.async { GameHistoryState.shared.sessionRestored() } }
        }
        // The sheet counts as up for the alert hosts under it (the main room chat's): one that
        // presented an unblock's answer while this sheet is up would take the sheet down. This
        // sheet's own Safety alert (above) shows that answer.
        .onAppear { ProfileSheets.shared.opened(sheetId) }
        // the whole sheet's, not a page's: Game History's state lives until the sheet closes
        .onDisappear {
            ProfileSheets.shared.closed(sheetId)
            GameHistoryState.shared.close()
            authState.deleteAccountError = nil
            authState.changePasswordResult = nil
            safetyState.feedbackMessage = nil
        }
    }

    // MARK: - Groups

    private var isMine: Bool { profileState.ownUsername == authState.username }

    /// Me: my profile's row (picture and name; the page holds the picture's buttons, my
    /// statistics, tournaments and badges), then my finished games, read back to the card (owner
    /// 2026-11-28: one row here, no button in the main room; own games only).
    private var meSection: some View {
        Section {
            NavigationLink(value: SettingsPage.profile) {
                HStack(spacing: Theme.Space.s3) {
                    ProfileAvatarView(pictureKey: isMine ? profileState.ownPictureKey : nil,
                                      uploaded: isMine ? profileState.ownUploaded : nil,
                                      placeholder: String(authState.username.prefix(1)).uppercased())
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(authState.username)
                            .font(.headline)
                            .foregroundColor(Theme.textPrimary)
                        Text(SettingsSheetCopy.profileRow)
                            .font(.subheadline)
                            .foregroundColor(Theme.textSecondary)
                    }
                }
                .padding(.vertical, Theme.Space.s1)
            }
            .accessibilityIdentifier("account.profile")
            MacPushRow(route: .list, open: { path.append($0) }) {
                Text("Game History")
                    .foregroundColor(Theme.textPrimary)
            }
            .accessibilityIdentifier("account.gameHistory")
        }
        .listRowBackground(Theme.surface)
    }

    /// What follows the account to every device.
    private var accountSection: some View {
        Section {
            NavigationLink(value: SettingsPage.changePassword) {
                Text("Change Password")
                    .foregroundColor(Theme.textPrimary)
            }
            .accessibilityIdentifier("account.changePassword")
            NavigationLink(value: SettingsPage.blockedUsers) {
                LabeledContent {
                    Text(SettingsSheetCopy.blockedCount(safetyState.blockedUsers.count))
                        .foregroundColor(Theme.textSecondary)
                } label: {
                    Text("Blocked Users")
                        .foregroundColor(Theme.textPrimary)
                }
            }
            .accessibilityIdentifier("account.blockedUsers")
        } header: {
            Text("Account")
        }
        .listRowBackground(Theme.surface)
    }

    private var aboutSection: some View {
        Section {
            legalLink("Privacy Policy", "https://babonline.io/privacy")
            legalLink("Terms of Use", "https://babonline.io/terms")
        } header: {
            Text("About")
        }
        .listRowBackground(Theme.surface)
    }

    /// A row that leaves the app for a web page: the words, and the arrow that says so.
    private func legalLink(_ title: String, _ address: String) -> some View {
        Link(destination: URL(string: address)!) {
            HStack {
                Text(title)
                    .foregroundColor(Theme.textPrimary)
                Spacer(minLength: Theme.Space.s2)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Theme.textDim)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Leaving, last and apart: Sign Out (asks first), then Delete Account's page.
    private var leavingSection: some View {
        Section {
            Button { confirmsSignOut = true } label: {
                Text("Sign Out")
                    .foregroundColor(Theme.primary)
            }
            .accessibilityIdentifier("account.signOut")
            NavigationLink(value: SettingsPage.deleteAccount) {
                Text("Delete Account")
                    .foregroundColor(Theme.error)
            }
            .accessibilityIdentifier("account.delete")
        }
        .listRowBackground(Theme.surface)
    }

    // MARK: - Actions

    private func signOut() {
        // the game notifications' device off for this account while the socket is signed in
        GamePushSettings.shared.signingOut()
        authState.clearCredentials()
        gameState.reset()
        mainRoomState.reset()
        lobbyState.reset()
        tournamentState.reset()
        safetyState.reset()
        VoiceChatManager.shared.forgetVolumes()  // per-player volumes are this account's
        VoiceChatManager.shared.forgetSessionMute()  // so is an unmute by hand: the next one starts muted
        SameRoomSync.shared.reset()  // and who sits in my room
        appState.screen = .signIn
        // Cycle the connection so the server-side session ends; the auto
        // session restore won't run because credentials are cleared.
        socketService.forceReconnect()
        dismiss()
    }
}

/// The sheet's own pushed pages (Game History's are GameHistoryRoute's).
enum SettingsPage: Hashable {
    case profile, changePassword, blockedUsers, deleteAccount
}

/// This device's own settings, kept on it (UserDefaults) and labelled so: "This iPhone" / "This
/// iPad". Table sounds and their volume (the same switch as the table's speaker,
/// SoundToggleButton), the haptic on my turn (TurnHaptic; a phone only), and game notifications:
/// "Notify me when someone starts a game", this device's own switch (`GamePushSettings`). Turning
/// that on asks for the system's permission; refused, it stays off with the line that says where
/// to allow it and a button to the app's page in Settings.
struct DeviceSettingsSection: View {
    @ObservedObject private var haptics = HapticSettings.shared
    @ObservedObject private var push: GamePushSettings
    @Environment(\.openURL) private var openURL

    init(push: GamePushSettings = .shared) {
        _push = ObservedObject(wrappedValue: push)
    }

    private var device: DeviceClass { .current }

    var body: some View {
        Section {
            SoundVolumeRows()
            if HapticSettings.isOffered(on: device) {
                Toggle("Vibrate on my turn", isOn: $haptics.vibratesOnTurn)
                    .foregroundColor(Theme.textPrimary)
                    .tint(Theme.primary)
                    .accessibilityHint("A tap when it's your turn to bid or play")
                    .accessibilityIdentifier("settings.vibrateOnTurn")
            }
            // on while the permission prompt is up (showsOn), so it does not snap back under it
            Toggle(isOn: Binding(get: { push.showsOn }, set: { on in
                Task { @MainActor in await push.set(on) }
            })) {
                Text(GamePushCopy.toggle)
                    .foregroundColor(Theme.textPrimary)
                Text(GamePushCopy.when)
                    .foregroundColor(Theme.textSecondary)
            }
            .tint(Theme.primary)
            .disabled(push.asking)
            .accessibilityIdentifier("settings.newGamePush")
            if push.showsTestButton {
                GamePushTestRow(push: push, device: device)
            }
            if push.denied {
                Text(GamePushCopy.denied)
                    .font(.caption)
                    .foregroundColor(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.newGamePushDenied")
                if let url = SystemPushCenter.settingsURL {
                    Button("Open Settings") { openURL(url) }
                        .foregroundColor(Theme.primary)
                        .accessibilityIdentifier("settings.newGamePushOpenSettings")
                }
            }
        } header: {
            Text(DeviceSettingsCopy.heading(device))
        } footer: {
            Text(DeviceSettingsCopy.footer(device))
                .foregroundColor(Theme.textDim)
        }
        .listRowBackground(Theme.surface)
        // a permission withdrawn in Settings since: the switch is off, with the line
        .task { await push.recheckPermission() }
        // back from Settings: the line goes once notifications are allowed
        .onReceive(NotificationCenter.default.publisher(for: AppPresence.becomeActiveNotification)) { _ in
            Task { @MainActor in await push.recheckPermission() }
        }
    }
}

/// "Send a test notification" under the game notifications switch (while it is on, on a server
/// that answers it: `GamePushSettings.showsTestButton`): progress while it is on its way, then
/// the answer in one line under the button; notifications or banners off in Settings adds Open
/// Settings.
struct GamePushTestRow: View {
    @ObservedObject var push: GamePushSettings
    let device: DeviceClass
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s1) {
            Button {
                Task { @MainActor in await push.sendTestNotification() }
            } label: {
                HStack {
                    Text(GamePushCopy.testButton)
                        .foregroundColor(push.testing ? Theme.textSecondary : Theme.primary)
                    Spacer()
                    if push.testing { ProgressView().accessibilityLabel(GamePushCopy.testSending) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(push.testing)
            .accessibilityIdentifier("settings.testPush")
            if let result = push.testResult, !push.testing {
                Text(GamePushCopy.result(result, device: device))
                    .font(.caption)
                    .foregroundColor(result.isSent ? Theme.textSecondary : Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.testPushResult")
            }
        }
        if push.testResult == .systemOff || push.testResult == .alertsOff, !push.testing,
           let url = SystemPushCenter.settingsURL {
            Button("Open Settings") { openURL(url) }
                .foregroundColor(Theme.primary)
                .accessibilityIdentifier("settings.testPushOpenSettings")
        }
    }
}
#endif

/// The Settings sheet's words (iOS).
enum SettingsSheetCopy {
    static let title = "Settings"
    static let profileRow = "Profile, statistics and badges"
    static let signOutQuestion = "Sign out?"
    static let blockedFooter = "You don't see their chat, and they can't see yours."

    /// The Blocked Users row's value: "None", or how many.
    static func blockedCount(_ count: Int) -> String {
        count == 0 ? "None" : String(count)
    }
}

/// The device group's words: its heading names the device, and its footer says that these
/// settings stay on it.
enum DeviceSettingsCopy {
    static func name(_ device: DeviceClass) -> String {
        switch device {
        case .phone: return "iPhone"
        case .pad: return "iPad"
        case .mac: return "Mac"
        }
    }

    static func heading(_ device: DeviceClass) -> String { "This \(name(device))" }

    /// The silent switch's sentence is a phone's only: an iPad has no such switch.
    static func footer(_ device: DeviceClass) -> String {
        let stays = "These stay on this \(name(device)). Your other devices keep their own."
        return device == .phone ? stays + " The silent switch mutes sounds, except during voice chat." : stays
    }
}

/// The "Table sounds" switch (one name on every client, owner 2026-12-18) and, while on, the
/// volume slider (0 to 1, SoundPlayer): the iOS Settings sheet's device group and the Mac's
/// Settings > Sound & Voice. The felt's tint is iOS's; the Mac's controls follow the system
/// accent colour.
struct SoundVolumeRows: View {
    @ObservedObject private var sounds = SoundPlayer.shared

    var body: some View {
        Toggle(SoundCopy.switchName, isOn: $sounds.isEnabled)
            .feltControl()
            .accessibilityIdentifier("settings.sound")
        if sounds.isEnabled {
            HStack(spacing: Theme.Space.s3) {
                Image(systemName: "speaker.fill")
                    .feltDim()
                    .accessibilityHidden(true)
                Slider(value: $sounds.volume, in: SoundPlayer.volumeRange)
                    .feltControl()
                    .accessibilityLabel("Sound volume")
                    .accessibilityIdentifier("settings.soundVolume")
                Image(systemName: "speaker.wave.3.fill")
                    .feltDim()
                    .accessibilityHidden(true)
            }
            #if DEBUG
            .background {
                // UI tests: the stored volume itself (the slider's own value is its position)
                if UIFixture.isActive {
                    Color.clear.frame(width: 1, height: 1)
                        .accessibilityElement()
                        .exposesValueOnMac()
                        .accessibilityIdentifier("settings.soundVolume.stored")
                        .accessibilityValue(String(format: "%.2f", sounds.volume))
                }
            }
            #endif
        }
    }
}

/// The sound switch's one name (the Settings sheet, the Mac's Sound & Voice pane and the
/// table's speaker, which is the same switch).
enum SoundCopy {
    static let switchName = "Table sounds"
}

private extension View {
    /// iOS: the felt's own text and tint on a system control. The Mac: nothing, so the control
    /// follows the system's colours (Settings is a native window).
    @ViewBuilder
    func feltControl() -> some View {
        #if os(iOS)
        foregroundColor(Theme.textPrimary).tint(Theme.primary)
        #else
        self
        #endif
    }

    /// A quiet glyph beside a control: the felt's dim text on iOS, the system's secondary on the Mac.
    @ViewBuilder
    func feltDim() -> some View {
        #if os(iOS)
        foregroundColor(Theme.textDim)
        #else
        foregroundStyle(.secondary)
        #endif
    }
}

/// Sign Out and Delete Account in the Mac's Settings window (Cmd-, opens it on any screen): only
/// from the main room, as the iOS Settings sheet (which opens only there). In a lobby or at a
/// seated table they would drop the player without the Leave flow and its question (the table's
/// Exit, Game > Exit Game…, Cmd-W / Cmd-Q all ask first), so they are off with the reason.
enum AccountActionsRule {
    static func blockedReason(inSettingsWindow: Bool, screen: AppState.Screen) -> String? {
        guard inSettingsWindow else { return nil }
        switch screen {
        case .mainRoom, .signIn, .register: return nil
        case .game: return "Leave the game to sign out or delete your account."
        case .gameLobby: return "Leave the lobby to sign out or delete your account."
        case .tournamentLobby: return "Leave the tournament to sign out or delete your account."
        }
    }
}

