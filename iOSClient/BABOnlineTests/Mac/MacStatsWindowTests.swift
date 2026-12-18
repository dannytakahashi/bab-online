#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import BAB_Online

/// The Mac Stats window as a native window (2026-12-04; owner: "standard macOS parts for
/// leaderboard stats/records too"): the Leaderboard table's header sort onto the state's own sort,
/// its rows, ranks and words, which rows open a profile, the widths, the Records table's sections
/// and rows (Lucky Buck included), the window's words, and what the views must keep, read from the
/// checkout (the iOS sheet's views carry no Mac branch of this change).
@MainActor
final class MacStatsWindowTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private var entries: [LeaderboardEntry] { LeaderboardEntry.rows(fromResponse: UIFixture.leaderboardFixture) ?? [] }
    private var records: GameRecords { GameRecords.from(response: UIFixture.recordsFixture)! }

    // MARK: Leaderboard sort

    func testEachHeaderStartsInItsColumnsFirstDirection() {
        for column in LeaderboardColumn.allCases {
            let c = LeaderboardComparator(column)
            XCTAssertEqual(c.order == .forward, column.defaultAscending, column.title)
            // a first click on a header sorts as the iOS headers / Sort menu and the web do
            var expected = LeaderboardSort(column: column == .winRate ? .drag : .winRate, ascending: false)
            expected.select(column)
            XCTAssertEqual(c.sort, expected, column.title)
        }
    }

    func testTheTablesSortOrderIsTheStatesSortAndBack() {
        let start = LeaderboardSort()
        XCTAssertEqual(LeaderboardTableSort.comparators(for: start), [LeaderboardComparator(column: .winRate, order: .reverse)],
                       "Win % descending at first, as the web")
        // a click on Set %: the Table puts its comparator (its own first direction) first
        let clicked = [LeaderboardComparator(.setRate)] + LeaderboardTableSort.comparators(for: start)
        let set = LeaderboardTableSort.sort(from: clicked, keeping: start)
        XCTAssertEqual(set, LeaderboardSort(column: .setRate, ascending: true))
        // a second click flips it
        var flipped = LeaderboardTableSort.comparators(for: set)
        flipped[0].order = .reverse
        XCTAssertEqual(LeaderboardTableSort.sort(from: flipped, keeping: set), LeaderboardSort(column: .setRate, ascending: false))
        XCTAssertEqual(LeaderboardTableSort.sort(from: [], keeping: set), set, "nothing there keeps the sort")
        for column in LeaderboardColumn.allCases {
            for ascending in [true, false] {
                let s = LeaderboardSort(column: column, ascending: ascending)
                XCTAssertEqual(LeaderboardTableSort.sort(from: LeaderboardTableSort.comparators(for: s), keeping: start), s)
            }
        }
    }

    func testTheComparatorOrdersRowsAsTheSortDoes() {
        for column in LeaderboardColumn.allCases {
            for order in [SortOrder.forward, .reverse] {
                let c = LeaderboardComparator(column: column, order: order)
                let rows = LeaderboardTableRows.rows(entries, sort: c.sort)
                for (a, b) in zip(rows, rows.dropFirst()) {
                    XCTAssertNotEqual(c.compare(a, b), .orderedDescending, "\(column) \(order): \(a.id) before \(b.id)")
                }
            }
        }
    }

    // MARK: Leaderboard rows

    func testTheRowsAreTheSortsOrderWithThePopulationUnranked() {
        let rows = LeaderboardTableRows.rows(entries, sort: LeaderboardSort())
        XCTAssertEqual(rows.map(\.entry.username).prefix(5), ["Christopher Johnson1", "kim", "ivy", "max", "Population"])
        XCTAssertEqual(rows.map(\.rank).prefix(6), [1, 2, 3, 4, nil, 5], "the population row takes no rank")
        XCTAssertEqual(rows.map(\.entry), LeaderboardSort().sorted(entries), "LeaderboardSort is the only sorter")
        let bySet = LeaderboardTableRows.rows(entries, sort: LeaderboardSort(column: .setRate, ascending: true))
        XCTAssertEqual(bySet.first?.entry.username, "pat", "0.0% first")
        XCTAssertEqual(bySet.first?.rank, 1)
    }

    func testTheRowsWordsAreTheIOSRows() {
        let rows = LeaderboardTableRows.rows(entries, sort: LeaderboardSort())
        func row(_ name: String) -> LeaderboardTableRow { rows.first { $0.entry.username == name }! }
        XCTAssertEqual(LeaderboardTableRows.spokenName(row("kim"), me: "ivy"), "Rank 2, kim")
        XCTAssertEqual(LeaderboardTableRows.spokenName(row("ivy"), me: "ivy"), "Rank 3, ivy, you")
        XCTAssertEqual(LeaderboardTableRows.spokenName(row("Population"), me: "ivy"), "Population average")
        XCTAssertEqual(LeaderboardTableRows.shownName(row("ivy").entry, me: "ivy"), "ivy (you)")
        XCTAssertEqual(LeaderboardTableRows.shownName(row("kim").entry, me: "ivy"), "kim")
        XCTAssertEqual(LeaderboardTableRows.shownName(row("Population").entry, me: "Population"), "Population",
                       "a player called Population is never the population row")
        XCTAssertEqual(LeaderboardTableRows.rankText(3), "3")
        XCTAssertEqual(LeaderboardTableRows.rankText(nil), "\u{2014}")
        XCTAssertFalse(LeaderboardTableRows.isMe(row("ivy").entry, me: ""), "signed out: nobody is me")
    }

    /// The leaderboard's profile inspector (2026-12-04) shows the selected row's player (mine
    /// too), says the population row is no player, and No Selection with nothing selected. It
    /// reads the selection alone: while another scope loads (no rows) or on a scope whose board
    /// lacks the player, the selected player's profile stays (review: the rows' lookup closed it).
    func testTheInspectorShowsTheSelectedRowsPlayer() {
        let rows = LeaderboardTableRows.rows(entries, sort: LeaderboardSort())
        XCTAssertEqual(rows.first { $0.entry.username == "kim" }?.id, "kim", "a player's row id is the username")
        XCTAssertEqual(rows.first { $0.entry.isPopulation }?.id, LeaderboardEntry.populationId)
        XCTAssertEqual(LeaderboardRowMenu.inspected(selection: "kim"), .player("kim"))
        XCTAssertEqual(LeaderboardRowMenu.inspected(selection: "ivy"), .player("ivy"), "my own row too")
        XCTAssertEqual(LeaderboardRowMenu.inspected(selection: LeaderboardEntry.populationId),
                       .noProfile(LeaderboardRowMenu.populationNoProfile))
        XCTAssertEqual(LeaderboardRowMenu.inspected(selection: nil), .noSelection)
        XCTAssertEqual(LeaderboardRowMenu.inspected(selection: ""), .noSelection)
        XCTAssertEqual(LeaderboardRowMenu.inspected(selection: "zed-not-on-this-board"), .player("zed-not-on-this-board"),
                       "no rows needed: a scope's board without the player keeps their profile")
        let table = (try? source("BABOnline/Views/Stats/LeaderboardTable+macOS.swift")) ?? ""
        XCTAssertTrue(table.contains("LeaderboardRowMenu.inspected(selection: selection), entry: .leaderboard"),
                      "the view reads the selection, not the rows")
    }

    func testAnyPlayersRowOpensTheirProfileAndThePopulationRowNone() {
        let rows = LeaderboardTableRows.rows(entries, sort: LeaderboardSort())
        func row(_ id: String) -> LeaderboardTableRow? { LeaderboardRowMenu.row([id], in: rows) }
        XCTAssertEqual(LeaderboardRowMenu.profile(for: row("kim")), "kim")
        XCTAssertEqual(LeaderboardRowMenu.profile(for: row("ivy")), "ivy", "my own row too (owner 2026-11-28)")
        XCTAssertNil(LeaderboardRowMenu.profile(for: row("\u{0}population")), "never the population row")
        XCTAssertNil(LeaderboardRowMenu.profile(for: nil))
        XCTAssertNil(LeaderboardRowMenu.row(["kim", "ivy"], in: rows), "one row at a time")
        XCTAssertNil(LeaderboardRowMenu.row([], in: rows))
        XCTAssertEqual(LeaderboardRowMenu.viewProfile, "View Profile", "the Admin window's word")
    }

    // MARK: Widths

    func testANameIsNeverCutOffAtTheDefaultSize() {
        let M = LeaderboardTableMetrics.self
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        for name in ["Christopher Johnson1 (you)", "Maximilian Rodriguez", "Population"] {
            let text = (name as NSString).size(withAttributes: [.font: font]).width
            // the avatar, the gap, the cell's own inset either side
            XCTAssertLessThanOrEqual(M.avatar + 6 + text + 16, M.player.ideal, name)
        }
        XCTAssertGreaterThanOrEqual(M.defaultWindow.width, 640, "the window's minimum")
        // each stat header fits its ideal width ("Tricks/Bid" the widest)
        let header = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize + 1)
        for c in LeaderboardColumn.allCases {
            let w = (c.title as NSString).size(withAttributes: [.font: header]).width
            XCTAssertLessThanOrEqual(w + 22, M.stat(c).ideal, "\(c.title) with its sort indicator")
            XCTAssertLessThanOrEqual(M.stat(c).min, M.stat(c).ideal)
        }
    }

    /// The real Table at the default window's width, offscreen: every column, Avg HSI the last,
    /// inside the table's visible width, so nothing needs the horizontal scroller. (The first VM
    /// run's screenshots had Avg HSI past the window's edge at 916 pt: the Table puts 17 pt
    /// between columns, which the width did not allow for.)
    func testEveryColumnFitsTheDefaultWindow() throws {
        try assertEveryColumnFits(inspector: false)
    }

    /// The same in the width the profile inspector leaves it at its ideal (review of the native
    /// profile, 2026-12-04: the inspector pushed the last columns off a window sized for the
    /// table alone). An off-screen test window draws no `.inspector` column (measured: the table
    /// kept the whole width), so the table is hosted in the width left beside it.
    func testEveryColumnFitsTheDefaultWindowBesideTheInspector() throws {
        try assertEveryColumnFits(inspector: true)
    }

    private func assertEveryColumnFits(inspector: Bool) throws {
        let M = LeaderboardTableMetrics.self
        let state = LeaderboardState(send: { _ in })
        state.request()
        state.apply(response: UIFixture.leaderboardFixture)
        let width = M.defaultWindow.width - (inspector ? MacProfileLayout.inspectorIdeal : 0)
        let window = TestWindow(size: CGSize(width: width, height: 600))
        window.host(LeaderboardTable(showsProfile: .constant(false)).environmentObject(state).environmentObject(AuthState()))
        window.show()
        defer { window.hide() }
        var table: NSTableView?
        for _ in 0..<40 where table?.numberOfRows ?? 0 == 0 {
            window.layout()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            table = Self.tableView(in: window.rootView)
        }
        let t = try XCTUnwrap(table, "the Leaderboard is an NSTableView")
        XCTAssertGreaterThan(t.numberOfRows, 0)
        XCTAssertEqual(t.numberOfColumns, 2 + LeaderboardColumn.allCases.count)
        XCTAssertLessThanOrEqual(t.intercellSpacing.width, M.columnSpacing, "the allowance between columns")
        let visible = try XCTUnwrap(t.enclosingScrollView).contentView.bounds
        let last = t.rect(ofColumn: t.numberOfColumns - 1)
        XCTAssertLessThanOrEqual(last.maxX, visible.maxX + 0.5,
                                 "Avg HSI ends at \(last.maxX) pt, the table shows \(visible.width) pt in a \(M.defaultWindow.width) pt window")
        for i in 0..<t.numberOfColumns {
            let c = t.tableColumns[i]
            XCTAssertGreaterThanOrEqual(c.width + 0.5, i == 1 ? M.player.ideal : c.minWidth, "column \(i) at least its ideal width")
        }
        print("[MacStats] inspector \(inspector), \(width) of default \(M.defaultWindow.width) pt: last column ends \(last.maxX) of \(visible.width), spacing \(t.intercellSpacing.width), widths \(t.tableColumns.map { Int($0.width) })")
    }

    private static func tableView(in view: NSView) -> NSTableView? {
        if let t = view as? NSTableView { return t }
        for v in view.subviews { if let t = tableView(in: v) { return t } }
        return nil
    }

    // MARK: Records

    func testRecordsAreSectionsPerPeriodWithTheirSuperlatives() {
        let sections = RecordsTableRows.sections(records)
        XCTAssertEqual(sections.map(\.id), ["allTime.records", "allTime.superlatives", "thisYear.records",
                                            "thisYear.superlatives", "thisMonth.records"],
                       "a period's superlatives after its records; none for a period without")
        XCTAssertEqual(sections.map(\.title), ["All Time", "All Time Superlatives", "This Year", "This Year Superlatives", "This Month"])
        XCTAssertEqual(sections.map(\.games), ["1,234 games played", nil, "317 games played", nil, "0 games played"])
        XCTAssertEqual(sections.map(\.identifier), ["records.period.allTime", "records.allTime.superlatives", "records.period.thisYear",
                                                    "records.thisYear.superlatives", "records.period.thisMonth"])
        let allTime = sections[0].rows
        XCTAssertEqual(allTime.map(\.title), ["Highest Score", "Lowest Score", "Biggest Win", "Most Bags", "Least Bags"])
        XCTAssertEqual(allTime.map(\.kind), [.record(.success), .record(.danger), .record(.warning), .record(.neutral), .record(.neutral)])
        // the iOS card's words, one label a row
        XCTAssertEqual(allTime[0].spoken, "Highest Score, 610 pts, kim & ora")
        XCTAssertEqual(allTime[0].holders, [.plain("kim & ora")])
        XCTAssertEqual(allTime[0].value, "610 pts")
        XCTAssertNil(allTime[0].detail)
        XCTAssertEqual(allTime[0].identifier, "records.allTime.Highest Score")
        let win = allTime[2]
        XCTAssertEqual(win.spoken, "Biggest Win, 705 pt margin, 610 - -95, winners kim & ora, losers pat & hal")
        XCTAssertEqual(win.holders, [.winner("W: kim & ora"), .loser("L: pat & hal")], "winners and losers in their colours")
        XCTAssertEqual(win.value, "705 pt margin")
        XCTAssertEqual(win.detail, "610 - -95", "the score under the margin")
        // the superlatives, Lucky Buck last as the server sends it
        let sup = sections[1].rows
        XCTAssertEqual(sup.map(\.id).last, "allTime.superlative.luckyBuck")
        let buck = sup.last!
        XCTAssertEqual(buck.kind, .superlative)
        XCTAssertEqual(buck.title, "Lucky Buck")
        XCTAssertEqual(buck.holders, [.plain("kim")])
        XCTAssertEqual(buck.value, "3 wins in 7 cuts")
        XCTAssertEqual(buck.spoken, "Lucky Buck, kim, 3 wins in 7 cuts")
        XCTAssertEqual(buck.identifier, "records.allTime.superlative.luckyBuck")
        // a tie: names joined with commas
        XCTAssertEqual(sections[3].rows.first?.spoken, "Bag Boy, hal, kim, ned, 2.1 bags a game (+2 more)")
        // a record with no games in a period that has some
        let mostBags = sections[2].rows[3]
        XCTAssertNil(mostBags.value)
        XCTAssertEqual(mostBags.spoken, "Most Bags, no games yet")
        // a period with no games: one row
        XCTAssertEqual(sections[4].rows.map(\.kind), [.noGames])
        XCTAssertEqual(sections[4].rows.first?.title, "No games yet")
        XCTAssertEqual(sections[4].rows.first?.identifier, "records.thisMonth.none")
        // every row id is unique across the sections (a Table needs it)
        let ids = sections.flatMap(\.rows).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testRecordsWithoutPeriodGamesShowOnlyTheAllTimeCount() {
        var reply = UIFixture.recordsFixture
        reply.removeValue(forKey: "periodGames")
        let sections = RecordsTableRows.sections(GameRecords.from(response: reply)!)
        XCTAssertEqual(sections.filter { $0.kind == .records }.map(\.games), ["1,234 games played", nil, nil])
    }

    func testEmptyRecordsAreThreePeriodsWithNoGames() {
        let empty = GameRecords.from(response: ["success": true, "totalGames": 0])!
        let sections = RecordsTableRows.sections(empty)
        XCTAssertEqual(sections.count, 3)
        XCTAssertEqual(sections.flatMap(\.rows).map(\.title), ["No games yet", "No games yet", "No games yet"])
        XCTAssertEqual(sections.map(\.games), ["0 games played", nil, nil])
    }

    // MARK: Words

    func testTheWindowsWords() {
        XCTAssertEqual(StatsWindowCopy.gamesPlayed(1), "1 game played")
        XCTAssertEqual(StatsWindowCopy.gamesPlayed(1234), "1,234 games played")
        let failed = StatsWindowCopy.failure(StatsFailure(message: "Database error"), what: "Leaderboard")
        XCTAssertEqual(failed.title, "Couldn't Load Leaderboard")
        XCTAssertEqual(failed.message, "Database error")
        XCTAssertEqual(failed.identifier, "stats.error")
        let limited = StatsWindowCopy.failure(StatsFailure(message: "Too many requests. Please wait a moment."), what: "Records")
        XCTAssertEqual(limited.title, "Too Many Requests")
        XCTAssertEqual(limited.identifier, "stats.rateLimited")
        XCTAssertEqual(StatsWindowCopy.refreshFailed(StatsFailure(message: "Database error")), "Couldn't refresh: Database error")
        XCTAssertEqual(StatsWindowCopy.refreshFailed(StatsFailure(message: "Too many requests")), "Too many requests. Showing the last update.")
        XCTAssertEqual(StatsWindowCopy.empty(.human).title, "No Players Yet")
        XCTAssertEqual(StatsWindowCopy.empty(.bots).title, "No Bot Games Yet")
        XCTAssertEqual(StatsWindowCopy.empty(.bots).message, StatsScope.botsFromNowNote)
        XCTAssertEqual(StatsWindowCopy.empty(.all).message, "No players have completed games yet. " + StatsScope.botsFromNowNote)
    }

    // MARK: The views

    func testTheWindowIsNativeAndKeepsTheIOSViewsAsTheyWere() throws {
        let window = try source("BABOnline/Views/Stats/StatsWindow+macOS.swift")
        for gone in ["NavigationSplitView", "Theme.background", "LeaderboardView()", "RecordsView()", "stats.sidebar", ".navigationSubtitle("] {
            XCTAssertFalse(window.contains(gone), "no \(gone): the window is native")
        }
        for kept in ["LeaderboardTable(showsProfile: $showsProfile)", "RecordsTable()", "\"stats.tabs\"", "\"stats.scope\"", "\"stats.refresh\"",
                     ".pickerStyle(.segmented)", ".pickerStyle(.menu)", ".macCommands(stats:", ".playerProfileHost()", "statsStaysOpen",
                     "MacProfileInspectorToggle(isPresented: $showsProfile)"] {
            XCTAssertTrue(window.contains(kept), kept)
        }
        // the page switch is the toolbar's one segmented control; the games counted a pop-up button
        XCTAssertEqual(window.components(separatedBy: ".pickerStyle(.segmented)").count - 1, 1, "one segmented control")
        let commands = try source("BABOnline/App/BABCommands.swift")
        XCTAssertTrue(commands.contains("StatsMenuItems(stats: stats)"), "View > Leaderboard / Records / Games Counted")
        let table = try source("BABOnline/Views/Stats/LeaderboardTable+macOS.swift")
        for kept in ["Table(rows, selection: $selection, sortOrder: sortOrder)", "contextMenu(forSelectionType:", "primaryAction:",
                     ".macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal)", "MacProfileInspector(subject: LeaderboardRowMenu.inspected(selection: selection), entry: .leaderboard)",
                     "ContentUnavailableView", "\"leaderboard.list\"", "leaderboard.row."] {
            XCTAssertTrue(table.contains(kept), kept)
        }
        XCTAssertFalse(table.contains("Theme.surface"), "no felt chrome")
        XCTAssertFalse(table.contains(".profilePopover("), "the profile is the window's inspector, no popover")
        let records = try source("BABOnline/Views/Stats/RecordsTable+macOS.swift")
        XCTAssertTrue(records.contains("Table(of: RecordsTableRow.self)"))
        XCTAssertTrue(records.contains("Section {"))
        XCTAssertFalse(records.contains("Theme.surface"), "no felt chrome")
        // the iOS sheet's views have no branch of this change
        for path in ["BABOnline/Views/MainRoom/StatsView.swift", "BABOnline/Views/MainRoom/RecordsView.swift"] {
            XCTAssertFalse(try source(path).contains("os(macOS)"), path)
        }
    }
}
#endif
