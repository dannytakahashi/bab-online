#if os(macOS)
import SwiftUI

// Another player's profile on the Mac (owner 2026-12-04, playtesting: double clicking an online
// player "still opens a non-native looking profile ui which seems wrong, feels like it should
// slide in from the right maybe and be styled like the native design you used elsewhere?", and
// "same when double clicking a name in the admin panel"). The page is a grouped Form in Settings >
// Account's style (AccountPane: the header, AccountPaneStatistics, AccountPaneTournaments,
// AccountPaneBadges); PlayerProfileView keeps every rule (the requests on open and on a scope
// change, the stale guard on `viewed.requested`, the report prompt, the block confirmation, the
// Safety answer) and only hands this view its numbers and actions. Where it shows:
//
// - a window that lists players (the Players window, the Admin window's Players, the Stats
//   window's leaderboard): the window's inspector on the trailing side (`MacProfileInspector`,
//   SwiftUI's `.inspector`, which slides in from the right), opened by selecting a player's row
//   (a click, since 2026-12-05; the arrow keys too) or the row's View Profile, following the
//   list's selection while open, shown and hidden by the toolbar's `MacProfileInspectorToggle`;
// - a place with no list (a seat at the table, the watching pill, a lobby card's players): a
//   popover at a compact size with its close button;
// - a chat line's View Profile: a sheet.

/// How the Mac shows a profile.
enum MacProfilePresentation: Equatable {
    /// The trailing inspector of a window that lists players: no close button (the toolbar's
    /// toggle and the window manage it).
    case inspector
    /// A popover from a place with no list: compact, its close button (Escape).
    case popover
    /// A sheet (a chat line's View Profile): a navigation stack's title and close button.
    case sheet
}

/// Each place that opens a profile on the Mac, and how it shows it (the HIG: an inspector beside
/// a list, a popover at a spot, a sheet for a task over a surface).
enum MacProfileEntry: CaseIterable {
    case playersWindow, adminPlayers, leaderboard
    case seat, watchingPill, lobbyPlayers
    case chatLine

    var presentation: MacProfilePresentation {
        switch self {
        case .playersWindow, .adminPlayers, .leaderboard: return .inspector
        case .seat, .watchingPill, .lobbyPlayers: return .popover
        case .chatLine: return .sheet
        }
    }

    /// Whether the Statistics section has its own scope picker: not in the Stats window, whose
    /// toolbar has the same picker for the same setting a few points away (the HIG: one control
    /// per setting in a window); the section's header names the scope there instead.
    var showsScopePicker: Bool { self != .leaderboard }
}

/// A back button over a popover's leading corner (the lobby card's "‹ Players").
struct MacProfileBack {
    let title: String
    let hint: String
    let identifier: String
    let action: () -> Void
}

/// The profile's sizes on the Mac.
enum MacProfileLayout {
    /// The header's picture (Settings > Account's).
    static let pictureSize: CGFloat = AccountPaneLayout.pictureSize
    /// A chat line's sheet: inside the smallest main window (960 x 640) with its title bar.
    static let sheetSize = CGSize(width: 480, height: 560)
    /// The inspector's column: the stats' labels and numbers on one line at its minimum.
    static let inspectorMin: CGFloat = 280
    static let inspectorIdeal: CGFloat = 320
    static let inspectorMax: CGFloat = 440
}

/// What the inspector shows (pure; the windows' rules pick it from their selection).
enum MacProfileSubject: Equatable {
    /// Nothing selected (or the selected row left the list): "No Selection".
    case noSelection
    /// A player's profile.
    case player(String)
    /// A selected row that is no player (the leaderboard's population row, a merged or held name
    /// in the Admin window): "No Profile" with why.
    case noProfile(String)
}

enum MacProfileInspectorRules {
    /// How long the inspector waits for the selection to settle before it shows the newly
    /// selected player (arrow keys walking down the list ask for one profile, not one per row).
    static let followDelay: Duration = .milliseconds(200)
    static let noSelectionTitle = "No Selection"
    static let noSelectionMessage = "Select a player to see their profile."
    static let noProfileTitle = "No Profile"
    static let showProfile = "Show Profile"
    static let hideProfile = "Hide Profile"

    /// View > Show Profile / Hide Profile (Opt-Cmd-I) in the windows with a profile inspector:
    /// the toolbar toggle's words (`InspectorCommand.titles`).
    static let menuTitles = (open: hideProfile, closed: showProfile)

    /// The toolbar toggle's words for the inspector's state.
    static func toggleTitle(isPresented: Bool) -> String { isPresented ? hideProfile : showProfile }
    static func toggleHelp(isPresented: Bool) -> String {
        isPresented ? "Hide the profile" : "Show the profile again"
    }

    /// VoiceOver's word when selecting a row or View Profile opens the inspector (the
    /// keyboard focus stays on the list, so arrowing still moves the selection): "kim's profile".
    static func openingAnnouncement(_ name: String) -> String { "\(name)'s profile" }

    /// Says `openingAnnouncement` when the inspector was closed (an open one only follows the
    /// selection, which VoiceOver already reads).
    @MainActor
    static func announceOpening(_ name: String, wasOpen: Bool) {
        guard !wasOpen else { return }
        AccessibilityNotification.Announcement(openingAnnouncement(name)).post()
    }

    /// A single click opens the inspector (owner 2026-12-05, playtesting: "where we have to double
    /// click to open the side view (online players, leaderboard) I think single click is more
    /// appropriate"). When the selection moves to a row whose profile is `subject`: the player whose
    /// profile a closed inspector opens on, or nil when the inspector is already open (it only
    /// follows the selection) or the row has no profile of its own (the leaderboard's population
    /// row, a merged, renamed or held name in the Admin window, no row). Any selection of a
    /// player's row opens it, the arrow keys' too: the inspector is the selection's, so Hide clears
    /// the selection (`selection`) and the next row chosen, by click or key, shows again. View
    /// Profile (the row's menu, VoiceOver's action) opens it as before; a double click or Return
    /// lands on a row already open.
    static func opensOnSelect(_ subject: MacProfileSubject, isOpen: Bool) -> String? {
        guard !isOpen, case .player(let name) = subject else { return nil }
        return name
    }

    /// The selection, and the one kept aside, when the inspector is shown or hidden. Closing it
    /// sets the selection aside, so a click on any row, the one that was selected included, opens
    /// it again (`opensOnSelect`: a click on the row already selected changes nothing). Opening it
    /// with nothing selected (the toolbar's toggle, View > Show Profile) brings the set-aside row
    /// back, so Hide then Show shows the same player as before.
    static func selection<ID>(_ selection: ID?, aside: ID?, isOpen: Bool) -> (selection: ID?, aside: ID?) {
        isOpen ? (selection ?? aside, nil) : (nil, selection ?? aside)
    }

    /// Whether the inspector moves to `subject` at once (nothing shown yet: it just opened) or
    /// after `followDelay` (the selection changed under an open inspector); nil: nothing to do.
    /// From "No Selection" a player shows at once: nothing on screen to keep while the selection
    /// settles, and Show after Hide restores the set-aside row just after the inspector appears
    /// with nothing selected (review 2026-12-05: it waited `followDelay` on "No Selection").
    static func follow(shown: MacProfileSubject?, subject: MacProfileSubject) -> Duration? {
        guard let shown else { return .zero }
        if shown == subject { return nil }
        if shown == .noSelection, case .player = subject { return .zero }
        return followDelay
    }
}

/// The popover's top strip: the lobby card's back button on the leading side, the close button
/// (`profile.close`, Escape) on the trailing side.
struct MacProfilePopoverBar: View {
    let back: MacProfileBack?
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let back {
                Button(action: back.action) {
                    Label(back.title, systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("[", modifiers: .command)
                .focusEffectDisabled()
                .accessibilityLabel(back.title)
                .accessibilityHint(back.hint)
                .accessibilityIdentifier(back.identifier)
                .help(back.hint)
            }
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.cancelAction)
            // the popover makes its first control the key view as it opens: no ring drawn around
            // the close button on every open (review, 2026-12-04); Escape and Tab still reach it
            .focusEffectDisabled()
            .accessibilityLabel("Close")
            .accessibilityIdentifier("profile.close")
            .help("Close")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
}

/// One container for an identifier (`playerProfile`) where `enabled`.
struct MacProfileContainer: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityElement(children: .contain)
        } else {
            content
        }
    }
}

/// Another player's profile as a grouped Form (Settings > Account's style): the header (picture,
/// name, Report… and Block… / Unblock as standard buttons, only for another account), Statistics
/// (the segmented scope picker and one row per statistic), Tournaments, Badges. A name with no
/// account is a ContentUnavailableView. Everything it shows and does comes from
/// PlayerProfileView, which owns the state.
struct MacPlayerProfileForm: View {
    /// The name asked for.
    let username: String
    /// The name shown (the reply's account, else the name asked for).
    let name: String
    let viewed: ProfileState.Viewed?
    let load: ProfileStatsLoad
    let scope: Binding<StatsScope>
    let selectedScope: StatsScope
    var showsScopePicker = true
    let notFound: Bool
    let offersSafety: Bool
    let blocked: Bool
    let retry: () -> Void
    let report: () -> Void
    let blockOrUnblock: () -> Void

    var body: some View {
        if notFound {
            ContentUnavailableView {
                Label(MacProfileInspectorRules.noProfileTitle, systemImage: "person.slash")
            } description: {
                Text(MacPlayerProfileForm.notFoundMessage(username))
                    .accessibilityIdentifier("profile.notFound")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Form {
                header
                AccountPaneStatistics(load: load, scope: scope, selectedScope: selectedScope, showsPicker: showsScopePicker, retry: retry)
                // their tournament history, between the statistics and the badges as on the web
                if let history = viewed?.tournaments, !history.isEmpty {
                    AccountPaneTournaments(history: history, username: viewed?.username ?? username)
                }
                // their earned badges (once a reply said them)
                if let badges = viewed?.badges {
                    AccountPaneBadges(badges: badges)
                }
            }
            .formStyle(.grouped)
        }
    }

    /// The not-found words (the iOS profile's).
    static func notFoundMessage(_ username: String) -> String {
        username.hasPrefix("🤖") ? "Bots don't have a profile." : "This player has no profile."
    }

    // MARK: Header

    private var header: some View {
        Section {
            // the buttons beside the name where it fits whole, else under it
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.s4) {
                    hero
                    Spacer(minLength: Theme.Space.s2)
                    if offersSafety {
                        VStack(alignment: .trailing, spacing: Theme.Space.s2) { safetyButtons }
                            .fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    hero
                    if offersSafety {
                        HStack(spacing: Theme.Space.s2) {
                            Spacer(minLength: 0)
                            safetyButtons
                        }
                    }
                }
            }
            .padding(.vertical, Theme.Space.s1)
        }
    }

    /// The picture and the name (`profile.hero`; the name `profile.name`, as the iOS page's).
    private var hero: some View {
        HStack(spacing: Theme.Space.s3) {
            ProfileAvatarView(pictureKey: viewed?.pictureKey, placeholder: String(name.prefix(1)).uppercased())
                .frame(width: MacProfileLayout.pictureSize, height: MacProfileLayout.pictureSize)
                .accessibilityLabel("\(name)'s profile picture")
                .accessibilityAddTraits(.isImage)
            Text(name)
                .font(.title2.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(name)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("profile.name")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.hero")
    }

    /// Report… (the reason prompt) and Block… (its confirmation) / Unblock (at once): one column
    /// of equal-width standard buttons. VoiceOver and the UI tests read their plain words.
    @ViewBuilder
    private var safetyButtons: some View {
        Button(action: report) {
            Text("Report\u{2026}").frame(maxWidth: .infinity)
        }
        .accessibilityLabel("Report")
        .help("Report this player for review")
        .accessibilityIdentifier("profile.report")
        Button(role: blocked ? nil : .destructive, action: blockOrUnblock) {
            Text(blocked ? "Unblock" : "Block\u{2026}").frame(maxWidth: .infinity)
        }
        .accessibilityLabel(blocked ? "Unblock" : "Block")
        .help(blocked ? "See their chat again" : "Hide their chat, and yours from them")
        .accessibilityIdentifier("profile.block")
    }
}

/// The inspector of a window that lists players: the selected player's profile, "No Selection",
/// or "No Profile" for a row that is no player. While open it follows the selection, after
/// `followDelay` once something shows, so arrowing down a list asks for the player it stops on.
struct MacProfileInspector: View {
    let subject: MacProfileSubject
    /// The window it belongs to (`MacProfileEntry.playersWindow`, `.adminPlayers`, `.leaderboard`).
    let entry: MacProfileEntry
    /// What shows: nil until the inspector's first frame, then `subject` once it settled.
    @State private var shown: MacProfileSubject?
    /// The id every profile it shows claims its report / block answer under: a Report… still
    /// waiting for its answer when the selection moves on (a new view per player) answers here,
    /// not in another window (review, 2026-12-04). Released when the inspector goes.
    @State private var feedbackId = UUID()

    var body: some View {
        content(shown ?? subject)
            .inspectorColumnWidth(min: MacProfileLayout.inspectorMin, ideal: MacProfileLayout.inspectorIdeal,
                                  max: MacProfileLayout.inspectorMax)
            .task(id: subject) {
                guard let wait = MacProfileInspectorRules.follow(shown: shown, subject: subject) else { return }
                if wait > .zero {
                    try? await Task.sleep(for: wait)
                    if Task.isCancelled { return }
                }
                shown = subject
            }
            .onDisappear { ProfileSheets.shared.releaseFeedback(feedbackId) }
    }

    @ViewBuilder
    private func content(_ subject: MacProfileSubject) -> some View {
        switch subject {
        case .noSelection:
            ContentUnavailableView {
                Label(MacProfileInspectorRules.noSelectionTitle, systemImage: "person.crop.circle")
            } description: {
                Text(MacProfileInspectorRules.noSelectionMessage)
                    .accessibilityIdentifier("profile.noSelection")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .noProfile(let why):
            ContentUnavailableView {
                Label(MacProfileInspectorRules.noProfileTitle, systemImage: "person.slash")
            } description: {
                Text(why)
                    .accessibilityIdentifier("profile.notFound")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .player(let name):
            // a new view per player: its onAppear asks for that profile, its onDisappear closes
            // the one before (`closeViewed` is guarded by the name, so the order never matters)
            PlayerProfileView(username: name, presentation: entry.presentation, showsScopePicker: entry.showsScopePicker,
                              feedbackId: feedbackId)
                .id(name)
        }
    }
}

/// The toolbar's inspector toggle (the standard trailing-sidebar symbol, "Show Profile" /
/// "Hide Profile", its tooltip).
struct MacProfileInspectorToggle: View {
    @Binding var isPresented: Bool

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label(MacProfileInspectorRules.toggleTitle(isPresented: isPresented), systemImage: "sidebar.trailing")
        }
        .help(MacProfileInspectorRules.toggleHelp(isPresented: isPresented))
        .accessibilityIdentifier("profile.inspectorToggle")
    }
}
#endif
