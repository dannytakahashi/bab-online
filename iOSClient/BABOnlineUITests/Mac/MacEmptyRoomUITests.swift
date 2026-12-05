#if os(macOS)
import XCTest

/// The Mac's empty main room (owner 2026-12-04, on the big empty window: "I think we could
/// probably increase the size of the suits and message here a lot?"): a ContentUnavailableView
/// centred in the list's area under the toolbar (`LobbyListView.macEmptyState`), not iOS's small
/// suits and caption 60 pt from the top. Its title and line are one VoiceOver element
/// (`mainRoom.emptyTitle`, "No Games, Create a game or tournament to get started."); its
/// "New Game…" opens the toolbar's New Game choices and waits for the session as the toolbar's
/// does. At the default window (1180 x 820) and the smallest (960 x 640), with the chat open
/// and closed. Screenshots kept.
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

    /// The empty view's content (the suits and the title, `mainRoom.emptyTitle`, down to New
    /// Game) sits in the middle of the list's area: under the window's toolbar, and across from
    /// the window's leading edge to the chat inspector (its field's leading edge, a margin
    /// inside it) or, with the chat closed, the window's trailing edge. (The empty view's own
    /// accessibility frame is its content's, not the area's, so the area is the window's.)
    @discardableResult
    private func assertCentred(_ app: XCUIApplication, _ tag: String, chatOpen: Bool = true) -> (title: XCUIElement, newGame: XCUIElement) {
        let title = element(app, "mainRoom.emptyTitle")
        let newGame = element(app, "mainRoom.emptyNewGame")
        XCTAssertTrue(element(app, "mainRoom.empty").waitForExistence(timeout: 5), "\(tag): the empty view")
        XCTAssertTrue(title.exists, "\(tag): its title")
        XCTAssertTrue(newGame.exists, "\(tag): its New Game")
        XCTAssertEqual(title.label, "No Games, Create a game or tournament to get started.",
                       "\(tag): the title and the line read as one")
        XCTAssertFalse(app.staticTexts.matching(Fixture.predicate("label == %@", "No games available")).firstMatch.exists,
                       "\(tag): not iOS's caption")

        let window = Fixture.mainWindow(app).frame
        let toolbar = Fixture.mainWindow(app).toolbars.firstMatch
        XCTAssertTrue(toolbar.exists, "\(tag): the window's toolbar")
        let chat = app.textFields["mainRoomChatField"]
        XCTAssertEqual(chat.exists, chatOpen, "\(tag): the chat inspector \(chatOpen ? "open" : "closed")")
        let top = toolbar.frame.maxY, bottom = window.maxY
        let leading = window.minX, trailing = chatOpen ? chat.frame.minX : window.maxX
        let t = title.frame, n = newGame.frame
        let content = t.union(n)
        print("[empty-room] \(tag): window \(window) toolbar \(toolbar.frame) chat \(chatOpen ? chat.frame : .zero) title \(t) newGame \(n)")
        XCTAssertGreaterThan(t.height, 80, "\(tag): the suits and a title, not a caption row (\(t))")
        XCTAssertGreaterThan(t.minY, top, "\(tag): under the toolbar")
        XCTAssertLessThan(content.maxX, trailing, "\(tag): clear of the chat")
        XCTAssertEqual(content.midY, (top + bottom) / 2, accuracy: 12,
                       "\(tag): centred down the list's area, not stuck at the top (\(content), \(top)...\(bottom))")
        // the chat field sits a margin inside the inspector: the list's middle is a little left
        // of the halfway point to the field
        XCTAssertEqual(t.midX, (leading + trailing) / 2, accuracy: chatOpen ? 16 : 4,
                       "\(tag): the title centred across the list (\(t.midX), \(leading)...\(trailing))")
        XCTAssertEqual(n.midX, t.midX, accuracy: 2, "\(tag): New Game under the title")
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

    /// The room arriving through the screen change (owner 2026-12-05: "the suits ... seem to
    /// zoom into the center from the top left"): `-uiRoomAfter` shows the sign-in, then the room
    /// as a plain assignment under ContentView's 0.3 s screen animation, as a sign-in, a restore
    /// or leaving a game does. From the first frame XCUITest reads, the suits and title are
    /// where they end: never smaller, never nearer the window's top-left corner.
    func testTheSuitsAppearInPlaceThroughTheScreenChange() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiFixture", "main-room-empty", "-uiRoomAfter", "3",
                               "-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", "1180x820"]
        app.launch()
        let title = element(app, "mainRoom.emptyTitle")
        XCTAssertTrue(element(app, "screen.signIn").waitForExistence(timeout: 15), "the sign-in first")
        XCTAssertFalse(title.exists, "the room came before the test could watch it")
        var samples: [(t: TimeInterval, frame: CGRect)] = []
        let t0 = Date()
        var firstSeen: Date?
        while Date().timeIntervalSince(t0) < 12 {
            if title.exists {
                let f = title.frame
                if firstSeen == nil { firstSeen = Date() }
                samples.append((Date().timeIntervalSince(t0), f))
                if let s = firstSeen, Date().timeIntervalSince(s) > 1.5 { break }
            }
        }
        XCTAssertNotNil(firstSeen, "the room never came")
        guard let last = samples.last?.frame else { return }
        let text = samples.map { String(format: "%.2fs %.0f,%.0f %.0fx%.0f", $0.t, $0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height) }
            .joined(separator: "; ")
        let a = XCTAttachment(string: text)
        a.name = "suits-frames"
        a.lifetime = .keepAlways
        add(a)
        print("[empty-room] suits through the screen change: \(text)")
        for s in samples where !s.frame.isEmpty {
            XCTAssertEqual(s.frame.minX, last.minX, accuracy: 1, "at \(s.t) s the suits were at \(s.frame), they end at \(last)")
            XCTAssertEqual(s.frame.minY, last.minY, accuracy: 1, "at \(s.t) s the suits were at \(s.frame), they end at \(last)")
            XCTAssertEqual(s.frame.width, last.width, accuracy: 1, "at \(s.t) s the suits were \(s.frame.size), they end \(last.size)")
        }
        assertCentred(app, "after the screen change")
        app.terminate()
    }

    /// The chat closed (`macMainRoomInspectorClosed`, the View > Hide Chat state): centred
    /// across the whole window.
    func testTheEmptyRoomIsCentredAcrossTheWindowWithTheChatClosed() {
        let app = launch(size: "1180x820", extra: ["-macMainRoomInspectorClosed", "YES"])
        assertCentred(app, "chat closed", chatOpen: false)
        shoot(app, "mac-empty-room-chat-closed")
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
