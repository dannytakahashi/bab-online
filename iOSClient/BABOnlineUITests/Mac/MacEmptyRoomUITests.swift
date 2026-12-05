#if os(macOS)
import XCTest

/// The Mac's empty main room (owner 2026-12-04, on the big empty window: "I think we could
/// probably increase the size of the suits and message here a lot?"): a ContentUnavailableView
/// centred in the list's area under the toolbar (`LobbyListView.macEmptyState`), not iOS's small
/// suits and caption 60 pt from the top. Its title and line are one VoiceOver element
/// (`mainRoom.emptyTitle`, "No Games, Create a game or tournament to get started."); its
/// "New Game…" opens the toolbar's New Game choices and waits for the session as the toolbar's
/// does. At the default window (1180 x 820) and the smallest (960 x 640). Screenshots kept.
final class MacEmptyRoomUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func launch(size: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // -uiWindowSize here, not Fixture.launch's 1180 x 820 after it
        app.launchArguments = ["-uiFixture", "main-room-empty"] + extra
            + ["-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", size]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["screen.mainRoom"].waitForExistence(timeout: 15), "the main room")
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shoot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The empty view fills the list's area (under the toolbar, most of the window's height) and
    /// its image, title and New Game sit in that area's middle, across and down.
    @discardableResult
    private func assertCentred(_ app: XCUIApplication, _ tag: String) -> (title: XCUIElement, newGame: XCUIElement) {
        let area = element(app, "mainRoom.empty")
        let title = element(app, "mainRoom.emptyTitle")
        let newGame = element(app, "mainRoom.emptyNewGame")
        XCTAssertTrue(area.waitForExistence(timeout: 5), "\(tag): the empty view")
        XCTAssertTrue(title.exists, "\(tag): its title")
        XCTAssertTrue(newGame.exists, "\(tag): its New Game")
        XCTAssertEqual(title.label, "No Games, Create a game or tournament to get started.",
                       "\(tag): the title and the line read as one")
        XCTAssertFalse(app.staticTexts.matching(Fixture.predicate("label == %@", "No games available")).firstMatch.exists,
                       "\(tag): not iOS's caption")

        let window = Fixture.mainWindow(app).frame
        let toolbar = Fixture.mainWindow(app).toolbars.firstMatch
        let a = area.frame, t = title.frame, n = newGame.frame
        print("[empty-room] \(tag): window \(window) toolbar \(toolbar.exists ? toolbar.frame : .zero) area \(a) title \(t) newGame \(n)")
        if toolbar.exists { XCTAssertGreaterThanOrEqual(a.minY, toolbar.frame.maxY - 2, "\(tag): under the toolbar") }
        XCTAssertGreaterThan(a.height, window.height * 0.7, "\(tag): the view fills the list's height (\(a) in \(window))")
        XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(a), "\(tag): inside the window")
        // the content (title down to New Game; the suits sit just above the title) in the middle
        let content = t.union(n)
        XCTAssertEqual(content.midY, a.midY, accuracy: a.height * 0.12,
                       "\(tag): centred down the list's area, not stuck at the top (\(content) in \(a))")
        XCTAssertGreaterThan(t.minY - a.minY, a.height * 0.25, "\(tag): well clear of the top")
        XCTAssertEqual(t.midX, a.midX, accuracy: 4, "\(tag): the title centred across")
        XCTAssertEqual(n.midX, a.midX, accuracy: 4, "\(tag): New Game centred across")
        XCTAssertGreaterThan(t.height, 26, "\(tag): a title, not a caption (\(t))")
        return (title, newGame)
    }

    func testTheEmptyRoomIsCentredAtTheDefaultSizeAndNewGameOpensItsChoices() {
        let app = launch(size: "1180x820")
        let (_, newGame) = assertCentred(app, "1180x820")
        shoot(app, "mac-empty-room-1180x820")
        XCTAssertTrue(newGame.isEnabled, "signed in: New Game enabled")
        newGame.click()
        for mode in ["classic", "gyb", "tournament"] {
            XCTAssertTrue(Fixture.newGameChoice(app, mode).waitForExistence(timeout: 3), "New Game's \(mode) choice")
        }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(Fixture.newGameChoice(app, "classic").waitForNonExistence(timeout: 3), "Escape closes the menu")
        XCTAssertTrue(element(app, "mainRoom.empty").exists, "nothing sent, still empty")
        app.terminate()
    }

    func testTheEmptyRoomIsCentredInTheSmallestWindow() {
        let app = launch(size: "960x640")
        let window = Fixture.mainWindow(app).frame
        XCTAssertEqual(window.width, 960, accuracy: 2, "the smallest window (MacWindow.minSize)")
        assertCentred(app, "960x640")
        shoot(app, "mac-empty-room-960x640")
        app.terminate()
    }

    /// Signing in (`-uiSessionPending`): the empty view as ever, its New Game disabled, as the
    /// toolbar's (the session gate, SocketService.canSendMainRoomActions).
    func testNewGameWaitsForTheSession() {
        let app = launch(size: "1180x820", extra: ["-uiSessionPending", "YES"])
        let (_, newGame) = assertCentred(app, "session pending")
        XCTAssertFalse(newGame.isEnabled, "New Game waits for the session")
        XCTAssertFalse(Fixture.newGameButton(app).isEnabled, "as the toolbar's")
        shoot(app, "mac-empty-room-session-pending")
        app.terminate()
    }
}
#endif
