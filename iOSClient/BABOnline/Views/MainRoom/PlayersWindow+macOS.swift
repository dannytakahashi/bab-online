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
/// now · N"; else the search results. A click on a row (owner 2026-12-05; a double click before), a
/// double click, Return or the context menu's View Profile opens the window's profile inspector on
/// the trailing side (the native Form, MacProfileInspector, 2026-12-04), which then follows the
/// selection; the toolbar's toggle shows and hides it (`MacProfileInspectorRules.selection`).
/// Empty, no-result, offline and waiting states are ContentUnavailableViews. Every behaviour rule is
/// PlayerSearchState's, as on iOS: the debounce, stale replies, the cards requests and their
/// retries, the quiet lines (never an alert). It closes when the main room goes (the online list
/// is only kept up to date there), on sign-out and with the main window.
struct PlayersWindowView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var mainRoomState: MainRoomState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var profileState: ProfileState
    @EnvironmentObject var leaderboardState: LeaderboardState
    @ObservedObject private var search = PlayerSearchState.shared
    @Environment(\.dismissWindow) private var dismissWindow

    /// The selected row (its username).
    @State private var selection: String?
    /// Whether the profile inspector is open (it shows the selected row's player).
    @State private var showsProfile = false
    /// The selection while the inspector is hidden (`MacProfileInspectorRules.selection`).
    @State private var selectionAside: String?

    private var text: Binding<String> {
        Binding(get: { search.text }, set: { search.setText($0) })
    }

    private var content: PlayersWindowContent {
        PlayersWindowRules.content(phase: search.phase, showsProgress: search.showsProgress,
                                   online: mainRoomState.onlineUsers, me: authState.username,
                                   cards: search.cards, answeredQuery: search.answeredQuery)
    }

    var body: some View {
        // the profile is a MacTray, not `.inspector` (owner 2026-12-06: the list slid left while
        // the inspector opened, then snapped back; MacTray+macOS.swift says why); the list is the
        // window's root, as the Stats and Admin windows' content (no NavigationStack, and no
        // identifier out here, which would replace the List's own `players.list`)
        list
            .navigationTitle(PlayersWindowRules.title)
            .searchable(text: text, placement: .toolbar, prompt: PlayersSheet.prompt)
            .autocorrectionDisabled()
            .onSubmit(of: .search) { search.submit() }
            .macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal) {
                MacProfileInspector(subject: PlayersWindowRules.inspected(selection, in: content), entry: .playersWindow)
            }
            .toolbar {
                // directly before the system search field, which macOS keeps as the toolbar's
                // last item (Finder, Mail, Notes): `DefaultToolbarItem(kind: .search)` ahead
                // of the toggle did not move it (the VM, 2026-12-04: the toggle at 1003 pt,
                // the field from 1046 pt)
                ToolbarItem(placement: .primaryAction) { MacProfileInspectorToggle(isPresented: $showsProfile) }
            }
        // View > Show Profile / Hide Profile (Option-Command-I) while this window is key
        .macCommands(inspector: InspectorCommand(isOpen: showsProfile, titles: MacProfileInspectorRules.menuTitles,
                                                 toggle: { showsProfile.toggle() }))
        // the online list's pictures: every listed card on open, a joiner's after the pause
        .onAppear {
            selection = nil
            selectionAside = nil
            showsProfile = false
            if !MacAuxWindowRules.playersStaysOpen(screen: appState.screen) { return close() }
            search.sheetOpened(online: mainRoomState.onlineUsers)
            // the first rows' profiles, so the inspector shows one at once (ProfileState.prefetch)
            profileState.prefetch(mainRoomState.onlineUsers, scope: leaderboardState.scope)
        }
        .onChange(of: mainRoomState.onlineUsers) { _, online in
            search.onlineChanged(online)
            profileState.prefetch(online, scope: leaderboardState.scope)
        }
        // the selected row left the list (that player went offline, or the search moved on): the
        // selection goes, so the inspector says No Selection and never brings the player back
        // unasked when the name returns
        .onChange(of: content) { _, now in
            let kept = PlayersWindowRules.keptSelection(selection, in: now)
            if kept != selection { selection = kept }
        }
        // a click on a row opens the profile (MacProfileInspectorRules.opensOnSelect); closing it
        // sets the selection aside, so the next click opens it again, and Show Profile brings it back
        .onChange(of: selection) { _, now in
            let subject = PlayersWindowRules.inspected(now, in: content)
            guard let name = MacProfileInspectorRules.opensOnSelect(subject, isOpen: showsProfile) else { return }
            MacProfileInspectorRules.announceOpening(name, wasOpen: false)
            showsProfile = true
        }
        .onChange(of: showsProfile) { _, open in
            let next = MacProfileInspectorRules.selection(selection, aside: selectionAside, isOpen: open)
            selectionAside = next.aside
            selection = PlayersWindowRules.keptSelection(next.selection, in: content)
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

    /// The pointer rests on a row: that player's profile is asked for ahead of the click.
    private func prefetchOne(_ name: String) {
        profileState.prefetch([name], scope: leaderboardState.scope)
    }

    private var list: some View {
        List(selection: $selection) {
            switch content {
            case .online(let rows):
                Section {
                    ForEach(rows) { row in
                        PlayersWindowRow(row: row, open: open, hover: prefetchOne).tag(row.username)
                    }
                } header: {
                    Text(PlayersWindowRules.onlineHeader(rows.count))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("players.onlineHeader")
                }
            case .results(let rows):
                ForEach(rows) { row in
                    PlayersWindowRow(row: row, open: open, hover: prefetchOne).tag(row.username)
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
                Button(PlayersWindowRules.viewProfile) { open(target) }
            }
        } primaryAction: { names in
            // a double click (and Return, below)
            if let target = PlayersWindowRules.profileTarget(names) { open(target) }
        }
        .onKeyPress(.return) {
            guard let target = PlayersWindowRules.profileTarget(selection.map { [$0] } ?? []) else { return .ignored }
            open(target)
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

    /// A double click, Return, View Profile or VoiceOver's action: that row selected, the
    /// inspector open on it.
    private func open(_ target: ProfileTarget) {
        selection = target.username
        MacProfileInspectorRules.announceOpening(target.username, wasOpen: showsProfile)
        showsProfile = true
    }

    private func close() {
        showsProfile = false
        dismissWindow(id: MacWindowID.players)
    }
}

/// One player in the Players window: avatar, name, "You" on mine, and a green dot on a search
/// result who is online (the online list needs none: every row there is online). The row is one
/// accessibility element ("kim, online"; VoiceOver's default action opens the profile, as a double
/// click does).
private struct PlayersWindowRow: View {
    let row: PlayerSearchState.Row
    let open: (ProfileTarget) -> Void
    /// The pointer entered the row (ProfileState.prefetch).
    var hover: (String) -> Void = { _ in }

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
        .onHover { inside in if inside { hover(row.username) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spokenLabel)
        .accessibilityHint(row.profileHint)
        .accessibilityAction { open(ProfileTarget(username: row.username)) }
        .accessibilityAction(named: PlayersWindowRules.viewProfile) { open(ProfileTarget(username: row.username)) }
        .accessibilityIdentifier(row.inOnlineList ? "online.\(row.username)" : "players.result.\(row.username)")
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
    /// chevron, 2026-12-04, so the window never gets narrower than the 520 pt seen to fit). The
    /// default leaves that list beside the profile inspector at its ideal width. The smallest
    /// is 600 pt since the inspector (review, 2026-12-04): it keeps its 320 pt ideal there, and
    /// at 520 pt the list kept 202 pt (the VM); now about 280 pt, a row's picture and name.
    static let defaultSize = CGSize(width: 520 + MacProfileLayout.inspectorIdeal, height: 600)
    static let minSize = CGSize(width: 600, height: 360)

    /// The online list's section header (the iOS sheet's words).
    static func onlineHeader(_ count: Int) -> String { "Online now \u{00B7} \(count)" }

    static func noResultsDescription(query: String) -> String {
        query.isEmpty ? "No username matches." : "No username matches \u{201C}\(query)\u{201D}."
    }

    /// The rows `content` lists (none in an empty, waiting or unavailable state).
    static func rows(_ content: PlayersWindowContent) -> [PlayerSearchState.Row] {
        switch content {
        case .online(let shown), .results(let shown): return shown
        default: return []
        }
    }

    /// The selection kept after the list changed: only while its row is still shown.
    static func keptSelection(_ selection: String?, in content: PlayersWindowContent) -> String? {
        guard let selection else { return nil }
        return rows(content).contains(where: { $0.username == selection }) ? selection : nil
    }

    /// The profile inspector's player: the selected row's, while it is listed.
    static func inspected(_ selection: String?, in content: PlayersWindowContent) -> MacProfileSubject {
        keptSelection(selection, in: content).map { .player($0) } ?? .noSelection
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
