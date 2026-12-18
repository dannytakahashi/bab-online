import SwiftUI
import Combine

/// Another player's profile (the web's showPlayerProfilePage): the picture and name, Report
/// and Block / Unblock, and the same statistics as my own, for the games the Stats sheet
/// counts, then their tournament history and the badges they have earned. Opened from a chat line's long-press menu
/// ("View Profile"), a seat's avatar at the table and the online list (`playerProfileHost`).
/// My own name opens it too (owner 2026-11-28: my profile as others see it), with no Report or
/// Block (`safetyRow` is only for another account); the Settings sheet keeps my own profile and
/// its controls (ProfileState's own fields, untouched by `viewed`). A name with no account (a
/// bot's) says so.
///
/// On the Mac (2026-12-04, owner: the profile "seems wrong, feels like it should slide in from
/// the right maybe and be styled like the native design you used elsewhere") the page is the
/// Mac's own grouped Form (`MacPlayerProfileForm`, PlayerProfileForm+macOS.swift: Settings >
/// Account's rows), with this view's state, requests and alerts unchanged, in one of three
/// presentations (`MacProfilePresentation`): the inspector of a window that lists players (the
/// Players window, the Admin window's Players, the leaderboard), a popover where there is no list
/// (a seat, the watching pill, a lobby card's players), a sheet from a chat line.
struct PlayerProfileView: View {
    /// The name asked for.
    let username: String
    #if os(macOS)
    /// How the Mac shows it (`MacProfileEntry.presentation`).
    var presentation: MacProfilePresentation = .sheet
    /// A back button over the popover's leading corner (the lobby card's "‹ Players").
    var back: MacProfileBack?
    /// The Statistics section's own scope picker (`MacProfileEntry.showsScopePicker`: not in the
    /// Stats window, whose toolbar has the same picker).
    var showsScopePicker = true
    /// Whose report / block answer this profile's actions claim (ProfileSheets.feedbackOwner):
    /// the inspector's own id, which outlives the profile it shows, so an answer still on its way
    /// when the selection moves to the next player shows in the same window; nil, this view's.
    var feedbackId: UUID?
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
    @ObservedObject private var profileSheets = ProfileSheets.shared

    /// The open profile, once this view asked for it (its own slot: `sheetId`).
    /// Before this view has opened it (its first frame, onAppear not run yet), the cached answer
    /// (`ProfileState.preview`), so a profile seen before shows at once with no spinner.
    private var viewed: ProfileState.Viewed? {
        profileState.viewed(by: sheetId).flatMap { $0.requested == username ? $0 : nil }
            ?? (profileState.viewed(by: sheetId) == nil ? profileState.preview(username) : nil)
    }

    /// Whether this profile covers its surface and is counted in ProfileSheets (the alerts under
    /// it wait): every iOS sheet; on the Mac only a sheet (a chat line's), the one presentation
    /// that covers its window (an inspector sits beside its window's list, a popover is its own
    /// small window that a click elsewhere closes; review of the native profile, 2026-12-04).
    private var coversSurface: Bool {
        #if os(macOS)
        presentation == .sheet
        #else
        true
        #endif
    }

    /// The id this profile's answers are claimed under (`feedbackId`; iOS: its own).
    private var answerId: UUID {
        #if os(macOS)
        feedbackId ?? sheetId
        #else
        sheetId
        #endif
    }

    /// This profile sent a report, a block or an unblock: its answer shows here (the Mac, where
    /// several profiles and surfaces can be up at once; iOS has one). Called right after the
    /// emit, which clears any earlier claim (SafetyEmitter: a surface's own action claims none).
    private func claimFeedback() {
        #if os(macOS)
        profileSheets.claimFeedback(answerId)
        #endif
    }

    private var name: String { viewed?.displayName ?? username }

    /// One choice for the Stats sheet and both profiles, saved on disk (StatsScope).
    private var scope: Binding<StatsScope> {
        Binding(get: { leaderboardState.scope }, set: { s in
            leaderboardState.select(s)
            recordsState.select(s)
            profileState.requestViewed(scope: s, viewer: sheetId)
        })
    }

    private var load: ProfileStatsLoad { viewed?.loads[leaderboardState.scope] ?? ProfileStatsLoad(isLoading: true) }

    /// The server knows no such account (a bot seat's name, a deleted or renamed account).
    private var notFound: Bool {
        viewed?.username == nil && load.failure?.message == ProfileState.playerNotFound
    }

    /// Report and Block: another account only, never my own name or a name with no account.
    private var offersSafety: Bool {
        ProfileSafetyRule.offersSafety(account: viewed?.username, shown: name, me: authState.username)
    }

    var body: some View {
        #if os(macOS)
        switch presentation {
        case .sheet: hosted(macSheetBody)
        case .popover: hosted(macPopoverBody)
        case .inspector: hosted(macForm)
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
                    if offersSafety { safetyRow }
                    ProfileStatsSection(load: load, scope: scope) { profileState.requestViewed(scope: leaderboardState.scope, viewer: sheetId) }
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
    /// The Mac's page: the grouped Form with this view's numbers and actions.
    private var macForm: some View {
        MacPlayerProfileForm(username: username, name: name, viewed: viewed, load: load, scope: scope,
                             selectedScope: leaderboardState.scope, showsScopePicker: showsScopePicker, notFound: notFound,
                             offersSafety: offersSafety, blocked: safetyState.isBlocked(name),
                             retry: { profileState.requestViewed(scope: leaderboardState.scope, viewer: sheetId) },
                             report: { reportTarget = name },
                             blockOrUnblock: {
                                 if safetyState.isBlocked(name) {
                                     SafetyEmitter.unblockUser(username: name)
                                     claimFeedback()
                                 } else {
                                     confirmsBlock = true
                                 }
                             })
    }

    /// A chat line's sheet on the Mac: the Form in a navigation stack, for the title the sheet
    /// shows and its close button (Escape), at a fixed size inside the smallest window.
    private var macSheetBody: some View {
        NavigationStack {
            macForm
                .navigationTitle(name)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { SheetCloseButton(identifier: "profile.close") { dismiss() } }
                }
        }
        .frame(width: MacProfileLayout.sheetSize.width, height: MacProfileLayout.sheetSize.height)
    }

    /// The popover (a seat, the watching pill, a lobby card's players): the Form at a compact
    /// fixed size, scrolling inside it, under a strip with the close button (`profile.close`,
    /// Escape) and the lobby card's back button. It stays up while one of its alerts is (the
    /// report prompt, the block confirmation, the Safety answer, each a sheet on the popover's
    /// window), so a click in an alert never takes the profile away.
    private var macPopoverBody: some View {
        VStack(spacing: 0) {
            MacProfilePopoverBar(back: back) { dismiss() }
            macForm
        }
        .frame(width: MacProfilePopover.size.width, height: MacProfilePopover.size.height)
        // the window's own opaque ground, as Settings > Profile's Form has: the popover's glass
        // let the felt and the cards show through the rows at the table (review, 2026-12-04)
        .background(.windowBackground)
        .interactiveDismissDisabled(reportTarget != nil || confirmsBlock || safetyState.feedbackMessage != nil)
    }
    #endif

    /// What the sheet and the popover share: the identifier, the open-profile bookkeeping and
    /// the safety alerts, in this order.
    private func hosted<V: View>(_ page: V) -> some View {
        page
            #if os(macOS)
            // the popover and the inspector: one container for the identifier, without which it
            // lands on the elements inside (the close button lost `profile.close` that way, VM,
            // PR4b); the sheet as before (its title is the sheet's first group's first text)
            .modifier(MacProfileContainer(enabled: presentation != .sheet))
            #endif
            .accessibilityIdentifier("playerProfile")
            .onAppear {
                if coversSurface { ProfileSheets.shared.opened(sheetId) }
                profileState.view(username, scope: leaderboardState.scope, viewer: sheetId)
            }
            .onDisappear {
                // (an inspector's claim is its own, under `feedbackId`: released when it goes)
                ProfileSheets.shared.closed(sheetId)
                ProfileSheets.shared.releaseFeedback(sheetId)
                profileState.closeViewed(username, viewer: sheetId)
            }
            #if os(macOS)
            // the scope changed elsewhere while this stays up (an inspector beside the Stats
            // window's toolbar picker or Settings > Profile's): this profile asks for that scope
            // too, as its own picker does (a request already waiting is not sent twice; one that
            // failed is asked again, as the picker would)
            .onChange(of: leaderboardState.scope) { _, s in
                if viewed?.loads[s]?.stats == nil { profileState.requestViewed(scope: s, viewer: sheetId) }
            }
            // the answer this profile asked for was seen: nothing waits for it any more
            .onChange(of: safetyState.feedbackMessage) { _, message in
                if message == nil { profileSheets.releaseFeedback(answerId) }
            }
            #endif
            // the report prompt and the report / block feedback, presented from this sheet (the
            // surface under it cannot present while the sheet is up); on the Mac from the
            // popover or the inspector, as sheets on its window, and the answer only where the
            // action started (ProfileSheets.feedbackOwner)
            .modifier(SafetyAlertsModifier(reportTarget: $reportTarget, reportContext: "player profile", insideProfile: true,
                                           feedbackHere: ProfileSheets.profileShowsFeedback(viewer: answerId, modal: coversSurface,
                                                                                            owner: profileSheets.feedbackOwner),
                                           onReportSent: claimFeedback))
            .alert("Block \(name)?", isPresented: $confirmsBlock) {
                Button("Cancel", role: .cancel) {}
                Button("Block", role: .destructive) {
                    SafetyEmitter.blockUser(username: name)
                    claimFeedback()
                }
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

/// Who gets Report and Block on a profile (both platforms): another account, once a reply named
/// it (a name with no account has nothing to report), never my own name (owner 2026-11-28: my
/// profile as others see it, with no Report or Block).
enum ProfileSafetyRule {
    static func offersSafety(account: String?, shown: String, me: String) -> Bool {
        account != nil && shown != me
    }
}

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
///
/// On the Mac only a sheet (a chat line's) covers its window and is counted; an inspector stays
/// up beside its window's list and a popover is its own small window, so neither holds another
/// surface's alerts back. The report / block answer of an action a profile started goes to that
/// profile alone (`feedbackOwner`), never to another window's surface or a second profile; a
/// surface's own action claims none (SafetyEmitter clears the claim on every emit). Review of the
/// native profile, 2026-12-04. iOS never sets an owner, so it behaves as before.
final class ProfileSheets: ObservableObject {
    static let shared = ProfileSheets()
    @Published private(set) var open: Set<UUID> = []
    /// The profile whose Report / Block / Unblock waits for its answer, which only it shows.
    @Published private(set) var feedbackOwner: UUID?
    var isUp: Bool { !open.isEmpty }

    func opened(_ id: UUID) { open.insert(id) }
    func closed(_ id: UUID) {
        open.remove(id)
        if feedbackOwner == id { feedbackOwner = nil }
    }
    /// The screen changed: no sheet of the old screen is up any more (an inspector's claim stays:
    /// its window did not change).
    func screenChanged() {
        if let owner = feedbackOwner, open.contains(owner) { feedbackOwner = nil }
        if !open.isEmpty { open = [] }
    }

    /// `id`'s profile sent a report, a block or an unblock: its answer is shown there.
    func claimFeedback(_ id: UUID) { feedbackOwner = id }
    /// A report, block or unblock went out (SafetyEmitter): the answer it gets is that action's,
    /// so an earlier claim (a profile whose answer never came) stops holding it; the profile
    /// that sent this one claims it right after.
    func actionSent() { if feedbackOwner != nil { feedbackOwner = nil } }
    /// The answer was seen (its alert closed), or `id`'s profile went: nothing waits.
    func releaseFeedback(_ id: UUID) { if feedbackOwner == id { feedbackOwner = nil } }

    /// Whether a profile's own copy of the Safety alert shows an answer: the profile that asked
    /// for it; with no profile asking, a profile that covers its surface (`modal`: every iOS
    /// sheet, the Mac's chat-line sheet, under which the surface cannot present), as on iOS.
    static func profileShowsFeedback(viewer: UUID, modal: Bool, owner: UUID?) -> Bool {
        owner == viewer || (modal && owner == nil)
    }

    /// Whether a surface's copy (a chat, the table) shows it: no profile up over it, none asking.
    static func surfaceShowsFeedback(isUp: Bool, owner: UUID?) -> Bool { !isUp && owner == nil }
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
                #if os(macOS)
                // the chat lines' View Profile and anything else that asks (MacProfileEntry.chatLine)
                PlayerProfileView(username: t.username, presentation: MacProfileEntry.chatLine.presentation)
                #else
                PlayerProfileView(username: t.username)
                    .pageSheetSizing()
                #endif
            }
    }
}

#if os(macOS)
extension View {
    /// Another player's profile in a popover from this view (Mac PR4b; the native Form since
    /// 2026-12-04): a seat at the table and the watching pill (`entry`: `MacProfileEntry.seat` /
    /// `.watchingPill`), each with its own `item`. `arrowEdge` is the side of the anchor the
    /// popover opens on (`.trailing`: to its right; `.bottom`: below it).
    func profilePopover(item: Binding<ProfileTarget?>, entry: MacProfileEntry,
                        attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge) -> some View {
        popover(item: item, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) { t in
            PlayerProfileView(username: t.username, presentation: entry.presentation, showsScopePicker: entry.showsScopePicker)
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
