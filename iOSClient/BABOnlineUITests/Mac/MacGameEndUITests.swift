#if os(macOS)
import XCTest

/// The Mac window kept whole when a game ends (the Mac native-design audit's item 1, 2026-12-04:
/// "show the results over the table area only, the way the draw already does. Keep the chat, the
/// mic and the toolbar. Make Return to Lobby a standard default button so Return triggers it."):
/// at the `game-end` / `game-end-spectator` fixtures the results card sits in the table pane, the
/// inspector (the game's one stream) stays beside it with its log, read-only: the log ends with
/// "Game over" and the chat field is gone, "The game has ended. Chat is closed." in its place (the
/// server retires a game at its gameEnd, so nothing typed there would reach anyone), the toolbar
/// keeps Exit and the log toggle, and Return, from nowhere and after a click on the note, is
/// Return to Lobby: the lobby play again returned me to
/// (`-uiLobbyReturn YES`, lobbyReturnSeen sent once), else the main room. The way out is one name
/// by mouse, keyboard and the menu bar (the audit's review, 2026-12-04): the toolbar's Exit, Game >
/// "Return to Lobby" (Exit Game…'s place, Cmd-Delete) and the card's button all run it.
/// macOS only (the whole file): iOS's results are PlayAgainUITests' and GameEndStatsUITests'.
final class MacGameEndUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The fixture's results up, the inspector open (the table's `macInspectorClosed` survives
    /// fixture launches: the toolbar toggle opens it if a run closed it).
    private func launch(_ fixture: String, _ extra: [String] = []) -> (XCUIApplication, XCUIElement) {
        let app = Fixture.launch(fixture, extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), "\(fixture): the results")
        let toggle = app.buttons["log"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the toolbar's log toggle stays at the results")
        XCTAssertTrue(Fixture.inWindowToolbar(app, toggle), "in the window's toolbar")
        let inspector = any(app, "inspector")
        if !inspector.waitForExistence(timeout: 3) { toggle.tap() }
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "the inspector shows at the results")
        return (app, inspector)
    }

    /// The window keeps its chrome round the results: the card left of the inspector, the
    /// inspector's log read-only (no field, the note, "Game over" at its end), Exit in the toolbar (the results' way out), the log
    /// toggle working.
    private func assertWindowKept(_ app: XCUIApplication, _ inspector: XCUIElement) {
        let card = any(app, "gameEnd")
        XCTAssertTrue(card.exists, "the results")
        XCTAssertLessThanOrEqual(card.frame.maxX, inspector.frame.minX + 1, "the results stay in the table pane")
        XCTAssertTrue(app.buttons["Return to Lobby"].isHittable)
        // the log is still readable beside the results
        XCTAssertTrue(inspector.staticTexts.matching(Fixture.predicate("label CONTAINS %@", "Game Log")).firstMatch.exists,
                      "the log's header")
        XCTAssertGreaterThan(inspector.staticTexts.count, 2, "the game's rows under the header")
        XCTAssertEqual(inspector.textFields.count, 0, "no chat field: nothing typed there would reach anyone")
        XCTAssertFalse(inspector.buttons["Send"].exists, "no Send either")
        let note = inspector.staticTexts["gameLog.chatClosed"]
        XCTAssertTrue(note.exists, "the note in the field's place")
        XCTAssertEqual(Self.words(note), "The game has ended. Chat is closed.")
        let gameOver = inspector.staticTexts["gameLog.gameOver"]
        XCTAssertTrue(gameOver.exists && gameOver.isHittable, "the log ends with Game over, scrolled into view")
        XCTAssertEqual(Self.words(gameOver), "Game over")
        XCTAssertLessThan(gameOver.frame.maxY, note.frame.minY + 1, "the log's last line sits above the note")
        // the card says the game is over in its own title (the table's toolbar shows no title or
        // subtitle since 2026-12-05: "Game over" is the window's subtitle only, never in the toolbar)
        let cardTitle = any(app, "gameEnd.title")
        XCTAssertTrue(cardTitle.exists && cardTitle.isHittable, "the results' own title")
        XCTAssertFalse(Self.words(cardTitle).isEmpty, "the results' title has words")
        let subtitleInToolbar = Fixture.mainWindow(app).staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", "Game over", "Game over"))
            .allElementsBoundByIndex.filter { Fixture.inWindowToolbar(app, $0) }
        XCTAssertTrue(subtitleInToolbar.isEmpty, "no subtitle in the table's toolbar")
        XCTAssertFalse(Fixture.mainWindow(app).title.isEmpty, "the window keeps its title")
        // Exit stays in the toolbar as the results' way out; Ask a bot and the tutorial's switch are gone
        let exit = app.buttons["leave"]
        XCTAssertTrue(exit.exists && Fixture.inWindowToolbar(app, exit), "Exit stays in the toolbar")
        XCTAssertTrue(exit.isEnabled, "Exit is the results' Return to Lobby")
        XCTAssertFalse(any(app, "assist.ask").exists)
        XCTAssertFalse(any(app, "tutorial.chip").exists)
        // the log toggle hides and shows the inspector under the results, as at the table
        let toggle = app.buttons["log"]
        toggle.tap()
        XCTAssertTrue(inspector.waitForNonExistence(timeout: 5), "the toggle hides it")
        XCTAssertTrue(any(app, "gameEnd").exists, "the results stay")
        app.typeKey("i", modifierFlags: [.command, .option])
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "View > Show Chat (Opt-Cmd-I) shows it again under the results")
    }

    func testTheWindowStaysAndReturnEntersTheLobby() {
        let (app, inspector) = launch("game-end", ["-uiLobbyReturn", "YES"])
        assertWindowKept(app, inspector)
        Thread.sleep(forTimeInterval: 1.5)  // lobbyReturn came at 0.5 s: the results stay
        XCTAssertTrue(any(app, "gameEnd").exists, "lobbyReturn changes no screen")
        keep(app, "mac-game-end-window-kept")

        // a click on the note takes no keys: Return is still the results' default button
        inspector.staticTexts["gameLog.chatClosed"].click()
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(any(app, "screen.gameLobby").waitForExistence(timeout: 5), "Return entered the lobby")
        XCTAssertFalse(any(app, "screen.mainRoom").exists)
        XCTAssertEqual(Fixture.probe(app, "fixture.sent").components(separatedBy: "|").filter { $0 == "lobbyReturnSeen" }.count, 1,
                       "Return told the server the results were left, once")
        keep(app, "mac-game-end-return-lobby")
        app.terminate()
    }

    /// Game > "Return to Lobby" in Exit Game…'s place, enabled; nothing else in the Game menu
    /// leaves. The menu is closed again with Escape.
    private func assertGameMenuOffersReturn(_ app: XCUIApplication) {
        let game = app.menuBars.menuBarItems["Game"]
        XCTAssertTrue(game.waitForExistence(timeout: 5), "the Game menu")
        game.click()
        let item = app.menuBars.menuItems["Return to Lobby"]
        XCTAssertTrue(item.waitForExistence(timeout: 3), "Game > Return to Lobby under the results")
        XCTAssertTrue(item.isEnabled)
        XCTAssertFalse(app.menuBars.menuItems["Exit Game\u{2026}"].exists, "one name for the way out")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testTheToolbarsExitAndTheGameMenuAreReturnToLobby() {
        let (app, _) = launch("game-end", ["-uiLobbyReturn", "YES"])
        Thread.sleep(forTimeInterval: 1.5)  // lobbyReturn came at 0.5 s: the results stay
        assertGameMenuOffersReturn(app)
        XCTAssertTrue(any(app, "gameEnd").exists, "opening the menu leaves nothing")
        let exit = app.buttons["leave"]
        XCTAssertTrue(exit.isEnabled)
        exit.click()
        XCTAssertTrue(any(app, "screen.gameLobby").waitForExistence(timeout: 5), "Exit entered the lobby, as Return to Lobby")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no \"Exit game?\" alert: the game is over")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent").components(separatedBy: "|").filter { $0 == "lobbyReturnSeen" }.count, 1,
                       "Exit told the server the results were left, once")
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("/leave"), "no Leave sent for a finished game")
        app.terminate()
    }

    func testASpectatorsGameMenuReturnGoesToTheMainRoom() {
        let (app, _) = launch("game-end-spectator")
        assertGameMenuOffersReturn(app)
        app.menuBars.menuBarItems["Game"].click()
        app.menuBars.menuItems["Return to Lobby"].click()
        XCTAssertTrue(any(app, "screen.mainRoom").waitForExistence(timeout: 5), "the menu's Return to Lobby: the main room")
        app.terminate()
    }

    func testASpectatorKeepsTheWindowAndReturnGoesToTheMainRoom() {
        let (app, inspector) = launch("game-end-spectator")
        XCTAssertEqual(any(app, "gameEnd.title").shownText, "Game Over")
        assertWindowKept(app, inspector)
        keep(app, "mac-game-end-spectator")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(any(app, "screen.mainRoom").waitForExistence(timeout: 5), "no lobby to return to: the main room")
        app.terminate()
    }

    /// A static text's words: on macOS a SwiftUI Text gives them to the accessibility tree as its
    /// value, with an empty label (VM runs gameend3 and gameend5, also with an explicit
    /// accessibilityLabel), so read the label where there is one, else the value.
    static func words(_ e: XCUIElement) -> String {
        e.label.isEmpty ? (e.value as? String ?? "") : e.label
    }
}
#endif
