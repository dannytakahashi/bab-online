#if os(macOS)
import XCTest
@testable import BAB_Online

/// The Mac Admin window's tables (2026-12-04): the column headers' sort onto the panel's own sort,
/// a Players row's context menu, the window's subtitle words, and what the views must keep, read
/// from the checkout (the shared iOS views carry no Mac branch any more).
@MainActor
final class MacAdminWindowTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private func player(_ name: String, created: Double = 0, seen: Double? = nil, online: Bool = false, games: Int = 0,
                        bot: Int = 0, admin: Bool = false, mergedInto: String? = nil, heldUntil: Double? = nil,
                        renameUnfinished: String? = nil) -> AdminPlayer {
        func iso(_ daysAgo: Double) -> String {
            ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86_400))
        }
        var d: [String: Any] = ["username": name, "createdAt": iso(created), "online": online, "gamesPlayed": games,
                                "botGamesPlayed": bot, "isAdmin": admin]
        if let seen { d["lastSeenAt"] = iso(seen) }
        if let mergedInto { d["mergedInto"] = mergedInto }
        if let heldUntil { d["heldUntil"] = iso(-heldUntil) }
        if let renameUnfinished { d["renameUnfinished"] = renameUnfinished }
        return AdminPlayer(d)!
    }

    // MARK: The profile inspector

    /// Players' profile inspector (2026-12-04): a live account's profile (mine too); a merged,
    /// renamed or held name has none of its own; nothing selected, No Selection. The double click
    /// and View Profile open it on that row.
    func testTheInspectorShowsALiveAccountsProfile() throws {
        XCTAssertEqual(AdminPlayerMenu.inspected(player("kim", games: 4)), .player("kim"))
        XCTAssertEqual(AdminPlayerMenu.inspected(player("ivy", admin: true)), .player("ivy"))
        XCTAssertEqual(AdminPlayerMenu.inspected(player("kim2", mergedInto: "kim")), .noProfile(AdminPlayerMenu.tombstoneNoProfile))
        XCTAssertEqual(AdminPlayerMenu.inspected(player("ghost", mergedInto: "[deleted]", heldUntil: 20)),
                       .noProfile(AdminPlayerMenu.tombstoneNoProfile))
        XCTAssertEqual(AdminPlayerMenu.inspected(nil), .noSelection)
        let table = try source("BABOnline/Views/Admin/AdminPlayersTable+macOS.swift")
        XCTAssertTrue(table.contains(".macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal)"))
        XCTAssertTrue(table.contains("MacProfileInspector(subject: AdminPlayerMenu.inspected("))
        XCTAssertTrue(table.contains("entry: .adminPlayers)"))
        XCTAssertFalse(table.contains("viewPlayerProfile"), "no sheet from the host any more")
        let window = try source("BABOnline/Views/Admin/AdminWindow+macOS.swift")
        XCTAssertTrue(window.contains("MacProfileInspectorToggle(isPresented: $showsProfile)"))
        XCTAssertFalse(window.contains(".playerProfileHost()"), "the profile is the inspector, never the host's sheet")
    }

    // MARK: Sort

    func testEachHeaderStartsInItsColumnsFirstDirection() {
        for column in AdminPlayerColumn.allCases {
            let c = AdminPlayerComparator(column)
            XCTAssertEqual(c.order == .forward, column.defaultAscending, column.label)
            // a first click on a header is the sort menu's first choice of that column
            if column != .username {
                XCTAssertEqual(c.sort, AdminPlayerSort(column: .username, ascending: true).choosing(column), column.label)
            }
        }
    }

    func testTheTablesSortOrderIsThePanelsSortAndBack() {
        for column in AdminPlayerColumn.allCases {
            for ascending in [true, false] {
                let sort = AdminPlayerSort(column: column, ascending: ascending)
                let comparators = AdminTableSort.comparators(for: sort)
                XCTAssertEqual(comparators.count, 1)
                XCTAssertEqual(AdminTableSort.sort(from: comparators, keeping: .newestFirst), sort)
            }
        }
        // the Table flips the sorted header's order on a second click: the panel's sort flips too
        var flipped = AdminTableSort.comparators(for: .newestFirst)
        flipped[0].order = .forward
        XCTAssertEqual(AdminTableSort.sort(from: flipped, keeping: .newestFirst), AdminPlayerSort(column: .createdAt, ascending: true))
        // a click on another header puts its comparator first, in its own first direction
        let other = [AdminPlayerComparator(.username)] + AdminTableSort.comparators(for: .newestFirst)
        XCTAssertEqual(AdminTableSort.sort(from: other, keeping: .newestFirst), AdminPlayerSort.newestFirst.choosing(.username))
        XCTAssertEqual(AdminTableSort.sort(from: [], keeping: .newestFirst), .newestFirst, "nothing there keeps the sort")
    }

    func testTheComparatorOrdersRowsAsThePanelDoes() {
        let rows = [player("kim", created: 10, seen: 0, online: true, games: 42),
                    player("Alan", created: 200, seen: 30, games: 30),
                    player("kim2", created: 30, mergedInto: "kim"),
                    player("alan2", created: 5, seen: 2, games: 4),
                    player("ghost", created: 3, mergedInto: "[deleted]", heldUntil: 20)]
        for column in AdminPlayerColumn.allCases {
            for ascending in [true, false] {
                let sort = AdminPlayerSort(column: column, ascending: ascending)
                let comparator = AdminTableSort.comparators(for: sort)[0]
                XCTAssertEqual(rows.sorted(using: comparator).map(\.username), sort.sorted(rows).map(\.username),
                               "\(column.label) \(ascending)")
            }
        }
        // the panel's rules: games of a tombstone sort last either way, online first under Last seen
        let games = AdminPlayerComparator(column: .gamesPlayed, order: .forward)
        XCTAssertEqual(rows.sorted(using: games).suffix(2).map(\.username).sorted(), ["ghost", "kim2"])
        XCTAssertEqual(rows.sorted(using: AdminPlayerComparator(.lastSeenAt)).first?.username, "kim")
        XCTAssertEqual(games.compare(rows[0], rows[0]), .orderedSame)
    }

    // MARK: A row's context menu

    func testALiveAccountsMenuIsTheIOSMenuWithViewProfileFirst() {
        let titles = { (p: AdminPlayer) in AdminPlayerMenu.actions(for: p).map { $0 == .divider ? "-" : $0.title } }
        XCTAssertEqual(titles(player("hal")), ["View Profile", "-", "Reset link", "Rename…", "Make admin…", "-",
                                               "Sign out everywhere…", "Delete account…"])
        XCTAssertEqual(titles(player("jon", admin: true)), ["View Profile", "-", "Reset link", "Rename…", "-",
                                                            "Sign out everywhere…", "Remove admin…", "Delete account…"])
        XCTAssertEqual(titles(player("max", renameUnfinished: "maxx")).prefix(3), ["View Profile", "-", "Finish rename"])
        let destructive = AdminPlayerMenu.actions(for: player("jon", admin: true)).filter(\.isDestructive).map(\.title)
        XCTAssertEqual(destructive, ["Sign out everywhere…", "Remove admin…", "Delete account…"], "after the divider, last")
    }

    func testATombstoneOffersOnlyWhatAppliesToIt() {
        XCTAssertEqual(AdminPlayerMenu.actions(for: player("kim2", mergedInto: "kim")), [.show("kim"), .deleteName(held: false)])
        XCTAssertEqual(AdminPlayerMenu.actions(for: player("ghost", mergedInto: "[deleted]", heldUntil: 20)), [.deleteName(held: true)])
        XCTAssertEqual(AdminPlayerAction.show("kim").title, "Show kim")
        XCTAssertEqual(AdminPlayerAction.deleteName(held: true).title, "Free name…")
        XCTAssertEqual(AdminPlayerAction.deleteName(held: false).title, "Delete…")
    }

    func testTheMenuWaitsForAResetLinkAndADoubleClickDoesTheHarmlessThing() {
        XCTAssertTrue(AdminPlayerMenu.enabled(makingLink: false))
        XCTAssertFalse(AdminPlayerMenu.enabled(makingLink: true), "nothing may take the place of the link's sheet")
        XCTAssertEqual(AdminPlayerMenu.primary(for: player("hal")), .viewProfile)
        XCTAssertEqual(AdminPlayerMenu.primary(for: player("kim2", mergedInto: "kim")), .show("kim"))
        XCTAssertNil(AdminPlayerMenu.primary(for: player("ghost", mergedInto: "[deleted]", heldUntil: 20)))
        for p in [player("hal"), player("jon", admin: true), player("kim2", mergedInto: "kim")] {
            if let primary = AdminPlayerMenu.primary(for: p) {
                XCTAssertFalse(primary.isDestructive)
                XCTAssertTrue(AdminPlayerMenu.actions(for: p).contains(primary), "the double click is also in the menu")
            }
        }
    }

    // MARK: Subtitle words

    func testTheSubtitleCountsTheSectionsRows() {
        let roster = AdminRoster(players: (0..<13).map { player("p\($0)") }, total: 13)
        XCTAssertNil(AdminWindowCopy.players(shown: 0, roster: nil, query: ""))
        XCTAssertEqual(AdminWindowCopy.players(shown: 13, roster: roster, query: ""), "13 accounts")
        XCTAssertEqual(AdminWindowCopy.players(shown: 2, roster: roster, query: " kim "), "2 of 13 accounts")
        let capped = AdminRoster(players: roster.players, total: 333)
        XCTAssertEqual(AdminWindowCopy.players(shown: 13, roster: capped, query: ""), "13 of 333 accounts")
        XCTAssertEqual(AdminWindowCopy.players(shown: 1, roster: AdminRoster(players: [player("a")], total: 1), query: ""), "1 account")
        XCTAssertEqual(AdminWindowCopy.reports(2, openOnly: true), "2 open reports")
        XCTAssertEqual(AdminWindowCopy.reports(1, openOnly: true), "1 open report")
        XCTAssertEqual(AdminWindowCopy.reports(3, openOnly: false), "3 reports")
        XCTAssertNil(AdminWindowCopy.reports(nil, openOnly: true))
        XCTAssertEqual(AdminWindowCopy.admins(2), "2 admins")
        XCTAssertEqual(AdminWindowCopy.admins(1), "1 admin")
        XCTAssertEqual(AdminWindowCopy.audit(50, hasMore: true), "Newest 50 entries")
        XCTAssertEqual(AdminWindowCopy.audit(60, hasMore: false), "60 entries")
        XCTAssertEqual(AdminWindowCopy.audit(1, hasMore: false), "1 entry")
        XCTAssertNil(AdminWindowCopy.audit(nil, hasMore: false))
    }

    func testTheAuditResultIsASymbolAndAWord() {
        XCTAssertEqual(AdminWindowCopy.auditResult("ok").word, "ok")
        XCTAssertEqual(AdminWindowCopy.auditResult("forbidden").symbol, "xmark.octagon")
        XCTAssertEqual(AdminWindowCopy.auditResult("failed").symbol, "exclamationmark.triangle")
    }

    func testTheAuditOffersOnlyAnAccountToShowInPlayers() {
        func entry(_ action: String, _ target: Any?) -> AdminAuditEntry {
            var d: [String: Any] = ["id": "e1", "action": action, "result": "ok", "actor": "ivy"]
            if let target { d["target"] = target }
            return AdminAuditEntry(d)!
        }
        let reportId = String(format: "%024x", 9001)
        XCTAssertEqual(AdminWindowCopy.auditAccount(entry("deleteAccount", "hal")), "hal")
        XCTAssertEqual(AdminWindowCopy.auditAccount(entry("resolveReport", "hal")), "hal", "the reported name")
        XCTAssertNil(AdminWindowCopy.auditAccount(entry("resolveReport", reportId)), "a report's id is no account")
        XCTAssertNil(AdminWindowCopy.auditAccount(entry("listPlayers", nil)))
        XCTAssertTrue(AdminWindowCopy.isObjectId(reportId))
        XCTAssertFalse(AdminWindowCopy.isObjectId("hal"))
        // the menu reads the rule, never the raw target
        XCTAssertTrue(try source("BABOnline/Views/Admin/AdminAuditTable+macOS.swift").contains("AdminWindowCopy.auditAccount(e)"))
    }

    func testTheSubtitleAndItsProbeReadOneSource() throws {
        let admin = AdminState(notifications: NotificationCenter())
        XCTAssertNil(admin.windowSubtitle, "nothing loaded yet")
        admin.tab = .merge
        XCTAssertNil(admin.windowSubtitle, "Merge has no count")
        let window = try source("BABOnline/Views/Admin/AdminWindow+macOS.swift")
        XCTAssertTrue(window.contains(".navigationSubtitle(admin.windowSubtitle"))
        XCTAssertTrue(window.contains("let words = admin.windowSubtitle"), "the DEBUG probe reads the window's own words")
        XCTAssertFalse(try source("BABOnline/Views/Admin/AdminPlayersTable+macOS.swift").contains("admin.players.count"),
                       "no second copy of the words in the table")
    }

    // MARK: Reports and Admins

    func testAReportsStatusAndSortKeys() {
        let open = AdminReport(["id": "1", "reporter": "Kim", "reported": "hal", "createdAt": "2026-11-20T10:00:00Z"])!
        let done = AdminReport(["id": "2", "reporter": "ivy", "reported": "Bo", "status": "resolved", "resolvedBy": "ivy",
                                "resolvedAt": "2026-11-21T10:00:00Z", "note": "warned"])!
        let dismissed = AdminReport(["id": "3", "reporter": "a", "reported": "b", "status": "dismissed"])!
        XCTAssertEqual(AdminWindowCopy.reportStatus(open), "Open")
        XCTAssertEqual(AdminWindowCopy.reportStatus(done), AdminCopy.reportResolution(done))
        XCTAssertEqual([open.sortStatus, done.sortStatus, dismissed.sortStatus], [0, 1, 2])
        XCTAssertEqual(open.sortReporter, "kim")
        XCTAssertEqual(done.sortReported, "bo")
        XCTAssertEqual(done.sortDate, .distantPast, "no date sorts as the oldest")
        XCTAssertGreaterThan(open.sortDate, done.sortDate)
        let admin = AdminRoleEntry(["username": "Ivy"])!
        XCTAssertEqual(admin.sortName, "ivy")
        XCTAssertEqual(admin.sortSince, .distantPast)
    }

    // MARK: The views

    func testTheWindowUsesTheTablesAndKeepsTheIOSViewsAsTheyWere() throws {
        let window = try source("BABOnline/Views/Admin/AdminWindow+macOS.swift")
        for view in ["AdminMergeForm", "AdminReportsTable", "AdminAdminsTable", "AdminAuditTable"] {
            XCTAssertTrue(window.contains("\(view)(admin: admin)"), view)
        }
        XCTAssertTrue(window.contains("AdminPlayersTable(admin: admin, showsProfile: $showsProfile)"), "Players, with its inspector")
        XCTAssertFalse(window.contains("Theme.background"), "the window's own background, not the felt")
        XCTAssertTrue(window.contains(".navigationSubtitle("))
        XCTAssertTrue(window.contains("identifier: \"admin.players.filter\""), "the toolbar's filter keeps its id")
        // the shared views are iOS's alone now: no Mac branch left in them
        for path in ["BABOnline/Views/Admin/AdminPlayersView.swift", "BABOnline/Views/Admin/AdminReportsView.swift"] {
            XCTAssertFalse(try source(path).contains("os(macOS)"), path)
        }
    }
}
#endif
