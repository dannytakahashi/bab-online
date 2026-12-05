#if os(macOS)
import AppKit
import SwiftUI

/// The Players window on the Mac (owner 2026-12-04, playtesting: "the ui for online players
/// doesn't feel like native macOS design language"). The main room toolbar's "N online" opens it
/// in place of the iOS Players sheet (PlayersSheet, which iOS keeps unchanged). A window of its own,
/// as Stats, Admin and Game History are, because it is something to browse, not a task to finish:
/// a sheet would block the main room (its lobbies, its chat) until it was dismissed. It holds the
/// standard toolbar search field (`.searchable`) over a system List (inset, the system's row
/// backgrounds and selection highlight, no felt): with nothing typed, who is online under "Online
/// now · N"; else the search results. A click selects a row; a double click, Return or the context
/// menu's View Profile opens that player's profile in a popover beside the row (the PR4b popover).
/// Empty, no-result, offline and waiting states are ContentUnavailableViews. Every behaviour rule is
/// PlayerSearchState's, as on iOS: the debounce, stale replies, the cards requests and their
/// retries, the quiet lines (never an alert). It closes when the main room goes (the online list
/// is only kept up to date there), on sign-out and with the main window.
struct PlayersWindowView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var mainRoomState: MainRoomState
    @EnvironmentObject var authState: AuthState
    @ObservedObject private var search = PlayerSearchState.shared
    @Environment(\.dismissWindow) private var dismissWindow

    /// The selected row (its username).
    @State private var selection: String?
    /// The profile shown in a popover beside its row.
    @State private var profile: ProfileTarget?

    private var text: Binding<String> {
        Binding(get: { search.text }, set: { search.setText($0) })
    }

    private var content: PlayersWindowContent {
        PlayersWindowRules.content(phase: search.phase, showsProgress: search.showsProgress,
                                   online: mainRoomState.onlineUsers, me: authState.username,
                                   cards: search.cards, answeredQuery: search.answeredQuery)
    }

    var body: some View {
        NavigationStack {
            list
                .navigationTitle(PlayersWindowRules.title)
                .searchable(text: text, placement: .toolbar, prompt: PlayersSheet.prompt)
                .autocorrectionDisabled()
                .onSubmit(of: .search) { search.submit() }
        }
        .accessibilityIdentifier("players.window")
        // the online list's pictures: every listed card on open, a joiner's after the pause
        .onAppear {
            selection = nil
            profile = nil
            if !MacAuxWindowRules.playersStaysOpen(screen: appState.screen) { return close() }
            search.sheetOpened(online: mainRoomState.onlineUsers)
        }
        .onChange(of: mainRoomState.onlineUsers) { _, online in search.onlineChanged(online) }
        // the popover's row left the list (that player went offline, or the search moved on):
        // its anchor is gone, so the profile is too, or it would pop up again unasked when the
        // name came back
        .onChange(of: content) { _, now in
            let kept = PlayersWindowRules.keptProfile(profile, in: now)
            if kept != profile { profile = kept }
        }
        // a reconnect while the window is up: the names whose answer never came are asked again
        // (a publisher, not an observed SocketService, so its other changes never redraw the list)
        .onReceive(SocketService.shared.$isSessionReady.removeDuplicates().dropFirst()) { ready in
            if ready { search.sessionRestored() }
        }
        .onChange(of: appState.screen) { _, screen in
            if !MacAuxWindowRules.playersStaysOpen(screen: screen) { close() }
        }
        // the main window closing quits the app: this window goes with it
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, MacWindowCloseGuard.isMainWindow(window) { close() }
        }
        // nothing kept, nothing waited for (the iOS sheet's onDisappear)
        .onDisappear { search.reset() }
    }

    private var list: some View {
        List(selection: $selection) {
            switch content {
            case .online(let rows):
                Section {
                    ForEach(rows) { row in
                        PlayersWindowRow(row: row, profile: $profile).tag(row.username)
                    }
                } header: {
                    Text(PlayersWindowRules.onlineHeader(rows.count))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("players.onlineHeader")
                }
            case .results(let rows):
                ForEach(rows) { row in
                    PlayersWindowRow(row: row, profile: $profile).tag(row.username)
                }
            default:
                EmptyView()
            }
        }
        .listStyle(.inset)
        .alternatingRowBackgrounds()
        .accessibilityIdentifier("players.list")
        .contextMenu(forSelectionType: String.self) { names in
            if let target = PlayersWindowRules.profileTarget(names) {
                Button(PlayersWindowRules.viewProfile) { profile = target }
            }
        } primaryAction: { names in
            // a double click (and Return, below)
            if let target = PlayersWindowRules.profileTarget(names) { profile = target }
        }
        .onKeyPress(.return) {
            guard let target = PlayersWindowRules.profileTarget(selection.map { [$0] } ?? []) else { return .ignored }
            profile = target
            return .handled
        }
        .overlay { emptyState }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            PlayerCardsProbe.Dots(pictures: PlayerSearchState.onlineRows(mainRoomState.onlineUsers, me: authState.username, cards: search.cards)
                .map { "\($0.username):\($0.pictureKey ?? "-")" }.joined(separator: ","))
        }
        #endif
    }

    /// What shows in place of rows: the system's empty states, and the spinner of a search that
    /// has waited with nothing on screen.
    @ViewBuilder
    private var emptyState: some View {
        switch content {
        case .online, .results, .waiting:
            EmptyView()
        case .searching:
            ProgressView {
                Text(PlayersWindowRules.searching)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("players.searching")
        case .noOneOnline:
            ContentUnavailableView {
                Label(PlayersWindowRules.noOneOnlineTitle, systemImage: "person.2")
            } description: {
                Text(PlayersWindowRules.noOneOnlineDescription)
                    .accessibilityIdentifier("players.noOneOnline")
            }
        case .noResults(let query):
            ContentUnavailableView {
                Label(PlayersWindowRules.noResultsTitle, systemImage: "magnifyingglass")
            } description: {
                Text(PlayersWindowRules.noResultsDescription(query: query))
                    .accessibilityIdentifier("players.noResults")
            }
        case .unavailable(let line):
            ContentUnavailableView {
                Label(PlayersWindowRules.unavailableTitle(line), systemImage: PlayersWindowRules.unavailableSymbol(line))
            } description: {
                Text(line)
                    .accessibilityIdentifier("players.unavailable")
            }
        }
    }

    private func close() {
        profile = nil
        dismissWindow(id: MacWindowID.players)
    }
}

/// One player in the Players window: avatar, name, "You" on mine, and a green dot on a search
/// result who is online (the online list needs none: every row there is online). The row is one
/// accessibility element ("kim, online"; VoiceOver's default action opens the profile, as a double
/// click does), and the profile's popover is anchored to it.
private struct PlayersWindowRow: View {
    let row: PlayerSearchState.Row
    @Binding var profile: ProfileTarget?

    /// This row's share of the window's one profile popover.
    private var mine: Binding<ProfileTarget?> {
        Binding(get: { profile?.username == row.username ? profile : nil },
                set: { new in
                    if let new { profile = new } else if profile?.username == row.username { profile = nil }
                })
    }

    var body: some View {
        HStack(spacing: 8) {
            AvatarImageView(pictureKey: row.pictureKey, name: row.username)
                .frame(width: PlayersWindowRules.avatarSize, height: PlayersWindowRules.avatarSize)
            Text(row.username)
                .lineLimit(1)
                .truncationMode(.tail)
            if row.isMe {
                Text(PlayersWindowRules.you)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if PlayersWindowRules.showsOnlineDot(row) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
                    .help("Online")
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spokenLabel)
        .accessibilityHint(row.profileHint)
        .accessibilityAction { profile = ProfileTarget(username: row.username) }
        .accessibilityAction(named: PlayersWindowRules.viewProfile) { profile = ProfileTarget(username: row.username) }
        .accessibilityIdentifier(row.inOnlineList ? "online.\(row.username)" : "players.result.\(row.username)")
        .profilePopover(item: mine, arrowEdge: .trailing)
    }
}

/// What the Players window's list shows (pure: PlayerSearchState's phase, read for the Mac).
enum PlayersWindowContent: Equatable {
    /// Nothing typed: who is online, under "Online now · N".
    case online([PlayerSearchState.Row])
    /// The latest answered query's players.
    case results([PlayerSearchState.Row])
    /// A search runs with nothing on screen, not yet long enough for the spinner.
    case waiting
    /// A search has waited 0.5 s with nothing on screen: the spinner.
    case searching
    /// Nothing typed and nobody in the online list (before the main room's first answer).
    case noOneOnline
    /// The answered query found nobody (the query answered, not the field: it may hold the next).
    case noResults(query: String)
    /// No search could be made or none answered: PlayerSearchState's quiet line.
    case unavailable(String)
}

/// The Players window's words and choices (unit-tested: MacPlayersWindowTests).
enum PlayersWindowRules {
    static let title = "Players"
    static let viewProfile = "View Profile"
    static let you = "You"
    static let searching = "Searching\u{2026}"
    static let noOneOnlineTitle = "No One Online"
    static let noOneOnlineDescription = "Players who are signed in appear here."
    static let noResultsTitle = "No Players Found"
    /// The avatar's side: a Mac list row's, smaller than iOS's 32 pt touch row.
    static let avatarSize: CGFloat = 28
    /// The window's default and smallest sizes: room for the title beside the toolbar's search
    /// field while it is focused (it widens then; at 440 pt the VM showed "Pl..." and an overflow
    /// chevron, 2026-12-04, so the window never gets narrower than the 520 pt seen to fit).
    static let defaultSize = CGSize(width: 520, height: 600)
    static let minSize = CGSize(width: 520, height: 360)

    /// The online list's section header (the iOS sheet's words).
    static func onlineHeader(_ count: Int) -> String { "Online now \u{00B7} \(count)" }

    static func noResultsDescription(query: String) -> String {
        query.isEmpty ? "No username matches." : "No username matches \u{201C}\(query)\u{201D}."
    }

    /// The profile popover kept after the list changed: only while its row is still shown.
    static func keptProfile(_ profile: ProfileTarget?, in content: PlayersWindowContent) -> ProfileTarget? {
        guard let profile else { return nil }
        let rows: [PlayerSearchState.Row]
        switch content {
        case .online(let shown), .results(let shown): rows = shown
        default: rows = []
        }
        return rows.contains(where: { $0.username == profile.username }) ? profile : nil
    }

    /// The empty state's title over PlayerSearchState's quiet line (its description).
    static func unavailableTitle(_ line: String) -> String {
        line == PlayerSearchState.offlineLine ? "Not Connected" : "Search Unavailable"
    }

    static func unavailableSymbol(_ line: String) -> String {
        switch line {
        case PlayerSearchState.offlineLine: return "wifi.slash"
        case PlayerSearchState.rateLimitedLine: return "hourglass"
        default: return "magnifyingglass"
        }
    }

    /// The green dot: a search result who is online (the online list's rows all are).
    static func showsOnlineDot(_ row: PlayerSearchState.Row) -> Bool { row.isOnline && !row.inOnlineList }

    /// The profile a double click, Return or View Profile opens: exactly one selected row.
    static func profileTarget(_ names: Set<String>) -> ProfileTarget? {
        guard names.count == 1, let name = names.first, !name.isEmpty else { return nil }
        return ProfileTarget(username: name)
    }

    static func content(phase: PlayerSearchState.Phase, showsProgress: Bool, online: [String], me: String,
                        cards: [String: String], answeredQuery: String?) -> PlayersWindowContent {
        switch phase {
        case .idle:
            let rows = PlayerSearchState.onlineRows(online, me: me, cards: cards)
            return rows.isEmpty ? .noOneOnline : .online(rows)
        case .searching:
            return showsProgress ? .searching : .waiting
        case .results(let results):
            if results.isEmpty { return .noResults(query: answeredQuery ?? "") }
            return .results(PlayerSearchState.resultRows(results, online: online, me: me))
        case .unavailable(let line):
            return .unavailable(line)
        }
    }
}

extension MacAuxWindowRules {
    /// The Players window lives in the main room only: the online list is kept up to date there
    /// alone (the server tells the main room's members), and the iOS sheet goes with the main room.
    static func playersStaysOpen(screen: AppState.Screen) -> Bool { screen == .mainRoom }
}
#endif
