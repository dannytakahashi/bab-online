import XCTest

/// A spectator's chat line stands out in the game log (owner 2026-12-07: "spectator chat is hard
/// to notice"): the seeded snapshot stores a player's and a spectator's chat lines
/// (`-uiSpectatorLog YES`), then two spectators and a seat chat live (`-uiChat`): each spectator
/// line is one "logSpectatorRow" element read "<name>, watching: <message>", the player's lines
/// are not, and two spectator lines in a row sit together, as wide as each other. iOS (the log
/// drawer, or docked) and the Mac (the inspector; the macOS UI plan, in the tart guest).
final class SpectatorLogRowsUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func openLog(_ app: XCUIApplication) {
        // the log is a drawer, except where it is docked open (open-Duo landscape, book pose, the Mac's inspector)
        if !app.textFields["Chat..."].waitForExistence(timeout: 2) { app.buttons["log"].tap() }
        XCTAssertTrue(app.textFields["Chat..."].waitForExistence(timeout: 5))
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        #if os(macOS)
        let shot = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        #else
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #endif
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testSpectatorLinesStandOutLiveAndFromTheSnapshot() {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiSpectatorLog", "YES",
                                                            "-uiChat", "2|gl all;lou|watching from the rail;hal|me too"])
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20))
        openLog(app)
        let rows = app.staticTexts.matching(identifier: "logSpectatorRow")
        // the live lines (1.5 s after launch)
        XCTAssertTrue(rows.matching(Fixture.predicate("label == %@", "hal, watching: me too")).firstMatch.waitForExistence(timeout: 10))
        // each line once, in the log's order (matched by label: an element's `label` read back
        // on the Mac is empty for these rows, though its query matches the label)
        let spoken = ["zoe, watching: stored from before the rejoin", "lou, watching: watching from the rail", "hal, watching: me too"]
        XCTAssertEqual(rows.count, spoken.count)
        let row = { (s: String) in rows.matching(Fixture.predicate("label == %@", s)) }
        for s in spoken { XCTAssertEqual(row(s).count, 1, s) }
        let tops = spoken.map { row($0).firstMatch.frame.minY }
        XCTAssertEqual(tops, tops.sorted(), "in the log's order: \(tops)")
        // the players' lines keep the plain chat row (a seat's live line, a stored one)
        XCTAssertEqual(rows.matching(Fixture.predicate("label CONTAINS %@", "gl all")).count, 0)
        XCTAssertEqual(rows.matching(Fixture.predicate("label CONTAINS %@", "nice lead")).count, 0)
        XCTAssertTrue(Fixture.words(app, "gl all").exists, "the seat's line is drawn as before")
        // two spectator lines in a row sit together, each the full row's width
        let lou = row(spoken[1]).firstMatch.frame, hal = row(spoken[2]).firstMatch.frame
        let note = "lou \(lou) hal \(hal)"
        XCTAssertEqual(lou.width, hal.width, accuracy: 1, "the full row's width: \(note)")
        XCTAssertGreaterThan(lou.width, 150, note)
        XCTAssertEqual(lou.minX, hal.minX, accuracy: 1, note)
        XCTAssertGreaterThanOrEqual(hal.minY, lou.maxY - 0.5, "no overlap: \(note)")
        XCTAssertLessThanOrEqual(hal.minY - lou.maxY, 6, "together: \(note)")
        keep(app, "spectator-log-rows")
        app.terminate()
    }
}
