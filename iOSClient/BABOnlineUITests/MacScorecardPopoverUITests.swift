import XCTest

/// The Mac's toolbar score and its scorecard popover (owner 2026-12-04: "when clicking it the
/// score card comes up, but I have to click esc to close it, it should also be closable by
/// clicking outside of it"): a click on the score opens the scorecard in a popover, and a click
/// on the felt, a second click on the score or Escape closes it (no close button). The Mac only (iOS keeps its sheet:
/// ScorecardUITests); in the macOS UI plan, in the tart guest.
final class MacScorecardPopoverUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        #if !os(macOS)
        throw XCTSkip("the Mac's toolbar score; iOS keeps its sheet (ScorecardUITests)")
        #endif
    }

    override func setUp() { continueAfterFailure = false }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    private func launch() -> XCUIApplication {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiScorecard", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20))
        return app
    }

    /// Opens the scorecard from the toolbar's score.
    private func open(_ app: XCUIApplication) -> XCUIElement {
        let entry = any(app, "scoreBar.scorecard")
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "the toolbar score's Scorecard entry")
        entry.tap()
        let card = any(app, "scorecard.sheet")
        XCTAssertTrue(card.waitForExistence(timeout: 5), "the scorecard")
        XCTAssertTrue(app.popovers.firstMatch.exists, "in a popover")
        XCTAssertEqual(app.sheets.count, 0, "never a sheet")
        // under the score, its arrow on it
        XCTAssertGreaterThan(card.frame.minY, entry.frame.minY, "\(card.frame) under \(entry.frame)")
        return card
    }

    private func waitGone(_ e: XCUIElement, _ what: String) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: e)
        wait(for: [gone], timeout: 5)
        XCTAssertFalse(e.exists, what)
    }

    func testTheScoreOpensAPopoverThatAClickOnTheFeltCloses() {
        let app = launch()
        XCTAssertTrue(any(app, "scoreBar.teamNames").exists, "the toolbar score's names")
        shot("toolbar-score")
        let card = open(app)
        shot("scorecard-popover")
        // a click on the felt's lower left corner, away from the hand, the seats and the trick
        let window = Fixture.mainWindow(app)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.9)).click()
        waitGone(card, "a click outside the popover closes the scorecard")
        shot("scorecard-closed-by-click")
        // and it opens again
        _ = open(app)
        app.terminate()
    }

    /// Escape closes it; there is no close button (a transient popover, as the system's own).
    func testEscapeClosesItAndThereIsNoCloseButton() {
        let app = launch()
        var card = open(app)
        XCTAssertFalse(any(app, "scorecard.close").exists, "no close button")
        app.typeKey(.escape, modifierFlags: [])
        waitGone(card, "Escape closes the scorecard")
        card = open(app)
        app.typeKey(.escape, modifierFlags: [])
        waitGone(card, "and again")
        app.terminate()
    }

    /// A second click on the score closes it (the click's mouse-down closes the transient
    /// popover; its mouse-up must not open it again), and a later click opens it again.
    func testASecondClickOnTheScoreClosesIt() {
        let app = launch()
        let card = open(app)
        let entry = any(app, "scoreBar.scorecard")
        entry.click()
        waitGone(card, "a click on the score while it is up closes the scorecard")
        sleep(1)
        XCTAssertFalse(any(app, "scorecard.sheet").exists, "and it stays closed")
        _ = open(app)
        app.terminate()
    }

    /// The control: a click inside the scorecard leaves it up.
    func testAClickInsideLeavesItUp() {
        let app = launch()
        let card = open(app)
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.12)).click()
        sleep(1)
        XCTAssertTrue(card.exists, "a click in the scorecard leaves it up")
        app.terminate()
    }
}
