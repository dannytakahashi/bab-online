#if os(macOS)
import SwiftUI

extension GameHistory.ListRow: Identifiable {
    var id: String { gameId }
}

/// My finished games on the Mac (owner 2026-12-04: the window still showed the iOS felt rows): a
/// native Table on the window's own background, with the system's alternating rows and
/// selection. Columns Result ("Won" in green, "Lost" red, "Tied" grey), Score (mine first, each
/// in its pair's colour, as the scorecard), Date, With (my partner) and Against (the other pair):
/// the players' names, never a team's number or "Opponents". A click selects; a double click,
/// Return, the row's trailing chevron, the toolbar's Open Game or the row's context menu opens
/// the game (GameHistoryOpening: the window pushes pages, so a click stays a selection). Not sortable: the list is paged
/// newest first by the server's cursor (the last row's `completedAt`), as the Admin window's
/// Audit. The next page comes when the last row is on screen (`onShownOnMac`: a Table builds only
/// the rows in sight) or by Show More in a bar under the table (with the page's loading and its
/// failure and Try Again); the first page's loading, failure and the empty list are the
/// system's views over the table. VoiceOver reads a row as its one sentence (the Result cell
/// carries it, the other cells are hidden), as the iOS row.
struct GameHistoryTable: View {
    @ObservedObject var history: GameHistoryState
    let open: (GameHistoryRoute) -> Void
    @State private var selection: String?
    /// The table's frame, for the last row's `onShownOnMac`.
    @State private var viewport: CGRect = .null

    private var rows: [GameHistory.ListRow] { history.games.map { GameHistory.listRow($0) } }

    var body: some View {
        Table(rows, selection: $selection) {
            TableColumn(GameHistoryMacCopy.columns[0]) { r in
                Text(r.result.rawValue)
                    .fontWeight(.semibold)
                    .foregroundStyle(GameHistoryResult.colour(r.result))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(r.spoken)
                    .accessibilityHint(GameHistoryOpening.game.hint)
                    .accessibilityAction(named: GameHistoryOpening.game.title) { open(.game(r.gameId)) }
                    .accessibilityIdentifier("history.game.\(r.gameId)")
                    // the next page once the last row is in sight (each time it comes back too;
                    // GameHistoryState asks only while a page can be asked for)
                    .onShownOnMac(in: viewport) {
                        if GameHistoryMacCopy.pagesFrom(r.gameId, games: history.games) { history.requestMore(retry: false) }
                    }
            }
            .width(min: 52, ideal: 60, max: 80)
            TableColumn(GameHistoryMacCopy.columns[1]) { r in
                let mine = Text(GameHistory.scoreText(r.mine)).foregroundColor(Theme.team(r.colours[0]))
                let dash = Text(verbatim: "\u{2013}").foregroundColor(.secondary)
                let theirs = Text(GameHistory.scoreText(r.theirs)).foregroundColor(Theme.team(r.colours[1]))
                Text("\(mine) \(dash) \(theirs)")
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
            .width(min: 84, ideal: 104, max: 140)
            TableColumn(GameHistoryMacCopy.columns[2]) { r in
                Text(r.date)
                    .monospacedDigit()
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
            .width(min: 80, ideal: 130)
            TableColumn(GameHistoryMacCopy.columns[3]) { r in
                Text(r.partner)
                    .lineLimit(1)
                    .help(r.partner)
                    .accessibilityHidden(true)
            }
            .width(min: 60, ideal: 110)
            TableColumn(GameHistoryMacCopy.columns[4]) { r in
                Text(GameHistoryMacCopy.against(r))
                    .lineLimit(1)
                    .help(GameHistoryMacCopy.against(r))
                    .accessibilityHidden(true)
            }
            .width(min: 90, ideal: 180)
            // every row opens: a chevron at its end says so, and a click on it opens the game
            TableColumn("") { r in
                GameHistoryOpenChevron(opening: .game, id: "history.open.\(r.gameId)") { open(.game(r.gameId)) }
            }
            .width(GameHistoryOpening.chevronColumn)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let route = GameHistoryMacCopy.opening(ids) {
                Button(GameHistoryOpening.game.title) { open(route) }
            }
        } primaryAction: { ids in
            if let route = GameHistoryMacCopy.opening(ids) { open(route) }
        }
        // Return opens the selected game (the window's push drops a second push of the same
        // page, so a table that also takes Return as its primary action opens it once)
        .onKeyPress(.return) {
            guard let id = selection, let route = GameHistoryMacCopy.opening([id]) else { return .ignored }
            open(route)
            return .handled
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                GameHistoryOpenButton(opening: .game, enabled: selection.flatMap { GameHistoryMacCopy.opening([$0]) } != nil) {
                    if let id = selection, let route = GameHistoryMacCopy.opening([id]) { open(route) }
                }
            }
        }
        .listViewport($viewport)
        // the list's id on the Table alone: set on a view that holds the overlay and the bar
        // below, it would replace their own ids (history.empty, history.more.retry, ...)
        .accessibilityIdentifier("history.list")
        .overlay { state }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if GameHistoryMacCopy.showsBar(phase: history.phase, more: history.more, loadingMore: history.loadingMore,
                                           moreFailure: history.moreFailure) {
                bar
            }
        }
    }

    /// The first page's loading, failure (with Try Again) and the empty list, over the table.
    @ViewBuilder
    private var state: some View {
        switch history.phase {
        case .loading:
            GameHistoryLoading()
        case .failed(let line):
            GameHistoryFailure(line: line, id: "history.list") { history.requestList() }
        case .loaded where history.games.isEmpty:
            ContentUnavailableView {
                Label(GameHistoryMacCopy.emptyTitle, systemImage: "clock.arrow.circlepath")
            } description: {
                Text(GameHistoryState.empty)
                    .accessibilityIdentifier("history.empty")
            }
        case .loaded:
            EmptyView()
        }
    }

    /// Show More, the next page's loading, or its failure and Try Again.
    private var bar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: Theme.Space.s2) {
                if let line = history.moreFailure {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .accessibilityHidden(true)
                    Text(line)
                        .lineLimit(2)
                        .accessibilityIdentifier("history.more.failure")
                        .onAppear { A11y.announce(line) }
                    Spacer(minLength: 0)
                    Button("Try Again") { history.requestMore() }
                        .accessibilityIdentifier("history.more.retry")
                } else if history.loadingMore {
                    HStack(spacing: Theme.Space.s2) {
                        ProgressView().controlSize(.small)
                        Text("Loading\u{2026}").foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("history.loading")
                    Spacer(minLength: 0)
                } else {
                    Button("Show More") { history.requestMore() }
                        .accessibilityIdentifier("history.showMore")
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
        }
        .background(.bar)
    }
}

/// How Game History's rows say they open (owner 2026-12-06: "opening a game's per-hand detail
/// takes a double click with no hint that you can"). The window pushes pages (list, game, hand) in
/// a NavigationStack, so a click stays a selection, as in Finder's and Music's lists, and a
/// double click or Return opens the row; what shows that they open: a chevron at each openable
/// row's end (a click on it opens that row), Open Game / Open Hand in the toolbar for the
/// selection, the row's context menu, and VoiceOver's hint and named action on the row.
enum GameHistoryOpening {
    case game, hand

    /// The toolbar button's and the context menu's words.
    var title: String { self == .game ? "Open Game" : "Open Hand" }
    /// The toolbar button's symbol (a push to the next page).
    static let symbol = "chevron.forward"
    /// VoiceOver's hint on an openable row.
    var hint: String { self == .game ? "Opens the game's hands" : "Opens the hand's tricks" }
    /// The toolbar button's and the chevron's tooltip, with the keys.
    var help: String { self == .game ? "Open the selected game (Return or double-click)" : "Open the selected hand (Return or double-click)" }
    /// The chevron's tooltip.
    var chevronHelp: String { self == .game ? "Open Game" : "Open Hand" }
    /// The trailing chevron column's width.
    static let chevronColumn: CGFloat = 24
    /// The toolbar button's identifier.
    var buttonId: String { self == .game ? "history.openGame" : "history.openHand" }
}

/// The trailing chevron of an openable row: the system's `chevron.forward`, tertiary as Finder's
/// and System Settings' navigation chevrons, a borderless button that opens the row on a click
/// (VoiceOver reads it as the row's Open Game / Open Hand button).
struct GameHistoryOpenChevron: View {
    let opening: GameHistoryOpening
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: GameHistoryOpening.symbol)
                .imageScale(.small)
                .fontWeight(.semibold)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(opening.chevronHelp)
        .accessibilityLabel(opening.title)
        .accessibilityIdentifier(id)
    }
}

/// Open Game / Open Hand in the window's toolbar, for the selected row (disabled with none).
struct GameHistoryOpenButton: View {
    let opening: GameHistoryOpening
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(opening.title, systemImage: GameHistoryOpening.symbol)
        }
        .disabled(!enabled)
        .help(opening.help)
        .accessibilityIdentifier(opening.buttonId)
    }
}

/// The Mac Game History's words and small rules (GameHistoryTable, the pages' failures and the
/// hand page's buttons). Pure, for MacGameHistoryTests.
enum GameHistoryMacCopy {
    /// The table's columns: names, never a team's number or "Opponents" (owner).
    static let columns = ["Result", "Score", "Date", "With", "Against"]

    /// The empty list's title (its line is GameHistoryState.empty, the web's).
    static let emptyTitle = "No Games Yet"

    /// "kim & jon": the other pair, in the iOS row's order.
    static func against(_ row: GameHistory.ListRow) -> String {
        row.opponents.joined(separator: " & ")
    }

    /// The game a double click, Return or Open Game opens: exactly one row selected.
    static func opening(_ ids: Set<String>) -> GameHistoryRoute? {
        guard ids.count == 1, let id = ids.first, !id.isEmpty else { return nil }
        return .game(id)
    }

    /// Whether this row coming on screen asks for the next page: the last game listed only.
    static func pagesFrom(_ gameId: String, games: [GameHistory.Game]) -> Bool {
        gameId == games.last?.gameId
    }

    /// The bar under the table: only once the first page is in, while there is more to load, a
    /// page loading, or a page that failed.
    static func showsBar(phase: GameHistoryState.ListPhase, more: Bool, loadingMore: Bool, moreFailure: String?) -> Bool {
        phase == .loaded && (more || loadingMore || moreFailure != nil)
    }

    /// The empty-state title and symbol over a failure's line (the line is the iOS one, the web's).
    static func failure(_ line: String) -> (title: String, symbol: String) {
        switch line {
        case GameHistoryState.offline, GameHistoryState.offlineDetail:
            return ("Not Connected", "wifi.slash")
        case GameHistoryState.detailGone:
            return ("Game Not Available", "questionmark.folder")
        case GameHistoryState.listFailed:
            return ("Couldn\u{2019}t Load Your Games", "exclamationmark.triangle")
        case GameHistoryState.detailFailed:
            return ("Couldn\u{2019}t Load This Game", "exclamationmark.triangle")
        default:
            return ("Couldn\u{2019}t Load", "exclamationmark.triangle")
        }
    }

    /// The hand page's buttons, in the Mac's title case.
    static func stepTitle(previous: Bool) -> String { previous ? "Previous Hand" : "Next Hand" }

    /// Their tooltips, with the keys.
    static func stepHelp(previous: Bool) -> String {
        previous ? "Previous Hand (\u{2318}\u{2190})" : "Next Hand (\u{2318}\u{2192})"
    }
}
#endif
