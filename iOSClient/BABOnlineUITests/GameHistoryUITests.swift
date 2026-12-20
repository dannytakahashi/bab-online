import XCTest

/// Game History in fixture mode (owner 2026-11-28; the replies come from UIFixture+GameHistory,
/// `-uiGameHistory` picks them): the Settings sheet's row, the list (20 a page, more on scroll), a
/// game's scorecard with its hands to open, a hand's dealt cards and tricks, every failure with
/// Try again. Run on the iPhone Duo closed, open portrait and open landscape
/// (`TEST_RUNNER_BAB_POSE=<closed|open-portrait|open-landscape>` makes the run assert the pose),
/// any phone and the iPad, default and AX5. `TEST_RUNNER_BAB_SHOTS=<folder>` (+
/// `TEST_RUNNER_BAB_DEVICE=<tag>`) saves PNGs.
final class GameHistoryUITests: XCTestCase {
    override func setUpWithError() throws {
        // the Mac has no Dynamic Type: the text-size tests cannot apply there
        try MacUIGuard.require(self, .textSize, for: ["testTheLargestTextSize"])
    }

    static let ax5 = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    override func setUp() { continueAfterFailure = false }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shot(_ name: String) {
        // the Duo open lights its inner display, the last screen (XCUIScreen.main is black then)
        let pose = ProcessInfo.processInfo.environment["BAB_POSE"] ?? ""
        let screen = pose.isEmpty || pose == "closed" ? XCUIScreen.main : (XCUIScreen.screens.last ?? XCUIScreen.main)
        let s = screen.screenshot()
        let a = XCTAttachment(screenshot: s)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        let env = ProcessInfo.processInfo.environment
        if let dir = env["BAB_SHOTS"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? s.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/history-\(env["BAB_DEVICE"] ?? "device")-\(name).png"))
        }
    }

    private func wait(_ timeout: TimeInterval = 6, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }

    /// Brings `e` on screen (the sheet's list or a page's scroll view). iOS: once `e` is laid out
    /// it is dragged to the middle of the band its scroll view shows (below the navigation bar,
    /// above the hand's steppers), up OR down, by the distance it is off (a slow swipe only went
    /// down, and by a varying amount: on the open Duo at AX5 the hand page lists the dealt hands
    /// me, partner, then the others (1, 3, 2, 4), so revealing seat 2 could carry seat 3 out of
    /// sight above, never brought back, and 30 swipes did not always reach trick 10 3,500 pt
    /// down; both flaked on main too, 2026-12-03). `isHittable` is asked only inside the band
    /// (asked of an element whose activation point is under a bar it fails the test).
    private func reveal(_ app: XCUIApplication, _ e: XCUIElement, swipes: Int = 16) {
        #if os(macOS)
        for _ in 0..<swipes where !(e.exists && e.isHittable) { Fixture.scroll(app, velocity: .slow, toward: e) }
        #else
        for _ in 0..<swipes {
            guard let f = laidOutFrame(e), let (view, vf, band) = visibleBand(app, holding: e) else {
                // not laid out, or in a List (a collection view, no band): as before
                if e.exists && e.isHittable { return }
                Fixture.scroll(app, velocity: .slow, toward: e)
                continue
            }
            let inside = f.minY >= band.minY - 1 && f.maxY <= band.maxY + 1
            let tallTopIn = f.height > band.height && f.minY >= band.minY - 1 && f.minY <= band.minY + 24
            if (inside || tallTopIn) && e.isHittable { return }
            // where its middle (or, taller than the band, its top) should go
            let off = f.height > band.height ? f.minY - (band.minY + 8) : f.midY - band.midY
            let reach = band.height * 0.8
            let dy = max(-reach, min(reach, off))
            guard abs(dy) > 2 else { Fixture.scroll(app, velocity: .slow, toward: e); continue }
            // the content moves by -dy: a drag centred on the band's middle (both ends inside the
            // band), held at the end so nothing flings on
            let x = (band.midX - vf.minX) / vf.width
            let fromY = band.midY + dy / 2
            let start = view.coordinate(withNormalizedOffset: CGVector(dx: x, dy: (fromY - vf.minY) / vf.height))
            let end = view.coordinate(withNormalizedOffset: CGVector(dx: x, dy: (fromY - dy - vf.minY) / vf.height))
            Fixture.dragScroll(view, from: start, to: end, velocity: XCUIGestureVelocity(rawValue: 400), hold: 0.15)
        }
        #endif
    }

    #if !os(macOS)
    /// `e`'s frame from a snapshot (no failure when it left the tree), nil when not laid out
    /// (a List row out of sight has a stand-in frame of 2 pt or less).
    private func laidOutFrame(_ e: XCUIElement) -> CGRect? {
        guard let f = (try? e.firstMatch.snapshot())?.frame,
              f.width > 2, f.height > 2, f.minY.isFinite, f.maxY.isFinite else { return nil }
        return f
    }

    /// The innermost vertical scroll view holding `e`, its frame, and the band of it in view: inside the
    /// window, below a navigation bar over it, above the hand's steppers when they show.
    private func visibleBand(_ app: XCUIApplication, holding e: XCUIElement) -> (XCUIElement, CGRect, CGRect)? {
        guard let id = (try? e.firstMatch.snapshot())?.identifier, !id.isEmpty else { return nil }
        let views = app.scrollViews.containing(.any, identifier: id).allElementsBoundByIndex
            .compactMap { v in laidOutFrame(v).map { (v, $0) } }
            .filter { $0.1.height > 120 }
        guard let (view, frame) = views.min(by: { $0.1.width * $0.1.height < $1.1.width * $1.1.height }) else { return nil }
        var band = frame.intersection(app.windows.firstMatch.frame)
        for bar in app.navigationBars.allElementsBoundByIndex {
            if let b = laidOutFrame(bar), b.intersects(band), b.minY <= band.minY + 4 {
                band = CGRect(x: band.minX, y: b.maxY, width: band.width, height: max(0, band.maxY - b.maxY))
            }
        }
        if let steps = laidOutFrame(any(app, "history.previous")), steps.minY > band.midY, steps.minY < band.maxY {
            band.size.height = steps.minY - 4 - band.minY
        }
        return band.height > 60 ? (view, frame, band) : nil
    }
    #endif

    private func sent(_ app: XCUIApplication) -> [String] {
        Fixture.probe(app, "fixture.sent").components(separatedBy: "|").filter { $0.hasPrefix("getGame") }
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 30))
        if let expected = ProcessInfo.processInfo.environment["BAB_POSE"] {
            XCTAssertEqual(Fixture.poseName(Fixture.probe(app, "ui.pose")), expected, "the simulator is not in the expected pose")
        }
        return app
    }

    /// The gear: the Settings sheet (the Mac: Settings > Profile).
    private func openAccount(_ app: XCUIApplication) {
        XCTAssertTrue(Fixture.openAccount(app, within: 8), "the Settings sheet")
    }

    /// The Settings sheet's row, then the list's page.
    private func openHistory(_ app: XCUIApplication) {
        openAccount(app)
        let row = any(app, "account.gameHistory")
        reveal(app, row)
        XCTAssertTrue(row.exists && row.isHittable, "the Game History row")
        // the Mac's Settings > Profile: a button opening Game History's own window
        XCTAssertEqual(row.shownText, Fixture.isMac ? "Show Game History" : "Game History")
        shotAccount?(app)
        row.tap()
        XCTAssertTrue(Fixture.hasAccountPage(app, "Game History", within: 5), "the list's page")
    }
    private var shotAccount: ((XCUIApplication) -> Void)?

    /// Opens a list row's game. iOS: a tap. macOS: a double click (the list is a native Table
    /// there: a click only selects the row, 2026-12-04).
    private func activate(_ row: XCUIElement) {
        if Fixture.isMac { row.doubleTap() } else { row.tap() }
    }

    private func openGame(_ app: XCUIApplication, _ id: String = "fx-1") {
        let game = any(app, "history.game.\(id)")
        XCTAssertTrue(game.waitForExistence(timeout: 8), "the game's row")
        activate(game)
        XCTAssertTrue(any(app, "scorecard").waitForExistence(timeout: 8), "the game's scorecard")
    }

    /// Opens a game's hand. iOS: a tap on its scorecard row. macOS: a double click (the game page
    /// is a native Table there: a click only selects the row, 2026-12-04).
    private func openHand(_ app: XCUIApplication, _ handNo: Int) {
        let row = any(app, "scorecard.row.\(handNo)")
        reveal(app, row)
        if Fixture.isMac { row.doubleTap() } else { row.tap() }
        XCTAssertTrue(any(app, "history.hand.header").waitForExistence(timeout: 5), "the hand's page")
    }

    private func back(_ app: XCUIApplication, to title: String) {
        // the navigation bar's, or the closed Duo's vertical bar's
        app.buttons.matching(Fixture.predicate("identifier == 'BackButton' OR label == 'Back'")).firstMatch.tap()
        XCTAssertTrue(Fixture.hasAccountPage(app, title, within: 5), "back to \(title)")
    }

    private static let teamWords = #"(?i)your team|my team|opponents?\b|team [12]\b|\bT[12]\b"#
    private func checkNames(_ app: XCUIApplication, _ tag: String) {
        // one snapshot of the whole tree, walked locally: resolving each element on its own costs
        // ~0.4 s apiece, and the Mac's Table (cells, Score buttons) has hundreds, past the test's
        // 5-minute allowance
        guard let root = try? app.snapshot() else { return XCTFail("\(tag): no snapshot") }
        var labels: [String] = []
        func walk(_ s: XCUIElementSnapshot) {
            // the coach says "your team's chance to win" (owner): it names no pair
            if s.identifier.hasPrefix("history") && !s.identifier.contains("coach") || s.identifier.hasPrefix("scorecard") {
                #if os(macOS)
                labels.append([s.label, s.title, s.value as? String ?? ""].first { !$0.isEmpty } ?? "")
                #else
                labels.append(s.label)
                #endif
            }
            s.children.forEach(walk)
        }
        walk(root)
        XCTAssertFalse(labels.isEmpty, "\(tag): no history or scorecard elements")
        for l in labels { XCTAssertNil(l.range(of: Self.teamWords, options: .regularExpression), "\(tag): \(l)") }
    }

    /// Nothing of `e` outside the window sideways (on the Mac the window holding `e`: the
    /// Settings window once Account is there, PR4b).
    private func checkInside(_ app: XCUIApplication, _ e: XCUIElement, _ tag: String) {
        let w = Fixture.visibleFrame(app, holding: e)
        XCTAssertGreaterThanOrEqual(e.frame.minX, w.minX - 1, "\(tag): \(e.frame)")
        XCTAssertLessThanOrEqual(e.frame.maxX, w.maxX + 1, "\(tag): \(e.frame)")
    }

    // MARK: - The whole way: the list, a game, a hand

    func testTheListAGameAndItsHands() {
        let app = launch()
        shotAccount = { [weak self] _ in self?.shot("account-row") }
        openHistory(app)
        let first = any(app, "history.game.fx-1")
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(first.shownText.hasSuffix("Lost 167 to 232, with hal against kim and jon"), first.shownText)
        XCTAssertTrue(any(app, "history.game.fx-2").shownText.hasSuffix("Won 312 to 248, with ora against jon and kim"), any(app, "history.game.fx-2").shownText)
        XCTAssertTrue(any(app, "history.game.fx-3").shownText.contains("Tied 201 to 201"))
        XCTAssertTrue(any(app, "history.game.fx-4").shownText.contains("Won 105 to minus 40"), any(app, "history.game.fx-4").shownText)
        checkNames(app, "list")
        shot("list")

        openGame(app)
        XCTAssertTrue(any(app, "history.game.header").shownText.contains("Lost 167 to 232"))
        let card = any(app, "scorecard")
        XCTAssertTrue((card.probeValue ?? "").contains("redeals=3:0,0,0,0"), card.probeValue ?? "-")
        // the Mac's game page is a native Table (2026-12-04): its probe is the table's, not the grid's
        XCTAssertTrue((card.probeValue ?? "").hasPrefix(Fixture.isMac ? "table hands=13" : "fits "), card.probeValue ?? "-")
        let third = any(app, "scorecard.row.3"), fifth = any(app, "scorecard.row.5")
        XCTAssertTrue(third.shownText.hasSuffix("Redealt once first."), third.shownText)
        XCTAssertTrue(any(app, "scorecard.row.11").exists && any(app, "scorecard.row.13").exists)
        // no bot label on the iOS scorecard (owner), though a bot bid and played that hand for kim
        XCTAssertFalse(fifth.shownText.contains("bot"), fifth.shownText)
        if !Fixture.isMac {
            XCTAssertGreaterThanOrEqual(third.frame.height, 43.5, "a row is a touch target")
        }
        checkNames(app, "game")
        shot("game")

        openHand(app, 3)
        XCTAssertEqual(any(app, "history.hand.header").shownText, "Hand of 8, trump 10 of clubs, dealer kim")
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 3 of 13"))
        // the recorded hand as seat 1 sees it: my cards sorted (clubs are trump), then hal, kim, jon
        XCTAssertEqual(any(app, "history.dealt.1").value as? String, "0 1 9\u{2663} 3\u{2663} 2\u{2663} Q\u{2660} 9\u{2660} 9\u{2665} 7\u{2666} 5\u{2666}")
        XCTAssertEqual(any(app, "history.trick.1").value as? String, "9\u{2665}W 2\u{2665} 5\u{2665} 4\u{2665}L")
        checkNames(app, "hand")
        shot("hand")

        // the bot's hand: its bid and cards marked, and said
        any(app, "history.next").tap()
        any(app, "history.next").tap()
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 5 of 13", within: 5))
        XCTAssertTrue(any(app, "history.dealt.2").shownText.contains("bid 1 (a bot bid for them)"), any(app, "history.dealt.2").shownText)
        let bot = any(app, "history.trick.1")
        XCTAssertTrue(bot.shownText.contains("kim led the 6 of hearts (a bot played it)"), bot.shownText)
        XCTAssertEqual(bot.value as? String, "Q\u{2665}W 10\u{2665} 6\u{2665}Lb 5\u{2665}")
        XCTAssertTrue(any(app, "history.fault").exists, "jon at fault")
        XCTAssertEqual(any(app, "history.fault").shownText, "Fault: jon (bid 1, took 0)")
        shot("hand-bot")
        XCTAssertTrue(any(app, "history.previous").isEnabled)
        for _ in 0..<8 { any(app, "history.next").tap() }
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 13 of 13", within: 5))
        XCTAssertFalse(any(app, "history.next").isEnabled, "the last hand")
        shot("hand-13")
        let last = any(app, "history.trick.13")
        reveal(app, last)
        XCTAssertTrue(last.exists && last.isHittable, "the last trick is reached by scrolling")
        shot("hand-13-end")

        // back where I was; nothing is asked twice
        back(app, to: "Game")
        back(app, to: "Game History")
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        openGame(app)
        XCTAssertEqual(sent(app).filter { $0 == "getGameHistory:-" }.count, 1, "\(sent(app))")
        XCTAssertEqual(sent(app).filter { $0 == "getGameDetail:fx-1" }.count, 1, "\(sent(app))")
        app.terminate()
    }

    /// My costliest moves under the scorecard, each opening its hand, where that hand's are in play
    /// order above the tricks; a game where nothing cost much says so.
    func testTheCoachOnAGameAndItsHand() {
        let app = launch()
        openHistory(app)
        openGame(app)
        let led = any(app, "history.coach.12.5"), note = any(app, "history.coach.private")
        reveal(app, note)
        XCTAssertEqual(note.shownText, "Only you can see this.")
        XCTAssertEqual(any(app, "history.coach.title").shownText, "Coach")
        XCTAssertEqual(led.label, "Hand of 13, trick 5. You led the 6 of hearts. The Mary bot leads the 4 of diamonds. "
            + "It lowered your team's chance to win by 23 percent.")
        XCTAssertEqual(any(app, "history.coach.0.8").label, "Hand of 12, trick 8. You played the 10 of hearts. The Mary bot plays the 2 of hearts. "
            + "It lowered your team's chance to win by 11 percent.")
        XCTAssertEqual(any(app, "history.coach.12.0").label, "Hand of 13, bid. You bid 2. The Mary bot bids 4. "
            + "It lowered your team's chance to win by 6 percent.")
        checkInside(app, led, "a coach row")
        if !Fixture.isMac { XCTAssertGreaterThanOrEqual(led.frame.height, 43.5, "a row is a touch target") }
        shot("coach-game")

        led.tap()
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 13 of 13", within: 5), "the row opens its hand")
        let bid = any(app, "history.hand.coach.12.0"), card = any(app, "history.hand.coach.12.5")
        reveal(app, card)
        XCTAssertTrue(bid.exists && card.exists)
        XCTAssertLessThan(bid.frame.maxY, card.frame.minY + 1, "in play order")
        XCTAssertFalse(any(app, "history.hand.coach.0.8").exists, "only this hand's")
        shot("coach-hand")
        back(app, to: "Game")
        back(app, to: "Game History")

        openGame(app, "fx-2")
        let none = any(app, "history.coach.none")
        reveal(app, none)
        XCTAssertEqual(none.shownText, "None of your choices cost much in this game.")
        reveal(app, note)
        shot("coach-none")
        app.terminate()
    }

    /// The hand after a scrolled one: from its top, and its place drawn (live review of PR #485:
    /// the closed Duo collapses a scrolled page's title and keeps it collapsed over the next
    /// hand, so nothing on the page said which hand of 13 it was).
    func testAnotherHandFromAScrolledOneSaysWhichItIs() {
        let app = launch()
        openHistory(app)
        openGame(app)
        openHand(app, 1)
        if Fixture.isMac {
            // the Mac: the window's title says which hand (no page title collapses there, so no
            // place between the buttons; Previous / Next are the toolbar's, 2026-12-04)
            let header = any(app, "history.hand.header")
            XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 1 of 13", within: 3))
            XCTAssertFalse(any(app, "history.previous").isEnabled, "the first hand")
            for n in 2...8 {
                any(app, "history.next").tap()
                XCTAssertTrue(Fixture.hasAccountPage(app, "Hand \(n) of 13", within: 3), "hand \(n)")
                XCTAssertTrue(wait(3) { header.isHittable }, "hand \(n) from its top")
                XCTAssertTrue(any(app, "history.trick.1").isHittable, "hand \(n)'s first trick in sight")
                if n == 2 || n == 7 { shot("hand-\(n)-mac") }
            }
            any(app, "history.previous").tap()
            XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 7 of 13", within: 3), "back to hand 7")
            app.terminate()
            return
        }
        let place = any(app, "history.place"), header = any(app, "history.hand.header")
        XCTAssertTrue(place.waitForExistence(timeout: 3) && place.isHittable, "the first hand's place")
        for n in 2...8 {
            Fixture.scroll(app, velocity: .slow)
            Fixture.scroll(app, velocity: .slow)
            XCTAssertEqual(place.shownText, "Hand \(n - 1) of 13")
            XCTAssertTrue(place.isHittable, "scrolled: hand \(n - 1)'s place")
            if n == 2 { shot("hand-1-scrolled") }
            any(app, "history.next").tap()
            XCTAssertTrue(wait(3) { place.shownText == "Hand \(n) of 13" && place.isHittable }, "hand \(n)'s place: \(place.shownText)")
            XCTAssertTrue(wait(3) { header.isHittable }, "hand \(n) from its top")
            checkInside(app, place, "hand \(n)")
            XCTAssertGreaterThan(place.frame.minX, any(app, "history.previous").frame.maxX)
            XCTAssertLessThan(place.frame.maxX, any(app, "history.next").frame.minX)
            if n == 2 || n == 7 { shot("hand-\(n)-from-scrolled") }
        }
        any(app, "history.previous").tap()
        XCTAssertTrue(wait(3) { place.shownText == "Hand 7 of 13" }, "back to hand 7: \(place.shownText)")
        app.terminate()
    }

    // MARK: - Paging

    func testTheListLoadsMoreOnScroll() {
        let app = launch()
        openHistory(app)
        XCTAssertTrue(any(app, "history.game.fx-1").waitForExistence(timeout: 8))
        let oldest = any(app, "history.game.fx-45")
        for _ in 0..<30 where !(oldest.exists && oldest.isHittable) { Fixture.scroll(app, velocity: .fast) }
        XCTAssertTrue(oldest.exists, "the last of 45 games")
        XCTAssertFalse(any(app, "history.showMore").exists, "nothing older: no Show more")
        let lists = sent(app).filter { $0.hasPrefix("getGameHistory") }
        XCTAssertEqual(lists.count, 3, "\(lists)")
        XCTAssertEqual(Set(lists).count, 3, "each page once: \(lists)")
        app.terminate()
    }

    func testAPageThatFailsHasTryAgain() {
        let app = launch(["-uiGameHistory", "morefail"])
        openHistory(app)
        XCTAssertTrue(any(app, "history.game.fx-1").waitForExistence(timeout: 8))
        let retry = any(app, "history.more.retry")
        for _ in 0..<15 where !(retry.exists && retry.isHittable) { Fixture.scroll(app, velocity: .fast) }
        XCTAssertTrue(retry.exists, "Try again under the rows")
        XCTAssertEqual(any(app, "history.more.failure").shownText, "Could not load your games. Try again.")
        shot("more-failed")
        // scrolling over the last row does not ask again; the tap does
        Fixture.scroll(app, up: false, velocity: .slow)
        Fixture.scroll(app, velocity: .slow)
        reveal(app, retry)
        XCTAssertEqual(sent(app).filter { $0.hasPrefix("getGameHistory") }.count, 2, "\(sent(app))")
        retry.tap()
        let next = any(app, "history.game.fx-21")
        XCTAssertTrue(wait { next.exists }, "the next page after Try again")
        app.terminate()
    }

    // MARK: - Nothing, failures, no connection

    func testNoGamesYet() {
        let app = launch(["-uiGameHistory", "empty"])
        openHistory(app)
        XCTAssertTrue(any(app, "history.empty").waitForExistence(timeout: 8))
        XCTAssertEqual(any(app, "history.empty").shownText, "No games here yet. Games you finish with four players are kept from now on.")
        shot("empty")
        app.terminate()
    }

    func testFailuresHaveTryAgain() {
        let app = launch(["-uiGameHistory", "error"])
        openHistory(app)
        let retry = any(app, "history.list.retry")
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        XCTAssertEqual(any(app, "history.list.failure").shownText, "Could not load your games. Try again.")
        shot("list-failed")
        retry.tap()
        let game = any(app, "history.game.fx-2")
        XCTAssertTrue(game.waitForExistence(timeout: 8), "the second try is answered")
        activate(game)
        let again = any(app, "history.detail.retry")
        XCTAssertTrue(again.waitForExistence(timeout: 8))
        XCTAssertEqual(any(app, "history.detail.failure").shownText, "Could not load that game. Try again.")
        shot("game-failed")
        again.tap()
        XCTAssertTrue(any(app, "scorecard").waitForExistence(timeout: 8))
        app.terminate()

        for (mode, line) in [("gone", "That game is no longer available."), ("silentgame", "Could not load that game. Try again.")] {
            let app = launch(["-uiGameHistory", mode])
            openHistory(app)
            let game = any(app, "history.game.fx-1")
            XCTAssertTrue(game.waitForExistence(timeout: 8))
            activate(game)
            let failure = any(app, "history.detail.failure")
            XCTAssertTrue(failure.waitForExistence(timeout: 8), mode)
            XCTAssertEqual(failure.shownText, line, mode)
            if mode == "silentgame" {
                XCTAssertTrue(any(app, "scorecard").waitForExistence(timeout: 12), "a late answer is still shown")
            }
            app.terminate()
        }
    }

    func testNoAnswerAndARefusalHaveTryAgain() {
        for mode in ["silent", "refuse"] {
            let app = launch(["-uiGameHistory", mode])
            openHistory(app)
            let retry = any(app, "history.list.retry")
            XCTAssertTrue(retry.waitForExistence(timeout: 10), mode)
            XCTAssertEqual(any(app, "history.list.failure").shownText, "Could not load your games. Try again.", mode)
            retry.tap()
            if mode == "refuse" { XCTAssertTrue(any(app, "history.game.fx-1").waitForExistence(timeout: 8), mode) }
            app.terminate()
        }
    }

    func testOfflineSaysSoAndLoadsOnceBack() {
        let app = launch(["-uiGameHistory", "offline"])
        openHistory(app)
        let line = any(app, "history.list.failure")
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertEqual(line.shownText, "You're not connected. Your games load once you're back online.")
        XCTAssertEqual(sent(app), [], "nothing is asked without a session")
        shot("offline")
        app.terminate()

        let back = launch(["-uiGameHistory", "offline", "-uiGameHistoryBack", "40"])
        openHistory(back)
        XCTAssertTrue(any(back, "history.list.failure").waitForExistence(timeout: 5))
        XCTAssertTrue(any(back, "history.game.fx-1").waitForExistence(timeout: 45), "asked again once the session is back, untouched")
        if Fixture.isMac {
            // the Mac's table rows are short: a window that shows the first page's last row asks
            // for the next page at once (the iOS rule: the next page once the last row is on
            // screen), so the first page is asked for once and anything after is a later page
            XCTAssertEqual(sent(back).first, "getGameHistory:-")
            XCTAssertEqual(sent(back).filter { $0 == "getGameHistory:-" }.count, 1, "\(sent(back))")
        } else {
            XCTAssertEqual(sent(back), ["getGameHistory:-"])
        }
        back.terminate()
    }

    // MARK: - Opening again

    func testTheAccountSheetClosedAndOpenedAsksAgain() {
        let app = launch()
        openHistory(app)
        XCTAssertTrue(any(app, "history.game.fx-1").waitForExistence(timeout: 8))
        #if os(macOS)
        // the Mac: Game History's own window closed (it empties GameHistoryState), then Account
        app.windows["gameHistory"].buttons[XCUIIdentifierCloseWindow].tap()
        XCTAssertTrue(wait { !app.windows["gameHistory"].exists })
        #else
        back(app, to: Fixture.settingsSheetTitle)
        #endif
        Fixture.accountClose(app).tap()
        XCTAssertTrue(wait { !Fixture.hasAccount(app) })
        openHistory(app)
        XCTAssertTrue(any(app, "history.game.fx-1").waitForExistence(timeout: 8))
        XCTAssertEqual(sent(app).filter { $0 == "getGameHistory:-" }.count, 2, "\(sent(app))")
        app.terminate()
    }

    /// The Mac's list and a game's hands are native Tables (2026-12-04): a click selects a row and
    /// opens nothing, Return opens the selected game or hand, a double click opens a game, and the
    /// hand page's Command-Right / Command-Left step to the next and previous hand.
    func testTheMacTableSelectsOnAClickAndOpensOnReturnOrADoubleClick() throws {
        try XCTSkipUnless(Fixture.isMac, "the Mac's table (iOS rows open on a tap)")
        let app = launch()
        openHistory(app)
        let second = any(app, "history.game.fx-2")
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        second.tap()
        XCTAssertFalse(any(app, "scorecard").waitForExistence(timeout: 2), "a click only selects")
        XCTAssertTrue(Fixture.hasAccountPage(app, "Game History"), "still the list")
        shot("mac-selected")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(any(app, "scorecard").waitForExistence(timeout: 8), "Return opens the selected game")
        XCTAssertTrue(any(app, "history.game.header").shownText.contains("Won 312 to 248"), any(app, "history.game.header").shownText)
        // one Back is the list: Return pushed the game once (a table that also takes Return as
        // its primary action pushes nothing more, GameHistoryWindowRules.push)
        back(app, to: "Game History")
        openGame(app, "fx-1")
        XCTAssertTrue(any(app, "history.game.header").shownText.contains("Lost 167 to 232"))
        // the game's hands are a Table too: a click selects, Return opens the hand once
        let third = any(app, "scorecard.row.3")
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        third.tap()
        XCTAssertFalse(any(app, "history.hand.header").waitForExistence(timeout: 2), "a click only selects a hand")
        shot("mac-game-selected")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(any(app, "history.hand.header").waitForExistence(timeout: 5), "Return opens the selected hand")
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 3 of 13"))
        app.typeKey(.rightArrow, modifierFlags: .command)
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 4 of 13", within: 5), "Command-Right: the next hand")
        app.typeKey(.leftArrow, modifierFlags: .command)
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 3 of 13", within: 5), "Command-Left: the previous hand")
        shot("mac-hand")
        back(app, to: "Game")
        back(app, to: "Game History")
        app.terminate()
    }

    /// The rows say they open (owner 2026-12-06): the trailing chevron opens its row on one click,
    /// Open Game / Open Hand in the toolbar opens the selection (off with none), and the row's
    /// context menu has the same item. A click on the row itself still only selects.
    func testTheMacRowsShowThatTheyOpen() throws {
        try XCTSkipUnless(Fixture.isMac, "the Mac's table")
        let app = launch()
        openHistory(app)
        let openGame = any(app, "history.openGame")
        XCTAssertTrue(openGame.waitForExistence(timeout: 8), "Open Game in the toolbar")
        XCTAssertFalse(openGame.isEnabled, "nothing selected: off")
        let chevron = any(app, "history.open.fx-2")
        XCTAssertTrue(chevron.waitForExistence(timeout: 5), "the row's chevron")
        XCTAssertEqual(chevron.label, "Open Game")
        shot("mac-rows-open-chevrons")
        chevron.click()
        XCTAssertTrue(any(app, "scorecard").waitForExistence(timeout: 8), "a click on the chevron opens the game")
        XCTAssertTrue(any(app, "history.game.header").shownText.contains("Won 312 to 248"))
        back(app, to: "Game History")
        let first = any(app, "history.game.fx-1")
        first.click()
        XCTAssertTrue(openGame.isEnabled, "a row selected: on")
        openGame.click()
        XCTAssertTrue(any(app, "history.game.header").waitForExistence(timeout: 8), "Open Game opens the selection")
        XCTAssertTrue(any(app, "history.game.header").shownText.contains("Lost 167 to 232"))
        // the game's hands: a chevron per hand (none on the redeal), the toolbar's Open Hand, the menu
        let openHand = any(app, "history.openHand")
        XCTAssertTrue(openHand.waitForExistence(timeout: 5), "Open Hand in the toolbar")
        XCTAssertFalse(openHand.isEnabled)
        shot("mac-hands-open-chevrons")
        any(app, "scorecard.open.3").click()
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 3 of 13", within: 5), "the chevron opens hand 3")
        back(app, to: "Game")
        any(app, "scorecard.row.4").click()
        XCTAssertTrue(openHand.isEnabled)
        openHand.click()
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 4 of 13", within: 5), "Open Hand opens the selection")
        back(app, to: "Game")
        any(app, "scorecard.row.5").rightClick()
        let item = app.menuItems["Open Hand"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3), "the row's context menu")
        item.click()
        XCTAssertTrue(Fixture.hasAccountPage(app, "Hand 5 of 13", within: 5), "the menu's Open Hand")
        shot("mac-hand-from-menu")
        app.terminate()
    }

    // MARK: - Layout

    /// The largest text size: nothing outside the window sideways, every trick reached by
    /// scrolling, the long names whole.
    func testTheLargestTextSize() {
        let app = launch(Self.ax5)
        openHistory(app)
        let game = any(app, "history.game.fx-5")
        reveal(app, game)
        XCTAssertTrue(game.exists)
        checkInside(app, game, "AX5 list")
        shot("list-ax5")
        activate(game)
        XCTAssertTrue(any(app, "scorecard").waitForExistence(timeout: 8))
        checkInside(app, any(app, "history.game.header"), "AX5 game header")
        shot("game-ax5")
        let row = any(app, "scorecard.row.2")
        reveal(app, row)
        checkInside(app, row, "AX5 row")
        shot("game-ax5-rows")
        // the table scrolls sideways under the rows that open hands
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
        shot("game-ax5-sideways")
        XCTAssertFalse(any(app, "history.hand.header").exists, "a drag opens nothing")
        row.tap()
        XCTAssertTrue(any(app, "history.hand.header").waitForExistence(timeout: 5))
        checkInside(app, any(app, "history.hand.header"), "AX5 hand header")
        shot("hand-ax5")
        for p in 1...4 {
            let dealt = any(app, "history.dealt.\(p)")
            reveal(app, dealt)
            XCTAssertTrue(dealt.exists, "dealt \(p)")
            checkInside(app, dealt, "AX5 dealt \(p)")
        }
        for n in [1, 5, 10] {
            let t = any(app, "history.trick.\(n)")
            reveal(app, t, swipes: 30)
            XCTAssertTrue(t.exists && t.isHittable, "trick \(n)")
            checkInside(app, t, "AX5 trick \(n)")
            if n == 1 { shot("hand-ax5-tricks") }
        }
        XCTAssertTrue(any(app, "history.next").isHittable, "the steppers stay in reach")
        XCTAssertTrue(any(app, "history.place").isHittable, "and the hand's place")
        checkInside(app, any(app, "history.place"), "AX5 place")
        // iOS's steppers are touch targets; the Mac's are the system's push buttons (about 22 pt
        // tall, 2026-12-04), and -UIPreferredContentSizeCategoryName sizes nothing there
        if !Fixture.isMac {
            XCTAssertGreaterThanOrEqual(any(app, "history.next").frame.height, 43.5)
        }
        app.terminate()
    }

    /// Middling names (10 and 11 letters): where the page is wide the pairs over the Score columns
    /// take two lines, where one does not fit, rather than cut the players' names (live review of PR #485).
    func testAGameWithLongerNames() {
        let app = launch()
        openHistory(app)
        let row = any(app, "history.game.fx-6")
        XCTAssertTrue(any(app, "history.game.fx-1").waitForExistence(timeout: 8))
        reveal(app, row)
        openGame(app, "fx-6")
        let card = any(app, "scorecard")
        if Fixture.isMac {
            // the Mac's game page is a native Table (2026-12-04): a column per player and per pair,
            // named in full (a header too narrow ends in "…", and the window resizes)
            XCTAssertTrue(wait { (card.probeValue ?? "").hasPrefix("table hands=13") }, card.probeValue ?? "-")
            XCTAssertTrue(any(app, "history.game.header").shownText.contains("with Maximilian against Christopher and Bartholomew"),
                          any(app, "history.game.header").shownText)
            shot("game-longer-names")
            app.terminate()
            return
        }
        XCTAssertTrue(wait { (card.probeValue ?? "").hasPrefix("fits ") }, card.probeValue ?? "-")
        if card.frame.width > 600 {
            // the iPad's page sheet (and a Mac sheet) has room for one line
            let lines = Fixture.hasPageSheetRoom ? ["labels=one", "labels=two"] : ["labels=two"]
            XCTAssertTrue(wait {
                let v = card.probeValue ?? ""
                return lines.contains { v.contains("\($0) dealer=whole") }
            }, card.probeValue ?? "-")
        }
        shot("game-longer-names")
        app.terminate()
    }

    /// The iPad's Settings sheet is a page sheet: every hand of a game is on screen, unscrolled.
    func testTheIPadShowsEveryHand() throws {
        try MacUIGuard.skipOnMac(.pageSheet)
        try XCTSkipUnless(Fixture.isPad, "an iPad's page sheet")
        Fixture.setOrientation(.portrait)
        let app = launch()
        openHistory(app)
        openGame(app)
        let last = any(app, "scorecard.row.13")
        XCTAssertTrue(last.waitForExistence(timeout: 5) && last.isHittable, "the last hand is on screen")
        XCTAssertTrue(any(app, "history.game.header").isHittable, "with the result above it")
        shot("ipad-every-hand")
    }

    /// Two columns where the page is wide (the iPad, the open Duo in landscape), else one; the
    /// tricks' cards never wider than the page either way.
    func testAHandsColumns() {
        let app = launch()
        openHistory(app)
        openGame(app)
        openHand(app, 13)
        let dealt = any(app, "history.dealt.1"), trick = any(app, "history.trick.1"), header = any(app, "history.hand.header")
        XCTAssertTrue(dealt.waitForExistence(timeout: 5))
        XCTAssertTrue(trick.exists)
        let page = any(app, "history.tricks").frame.maxX - dealt.frame.minX
        if trick.frame.minX > dealt.frame.maxX {
            XCTAssertGreaterThan(page, 560, "two columns only on a wide page")
            XCTAssertLessThan(trick.frame.minY, dealt.frame.minY + 80, "beside the hands")
        } else {
            XCTAssertGreaterThan(trick.frame.minY, dealt.frame.maxY, "under the hands")
        }
        checkInside(app, header, "header")
        checkInside(app, trick, "trick")
        shot("hand-columns")
        app.terminate()
    }
}
