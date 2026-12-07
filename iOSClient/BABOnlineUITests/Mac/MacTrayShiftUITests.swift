#if os(macOS)
import XCTest

/// The list beside a tray stays put while the tray slides in from the right (owner 2026-12-06:
/// "while the tray opens, the list of names is briefly pushed off to the left, then snaps back").
/// One helper samples the list (or a row of it) through each opening and fails if its leading
/// edge moves, if it ever reaches past where its trailing edge was, or if it grows back wider
/// once it narrowed: the tray takes its room from the list's trailing side and nothing else
/// moves. The Players window's `.inspector` inside a NavigationStack slid the whole list left at
/// its old width (x 539 -> 380) and snapped it back narrower at the end; this test fails there.
/// Every window with a tray: the Players window (a click and the toolbar's toggle), the Stats
/// window's Leaderboard, the Admin window's Players, the main room's chat, the game lobby's and the
/// tournament lobby's chat.
final class MacTrayShiftUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func any(_ scope: XCUIElement, _ id: String) -> XCUIElement {
        scope.descendants(matching: .any)[id].firstMatch
    }

    private func mainRoom(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        return app
    }

    /// Samples `element`'s frame for `seconds` after `open` (as often as the accessibility tree
    /// answers: every 30 to 150 ms in the VM, several frames of a 0.3 s slide) and fails on any
    /// sideways move of its leading edge, a trailing edge past its first one, or a width that
    /// grows again after shrinking.
    static func assertStaysPut(_ element: XCUIElement, _ what: String, seconds: TimeInterval = 1.2,
                               file: StaticString = #filePath, line: UInt = #line, open: () -> Void) {
        let before = element.frame
        XCTAssertFalse(before.isEmpty, "\(what): nothing to sample", file: file, line: line)
        open()
        var frames: [CGRect] = []
        let t0 = Date()
        while Date().timeIntervalSince(t0) < seconds { frames.append(element.frame) }
        let trace = ([before] + frames).map { "\(Int($0.minX))+\(Int($0.width))" }.joined(separator: " ")
        XCTAssertGreaterThanOrEqual(frames.count, 4, "\(what): too few samples (\(trace))", file: file, line: line)
        var narrowest = before.width
        for f in frames where !f.isEmpty {
            XCTAssertEqual(f.minX, before.minX, accuracy: 1, "\(what): the leading edge moved (\(trace))", file: file, line: line)
            XCTAssertLessThanOrEqual(f.maxX, before.maxX + 1, "\(what): past its trailing edge (\(trace))", file: file, line: line)
            XCTAssertLessThanOrEqual(f.width, narrowest + 1, "\(what): wider again after narrowing (\(trace))", file: file, line: line)
            narrowest = min(narrowest, f.width)
        }
        print("[TrayShift] \(what): \(trace)")
    }

    func testThePlayersWindowsListStaysPut() {
        let app = mainRoom()
        let online = app.buttons.matching(Fixture.predicate("label == %@", "7 online")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        online.tap()
        XCTAssertTrue(Fixture.hasPlayers(app, within: 5), "the Players window")
        let window = app.windows["players"]
        let list = any(window, "players.list"), kim = any(window, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        Self.assertStaysPut(list, "Players: a click") { kim.click() }
        XCTAssertTrue(any(window, "playerProfile").waitForExistence(timeout: 3), "the tray is open")
        // the toolbar's toggle: hide, then show again
        let toggle = any(window, "profile.inspectorToggle")
        toggle.click()
        XCTAssertTrue(any(window, "playerProfile").waitForNonExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.5)
        Self.assertStaysPut(list, "Players: Show Profile") { toggle.click() }
        Self.assertStaysPut(kim, "Players: kim's row on Hide and Show") {
            toggle.click()
            Thread.sleep(forTimeInterval: 0.6)
            toggle.click()
        }
        app.terminate()
    }

    func testTheLeaderboardStaysPut() {
        let app = mainRoom()
        let trophy = StatsUITests.trophy(app)
        XCTAssertTrue(trophy.waitForExistence(timeout: 5))
        trophy.tap()
        let stats = app.windows["stats"]
        let hal = any(stats, "leaderboard.row.hal")
        XCTAssertTrue(hal.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1)
        Self.assertStaysPut(any(stats, "leaderboard.list"), "Leaderboard: a click") { hal.click() }
        XCTAssertTrue(any(stats, "playerProfile").waitForExistence(timeout: 3), "the tray is open")
        app.terminate()
    }

    func testTheAdminWindowsPlayersStayPut() {
        let app = mainRoom(["-uiAdmin", "ok"])
        let entry = app.buttons["mainRoom.admin"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        XCTAssertTrue(Fixture.hasAdmin(app, within: 8), "the Admin window")
        let admin = app.windows["admin"]
        let kim = any(admin, "admin.player.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1)
        Self.assertStaysPut(any(admin, "admin.players.list"), "Admin Players: a click") { kim.click() }
        XCTAssertTrue(any(admin, "playerProfile").waitForExistence(timeout: 3), "the tray is open")
        app.terminate()
    }

    /// The main room's chat inspector: hidden, then shown; the game list's first card keeps its
    /// leading edge.
    func testTheMainRoomsListStaysPutWhenTheChatOpens() {
        let app = mainRoom()
        let toggle = app.buttons["mainRoom.inspector"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let card = any(app, "lobbyCard.l1")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        toggle.click()
        XCTAssertTrue(app.textFields["mainRoomChatField"].waitForNonExistence(timeout: 3), "the chat hidden")
        Thread.sleep(forTimeInterval: 0.8)
        Self.assertStaysPut(card, "Main room: Show Chat") { toggle.click() }
        XCTAssertTrue(app.textFields["mainRoomChatField"].waitForExistence(timeout: 3), "the chat shown")
        app.terminate()
    }

    func testTheLobbiesStayPutWhenTheChatOpens() {
        for (fixture, toggleId, field, players) in [("game-lobby", "lobby.inspector", "lobbyChatField", "lobby.players"),
                                                    ("tournament-lobby", "tournament.inspector", "tournamentChatField", "tournament.players")] {
            let app = Fixture.launch(fixture)
            XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), fixture)
            let toggle = app.buttons[toggleId]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), fixture)
            let list = any(app, players)
            XCTAssertTrue(list.waitForExistence(timeout: 5), fixture)
            toggle.click()
            XCTAssertTrue(app.textFields[field].waitForNonExistence(timeout: 3), "\(fixture): the chat hidden")
            Thread.sleep(forTimeInterval: 0.8)
            Self.assertStaysPut(list, "\(fixture): Show Chat") { toggle.click() }
            XCTAssertTrue(app.textFields[field].waitForExistence(timeout: 3), "\(fixture): the chat shown")
            app.terminate()
        }
    }
}
#endif
