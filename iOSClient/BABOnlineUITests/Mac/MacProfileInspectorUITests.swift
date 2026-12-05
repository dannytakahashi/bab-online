#if os(macOS)
import XCTest

/// Another player's profile on the Mac as the native Form (owner 2026-12-04: the profile "seems
/// wrong, feels like it should slide in from the right maybe and be styled like the native design
/// you used elsewhere?"; then "same when double clicking a name in the admin panel"). The Players
/// window, the Admin window's Players and the Stats window's Leaderboard show it as the window's
/// trailing inspector: a double click opens it, it follows the selection while open, the
/// toolbar's Hide / Show Profile closes and opens it, no close button, Form rows and no iOS tiles.
/// A seat's profile stays a popover (`-uiSeatProfile <name>`, as a click on its avatar), with the
/// same Form. Kept screenshots of each window at its default size. macOS only (the whole file):
/// iOS's sheet is ProfileUITests'.
final class MacProfileInspectorUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func any(_ scope: XCUIElement, _ id: String) -> XCUIElement {
        scope.descendants(matching: .any)[id].firstMatch
    }

    private func keep(_ window: XCUIElement?, _ name: String) {
        // a popover is a window of its own: the screen holds it with the window it points from
        let shot = XCTAttachment(screenshot: window?.screenshot() ?? XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The window's inspector shows `name`'s profile on the list's trailing side: the native
    /// Form's rows (as wide as most of the inspector), no close button, no popover, no iOS tiles.
    private func assertInspector(_ app: XCUIApplication, _ name: String, window id: String, list: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows[id]
        let panel = any(window, "playerProfile")
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "the \(id) window's inspector", file: file, line: line)
        XCTAssertTrue(Fixture.hasProfile(app, name, within: 4), "the inspector shows \(name)", file: file, line: line)
        let listFrame = any(window, list).frame
        XCTAssertFalse(listFrame.isEmpty, "the \(list) list", file: file, line: line)
        XCTAssertGreaterThanOrEqual(panel.frame.minX, listFrame.maxX - 1, "trailing the list: \(panel.frame) by \(listFrame)",
                                    file: file, line: line)
        XCTAssertLessThanOrEqual(panel.frame.maxX, window.frame.maxX + 1, "inside the window", file: file, line: line)
        XCTAssertGreaterThan(listFrame.width, 200, "the list keeps its room beside the inspector: \(listFrame)", file: file, line: line)
        XCTAssertFalse(any(panel, "profile.close").exists, "no close button in an inspector", file: file, line: line)
        XCTAssertFalse(app.popovers.containing(.any, identifier: "profile.name").firstMatch.exists, "no popover", file: file, line: line)
        let games = any(panel, "profile.stat.gamesPlayed")
        XCTAssertTrue(games.waitForExistence(timeout: 6), "\(name)'s statistics rows", file: file, line: line)
        XCTAssertGreaterThan(games.frame.width, panel.frame.width * 0.6, "a Form row, not a tile: \(games.frame) in \(panel.frame)",
                             file: file, line: line)
        XCTAssertTrue(any(panel, "profile.scope").exists, "the scope picker", file: file, line: line)
        XCTAssertFalse(any(app, "profile.stats").exists, "no iOS tile grid", file: file, line: line)
    }

    private func toggle(_ app: XCUIApplication, window id: String) -> XCUIElement {
        let t = any(app.windows[id], "profile.inspectorToggle")
        XCTAssertTrue(t.waitForExistence(timeout: 3), "the \(id) window's Show / Hide Profile")
        return t
    }

    private func mainRoom(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        return app
    }

    // MARK: The Players window

    func testThePlayersWindowsInspectorFollowsTheSelectionAndItsToggle() {
        let app = mainRoom()
        let online = app.buttons.matching(Fixture.predicate("label == %@", "7 online")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        online.tap()
        XCTAssertTrue(Fixture.hasPlayers(app, within: 5), "the Players window")
        let kim = any(app, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        kim.doubleClick()
        assertInspector(app, "kim", window: "players", list: "players.list")
        XCTAssertTrue(any(app, "profile.report").exists, "Report… for another account")
        XCTAssertTrue(any(app, "profile.block").exists, "Block… for another account")
        let hero = any(app, "profile.hero").frame, games = any(app, "profile.stat.gamesPlayed").frame
        XCTAssertLessThan(hero.minY, games.minY, "the picture and name above the statistics")
        keep(app.windows["players"], "mac-profile-players-inspector")

        // follows the selection
        let hal = any(app, "online.hal")
        hal.click()
        XCTAssertTrue(Fixture.hasProfile(app, "hal", within: 3), "the inspector follows the selection to hal")
        assertInspector(app, "hal", window: "players", list: "players.list")

        // the toolbar's toggle hides it and shows it again; the window stays
        let t = toggle(app, window: "players")
        XCTAssertEqual(t.label, "Hide Profile")
        t.click()
        XCTAssertTrue(any(app, "playerProfile").waitForNonExistence(timeout: 3), "Hide Profile closes the inspector")
        XCTAssertTrue(Fixture.hasPlayers(app, within: 2), "the Players window stays")
        XCTAssertEqual(t.label, "Show Profile")
        t.click()
        assertInspector(app, "hal", window: "players", list: "players.list")
        app.terminate()
    }

    // MARK: The Admin window

    func testTheAdminWindowsPlayersOpenTheInspectorOnADoubleClick() {
        let app = mainRoom(["-uiAdmin", "ok"])
        let entry = app.buttons["mainRoom.admin"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "an admin has the Admin entry")
        entry.tap()
        XCTAssertTrue(Fixture.hasAdmin(app, within: 8), "the Admin window")
        let filter = app.windows["admin"].searchFields["admin.players.filter"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 8), "the Players filter")
        filter.tap()
        filter.typeText("kim")
        let kim = any(app, "admin.player.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5), "kim's row")
        kim.doubleClick()
        assertInspector(app, "kim", window: "admin", list: "admin.players.list")
        keep(app.windows["admin"], "mac-profile-admin-inspector")

        // follows the selection: a merged name has no profile of its own
        let kim2 = any(app, "admin.player.kim2")
        XCTAssertTrue(kim2.waitForExistence(timeout: 3), "the tombstone kim2")
        kim2.click()
        XCTAssertTrue(any(app.windows["admin"], "profile.notFound").waitForExistence(timeout: 3), "a tombstone shows No Profile")
        kim.click()
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 3), "back to kim")

        // the toolbar's toggle
        let t = toggle(app, window: "admin")
        XCTAssertEqual(t.label, "Hide Profile")
        t.click()
        XCTAssertTrue(any(app.windows["admin"], "playerProfile").waitForNonExistence(timeout: 3), "Hide Profile closes it")
        XCTAssertTrue(Fixture.hasAdmin(app, within: 1), "the Admin window stays")
        app.terminate()
    }

    // MARK: The Leaderboard

    func testTheLeaderboardsInspectorFollowsTheSelection() {
        let app = mainRoom()
        let trophy = StatsUITests.trophy(app)
        XCTAssertTrue(trophy.waitForExistence(timeout: 5))
        trophy.tap()
        let kim = any(app, "leaderboard.row.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 8), "the leaderboard's rows")
        kim.doubleClick()
        assertInspector(app, "kim", window: "stats", list: "leaderboard.list")
        keep(app.windows["stats"], "mac-profile-leaderboard-inspector")
        let population = any(app, "leaderboard.row.population")
        population.click()
        XCTAssertTrue(any(app.windows["stats"], "profile.notFound").waitForExistence(timeout: 3), "the population row is no player")
        kim.click()
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 3), "back to kim")
        let t = toggle(app, window: "stats")
        t.click()
        XCTAssertTrue(any(app.windows["stats"], "playerProfile").waitForNonExistence(timeout: 3), "Hide Profile closes it")
        app.terminate()
    }

    // MARK: A seat's popover

    func testASeatsProfileIsAPopoverWithTheForm() {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiSeatProfile", "kim"])
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20))
        let popover = app.popovers.containing(.any, identifier: "profile.name").firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 8), "kim's seat opens a popover")
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 3))
        let games = any(popover, "profile.stat.gamesPlayed")
        XCTAssertTrue(games.waitForExistence(timeout: 6), "the Form's statistics rows")
        XCTAssertGreaterThan(games.frame.width, popover.frame.width * 0.6, "a Form row, not a tile")
        XCTAssertFalse(any(app, "profile.stats").exists, "no iOS tile grid")
        XCTAssertTrue(any(popover, "profile.block").exists, "Block… for another account")
        let close = any(popover, "profile.close")
        XCTAssertTrue(close.exists, "a popover keeps its close button")
        keep(nil, "mac-profile-seat-popover")
        close.click()
        XCTAssertTrue(popover.waitForNonExistence(timeout: 3), "the close button closes it")
        app.terminate()
    }
}
#endif
