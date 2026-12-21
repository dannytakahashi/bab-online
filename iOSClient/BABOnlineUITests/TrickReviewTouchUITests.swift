import XCTest

/// The iOS trick review (Views/Game/TrickReviewLayer+iOS.swift): a tap on the won-trick pile
/// shows the latest trick of my team's, the arrows and a finger sliding along the pile step
/// through them, a touch anywhere else closes it and still does its job, a new trick closes it;
/// a spectator looks at every pile. The table: `trick-mid-lead3 -uiTrickReview YES`
/// (UIFixture+TrickReview): ivy (me) won trick 1, jon trick 2, hal trick 3; my card is answered by
/// kim's 2 of Clubs and the trick to me. The Mac's: MacTrickReviewUITests.
/// `TEST_RUNNER_BAB_SHOTS=<folder>` saves PNGs (trick-touch-*.png).
final class TrickReviewTouchUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.tableInput)
        try XCTSkipIf(Fixture.isMac, "iOS only: the Mac's is a hover popover")
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiTrickReview", "YES"] + extra)
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        XCTAssertTrue(any(app, "history.pile.team").waitForExistence(timeout: 5))
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let png = app.screenshot()
        let a = XCTAttachment(screenshot: png)
        a.name = "trick-touch-\(name)"
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["BAB_SHOTS"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? png.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("trick-touch-\(name).png"))
        }
    }

    /// A screen point (the window's coordinates).
    private func at(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func title(_ app: XCUIApplication, _ words: String, file: StaticString = #filePath, line: UInt = #line) {
        let t = any(app, "trickReview.title")
        XCTAssertTrue(t.waitForExistence(timeout: 3), "the review is up", file: file, line: line)
        XCTAssertTrue(t.wait(for: \.label, toEqual: words, timeout: 3), "\(t.label), not \(words)", file: file, line: line)
    }

    private func closed(_ app: XCUIApplication, _ why: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(any(app, "trickReview.title").waitForNonExistence(timeout: 3), why, file: file, line: line)
    }

    private func waitValue(_ e: XCUIElement, _ text: String, timeout: TimeInterval = 6) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if e.value as? String == text { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    func testTapSlideArrowsAndClosing() {
        let app = launch()
        let pile = any(app, "history.pile.team").frame
        shot(app, "0-closed")

        // a tap anywhere on the pile: my team's latest, hal's
        at(app, pile.midX + 40, pile.midY).tap()
        title(app, "Trick 3, won by hal")
        XCTAssertEqual((0..<4).map { any(app, "trickReview.card.\($0)").label },
                       ["jon: 2 of Diamonds, led", "ivy: 4 of Diamonds", "kim: 10 of Diamonds", "hal: Jack of Diamonds, won the trick"])
        XCTAssertFalse(app.buttons["trickReview.next"].isEnabled, "the latest")
        let card = any(app, "trickReview").frame
        XCTAssertTrue(app.windows.firstMatch.frame.contains(card), "\(card) on screen")
        XCTAssertFalse(card.intersects(pile), "clear of the pile")
        shot(app, "1-latest")

        // the arrow: my own, jon's trick skipped
        app.buttons["trickReview.previous"].tap()
        title(app, "Trick 1, won by ivy")
        XCTAssertFalse(app.buttons["trickReview.previous"].isEnabled, "the first")
        shot(app, "2-earlier")
        app.buttons["trickReview.next"].tap()
        title(app, "Trick 3, won by hal")

        // a touch on the felt closes it, a second tap on the pile too
        let felt = CGPoint(x: card.midX, y: card.minY - 40)
        at(app, felt.x, felt.y).tap()
        closed(app, "a tap on the felt")
        at(app, pile.midX, pile.midY).tap()
        title(app, "Trick 3, won by hal")
        at(app, pile.midX, pile.midY).tap()
        closed(app, "a second tap on the pile")

        // a finger down past the last trick, slid back to the first
        at(app, pile.maxX + 30, pile.midY).press(forDuration: 0.1, thenDragTo: at(app, pile.minX + 2, pile.midY),
                                                 withVelocity: 80, thenHoldForDuration: 0.2)
        title(app, "Trick 1, won by ivy")
        shot(app, "3-slid")
    }

    func testMyHandPlaysUnderItAndANewTrickClosesIt() throws {
        let app = launch()
        let pile = any(app, "history.pile.team").frame
        at(app, pile.midX, pile.midY).tap()
        title(app, "Trick 3, won by hal")
        // the lift, which closes it, then the play: both taps did their job
        let mine = app.descendants(matching: .any).matching(Fixture.predicate("label BEGINSWITH '10 of Clubs'")).firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 3))
        let spot = at(app, mine.frame.minX + 10, mine.frame.midY)
        spot.tap()
        closed(app, "a tap on my hand")
        at(app, pile.midX, pile.midY).tap()
        title(app, "Trick 3, won by hal")
        spot.tap()
        // kim's card and the trick to me: the pile grows, its latest is the new one
        let grown = any(app, "history.pile.team")
        XCTAssertTrue(waitValue(grown, "3"), "\(String(describing: grown.value))")
        closed(app, "a new trick")
        at(app, pile.midX, pile.midY).tap()
        title(app, "Trick 4, won by ivy")
        shot(app, "4-after-play")
    }

    func testASpectatorLooksAtEveryPile() {
        let app = launch(["-uiAsSpectator", "YES"])
        XCTAssertEqual(any(app, "history.pile.opp").label, "Tricks won by kim and jon")
        let opp = any(app, "history.pile.opp").frame
        at(app, opp.midX, opp.midY).tap()
        title(app, "Trick 2, won by jon")
        shot(app, "5-spectator")
        app.buttons["trickReview.next"].tap()
        title(app, "Trick 3, won by hal")
    }
}
