import SwiftUI
import Combine

/// Another player's profile (the web's showPlayerProfilePage): the picture and name, Report
/// and Block / Unblock, and the same statistics as my own, for the games the Stats sheet
/// counts, then their tournament history and the badges they have earned. Opened from a chat line's long-press menu
/// ("View Profile"), a seat's avatar at the table and the online list (`playerProfileHost`).
/// My own name opens it too (owner 2026-11-28: my profile as others see it), with no Report or
/// Block (`safetyRow` is only for another account); the Account sheet keeps my own profile and
/// its controls (ProfileState's own fields, untouched by `viewed`). A name with no account (a
/// bot's) says so.
///
/// On the Mac (PR4b) the Players sheet's rows, the leaderboard's avatars and a seat at the table
/// show it in a popover (`inPopover`, `profilePopover`): no navigation stack (nothing in it
/// navigates; a popover has no title bar), the hero's name is the title and a close button
/// (`profile.close`, Escape) sits in its top trailing corner. Chat lines keep the sheet.
struct PlayerProfileView: View {
    /// The name asked for.
    let username: String
    #if os(macOS)
    /// Shown in a popover (`profilePopover`), not a sheet.
    var inPopover = false
    #endif

    @EnvironmentObject var profileState: ProfileState
    @EnvironmentObject var safetyState: SafetyState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var leaderboardState: LeaderboardState
    @EnvironmentObject var recordsState: RecordsState
    @Environment(\.dismiss) private var dismiss

    @State private var reportTarget: String?
    @State private var confirmsBlock = false
    @State private var sheetId = UUID()

    /// The open profile, once this sheet asked for it.
    private var viewed: ProfileState.Viewed? {
        profileState.viewed.flatMap { $0.requested == username ? $0 : nil }
    }

    private var name: String { viewed?.displayName ?? username }

    /// One choice for the Stats sheet and both profiles, saved on disk (StatsScope).
    private var scope: Binding<StatsScope> {
        Binding(get: { leaderboardState.scope }, set: { s in
            leaderboardState.select(s)
            recordsState.select(s)
            profileState.requestViewed(scope: s)
        })
    }

    private var load: ProfileStatsLoad { viewed?.loads[leaderboardState.scope] ?? ProfileStatsLoad(isLoading: true) }

    /// The server knows no such account (a bot seat's name, a deleted or renamed account).
    private var notFound: Bool {
        viewed?.username == nil && load.failure?.message == ProfileState.playerNotFound
    }

    var body: some View {
        #if os(macOS)
        if inPopover {
            hosted(popoverBody)
        } else {
            hosted(sheetBody)
        }
        #else
        hosted(sheetBody)
        #endif
    }

    /// The profile's page: the picture and name, Report / Block, the statistics, the tournaments
    /// and the badges.
    private var scroll: some View {
        ScrollView {
            VStack(spacing: Theme.Space.s4) {
                hero
                if notFound {
                    StatsMessageView(symbol: "person.slash", title: "No Profile",
                                     message: username.hasPrefix("🤖") ? "Bots don't have a profile." : "This player has no profile.",
                                     identifier: "profile.notFound")
                } else {
                    if viewed?.username != nil && name != authState.username { safetyRow }
                    ProfileStatsSection(load: load, scope: scope) { profileState.requestViewed(scope: leaderboardState.scope) }
                        .padding(Theme.Space.s4)
                        .background(Theme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
                    // their tournament history, between the statistics and the badges as on the web
                    if let history = viewed?.tournaments, !history.isEmpty {
                        ProfileTournamentsSection(history: history, username: viewed?.username ?? username)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.Space.s4)
                            .background(Theme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
                    }
                    // their earned badges, below the statistics as on the web (once a reply said them)
                    if let badges = viewed?.badges {
                        ProfileBadgesSection(badges: badges)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.Space.s4)
                            .background(Theme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
                    }
                }
            }
            .padding(Theme.Space.s4)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
    }

    /// The sheet (iOS; the Mac's chat lines): a navigation stack for the title and the close button.
    private var sheetBody: some View {
        NavigationStack {
            scroll
                .navigationTitle(name)
                .inlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { SheetCloseButton(identifier: "profile.close") { dismiss() } }
                }
        }
    }

    #if os(macOS)
    /// The popover (Mac PR4b): the page at a fixed size with the close button over its top
    /// trailing corner (Escape presses it, as does NSPopover's own cancel). It stays up while
    /// one of its alerts is (the report prompt, the block confirmation, the Safety answer, each
    /// a sheet on the popover's window), so a click in an alert never takes the profile away.
    private var popoverBody: some View {
        scroll
            .overlay(alignment: .topTrailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("profile.close")
                .help("Close")
                .padding(Theme.Space.s2)
            }
            .frame(width: MacProfilePopover.size.width, height: MacProfilePopover.size.height)
            // one container for `hosted`'s identifier ("playerProfile"): without it that
            // identifier lands on the overlay's button too, replacing `profile.close` (VM, PR4b)
            .accessibilityElement(children: .contain)
            .interactiveDismissDisabled(reportTarget != nil || confirmsBlock || safetyState.feedbackMessage != nil)
    }
    #endif

    /// What the sheet and the popover share: the identifier, the open-profile bookkeeping and
    /// the safety alerts, in this order.
    private func hosted<V: View>(_ page: V) -> some View {
        page
            .accessibilityIdentifier("playerProfile")
            .onAppear {
                ProfileSheets.shared.opened(sheetId)
                profileState.view(username, scope: leaderboardState.scope)
            }
            .onDisappear {
                ProfileSheets.shared.closed(sheetId)
                profileState.closeViewed(username)
            }
            // the report prompt and the report / block feedback, presented from this sheet (the
            // surface under it cannot present while the sheet is up); on the Mac from the
            // popover, as sheets on its window
            .modifier(SafetyAlertsModifier(reportTarget: $reportTarget, reportContext: "player profile", insideProfile: true))
            .alert("Block \(name)?", isPresented: $confirmsBlock) {
                Button("Cancel", role: .cancel) {}
                Button("Block", role: .destructive) { SafetyEmitter.blockUser(username: name) }
            } message: {
                Text(SeatSafety.blockMessage)
            }
    }

    private var hero: some View {
        VStack(spacing: Theme.Space.s3) {
            ProfileAvatarView(pictureKey: viewed?.pictureKey, placeholder: String(name.prefix(1)).uppercased())
                .frame(width: 112, height: 112)
                .accessibilityLabel("\(name)'s profile picture")
                .accessibilityAddTraits(.isImage)
            Text(name)
                .font(.title2.bold())
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("profile.name")
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Space.s4)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
    }

    /// Report | Block (side by side; stacked where they do not fit, e.g. the largest text sizes).
    private var safetyRow: some View {
        let blocked = safetyState.isBlocked(name)
        let layout = ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.s3) { safetyButtons(blocked) }
            VStack(spacing: Theme.Space.s2) { safetyButtons(blocked) }
        }
        return layout
    }

    @ViewBuilder
    private func safetyButtons(_ blocked: Bool) -> some View {
        safetyButton("Report", symbol: "exclamationmark.bubble", tone: Theme.warning, id: "profile.report") {
            reportTarget = name
        }
        safetyButton(blocked ? "Unblock" : "Block", symbol: blocked ? "hand.raised.slash" : "hand.raised",
                     tone: blocked ? Theme.textPrimary : Theme.error, id: "profile.block") {
            if blocked { SafetyEmitter.unblockUser(username: name) } else { confirmsBlock = true }
        }
    }

    private func safetyButton(_ title: String, symbol: String, tone: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, Theme.Space.s4)
                .frame(maxWidth: .infinity, minHeight: Theme.hitTarget)
                .foregroundStyle(tone)
                .background(Theme.buttonSecondary)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(Theme.buttonSecondaryBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

// MARK: - Opening a profile

/// A player whose profile sheet is up.
struct ProfileTarget: Identifiable, Equatable {
    let username: String
    var id: String { username }
}

private struct ViewPlayerProfileKey: EnvironmentKey {
    static let defaultValue: ((String) -> Void)? = nil
}

extension EnvironmentValues {
    /// Opens a player's profile on the nearest `playerProfileHost`; nil where there is none.
    var viewPlayerProfile: ((String) -> Void)? {
        get { self[ViewPlayerProfileKey.self] }
        set { self[ViewPlayerProfileKey.self] = newValue }
    }
}

/// Whether a player profile sheet is up, for the alert hosts under it (SafetyAlertsModifier).
/// Each sheet is counted by its own id, and a change of screen (the game ends, a sign-out, a
/// forced logout: the sheet's presenter goes away, perhaps without its onDisappear) forgets
/// them all, so a sheet that never said it closed cannot hold the alerts back for good.
final class ProfileSheets: ObservableObject {
    static let shared = ProfileSheets()
    @Published private(set) var open: Set<UUID> = []
    var isUp: Bool { !open.isEmpty }

    func opened(_ id: UUID) { open.insert(id) }
    func closed(_ id: UUID) { open.remove(id) }
    /// The screen changed: no sheet of the old screen is up any more.
    func screenChanged() { if !open.isEmpty { open = [] } }
}

/// A tap on a seat's avatar at the table (GameSKScene+SeatTap), for the table's profile host:
/// the sheet on iOS (`playerProfileHost(seatTaps: true)`), a popover at the seat on the Mac
/// (GameContainerView, `SeatProfileSpot`).
enum SeatTaps {
    static let subject = PassthroughSubject<String, Never>()
}

/// Presents PlayerProfileView as a sheet for the views inside it (`viewPlayerProfile`), and,
/// at the table, for a tapped seat avatar.
struct PlayerProfileHost: ViewModifier {
    var seatTaps = false
    @State private var target: ProfileTarget?

    func body(content: Content) -> some View {
        content
            .environment(\.viewPlayerProfile, { name in
                guard !name.isEmpty else { return }
                target = ProfileTarget(username: name)
            })
            .onReceive(SeatTaps.subject) { name in
                if seatTaps, target == nil, !name.isEmpty { target = ProfileTarget(username: name) }
            }
            .sheet(item: $target) { t in
                PlayerProfileView(username: t.username)
                    .pageSheetSizing()
            }
    }
}

#if os(macOS)
extension View {
    /// Another player's profile in a popover from this view (Mac PR4b): the Players sheet's
    /// rows and the leaderboard's avatars keep their own `item` (local state, so nothing falls
    /// back to the host's sheet), the table its seat's. `arrowEdge` is the side of the anchor the
    /// popover opens on (`.trailing`: to its right; `.bottom`: below it).
    func profilePopover(item: Binding<ProfileTarget?>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
                        arrowEdge: Edge) -> some View {
        popover(item: item, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) { t in
            PlayerProfileView(username: t.username, inPopover: true)
        }
    }
}
#endif

extension View {
    /// Hosts the player profile sheet for this surface (`seatTaps`: the table's seat avatars too).
    func playerProfileHost(seatTaps: Bool = false) -> some View {
        modifier(PlayerProfileHost(seatTaps: seatTaps))
    }
}
