#if os(macOS)
import XCTest
import AppKit
import SwiftUI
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

    /// Owner 2026-12-06: rows opened only on a double click, with no hint that they open. The
    /// window pushes pages, so a click stays a selection (Finder, Music); every openable row says
    /// it opens: a trailing chevron that opens on a click, Open Game / Open Hand in the toolbar for
    /// the selection, the row's context menu, and VoiceOver's hint and named action.
    func testRowsShowThatTheyOpen() throws {
        XCTAssertEqual(GameHistoryOpening.game.title, "Open Game")
        XCTAssertEqual(GameHistoryOpening.hand.title, "Open Hand")
        XCTAssertEqual(GameHistoryOpening.game.help, "Open the selected game (Return or double-click)")
        XCTAssertEqual(GameHistoryOpening.hand.help, "Open the selected hand (Return or double-click)")
        XCTAssertEqual(GameHistoryOpening.game.hint, "Opens the game's hands")
        XCTAssertEqual(GameHistoryOpening.hand.hint, "Opens the hand's tricks")
        XCTAssertNotNil(NSImage(systemSymbolName: GameHistoryOpening.symbol, accessibilityDescription: nil))
        XCTAssertEqual(GameHistoryOpening.game.buttonId, "history.openGame")
        XCTAssertEqual(GameHistoryOpening.hand.buttonId, "history.openHand")

        let table = try source("BABOnline/Views/Profile/GameHistoryTable+macOS.swift")
        let pages = try source("BABOnline/Views/Profile/GameHistoryPages+macOS.swift")
        for (text, kind, chevronId) in [(table, ".game", "history.open."), (pages, ".hand", "scorecard.open.")] {
            XCTAssertTrue(text.contains("GameHistoryOpenChevron(opening: \(kind), id: \"\(chevronId)"), "the row's chevron (\(kind))")
            XCTAssertTrue(text.contains("GameHistoryOpenButton(opening: \(kind)"), "the toolbar's button (\(kind))")
            XCTAssertTrue(text.contains("Button(GameHistoryOpening\(kind).title)"), "the context menu's item (\(kind))")
            XCTAssertTrue(text.contains("accessibilityAction(named: GameHistoryOpening\(kind).title)"), "VoiceOver's action (\(kind))")
            XCTAssertTrue(text.contains("primaryAction:"), "a double click still opens (\(kind))")
            XCTAssertTrue(text.contains(".onKeyPress(.return)"), "Return still opens (\(kind))")
        }
        // a redeal's row opens nothing, so it gets no chevron and no hint
        XCTAssertTrue(pages.contains("if let i = l.index {\n                    GameHistoryOpenChevron"))
        XCTAssertTrue(pages.contains("l.index == nil ? \"\" : GameHistoryOpening.hand.hint"))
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

    // MARK: The game and hand pages (GameHistoryPages+macOS)

    /// The recorded game the UI fixture answers with (fx-1: hand 3 redealt once, a bot for kim in hand 5).
    private func recorded() throws -> GameHistory.Detail {
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: UIFixture.gameDetailFixture("fx-1"))))
        return try XCTUnwrap(GameHistory.Detail.from(reply))
    }

    func testTheGamesTableHasARowPerHandAndOnePerRedeal() throws {
        let sheet = GameHistory.sheet(try recorded())
        let lines = GameHistoryMacPages.sheetLines(sheet)
        XCTAssertEqual(lines.count, 14, "13 hands and the deal thrown away before hand 3")
        XCTAssertEqual(Set(lines.map(\.id)).count, lines.count, "unique row ids")
        XCTAssertEqual(lines.compactMap(\.hand).map(\.handNo), Array(1...13))
        let redeal = try XCTUnwrap(lines.first { $0.redeal != nil })
        XCTAssertEqual(redeal.handNo, 3)
        XCTAssertNil(redeal.index, "a redeal opens nothing")
        XCTAssertEqual(lines[lines.firstIndex(of: redeal)! + 1].hand?.handNo, 3, "the redeal sits right above its hand")
        XCTAssertEqual(redeal.redeal?.bids, ["0", "0", "0", "0"])
        XCTAssertEqual(GameHistoryMacPages.sheetProbe(lines), "table hands=13 redeals=3:0,0,0,0")
        XCTAssertEqual(GameHistoryMacPages.redealt, "Redealt")
        // each hand's row opens its page; a redeal, nothing or two rows open nothing
        for l in lines where l.hand != nil {
            XCTAssertEqual(GameHistoryMacPages.opening([l.id], lines), sheet.index[l.handNo])
        }
        XCTAssertEqual(GameHistoryMacPages.opening(["hand.3"], lines), 2)
        XCTAssertNil(GameHistoryMacPages.opening([redeal.id], lines))
        XCTAssertNil(GameHistoryMacPages.opening([], lines))
        XCTAssertNil(GameHistoryMacPages.opening(["hand.1", "hand.2"], lines))
        XCTAssertNil(GameHistoryMacPages.opening(["nope"], lines))
    }

    func testTheGamesSummaryAndCellsAreWordsAndNames() throws {
        let d = try recorded()
        let row = GameHistory.listRow(d.game)
        XCTAssertEqual(GameHistoryMacPages.score(row), "167 \u{2013} 232")
        let lines = GameHistoryMacPages.summaryLines(row)
        XCTAssertEqual(lines.map(\.label), ["Date", "With", "Against"])
        XCTAssertEqual(lines.dropFirst().map(\.value), ["hal", "kim & jon"])
        let teamWords = #"(?i)your team|my team|opponents?\b|team [12]\b|\bT[12]\b"#
        let model = GameHistory.sheet(d).model
        for words in lines.map(\.label) + model.players.map(\.name) + model.scoreColumns.map(\.label) + GameHistoryMacPages.dealtColumns {
            XCTAssertNil(words.range(of: teamWords, options: .regularExpression), words)
        }
        XCTAssertEqual(model.scoreColumns.map(\.label), ["ivy & hal", "kim & jon"], "the pairs' columns are their names")
        // the score: the total, and the hand's points after the first hand
        let first = GameHistoryMacPages.scoreParts(Scorecard.ScoreCell(total: 21, delta: 21, showDelta: false, colour: 1))
        XCTAssertEqual(first.total, "21")
        XCTAssertNil(first.delta)
        let later = GameHistoryMacPages.scoreParts(Scorecard.ScoreCell(total: -40, delta: -50, showDelta: true, colour: 1))
        XCTAssertEqual(later.total, "\u{2212}40")
        XCTAssertEqual(later.delta, "\u{2212}50")
        // red only at fault or a set bore
        let plain = Scorecard.cell(bid: "2", took: 3, pos: 1, faults: [], set: nil, forbidden: nil)
        let fault = Scorecard.cell(bid: "2", took: 1, pos: 1, faults: [1], set: nil, forbidden: nil)
        let bore = Scorecard.cell(bid: "B", took: 4, pos: 1, faults: [], set: [false, false], forbidden: nil)
        let boreSet = Scorecard.cell(bid: "B", took: 0, pos: 1, faults: [1], set: [true, false], forbidden: nil)
        XCTAssertEqual([plain, fault, bore, boreSet].map(GameHistoryMacPages.atFault), [false, true, false, true])
        XCTAssertEqual(GameHistoryMacPages.cellHelp(plain), "Bid 2, took 3")
        XCTAssertEqual(GameHistoryMacPages.cellHelp(fault), "Bid 2, took 1, at fault")
        XCTAssertTrue(GameHistoryMacPages.cellHelp(boreSet).hasSuffix(", set"), GameHistoryMacPages.cellHelp(boreSet))
    }

    func testCardsAreTextInTheFourColourDecksInks() {
        func face(_ rank: Rank, _ suit: Suit) -> GameHistory.Face { GameHistory.face(Card(suit: suit, rank: rank)) }
        XCTAssertEqual(face(.queen, .diamonds).text, "Q\u{2666}")
        XCTAssertEqual(face(.ten, .clubs).text, "10\u{2663}")
        XCTAssertEqual(face(.hi, .joker).text, "HI\u{2605}")
        XCTAssertEqual(MacSuitInk.colour(.hearts), .red)
        XCTAssertEqual(MacSuitInk.colour(.spades), .primary)
        XCTAssertEqual(MacSuitInk.colour(.joker), .primary, "a joker in the label colour")
        XCTAssertEqual(MacSuitInk.colour(.diamonds), Theme.Palette.Card.blueOnDark.color)
        XCTAssertEqual(MacSuitInk.colour(.clubs), Theme.Palette.Card.greenOnDark.color)
        // a game's Hand column: the trump's ink, a turned HI joker red and LO the label colour
        func trump(_ c: Card?) -> Color { MacSuitInk.trump(Scorecard.handLabel(5, c)) }
        XCTAssertEqual(trump(Card(suit: .clubs, rank: .ten)), MacSuitInk.colour(.clubs))
        XCTAssertEqual(trump(Card(suit: .diamonds, rank: .ten)), MacSuitInk.colour(.diamonds))
        XCTAssertEqual(trump(Card(suit: .joker, rank: .hi)), .red)
        XCTAssertEqual(trump(Card(suit: .joker, rank: .lo)), .primary)
        XCTAssertEqual(trump(nil), .primary)
    }

    func testTheHandsMarksAndFootnote() throws {
        let d = try recorded()
        for symbol in [GameHistoryMacPages.Symbol.led, GameHistoryMacPages.Symbol.won, GameHistoryMacPages.Symbol.bot,
                       GameHistoryMacPages.Symbol.timeout, GameHistoryMacPages.Symbol.fault, "chevron.left", "chevron.right"] {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
        }
        XCTAssertNil(GameHistoryMacPages.bidMark(.player))
        XCTAssertEqual(GameHistoryMacPages.bidMark(.bot)?.symbol, GameHistoryMacPages.Symbol.bot)
        XCTAssertEqual(GameHistoryMacPages.bidMark(.timeout)?.words, "The bid clock ran out")
        // hand 3: nobody's bid or card a bot's: the leader and the winner only
        let third = try XCTUnwrap(GameHistory.hand(d, index: 2))
        XCTAssertEqual(GameHistoryMacPages.legend(third).map(\.words), ["Led the trick", "Won it"])
        // hand 5: a bot bid and played for kim
        let fifth = try XCTUnwrap(GameHistory.hand(d, index: 4))
        XCTAssertEqual(GameHistoryMacPages.legend(fifth).map(\.symbol),
                       [GameHistoryMacPages.Symbol.led, GameHistoryMacPages.Symbol.won, GameHistoryMacPages.Symbol.bot])
    }

    func testPreviousAndNextAreDisabledAtTheEnds() {
        XCTAssertFalse(GameHistoryMacPages.canStep(previous: true, index: 0, count: 13))
        XCTAssertTrue(GameHistoryMacPages.canStep(previous: false, index: 0, count: 13))
        XCTAssertTrue(GameHistoryMacPages.canStep(previous: true, index: 6, count: 13))
        XCTAssertTrue(GameHistoryMacPages.canStep(previous: false, index: 6, count: 13))
        XCTAssertTrue(GameHistoryMacPages.canStep(previous: true, index: 12, count: 13))
        XCTAssertFalse(GameHistoryMacPages.canStep(previous: false, index: 12, count: 13))
        XCTAssertFalse(GameHistoryMacPages.canStep(previous: true, index: 0, count: 1))
        XCTAssertFalse(GameHistoryMacPages.canStep(previous: false, index: 0, count: 1))
    }

    /// The Mac's game and hand pages are its own (tables, toolbar buttons, no chips, legend or
    /// bottom bar); iOS's pages are iOS-only and unchanged.
    func testTheMacPagesAreNativeAndIOSKeepsItsPages() throws {
        let views = try source("BABOnline/Views/Profile/GameHistoryViews.swift")
        XCTAssertTrue(views.contains("case .game(let id): GameHistoryGameMacPage(gameId: id)"))
        XCTAssertTrue(views.contains("case .hand(let id, let index): GameHistoryHandMacPage(gameId: id, index: index)"))
        XCTAssertTrue(views.contains("#if !os(macOS)\n// iOS's game and hand pages"), "iOS's pages are iOS-only")
        // iOS keeps its scorecard grid, chips, legend and bottom steppers
        for kept in ["ScorecardTable(model: sheet.model, redeals: sheet.redeals)", "CardChip(face: c.face, won: c.won)",
                     "Text(\"led the trick\")", ".safeAreaInset(edge: .bottom, spacing: 0) { steppers(m) }"] {
            XCTAssertTrue(views.contains(kept), kept)
        }
        let pages = try source("BABOnline/Views/Profile/GameHistoryPages+macOS.swift")
        XCTAssertTrue(pages.contains("Table(lines, selection: $selection)"), "the game's hands are a Table")
        XCTAssertTrue(pages.contains("Table(m.tricks)"), "the tricks are a Table")
        XCTAssertTrue(pages.contains("ToolbarItemGroup(placement: .primaryAction)"), "Previous / Next in the toolbar")
        XCTAssertTrue(pages.contains("primaryAction:"), "a double click opens a hand")
        XCTAssertTrue(pages.contains(".onKeyPress(.return)"), "Return opens a hand")
        for chrome in ["Theme.surface", "Theme.background", "Theme.gold", "RoundedRectangle", "ScorecardTable(", "CardChip", "safeAreaInset",
                       "FlowLayout", "secondaryButtonStyle"] {
            XCTAssertFalse(pages.contains(chrome), chrome)
        }
        // every identifier the UI tests read on these pages
        for id in ["\"scorecard\"", "scorecard.row.", "history.game.header", "history.hand.header", "history.dealt.", "history.trick.",
                   "history.tricks", "history.fault", "history.previous", "history.next", "history.detail", "history.hand\"",
                   "history.coach.", "history.hand.coach."] {
            XCTAssertTrue(pages.contains(id), id)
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
