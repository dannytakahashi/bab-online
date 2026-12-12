import XCTest

/// "Take back control" under my seat while a bot plays it (Views/Game/TakeBackPill.swift): where
/// it sits (probe "table.takeBack": clear of my hand, my seat's row, the bid band, the other seats
/// and their fans, inside the safe area), what a tap sends (/active, in "fixture.sent") and how
/// the button waits and recovers (`-uiTakeBack answer|refuse|held`, UIFixture+TakeBack.swift).
final class TakeBackUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.table)
        continueAfterFailure = false
    }

    private func button(_ app: XCUIApplication) -> XCUIElement { app.buttons["takeBack"] }

    private func press(_ e: XCUIElement) {
        #if os(macOS)
        e.click()
        #else
        e.tap()
        #endif
    }

    private func keepScreenshot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        a.name = "\(Fixture.poseName(Fixture.probe(app, "ui.pose")))-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func waitFor(_ app: XCUIApplication, probe id: String, timeout: TimeInterval = 8, _ ok: (String) -> Bool) -> String {
        let deadline = Date().addingTimeInterval(timeout)
        var last = Fixture.probe(app, id)
        while !ok(last) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            last = Fixture.probe(app, id)
        }
        return last
    }

    /// At the seat (/lazy, AFK) and back watching it (the watch view): the line and the button,
    /// right under my hand and clear of everything on the table; no "type /active" anywhere.
    func testTheButtonSitsUnderMyHandClearOfTheTable() {
        for fixture in ["lazy-at-seat", "lazy-watcher"] {
            let app = Fixture.launch(fixture)
            XCTAssertTrue(button(app).waitForExistence(timeout: 20), fixture)
            _ = Fixture.settledState(app)
            XCTAssertEqual(button(app).label, "Take back control")
            XCTAssertTrue(button(app).isEnabled)
            XCTAssertTrue(app.staticTexts["A bot is playing for you."].exists, "the line beside it")
            let typed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "type /active"))
            XCTAssertEqual(typed.count, 0, "nobody is told to type /active")
            let probe = waitFor(app, probe: "table.takeBack") { $0.contains("clear=") }
            XCTAssertTrue(probe.hasPrefix("button=1 waiting=0"), probe)
            XCTAssertTrue(probe.hasSuffix("clear=ok"), "\(fixture): \(probe)")
            // the table laid itself out round the pill (TableChrome.bottomBar) and still passes its own check
            XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok", fixture)
            keepScreenshot(app, fixture)
            app.terminate()
        }
    }

    /// A bot takes my seat mid-game (the AFK takeover's playerLazyMode): on my bid turn the bid
    /// sheet goes and the button comes, and on Get Your Bid's three-seat table too.
    func testTheTakeoverBringsItOnTheClassicAndThreeSeatTables() {
        for fixture in ["bidding-mid", "gyb-playing"] {
            let app = Fixture.launch(fixture, extra: ["-uiTakeBackLazy", "YES"])
            XCTAssertTrue(button(app).waitForExistence(timeout: 20), fixture)
            _ = Fixture.settledState(app)
            let probe = waitFor(app, probe: "table.takeBack") { $0.hasSuffix("clear=ok") }
            XCTAssertTrue(probe.hasPrefix("button=1 waiting=0"), "\(fixture): \(probe)")
            XCTAssertTrue(probe.hasSuffix("clear=ok"), "\(fixture): \(probe)")
            XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok", fixture)
            keepScreenshot(app, "\(fixture)-taken-over")
            app.terminate()
        }
    }

    /// The other orientation (the iPad, the open Duo; a portrait-only phone or the closed Duo skips):
    /// the pill still sits under my hand, clear of the table.
    func testItFitsTheOtherOrientation() throws {
        #if os(iOS)
        Fixture.setOrientation(.portrait)
        let app = Fixture.launch("lazy-at-seat")
        XCTAssertTrue(button(app).waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        let before = Fixture.probe(app, "ui.pose")
        Fixture.setOrientation(.landscapeLeft)
        sleep(2)
        defer { Fixture.setOrientation(.portrait) }
        guard Fixture.windowSize(Fixture.probe(app, "ui.pose")) != Fixture.windowSize(before) else {
            app.terminate()
            throw XCTSkip("the window did not rotate (\(before)): run on the iPad or the open Duo")
        }
        _ = Fixture.settledState(app)
        let probe = waitFor(app, probe: "table.takeBack") { $0.hasSuffix("clear=ok") }
        XCTAssertTrue(probe.hasPrefix("button=1 waiting=0"), probe)
        XCTAssertTrue(probe.hasSuffix("clear=ok"), probe)
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        keepScreenshot(app, "lazy-at-seat-rotated")
        app.terminate()
        #else
        throw XCTSkip("the Mac window does not rotate")
        #endif
    }

    /// A tap sends exactly /active; when the seat comes back (playerActiveMode) the pill goes.
    func testATapSendsActiveAndTheSeatComesBack() {
        let app = Fixture.launch("lazy-at-seat", extra: ["-uiTakeBack", "answer"])
        XCTAssertTrue(button(app).waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        press(button(app))
        let sent = waitFor(app, probe: "fixture.sent") { $0.contains("/active") }
        XCTAssertEqual(sent, "/active", "the chat's /active and nothing else")
        XCTAssertTrue(button(app).waitForNonExistence(timeout: 5), "my seat is mine again: the pill goes")
        XCTAssertFalse(app.staticTexts["A bot is playing for you."].exists)
        keepScreenshot(app, "taken-back")
        app.terminate()
    }

    /// No answer: the button waits (disabled, a spinner) and is tappable again after a few seconds.
    func testWithNoAnswerItWaitsThenRecovers() {
        let app = Fixture.launch("lazy-at-seat")
        XCTAssertTrue(button(app).waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        press(button(app))
        let waiting = waitFor(app, probe: "table.takeBack", timeout: 2) { $0.contains("waiting=1") }
        XCTAssertTrue(waiting.contains("waiting=1"), waiting)
        XCTAssertFalse(button(app).isEnabled, "one tap, one /active")
        keepScreenshot(app, "waiting")
        let back = waitFor(app, probe: "table.takeBack", timeout: 8) { $0.contains("waiting=0") }
        XCTAssertTrue(back.contains("waiting=0"), back)
        XCTAssertTrue(button(app).isEnabled, "it may be tapped again")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "/active")
        app.terminate()
    }

    /// The server refused it: the button is tappable again at once (the toast says why).
    func testARefusalReenablesAtOnce() {
        let app = Fixture.launch("lazy-at-seat", extra: ["-uiTakeBack", "refuse"])
        XCTAssertTrue(button(app).waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        let tapped = Date()
        press(button(app))
        let back = waitFor(app, probe: "table.takeBack", timeout: 4) { $0.contains("waiting=0") && Date().timeIntervalSince(tapped) > 0.5 }
        XCTAssertTrue(back.contains("waiting=0"), back)
        XCTAssertLessThan(Date().timeIntervalSince(tapped), 4.5, "well before the wait runs out")
        XCTAssertTrue(button(app).isEnabled)
        app.terminate()
    }

    /// A paused table holds the /active to its resume: the button keeps waiting past the lapse
    /// (a second tap would be held too, then refused "Not in lazy mode."), and says so.
    func testAPausedTablesHoldKeepsWaitingPastTheLapse() {
        let app = Fixture.launch("lazy-at-seat", extra: ["-uiTakeBack", "held"])
        XCTAssertTrue(button(app).waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        press(button(app))
        let held = waitFor(app, probe: "table.takeBack", timeout: 4) { $0.contains("held=1") }
        XCTAssertTrue(held.contains("waiting=1 held=1"), held)
        XCTAssertEqual(button(app).value as? String, "Waits for the game to resume")
        Thread.sleep(forTimeInterval: 7)  // past TakeBackRules.wait (5 s)
        let still = Fixture.probe(app, "table.takeBack")
        XCTAssertTrue(still.contains("waiting=1 held=1"), still)
        XCTAssertFalse(button(app).isEnabled, "held to the resume: no second /active")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "/active")
        keepScreenshot(app, "held")
        app.terminate()
    }
}
