#if os(macOS)
import XCTest
import AppKit
@testable import BAB_Online

/// The Mac Game History window's native list and pages (2026-12-04; GameHistoryTable+macOS,
/// GameHistoryViews' macOS branches): the table's words and rules, the window's push, and what
/// the views must keep, read from the checkout. The identifiers, clicks, Return and paging on
/// scroll are GameHistoryUITests' in the VM (a hosted SwiftUI view builds no accessibility tree
/// under the unit-test host: an NSHostingView's children came back empty).
@MainActor
final class MacGameHistoryTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// A list row as the server sends it: me at seat 1 with hal, against kim and jon.
    private func wire(_ id: String, at: Int = 1_795_809_600_000, scores: [Int] = [167, 232]) -> [String: Any] {
        ["gameId": id, "completedAt": at, "names": ["ivy", "kim", "hal", "jon"], "position": 1, "scores": scores]
    }

    private func row(_ id: String = "g-1") throws -> GameHistory.ListRow {
        GameHistory.listRow(try XCTUnwrap(GameHistory.Game.from(wire(id))))
    }

    // MARK: Words

    func testTheColumnsNameNoTeam() {
        XCTAssertEqual(GameHistoryMacCopy.columns, ["Result", "Score", "Date", "With", "Against"])
        // the owner's rule: players' names, never a team's number or "Your team" / "Opponents"
        let teamWords = #"(?i)your team|my team|opponents?\b|team [12]\b|\bT[12]\b"#
        for c in GameHistoryMacCopy.columns + [GameHistoryMacCopy.emptyTitle] {
            XCTAssertNil(c.range(of: teamWords, options: .regularExpression), c)
        }
    }

    func testARowsCellsAreItsNames() throws {
        let r = try row()
        XCTAssertEqual(r.result, .lost)
        XCTAssertEqual(r.partner, "hal")
        XCTAssertEqual(GameHistoryMacCopy.against(r), "kim & jon")
        XCTAssertEqual(r.id, "g-1", "a table row is the game")
        XCTAssertTrue(r.spoken.hasSuffix("Lost 167 to 232, with hal against kim and jon"), r.spoken)
    }

    func testEveryFailureLineHasItsOwnTitle() {
        let lines = [GameHistoryState.listFailed, GameHistoryState.detailFailed, GameHistoryState.detailGone,
                     GameHistoryState.offline, GameHistoryState.offlineDetail]
        let fallback = GameHistoryMacCopy.failure("something else")
        XCTAssertEqual(fallback.title, "Couldn\u{2019}t Load")
        for line in lines {
            let head = GameHistoryMacCopy.failure(line)
            XCTAssertNotEqual(head.title, fallback.title, line)
            XCTAssertNotNil(NSImage(systemSymbolName: head.symbol, accessibilityDescription: nil), head.symbol)
        }
        XCTAssertEqual(GameHistoryMacCopy.failure(GameHistoryState.offline).title, "Not Connected")
        XCTAssertEqual(GameHistoryMacCopy.failure(GameHistoryState.detailGone).title, "Game Not Available")
        XCTAssertNotNil(NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil), "the empty list's symbol")
    }

    func testTheHandPagesButtonsAreTheMacs() {
        XCTAssertEqual(GameHistoryMacCopy.stepTitle(previous: true), "Previous Hand")
        XCTAssertEqual(GameHistoryMacCopy.stepTitle(previous: false), "Next Hand")
        XCTAssertEqual(GameHistoryMacCopy.stepHelp(previous: true), "Previous Hand (\u{2318}\u{2190})")
        XCTAssertEqual(GameHistoryMacCopy.stepHelp(previous: false), "Next Hand (\u{2318}\u{2192})")
    }

    // MARK: Opening a game

    func testOnlyOneSelectedRowOpens() {
        XCTAssertEqual(GameHistoryMacCopy.opening(["g-1"]), .game("g-1"))
        XCTAssertNil(GameHistoryMacCopy.opening([]))
        XCTAssertNil(GameHistoryMacCopy.opening(["g-1", "g-2"]), "a double click needs one row")
        XCTAssertNil(GameHistoryMacCopy.opening([""]))
    }

    /// A double click and Return on one row push its game once; the pages below still push.
    func testTheWindowPushesAPageOnce() {
        var path: [GameHistoryRoute] = []
        GameHistoryWindowRules.push(.game("g-1"), onto: &path)
        GameHistoryWindowRules.push(.game("g-1"), onto: &path)
        XCTAssertEqual(path, [.game("g-1")])
        GameHistoryWindowRules.push(.hand("g-1", 2), onto: &path)
        GameHistoryWindowRules.push(.hand("g-1", 2), onto: &path)
        XCTAssertEqual(path, [.game("g-1"), .hand("g-1", 2)])
        path.removeLast(2)
        GameHistoryWindowRules.push(.game("g-1"), onto: &path)
        XCTAssertEqual(path, [.game("g-1")], "after Back the same game opens again")
    }

    // MARK: Paging

    func testOnlyTheLastRowPages() throws {
        let games = try ["g-1", "g-2", "g-3"].map { try XCTUnwrap(GameHistory.Game.from(wire($0))) }
        XCTAssertTrue(GameHistoryMacCopy.pagesFrom("g-3", games: games))
        XCTAssertFalse(GameHistoryMacCopy.pagesFrom("g-2", games: games))
        XCTAssertFalse(GameHistoryMacCopy.pagesFrom("g-1", games: []))
    }

    func testTheBarUnderTheTable() {
        typealias P = GameHistoryState.ListPhase
        XCTAssertTrue(GameHistoryMacCopy.showsBar(phase: .loaded, more: true, loadingMore: false, moreFailure: nil), "Show More")
        XCTAssertTrue(GameHistoryMacCopy.showsBar(phase: .loaded, more: true, loadingMore: true, moreFailure: nil), "loading")
        XCTAssertTrue(GameHistoryMacCopy.showsBar(phase: .loaded, more: true, loadingMore: false, moreFailure: "x"), "Try Again")
        XCTAssertFalse(GameHistoryMacCopy.showsBar(phase: .loaded, more: false, loadingMore: false, moreFailure: nil), "the end")
        for phase: P in [.loading, .failed("x")] {
            XCTAssertFalse(GameHistoryMacCopy.showsBar(phase: phase, more: true, loadingMore: false, moreFailure: nil), "\(phase)")
        }
    }

    // MARK: The views

    /// What the Mac views must keep: no felt rows or ground on the Mac, iOS's list untouched.
    func testTheMacListIsATableAndIOSKeepsItsList() throws {
        let views = try source("BABOnline/Views/Profile/GameHistoryViews.swift")
        XCTAssertTrue(views.contains("GameHistoryTable(history: history, open: open)"))
        // iOS keeps its felt list exactly
        XCTAssertTrue(views.contains(".listRowBackground(Theme.surface)"))
        XCTAssertTrue(views.contains(".groupedInsetList()"))
        XCTAssertTrue(views.contains("NavigationLink(value: route) { label() }"))
        let table = try source("BABOnline/Views/Profile/GameHistoryTable+macOS.swift")
        XCTAssertTrue(table.contains("Table(rows, selection: $selection)"))
        XCTAssertTrue(table.contains("primaryAction:"), "a double click opens")
        XCTAssertTrue(table.contains(".onKeyPress(.return)"), "Return opens")
        for felt in ["Theme.surface", "Theme.background", "listRowBackground", "groupedInsetList", "secondaryButtonStyle"] {
            XCTAssertFalse(table.contains(felt), felt)
        }
        let window = try source("BABOnline/Views/Profile/GameHistoryWindow+macOS.swift")
        XCTAssertFalse(window.contains("Theme.background"), "the window's own background")
        // the list view keeps no viewport of its own: the Table measures its own (review, 2026-12-04)
        XCTAssertFalse(views.contains("listViewport("), "GameHistoryListView measures nothing")
        XCTAssertFalse(views.contains("MacPushRow`)"), "no stale MacPushRow note on open")
    }

    /// The Mac UI plan runs GameHistoryUITests and LiveGameHistoryTests whole, and a click on the
    /// Table only selects (2026-12-04 review: the AX5 and live tests still tapped a row and waited
    /// for the scorecard). In each test function a `history.game.` row is opened by `activate` or a
    /// double click on the Mac; a bare `.tap()` only in a Mac-only test (a deliberate select).
    /// The 44 pt stepper height is iOS's touch target, not the Mac's push buttons.
    func testTheMacUITestsOpenARowByADoubleClick() throws {
        for file in ["BABOnlineUITests/GameHistoryUITests.swift", "BABOnlineUITests/LiveGameHistoryTests.swift"] {
            let text = try source(file)
            let functions = text.components(separatedBy: "\n    func ")
                .flatMap { $0.components(separatedBy: "\n    private func ") }
            for body in functions where !body.contains("XCTSkipUnless(Fixture.isMac") {
                let lines = body.components(separatedBy: "\n")
                let rows = lines.compactMap { line -> String? in
                    guard line.contains("history.game."), let at = line.range(of: "let ") else { return nil }
                    let name = line[at.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                    return name.isEmpty ? nil : String(name)
                }
                for row in rows {
                    for line in lines where line.contains("\(row).tap()") {
                        XCTAssertTrue(line.contains("Fixture.isMac") && line.contains("\(row).doubleTap()"),
                                      "\(file): `\(line.trimmingCharacters(in: .whitespaces))` only selects on the Mac")
                    }
                }
            }
            let lines = text.components(separatedBy: "\n")
            for (i, line) in lines.enumerated() where line.contains("\"history.next\").frame.height") {
                let before = lines[max(0, i - 3)..<i].joined(separator: "\n")
                XCTAssertTrue(before.contains("if !Fixture.isMac"), "\(file):\(i + 1): the Mac's steppers are push buttons")
            }
        }
    }
}
#endif
