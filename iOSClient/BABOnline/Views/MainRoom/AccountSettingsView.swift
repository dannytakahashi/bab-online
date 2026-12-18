import SwiftUI
import PhotosUI

/// Account management sheet: my profile (picture and statistics, iOS 1.2.2: OwnProfileSections),
/// Game History (owner 2026-11-28), sign out, change password, legal links, blocked users, and permanent account deletion
/// (App Store Guideline 5.1.1(v)).
struct AccountSettingsView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var mainRoomState: MainRoomState
    @EnvironmentObject var lobbyState: LobbyState
    @EnvironmentObject var gameState: GameState
    @EnvironmentObject var tournamentState: TournamentState
    @EnvironmentObject var safetyState: SafetyState
    @EnvironmentObject var socketService: SocketService
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var haptics = HapticSettings.shared

    /// Opens the admin panel once this sheet has closed (MainRoomView); the Admin entry shows
    /// only while `authState.isAdmin` and this is set: the iOS sheet only (the Mac's Settings tab
    /// passes none; its Admin entry is the main room's toolbar shield).
    var openAdmin: (() -> Void)?
    /// The Mac's Settings window's Account tab (Views/Settings): no close button and no Sound
    /// section (Settings has a Sound tab); the rest is this sheet's.
    var inSettingsWindow = false

    @State private var showDeleteConfirm = false
    @State private var deletePassword = ""
    @State private var isDeleting = false

    // Change Password (changePassword -> changePasswordResponse)
    @State private var showPasswordChange = false
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var newPasswordAgain = ""
    @State private var isChangingPassword = false
    @State private var passwordChangeAttempt = 0
    /// The change with the current password exactly as typed, sent once if the trimmed one is
    /// refused as the wrong current password (PasswordEntry, AsTypedRetry).
    @State private var asTypedRetry = AsTypedRetry<PasswordChangeRequest>()

    // My picture (OwnProfileSections' rows set these; OwnProfileHost on the List acts on them)
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showsAvatarPicker = false

    /// Game History's pages, pushed over the list.
    @State private var path: [GameHistoryRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                OwnProfileSections(pickedPhoto: $pickedPhoto, showsAvatarPicker: $showsAvatarPicker, signOut: signOut,
                                   signOutBlocked: accountBlocked)
                historySection
                if authState.isAdmin, openAdmin != nil { adminSection }
                if !inSettingsWindow { soundSection }
                #if os(iOS)
                // the Mac's switch is in Settings > Table
                NewGameNotificationSection()
                #endif
                passwordSection
                blockedUsersSection
                legalSection
                deleteSection
            }
            .groupedInsetList()
            .modifier(OwnProfileHost(pickedPhoto: $pickedPhoto, showsAvatarPicker: $showsAvatarPicker))
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationDestination(for: GameHistoryRoute.self) { route in
                route.page { path.append($0) }
            }
            .navigationTitle("Account")
            .inlineNavigationTitle()
            .toolbar {
                // the profile sheets' close button: on the closed Duo iOS 27 minimizes this
                // sheet's navigation bar while the list is scrolled, which took a text Done with
                // it; this one sits in the vertical bar there and stays in reach
                if !inSettingsWindow {
                    ToolbarItem(placement: .cancellationAction) { SheetCloseButton(identifier: "account.close") { dismiss() } }
                }
            }
            .onChange(of: authState.deleteAccountError) { _, newValue in
                if newValue != nil {
                    isDeleting = false
                }
            }
            .onChange(of: authState.changePasswordResult) { _, result in
                guard let result else { return }
                if !result.success, let again = asTypedRetry.resend(afterRefusal: result.message, wrongPassword: PasswordEntry.wrongCurrentPassword) {
                    // the trimmed current password was the wrong one, and the typed one had a
                    // space at an edge (an account made before 1.2.2 may have it): that one
                    // goes once, with the new password that was sent the first time
                    authState.changePasswordResult = nil
                    AuthEmitter.changePassword(current: again.current, new: again.new)
                    return
                }
                asTypedRetry.clear()
                isChangingPassword = false
                if result.success {
                    currentPassword = ""
                    newPassword = ""
                    newPasswordAgain = ""
                }
                A11y.announce(result.message)
            }
            // Present safety feedback (e.g. unblock confirmation/errors) here:
            // the chat-surface alert hosts are covered while this sheet is up
            // and can't present, which would defer the alert until dismissal.
            // Not in the Mac's Settings window: it covers nothing, so the main window's
            // surfaces show the feedback, and this one would show every Safety alert twice
            .alert(
                "Safety",
                isPresented: Binding(
                    get: { !inSettingsWindow && safetyState.feedbackMessage != nil },
                    set: { if !$0 { safetyState.feedbackMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {
                    safetyState.feedbackMessage = nil
                }
            } message: {
                Text(safetyState.feedbackMessage ?? "")
            }
        }
        // a reconnect while Game History is up: what its old socket never answered is asked again
        // (a publisher, so SocketService's other changes never redraw the sheet for it)
        .onReceive(SocketService.shared.$isSessionReady.removeDuplicates().dropFirst()) { ready in
            if ready { DispatchQueue.main.async { GameHistoryState.shared.sessionRestored() } }
        }
        .onDisappear {
            GameHistoryState.shared.close()
            authState.deleteAccountError = nil
            authState.changePasswordResult = nil
            // the Settings window's tab switch or close never dismisses another window's alert
            if !inSettingsWindow { safetyState.feedbackMessage = nil }
            asTypedRetry.clear()
        }
    }

    // MARK: - Sections

    /// My finished games, read back to the card (owner 2026-11-28: one row here, no button in the
    /// main room; own games only).
    private var historySection: some View {
        Section {
            MacPushRow(route: .list, open: { path.append($0) }) {
                Label("Game History", systemImage: "clock.arrow.circlepath")
                    .foregroundColor(Theme.primary)
            }
            .accessibilityIdentifier("account.gameHistory")
        }
        .listRowBackground(Theme.surface)
    }

    /// Admins only (the flag is display only: the server checks every admin request).
    private var adminSection: some View {
        Section {
            Button {
                openAdmin?()
                dismiss()
            } label: {
                HStack {
                    Label("Admin", systemImage: "shield.lefthalf.filled")
                        .foregroundColor(Theme.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Theme.textDim)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier("account.admin")
        } footer: {
            Text("Players, reports, merges, admins and the audit log.")
                .foregroundColor(Theme.textDim)
        }
        .listRowBackground(Theme.surface)
    }

    /// The same switch as the table's speaker (SoundToggleButton), plus the volume, and the
    /// haptic on my turn (TurnHaptic; player request, owner 2026-11-26).
    private var soundSection: some View {
        Section {
            SoundVolumeRows()
            if offersVibrate {
                Toggle("Vibrate on my turn", isOn: $haptics.vibratesOnTurn)
                    .foregroundColor(Theme.textPrimary)
                    .tint(Theme.primary)
                    .accessibilityHint("A tap when it's your turn to bid or play")
                    .accessibilityIdentifier("settings.vibrateOnTurn")
            }
        } footer: {
            Text("Card, turn and trick sounds. The silent switch mutes them, except during voice chat."
                 + (offersVibrate ? " Vibrate on my turn taps once when your bid or play turn opens." : ""))
                .foregroundColor(Theme.textDim)
        }
        .listRowBackground(Theme.surface)
    }

    /// "Vibrate on my turn" on a phone only (HapticSettings.isOffered).
    private var offersVibrate: Bool {
        #if os(iOS)
        HapticSettings.isOffered(on: .current)
        #else
        false
        #endif
    }

    @ViewBuilder
    private var passwordSection: some View {
        Section {
            if !showPasswordChange {
                Button(action: { showPasswordChange = true }) {
                    Text("Change Password")
                        .foregroundColor(Theme.primary)
                }
                .accessibilityIdentifier("account.changePassword")
            } else {
                SecureField("Current password", text: $currentPassword)
                    .textContentType(.password)
                    .foregroundColor(Theme.textPrimary)
                    .accessibilityIdentifier("account.currentPassword")
                SecureField("New password (at least \(PasswordRule.minLength) characters)", text: $newPassword)
                    .textContentType(.newPassword)
                    .foregroundColor(Theme.textPrimary)
                    .accessibilityIdentifier("account.newPassword")
                SecureField("New password again", text: $newPasswordAgain)
                    .textContentType(.newPassword)
                    .foregroundColor(Theme.textPrimary)
                    .accessibilityIdentifier("account.newPasswordAgain")

                if let problem = PasswordEntry.changeProblem(current: currentPassword, new: newPassword, again: newPasswordAgain) {
                    Text(problem)
                        .font(.caption)
                        .foregroundColor(Theme.error)
                } else if let result = authState.changePasswordResult {
                    Text(result.message)
                        .font(.caption)
                        .foregroundColor(result.success ? Theme.success : Theme.error)
                        .accessibilityIdentifier("account.changePasswordResult")
                }

                Button(action: changePassword) {
                    HStack {
                        if isChangingPassword {
                            ProgressView()
                                .scaleEffect(0.8)
                        }
                        Text("Change Password")
                            .bold()
                    }
                }
                .disabled(isChangingPassword || !socketService.isConnected
                          || !PasswordEntry.canChange(current: currentPassword, new: newPassword, again: newPasswordAgain))
                .accessibilityIdentifier("account.changePasswordSubmit")

                Button("Cancel") {
                    showPasswordChange = false
                    currentPassword = ""
                    newPassword = ""
                    newPasswordAgain = ""
                    authState.changePasswordResult = nil
                }
                .foregroundColor(Theme.textSecondary)
            }
        } header: {
            Text("Password")
        } footer: {
            if showPasswordChange {
                Text("Your other devices will be signed out.")
            }
        }
        .listRowBackground(Theme.surface)
    }

    private var blockedUsersSection: some View {
        Section("Blocked Users") {
            if safetyState.blockedUsers.isEmpty {
                Text("No blocked users")
                    .foregroundColor(Theme.textDim)
            } else {
                ForEach(safetyState.blockedUsers.sorted(), id: \.self) { username in
                    HStack {
                        Text(username)
                            .foregroundColor(Theme.textPrimary)
                        Spacer()
                        Button("Unblock") {
                            SafetyEmitter.unblockUser(username: username)
                        }
                        .font(.callout.bold())
                        .foregroundColor(Theme.primary)
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .listRowBackground(Theme.surface)
    }

    private var legalSection: some View {
        Section {
            Link("Privacy Policy", destination: URL(string: "https://babonline.io/privacy")!)
                .foregroundColor(Theme.primary)
            Link("Terms of Use", destination: URL(string: "https://babonline.io/terms")!)
                .foregroundColor(Theme.primary)
        }
        .listRowBackground(Theme.surface)
    }

    /// Why Sign Out and Delete Account are off here (nil: they work): the Mac's Settings window
    /// opens over a lobby or a seated table, where they would leave without the Leave flow.
    private var accountBlocked: String? {
        AccountActionsRule.blockedReason(inSettingsWindow: inSettingsWindow, screen: appState.screen)
    }

    @ViewBuilder
    private var deleteSection: some View {
        Section {
            if let accountBlocked {
                Button(role: .destructive, action: {}) { Text("Delete Account") }
                    .disabled(true)
                Text(accountBlocked)
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
                    .accessibilityIdentifier("account.deleteBlocked")
            } else if !showDeleteConfirm {
                Button(role: .destructive, action: { showDeleteConfirm = true }) {
                    Text("Delete Account")
                }
            } else {
                Text("Permanently deletes your account, statistics, and profile. This cannot be undone. Your username stays reserved for 30 days.")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)

                SecureField("Confirm password", text: $deletePassword)
                    .textContentType(.password)
                    .foregroundColor(Theme.textPrimary)

                if let error = authState.deleteAccountError {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(Theme.error)
                }

                Button(role: .destructive, action: deleteAccount) {
                    HStack {
                        if isDeleting {
                            ProgressView()
                                .tint(Theme.error)
                                .scaleEffect(0.8)
                        }
                        Text("Permanently Delete")
                            .bold()
                    }
                }
                .disabled(deletePassword.isEmpty || isDeleting)

                Button("Cancel") {
                    showDeleteConfirm = false
                    deletePassword = ""
                    authState.deleteAccountError = nil
                }
                .foregroundColor(Theme.textSecondary)
            }
        }
        .listRowBackground(Theme.surface)
    }

    // MARK: - Actions

    private func signOut() {
        // re-checked at the click: a game may have started under the Settings window
        guard accountBlocked == nil else { return }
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

    private func changePassword() {
        isChangingPassword = true
        authState.changePasswordResult = nil
        passwordChangeAttempt += 1
        let attempt = passwordChangeAttempt
        // trimmed like the web's form, so the new password is the one both sign-ins send
        let plan = PasswordChangePlan.make(current: currentPassword, new: newPassword)
        asTypedRetry.arm(plan.fallback)
        AuthEmitter.changePassword(current: plan.first.current, new: plan.first.new)

        // the button must not spin forever if no response arrives
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            guard isChangingPassword, attempt == passwordChangeAttempt else { return }
            isChangingPassword = false
            asTypedRetry.clear()
            authState.changePasswordResult = ChangePasswordResult(success: false, message: "No answer from the server. Try again.")
        }
    }

    private func deleteAccount() {
        guard accountBlocked == nil else { return }
        isDeleting = true
        authState.deleteAccountError = nil
        AuthEmitter.deleteAccount(password: deletePassword)

        // Fallback so the button doesn't spin forever if no response arrives
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            isDeleting = false
        }
    }
}

#if os(iOS)
/// Game notifications (the Account sheet's Notifications section): "Notify me when someone starts
/// a game", this device's own switch (`GamePushSettings`). Turning it on asks for the system's
/// permission; refused, it stays off with the line that says where to allow it and a button to
/// the app's page in Settings.
struct NewGameNotificationSection: View {
    @ObservedObject private var push: GamePushSettings
    @Environment(\.openURL) private var openURL

    init(push: GamePushSettings = .shared) {
        _push = ObservedObject(wrappedValue: push)
    }

    var body: some View {
        Section {
            // on while the permission prompt is up (showsOn), so it does not snap back under it
            Toggle(GamePushCopy.toggle, isOn: Binding(get: { push.showsOn }, set: { on in
                Task { @MainActor in await push.set(on) }
            }))
            .foregroundColor(Theme.textPrimary)
            .tint(Theme.primary)
            .disabled(push.asking)
            .accessibilityIdentifier("settings.newGamePush")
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
            Text("Notifications")
        } footer: {
            Text(GamePushCopy.footer)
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
#endif

/// The Sound switch and, while on, the volume slider (0 to 1, SoundPlayer): the Account sheet's
/// Sound section and the Mac's Settings > Sound.
struct SoundVolumeRows: View {
    @ObservedObject private var sounds = SoundPlayer.shared

    var body: some View {
        Toggle("Sound", isOn: $sounds.isEnabled)
            .foregroundColor(Theme.textPrimary)
            .tint(Theme.primary)
            .accessibilityIdentifier("settings.sound")
        if sounds.isEnabled {
            HStack(spacing: Theme.Space.s3) {
                Image(systemName: "speaker.fill")
                    .foregroundColor(Theme.textDim)
                    .accessibilityHidden(true)
                Slider(value: $sounds.volume, in: SoundPlayer.volumeRange)
                    .tint(Theme.primary)
                    .accessibilityLabel("Sound volume")
                    .accessibilityIdentifier("settings.soundVolume")
                Image(systemName: "speaker.wave.3.fill")
                    .foregroundColor(Theme.textDim)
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

/// Sign Out and Delete Account in the Mac's Settings window (Cmd-, opens it on any screen): only
/// from the main room, as the iOS Account sheet (which opens only there). In a lobby or at a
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

