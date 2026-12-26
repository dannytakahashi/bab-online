import XCTest

/// The iPad in landscape has the open Duo's layout (Views/Components/SideColumn+iOS.swift): the
/// screen's controls in a column at the right, the game log docked beside the table. Each control
/// does its job there, and turning the iPad moves everything back to the header and the corner
/// buttons with the state kept. `TEST_RUNNER_BAB_SHOTS=<folder>` saves PNGs (side-column-*.png).
final class SideColumnUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.device)
        continueAfterFailure = false
        guard Fixture.isPad else { throw XCTSkip("iPad only") }
        Fixture.setOrientation(.landscapeLeft)
    }

    override func tearDown() {
        Fixture.setOrientation(.portrait)
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let png = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: png)
        a.name = "side-column-\(name)"
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["BAB_SHOTS"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? png.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("side-column-\(name).png"))
        }
    }

    private func launch(_ fixture: String, _ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch(fixture, extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20))
        XCTAssertTrue(any(app, "sideColumn").waitForExistence(timeout: 5), "the column")
        return app
    }

    /// In the column: its centre in the window's last 84 pt, at least a touch target.
    private func assertInColumn(_ app: XCUIApplication, _ e: XCUIElement, _ what: String, hittable: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: 5), what, file: file, line: line)
        let w = app.windows.firstMatch.frame, f = e.frame
        XCTAssertGreaterThan(f.midX, w.maxX - 84, "\(what) \(f) in \(w)", file: file, line: line)
        XCTAssertTrue(w.contains(f), "\(what) \(f) on screen", file: file, line: line)
        XCTAssertGreaterThanOrEqual(min(f.width, f.height), 44, "\(what) \(f)", file: file, line: line)
        if hittable { XCTAssertTrue(e.isHittable, "\(what) hittable", file: file, line: line) }
    }

    func testTheMainRoom() {
        let app = launch("main-room")
        let newGame = Fixture.newGameButton(app)
        assertInColumn(app, newGame, "New Game")
        let trophy = app.buttons["Leaderboard"].firstMatch, settings = app.buttons["Account settings"].firstMatch
        assertInColumn(app, trophy, "Leaderboard")
        assertInColumn(app, settings, "Settings")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'New Game'")).count, 1, "one New Game")
        shot(app, "main-room")
        newGame.tap()
        XCTAssertTrue(Fixture.newGameChoice(app, "tournament").waitForExistence(timeout: 3), "its menu")
        shot(app, "new-game")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8)).tap()
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        shot(app, "settings-sheet")
        app.terminate()
    }

    func testTheLobbies() {
        var app = launch("game-lobby")
        assertInColumn(app, app.buttons["Leave"].firstMatch, "the game lobby's Leave")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Leave'")).count, 1)
        shot(app, "game-lobby")
        app.terminate()
        app = launch("tournament-lobby")
        let leave = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Leave'")).firstMatch
        assertInColumn(app, leave, "the tournament's Leave")
        leave.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3), "it asks first")
        shot(app, "tournament-leave")
        app.terminate()
    }

    func testTheTable() {
        let app = launch("trick-mid-lead3", ["-uiVoice", "YES"])
        let state = Fixture.settledState(app)
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        for (id, what) in [("leave", "Exit"), ("voice.bar", "the mic"), ("log", "the log"), ("assist.ask", "the lightbulb"), ("tutorial.chip", "the tutorial")] {
            assertInColumn(app, any(app, id), what)
        }
        let docked = any(app, "gameLog.docked")
        XCTAssertTrue(docked.exists, "the log is docked")
        XCTAssertEqual(docked.frame.width, 320, accuracy: 1)
        // its title is in the middle of the band over it, from the window's top to the score bar's
        // bottom (the log's first row starts under both), with no blank block above it
        let title = docked.staticTexts["Game Log"].firstMatch
        XCTAssertTrue(title.exists)
        XCTAssertLessThan(title.frame.midY, 60, "the title sits high in the band")
        shot(app, "table")

        // the log's button closes and opens the panel; the table is laid out again, same state
        app.buttons["log"].tap()
        XCTAssertTrue(docked.waitForNonExistence(timeout: 3))
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        XCTAssertEqual(Fixture.settledState(app), state)
        shot(app, "table-log-closed")
        app.buttons["log"].tap()
        XCTAssertTrue(docked.waitForExistence(timeout: 3))

        // Exit asks
        app.buttons["leave"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        shot(app, "table-exit")
        app.terminate()
    }

    func testTurningTheIPadKeepsTheHandAndMovesTheControls() {
        let app = launch("trick-mid-lead3")
        let state = Fixture.settledState(app)
        for turn in 0..<2 {
            Fixture.setOrientation(.portrait)
            XCTAssertTrue(any(app, "sideColumn").waitForNonExistence(timeout: 5), "portrait \(turn): no column")
            XCTAssertFalse(any(app, "gameLog.docked").exists, "portrait \(turn): the log is the drawer")
            let w = app.windows.firstMatch.frame
            XCTAssertLessThan(app.buttons["leave"].frame.maxX, w.midX, "portrait \(turn): Exit in its corner")
            XCTAssertEqual(Fixture.settledState(app), state)
            XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
            Fixture.setOrientation(.landscapeLeft)
            XCTAssertTrue(any(app, "sideColumn").waitForExistence(timeout: 5), "landscape \(turn)")
            XCTAssertTrue(any(app, "gameLog.docked").waitForExistence(timeout: 5), "landscape \(turn): docked")
            XCTAssertEqual(Fixture.settledState(app), state)
            XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        }
        app.terminate()
    }

    func testTheResultsTheDrawAndTheBid() {
        for f in ["bidding-mid", "draw-in-progress", "game-end"] {
            let app = Fixture.launch(f)
            XCTAssertTrue(Fixture.readyElement(app, f).waitForExistence(timeout: 20), f)
            sleep(2)
            shot(app, f)
            if f == "game-end" {
                // no controls, no column: the results are centred in the window
                XCTAssertFalse(any(app, "sideColumn").exists)
                XCTAssertEqual(any(app, "gameEnd").frame.midX, app.windows.firstMatch.frame.midX, accuracy: 2)
            } else {
                assertInColumn(app, any(app, "leave"), f, hittable: f != "draw-in-progress")
            }
            app.terminate()
        }
    }
}
