#if os(macOS)
import SwiftUI
import PhotosUI

/// Settings > Account on the Mac (owner 2026-12-03: the iOS sheet in the Settings window "matches
/// the web client, but doesn't feel mac native"): a grouped Form like the Sound, Voice and Table
/// panes, built from the same state and models as the iOS Account sheet (AccountSettingsView,
/// OwnProfileSections), which iOS keeps unchanged.
///
/// - The header: my picture and name (`profile.hero`, an image dropped on it uploads), with
///   standard buttons Upload Photo… (a file panel) and Choose Avatar….
/// - Statistics: the system segmented picker (Humans / Bots / All, the Stats window's one choice)
///   and one row per statistic, the label left and the number right; Tournaments and Badges the
///   same way.
/// - Game History opens its own window (MacWindowID.gameHistory), never a page pushed in
///   Settings; Change Password…, Blocked Users… and Delete Account… are sheets; Sign Out… asks.
/// - Sign Out and Delete Account wait for the main room (AccountActionsRule); the pane shows no
///   Safety alert of its own and never clears the main window's feedback.
struct AccountPane: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var mainRoomState: MainRoomState
    @EnvironmentObject var lobbyState: LobbyState
    @EnvironmentObject var gameState: GameState
    @EnvironmentObject var tournamentState: TournamentState
    @EnvironmentObject var safetyState: SafetyState
    @EnvironmentObject var socketService: SocketService
    @EnvironmentObject var profileState: ProfileState
    @EnvironmentObject var leaderboardState: LeaderboardState
    @EnvironmentObject var recordsState: RecordsState
    @Environment(\.openWindow) private var openWindow
    /// Upload Photo's file panel (OwnProfileHost's OwnPictureImporter, on the Form).
    @Environment(\.importOwnPicture) private var importOwnPicture

    // OwnProfileHost acts on these (the iOS photo picker's binding is unused on the Mac)
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showsAvatarPicker = false

    @State private var sheet: AccountPaneSheet?
    @State private var confirmsSignOut = false
    /// The last password change's outcome, shown under the row once its sheet closed.
    @State private var passwordChanged: String?

    var body: some View {
        Form {
            header
            statistics
            if isMine, let history = profileState.ownTournaments, !history.isEmpty {
                AccountPaneTournaments(history: history, username: authState.username)
            }
            if isMine, let badges = profileState.ownBadges {
                AccountPaneBadges(badges: badges)
            }
            historySection
            securitySection
            legalSection
            accountActions
        }
        .formStyle(.grouped)
        .modifier(OwnProfileHost(pickedPhoto: $pickedPhoto, showsAvatarPicker: $showsAvatarPicker))
        .sheet(item: $sheet) { which in
            switch which {
            case .changePassword: ChangePasswordSheet { passwordChanged = $0 }
            case .blockedUsers: BlockedUsersSheet()
            case .deleteAccount: DeleteAccountSheet(blocked: { accountBlocked })
            }
        }
        .alert("Sign out of BAB Online?", isPresented: $confirmsSignOut) {
            Button("Cancel", role: .cancel) {}
            Button("Sign Out", action: signOut)
                .keyboardShortcut(.defaultAction)
        } message: {
            Text("You can sign in again with your username and password.")
        }
        #if DEBUG
        .onAppear { if let open = AccountPaneSheet.fixtureSheet { sheet = open } }
        #endif
        .onDisappear {
            authState.changePasswordResult = nil
            authState.deleteAccountError = nil
        }
    }

    // MARK: - Header: my picture and name

    private var header: some View {
        Section {
            HStack(spacing: Theme.Space.s4) {
                hero
                Spacer(minLength: Theme.Space.s2)
                // one column of equal-width buttons (each fills the widest one's width)
                VStack(alignment: .trailing, spacing: Theme.Space.s2) {
                    uploadButton
                    Button { showsAvatarPicker = true } label: {
                        Text("Choose Avatar\u{2026}").frame(maxWidth: .infinity)
                    }
                    .disabled(!canChangePicture)
                    .accessibilityIdentifier("profile.chooseAvatar")
                }
                .fixedSize()
            }
            .padding(.vertical, Theme.Space.s1)
            if profileState.pictureBusy {
                HStack(spacing: Theme.Space.s2) {
                    ProgressView().controlSize(.small)
                    Text("Saving your picture…")
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else if let notice = profileState.pictureNotice {
                Text(notice.message)
                    .foregroundStyle(notice.success ? Theme.success : Theme.error)
                    .accessibilityIdentifier("profile.pictureNotice")
            }
        }
    }

    /// The picture and name, one element (`profile.hero`); the buttons stay outside it.
    private var hero: some View {
        HStack(spacing: Theme.Space.s3) {
            ProfileAvatarView(pictureKey: isMine ? profileState.ownPictureKey : nil,
                              uploaded: isMine ? profileState.ownUploaded : nil,
                              placeholder: String(authState.username.prefix(1)).uppercased())
                .frame(width: AccountPaneLayout.pictureSize, height: AccountPaneLayout.pictureSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Signed in as")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(authState.username)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Your profile picture is what other players see")
        .accessibilityIdentifier("profile.hero")
        // an image dropped on the picture uploads as Upload Photo's (OwnPictureImport+macOS)
        .modifier(OwnPictureDrop(enabled: canChangePicture))
        .help("Drop an image here to make it your picture")
    }

    /// Upload Photo: the file panel (DEBUG `-uiPickPhoto`: the sample, through the same crop
    /// and send, since a UI test cannot drive the panel).
    @ViewBuilder
    private var uploadButton: some View {
        #if DEBUG
        if UIFixture.picksSamplePhoto {
            Button { profileState.upload(imageData: UIFixture.samplePhotoData()) } label: {
                Text("Upload Photo\u{2026}").frame(maxWidth: .infinity)
            }
                .disabled(!canChangePicture)
                .accessibilityIdentifier("profile.uploadPhoto")
        } else {
            panelButton
        }
        #else
        panelButton
        #endif
    }

    private var panelButton: some View {
        Button { importOwnPicture?.open() } label: {
            Text("Upload Photo\u{2026}").frame(maxWidth: .infinity)
        }
            .disabled(!canChangePicture)
            .help("Choose an image file, or drop one on your picture")
            .accessibilityIdentifier("profile.uploadPhoto")
    }

    /// A picture change needs the connection (fixture mode has none and answers by itself).
    private var canChangePicture: Bool {
        #if DEBUG
        if UIFixture.isActive { return !profileState.pictureBusy }
        #endif
        return !profileState.pictureBusy && socketService.isConnected
    }

    // MARK: - Statistics

    /// Mine only: another account's numbers (before this pane's first request) never show.
    private var isMine: Bool { profileState.ownUsername == authState.username }

    private var load: ProfileStatsLoad {
        (isMine ? profileState.ownLoads[leaderboardState.scope] : nil) ?? ProfileStatsLoad(isLoading: true)
    }

    /// One choice for the Stats window and both profiles, saved on disk (StatsScope).
    private var scope: Binding<StatsScope> {
        Binding(get: { leaderboardState.scope }, set: { s in
            leaderboardState.select(s)
            recordsState.select(s)
            requestStats(s)
        })
    }

    private func requestStats(_ scope: StatsScope) {
        guard !authState.username.isEmpty else { return }
        profileState.requestOwn(username: authState.username, scope: scope)
    }

    private var statistics: some View {
        AccountPaneStatistics(load: load, scope: scope, selectedScope: leaderboardState.scope) {
            requestStats(leaderboardState.scope)
        }
    }

    // MARK: - Game History, password, blocked users, legal

    /// My finished games, in their own window (owner 2026-11-28: one way in from Account; the
    /// View menu's Show Game History mirrors Show Stats).
    private var historySection: some View {
        Section {
            LabeledContent {
                Button("Show Game History") { openWindow(id: MacWindowID.gameHistory) }
                    .accessibilityIdentifier("account.gameHistory")
            } label: {
                Text("Game History")
                Text("Your finished games, hand by hand.")
            }
        }
    }

    private var securitySection: some View {
        Section {
            LabeledContent {
                Button("Change Password\u{2026}") { sheet = .changePassword }
                    .accessibilityIdentifier("account.changePassword")
            } label: {
                Text("Password")
                if let passwordChanged {
                    Text(passwordChanged)
                        .foregroundStyle(Theme.success)
                        .accessibilityIdentifier("account.changePasswordResult")
                }
            }
            LabeledContent {
                Button("Blocked Users\u{2026}") { sheet = .blockedUsers }
                    .accessibilityIdentifier("account.blockedUsers")
            } label: {
                Text("Blocked Users")
                Text(AccountPaneCopy.blockedSummary(safetyState.blockedUsers))
                    .accessibilityIdentifier("account.blockedSummary")
            }
        }
    }

    private var legalSection: some View {
        Section {
            Link(destination: AccountPaneCopy.privacyURL) {
                LabeledContent("Privacy Policy") { AccountPaneLinkGlyph() }
            }
            Link(destination: AccountPaneCopy.termsURL) {
                LabeledContent("Terms of Use") { AccountPaneLinkGlyph() }
            }
        }
        .foregroundStyle(.primary)
    }

    // MARK: - Sign Out and Delete Account

    /// Why Sign Out and Delete Account are off here (nil: they work): Settings opens over a
    /// lobby or a seated table, where they would leave without the Leave flow.
    private var accountBlocked: String? {
        AccountActionsRule.blockedReason(inSettingsWindow: true, screen: appState.screen)
    }

    private var accountActions: some View {
        Section {
            HStack {
                Button("Sign Out\u{2026}") { if accountBlocked == nil { confirmsSignOut = true } }
                    .disabled(accountBlocked != nil)
                    .accessibilityIdentifier("account.signOut")
                Spacer()
                Button("Delete Account\u{2026}", role: .destructive) { if accountBlocked == nil { sheet = .deleteAccount } }
                    .disabled(accountBlocked != nil)
                    .accessibilityIdentifier("account.delete")
            }
        } footer: {
            if let accountBlocked {
                Text(accountBlocked)
                    .accessibilityIdentifier("account.signOutBlocked")
            }
        }
    }

    private func signOut() {
        // re-checked at the click: a game may have started under the Settings window
        guard accountBlocked == nil else { return }
        AccountPaneActions.signOut(authState: authState, gameState: gameState, mainRoomState: mainRoomState,
                                   lobbyState: lobbyState, tournamentState: tournamentState,
                                   safetyState: safetyState, appState: appState, socketService: socketService)
        // the pane turns to "Not Signed In" (AccountSettingsTab); Settings stays open
    }
}

// MARK: - Rows

/// Sizes of the pane's pieces.
enum AccountPaneLayout {
    static let pictureSize: CGFloat = 64
    static let badgeSize: CGFloat = 36
}

/// The pane's words that are not the iOS sheet's.
enum AccountPaneCopy {
    static let privacyURL = URL(string: "https://babonline.io/privacy")!
    static let termsURL = URL(string: "https://babonline.io/terms")!

    /// The Blocked Users row's second line: "No one", "kim", "kim and ora", "3 people".
    static func blockedSummary<S: Sequence>(_ blocked: S) -> String where S.Element == String {
        let names = blocked.sorted()
        switch names.count {
        case 0: return "No one"
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names.count) people"
        }
    }
}

/// One statistic: its label left, its number right (monospaced digits); one element whose
/// value is the number (UI tests read `profile.stat.<id>`'s value, as the iOS tiles').
struct AccountPaneStatRow: View {
    let label: String
    let value: String
    let spoken: String
    let identifier: String

    var body: some View {
        LabeledContent(label) {
            Text(value)
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityValue(value)
        .accessibilityIdentifier(identifier)
        .exposesValueOnMac()
    }
}

/// The Statistics section, shared by Settings > Account and another player's profile on the Mac
/// (MacPlayerProfileForm): the system segmented picker (Humans / Bots / All, the Stats window's
/// one choice) and one row per statistic, the label left and the number right; the bots note,
/// a refresh failure over the last numbers, a first failure with Try Again, or the spinner. The
/// numbers and their requests are the caller's (each profile's own load).
struct AccountPaneStatistics: View {
    let load: ProfileStatsLoad
    let scope: Binding<StatsScope>
    /// The scope shown (the bots note reads it).
    let selectedScope: StatsScope
    /// The segmented picker; false where the window's toolbar has the same one (the Stats
    /// window's profile inspector), and the header names the scope instead.
    var showsPicker = true
    let retry: () -> Void

    var body: some View {
        Section {
            if showsPicker {
                Picker("Games", selection: scope) {
                    ForEach(StatsScope.allCases) { s in
                        Text(s.title).accessibilityLabel(s.spokenTitle).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("profile.scope")
                .help("Which games count: against people, against bots, or all")
            }

            if let stats = load.stats {
                if let failure = load.failure, !load.isLoading {
                    AccountPaneRefreshFailure(failure: failure, retry: retry)
                }
                if selectedScope == .bots && stats.gamesPlayed <= 0 {
                    Text(StatsScope.botStatsEmptyNote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("profile.botsEmpty")
                }
                ForEach(stats.cells) { cell in
                    AccountPaneStatRow(label: cell.label, value: cell.value, spoken: cell.spokenLabel,
                                       identifier: "profile.stat.\(cell.id)")
                        .opacity(load.isLoading ? 0.6 : 1)
                }
            } else if let failure = load.failure, !load.isLoading {
                LabeledContent {
                    Button("Try Again", action: retry)
                } label: {
                    Text(failure.isRateLimited ? "Too many requests. Please wait a moment, then try again."
                         : "Couldn't load statistics: \(failure.message)")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("profile.statsError")
            } else {
                HStack(spacing: Theme.Space.s2) {
                    ProgressView().controlSize(.small)
                    Text("Loading statistics…")
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile.loading")
            }
        } header: {
            if showsPicker {
                Text("Statistics")
            } else {
                Text(AccountPaneStatistics.header(scope: selectedScope))
                    .accessibilityIdentifier("profile.scopeHeader")
            }
        }
    }

    /// The header without the picker: the scope the toolbar's picker chose ("Statistics ·
    /// Human games").
    static func header(scope: StatsScope) -> String { "Statistics \u{00B7} \(scope.spokenTitle)" }
}

/// The refresh failed while the last numbers stay up.
private struct AccountPaneRefreshFailure: View {
    let failure: StatsFailure
    let retry: () -> Void

    var body: some View {
        LabeledContent {
            Button("Retry", action: retry)
        } label: {
            Label(failure.isRateLimited ? "Too many requests. Showing the last update." : "Couldn't refresh: \(failure.message)",
                  systemImage: failure.isRateLimited ? "hourglass" : "exclamationmark.triangle.fill")
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stats.refreshError")
    }
}

/// The trailing glyph of a row that opens the browser.
private struct AccountPaneLinkGlyph: View {
    var body: some View {
        Image(systemName: "arrow.up.forward.square")
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}

/// A player's tournaments (ProfileTournamentsSection's numbers and words, as Form rows): played,
/// won, Cut for a buck (once a cut was played), then the recent results. Settings > Account (mine)
/// and another player's profile on the Mac (MacPlayerProfileForm) give it their history.
struct AccountPaneTournaments: View {
    let history: TournamentHistory
    let username: String

    private typealias C = TournamentHistoryCopy

    var body: some View {
        Section {
            AccountPaneStatRow(label: C.played, value: "\(history.played)", spoken: "Tournaments played",
                               identifier: "profile.tournamentStat.played")
            AccountPaneStatRow(label: C.won, value: "\(history.won)", spoken: "Tournaments won",
                               identifier: "profile.tournamentStat.won")
            if let cut = C.cutStat(history) {
                AccountPaneStatRow(label: C.cut, value: cut, spoken: "Cut for a buck wins",
                                   identifier: "profile.tournamentStat.cut")
            }
        } header: {
            Text(C.title)
        }
        if !history.recent.isEmpty {
            Section {
                ForEach(Array(history.recent.enumerated()), id: \.element.id) { index, result in
                    resultRow(result)
                        .accessibilityIdentifier("profile.tournament.\(index)")
                }
            } header: {
                Text(C.recent)
            }
        }
    }

    private func resultRow(_ result: TournamentHistory.Result) -> some View {
        LabeledContent {
            Text(C.resultLabel(result))
                .fontWeight(.semibold)
                .foregroundStyle(result.won ? Theme.warning : .secondary)
        } label: {
            Text(result.name.isEmpty ? "Tournament" : result.name)
            let meta = C.meta(result)
            if !meta.isEmpty { Text(meta) }
            if let cut = C.cutLine(result, username: username) {
                Label(cut, systemImage: "dollarsign.circle.fill")
                    .foregroundStyle(result.cutWinner == username ? Theme.warning : .secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(C.spoken(result, username: username))
    }
}

/// A player's earned badges, one row each: the picture beside the name and description (mine in
/// Settings > Account, another player's in MacPlayerProfileForm).
struct AccountPaneBadges: View {
    let badges: [EarnedBadge]

    var body: some View {
        Section {
            if badges.isEmpty {
                Text(ProfileBadgesSection.emptyNote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("profile.badgesEmpty")
            } else {
                ForEach(badges) { badge in
                    HStack(spacing: Theme.Space.s3) {
                        BadgeArtView(id: badge.id)
                            .frame(width: AccountPaneLayout.badgeSize, height: AccountPaneLayout.badgeSize)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(badge.name)
                                .fontWeight(.semibold)
                            if !badge.description.isEmpty {
                                Text(badge.description)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(badge.description.isEmpty ? badge.name : "\(badge.name), \(badge.description)")
                    .accessibilityIdentifier("profile.badge.\(badge.id)")
                }
            }
        } header: {
            Text("Badges")
        }
    }
}

// MARK: - Sheets

/// The pane's sheets.
enum AccountPaneSheet: String, Identifiable, CaseIterable {
    case changePassword, blockedUsers, deleteAccount

    var id: String { rawValue }

    #if DEBUG
    /// `-uiAccountSheet changePassword|blockedUsers|deleteAccount` opens that sheet with the pane
    /// (agents' snapshots, MacProbes).
    static var fixtureSheet: AccountPaneSheet? {
        UserDefaults.standard.string(forKey: "uiAccountSheet").flatMap(AccountPaneSheet.init(rawValue:))
    }
    #endif
}

/// What Sign Out does, as the iOS sheet's signOut(): every state cleared, the sign-in screen,
/// and the connection cycled so the server's session ends.
@MainActor
enum AccountPaneActions {
    static func signOut(authState: AuthState, gameState: GameState, mainRoomState: MainRoomState,
                        lobbyState: LobbyState, tournamentState: TournamentState, safetyState: SafetyState,
                        appState: AppState, socketService: SocketService) {
        authState.clearCredentials()
        gameState.reset()
        mainRoomState.reset()
        lobbyState.reset()
        tournamentState.reset()
        safetyState.reset()
        VoiceChatManager.shared.forgetVolumes()  // per-player volumes are this account's
        VoiceChatManager.shared.forgetSessionMute()  // so is an unmute by hand: the next one starts muted
        appState.screen = .signIn
        // the auto session restore won't run: the credentials are cleared
        socketService.forceReconnect()
    }
}

/// Change Password…: the three fields in the Mac's two-column sheet layout, the same rules as
/// the iOS sheet's inline form (PasswordEntry, PasswordChangePlan, AsTypedRetry, the 10 s
/// fallback). On success the sheet closes and the row says so.
struct ChangePasswordSheet: View {
    /// The success message, for the Password row.
    let changed: (String) -> Void

    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var socketService: SocketService
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var newPasswordAgain = ""
    @State private var isChanging = false
    @State private var attempt = 0
    /// The change with the current password exactly as typed, sent once if the trimmed one is
    /// refused as the wrong current password.
    @State private var asTypedRetry = AsTypedRetry<PasswordChangeRequest>()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s4) {
            Text("Change Password")
                .font(.headline)
            Form {
                SecureField("Current password:", text: $currentPassword)
                    .textContentType(.password)
                    .accessibilityIdentifier("account.currentPassword")
                SecureField("New password:", text: $newPassword, prompt: Text("At least \(PasswordRule.minLength) characters"))
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("account.newPassword")
                SecureField("Again:", text: $newPasswordAgain)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("account.newPasswordAgain")
            }
            .formStyle(.columns)

            Group {
                if let problem = PasswordEntry.changeProblem(current: currentPassword, new: newPassword, again: newPasswordAgain) {
                    Text(problem).foregroundStyle(Theme.error)
                } else if let result = authState.changePasswordResult, !result.success {
                    Text(result.message)
                        .foregroundStyle(Theme.error)
                        .accessibilityIdentifier("account.changePasswordResult")
                } else {
                    Text("Your other devices will be signed out.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                if isChanging { ProgressView().controlSize(.small) }
                Spacer()
                // held while the change is on its way: only this sheet watches the answer, so
                // closing it then hid "Password changed" and dropped the as-typed retry
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isChanging)
                    .accessibilityIdentifier("account.changePasswordCancel")
                Button("Change Password", action: change)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isChanging || !socketService.isConnected
                              || !PasswordEntry.canChange(current: currentPassword, new: newPassword, again: newPasswordAgain))
                    .accessibilityIdentifier("account.changePasswordSubmit")
            }
        }
        .padding(Theme.Space.s5)
        .frame(width: 440)
        .interactiveDismissDisabled(isChanging)
        .onAppear { authState.changePasswordResult = nil }
        .onChange(of: authState.changePasswordResult) { _, result in
            guard let result else { return }
            if !result.success, let again = asTypedRetry.resend(afterRefusal: result.message, wrongPassword: PasswordEntry.wrongCurrentPassword) {
                // the trimmed current password was the wrong one and the typed one had a space
                // at an edge: that one goes once, with the same new password
                authState.changePasswordResult = nil
                AuthEmitter.changePassword(current: again.current, new: again.new)
                return
            }
            asTypedRetry.clear()
            isChanging = false
            A11y.announce(result.message)
            if result.success {
                changed(result.message)
                authState.changePasswordResult = nil
                dismiss()
            }
        }
        .onDisappear { asTypedRetry.clear() }
    }

    private func change() {
        isChanging = true
        authState.changePasswordResult = nil
        attempt += 1
        let sent = attempt
        // trimmed like the web's form, so the new password is the one both sign-ins send
        let plan = PasswordChangePlan.make(current: currentPassword, new: newPassword)
        asTypedRetry.arm(plan.fallback)
        AuthEmitter.changePassword(current: plan.first.current, new: plan.first.new)
        // the button must not wait forever if no response arrives
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            guard isChanging, sent == attempt else { return }
            isChanging = false
            asTypedRetry.clear()
            authState.changePasswordResult = ChangePasswordResult(success: false, message: "No answer from the server. Try again.")
        }
    }
}

/// Blocked Users…: each name with Unblock, or none. The Safety result shows in the main
/// window's surfaces (this sheet never shows or clears it).
struct BlockedUsersSheet: View {
    @EnvironmentObject var safetyState: SafetyState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s3) {
            Text("Blocked Users")
                .font(.headline)
            Text("You don't see their chat, and they can't see yours.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Group {
                if safetyState.blockedUsers.isEmpty {
                    Text("No blocked users")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(safetyState.blockedUsers.sorted(), id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button("Unblock") { SafetyEmitter.unblockUser(username: name) }
                                .controlSize(.small)
                                .accessibilityIdentifier("account.unblock.\(name)")
                        }
                    }
                    .listStyle(.bordered)
                    .alternatingRowBackgrounds()
                }
            }
            .frame(height: 180)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Space.s5)
        .frame(width: 400)
    }
}

/// Delete Account…: what it does, the password, then Delete Account (destructive). A refusal
/// (a wrong password) stays in the sheet; success signs out (AuthSocketHandler), which turns the
/// pane to "Not Signed In" and takes the sheet with it. Re-checked against AccountActionsRule.
struct DeleteAccountSheet: View {
    let blocked: () -> String?

    @EnvironmentObject var authState: AuthState
    @Environment(\.dismiss) private var dismiss

    @State private var password = ""
    @State private var isDeleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s4) {
            HStack(alignment: .top, spacing: Theme.Space.s3) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(Theme.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    Text("Delete your account?")
                        .font(.headline)
                    Text("Permanently deletes your account, statistics, and profile. This cannot be undone. Your username stays reserved for 30 days.")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Form {
                SecureField("Password:", text: $password)
                    .textContentType(.password)
                    .accessibilityIdentifier("account.deletePassword")
            }
            .formStyle(.columns)
            if let error = authState.deleteAccountError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("account.deleteError")
            }
            HStack {
                if isDeleting { ProgressView().controlSize(.small) }
                Spacer()
                // held while the deletion is on its way (its refusal shows only in this sheet)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isDeleting)
                Button("Delete Account", role: .destructive, action: delete)
                    .disabled(password.isEmpty || isDeleting)
                    .accessibilityIdentifier("account.deleteConfirm")
            }
        }
        .padding(Theme.Space.s5)
        .frame(width: 440)
        .interactiveDismissDisabled(isDeleting)
        .onAppear { authState.deleteAccountError = nil }
        .onChange(of: authState.deleteAccountError) { _, error in
            if error != nil { isDeleting = false }
        }
        .onDisappear { authState.deleteAccountError = nil }
    }

    private func delete() {
        guard blocked() == nil else { return dismiss() }
        isDeleting = true
        authState.deleteAccountError = nil
        // the password as typed (the server compares it)
        AuthEmitter.deleteAccount(password: password)
        // the button must not wait forever if no response arrives
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { isDeleting = false }
    }
}
#endif
