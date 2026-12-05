#if os(macOS)
import XCTest

/// Another player's profile on the Mac as the native Form (owner 2026-12-04: the profile "seems
/// wrong, feels like it should slide in from the right maybe and be styled like the native design
/// you used elsewhere?"; then "same when double clicking a name in the admin panel"). The Players
/// window, the Admin window's Players and the Stats window's Leaderboard show it as the window's
/// trailing inspector: a click opens it (a double click until 2026-12-05), it follows the selection while open, the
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
    private func assertInspector(_ app: XCUIApplication, _ name: String, window id: String, list: String, scopePicker: Bool = true,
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
        if scopePicker {
            XCTAssertTrue(any(panel, "profile.scope").exists, "the scope picker", file: file, line: line)
        } else {
            // the Stats window's toolbar has the scope picker: the section names the scope instead
            XCTAssertFalse(any(panel, "profile.scope").exists, "one scope picker per window", file: file, line: line)
            XCTAssertTrue(any(panel, "profile.scopeHeader").exists, "the section names the scope", file: file, line: line)
        }
        XCTAssertFalse(any(app, "profile.stats").exists, "no iOS tile grid", file: file, line: line)
    }

    private func toggle(_ app: XCUIApplication, window id: String) -> XCUIElement {
        let t = any(app.windows[id], "profile.inspectorToggle")
        XCTAssertTrue(t.waitForExistence(timeout: 3), "the \(id) window's Show / Hide Profile")
        return t
    }

    /// The statistic's shown value (`AccountPaneStatRow` exposes it as the value).
    private func stat(_ scope: XCUIElement, _ id: String) -> String {
        let e = any(scope, "profile.stat.\(id)")
        return e.exists ? (e.value as? String ?? "<nil>") : "<none>"
    }

    private func waitForStat(_ scope: XCUIElement, _ id: String, _ value: String, timeout: TimeInterval = 6) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if stat(scope, id) == value { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    /// The alert sheets on `window` (a SwiftUI alert is a sheet of the window it was presented
    /// from: the AX tree holds it under that window).
    private func alerts(in window: XCUIElement) -> XCUIElementQuery {
        window.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@ AND label == %@",
            [XCUIElement.ElementType.sheet, .dialog].map(\.rawValue), "alert"))
    }

    private func alert(in window: XCUIElement, _ title: String) -> XCUIElement {
        alerts(in: window).containing(NSPredicate(format: "elementType == %lu AND (value == %@ OR label == %@)",
                                                  XCUIElement.ElementType.staticText.rawValue, title, title)).firstMatch
    }

    /// Brings `window` forward with a click at `spot` (a part no other window covers: the
    /// Window menu lists neither window, the Players window's `.commandsRemoved()`); a click on a
    /// covered element is refused as not hittable.
    private func raise(_ window: XCUIElement, at spot: CGVector) {
        window.coordinate(withNormalizedOffset: spot).click()
        Thread.sleep(forTimeInterval: 0.5)
    }

    private func openPlayers(_ app: XCUIApplication) {
        let online = app.buttons.matching(Fixture.predicate("label == %@", "7 online")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        online.tap()
        XCTAssertTrue(Fixture.hasPlayers(app, within: 5), "the Players window")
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
        // the toggle sits directly before the system search field, which macOS keeps last
        let field = app.windows["players"].searchFields.firstMatch
        XCTAssertTrue(field.exists, "the toolbar's search field")
        XCTAssertLessThanOrEqual(t.frame.maxX, field.frame.minX + 1, "the toggle before the search field: \(t.frame) by \(field.frame)")
        XCTAssertLessThan(field.frame.minX - t.frame.maxX, 40, "next to it, on the trailing side: \(t.frame) by \(field.frame)")
        XCTAssertGreaterThan(t.frame.minX, app.windows["players"].frame.midX, "on the window's trailing half")
        app.terminate()
    }

    /// The Players window at its smallest width with the inspector open: the list keeps a usable
    /// width and the toolbar its toggle (kept screenshot).
    func testThePlayersWindowAtItsMinimumWidthWithTheInspector() {
        let app = mainRoom()
        openPlayers(app)
        let kim = any(app, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        kim.doubleClick()
        assertInspector(app, "kim", window: "players", list: "players.list")
        let window = app.windows["players"]
        // drag the window's bottom-right corner far up and left: it stops at its minimum size
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.3, thenDragTo: corner.withOffset(CGVector(dx: -900, dy: -600)))
        Thread.sleep(forTimeInterval: 1)
        let list = any(window, "players.list").frame, panel = any(window, "playerProfile").frame
        XCTAssertLessThan(window.frame.width, 700, "the window shrank: \(window.frame)")
        XCTAssertGreaterThanOrEqual(list.width, 260, "the list stays usable beside the inspector: \(list) by \(panel)")
        XCTAssertGreaterThanOrEqual(panel.minX, list.maxX - 1, "still trailing")
        let t = toggle(app, window: "players")
        XCTAssertTrue(t.isHittable, "the toolbar keeps its toggle at the minimum width")
        XCTAssertTrue(any(window, "profile.stat.gamesPlayed").exists, "the Form's rows")
        keep(window, "mac-profile-players-min-width")
        app.terminate()
    }

    // MARK: Several profiles at once

    /// A second profile in another window (the leaderboard's inspector), opening and then closing,
    /// leaves the first inspector's statistics in place (review, 2026-12-04: one shared slot left
    /// it on "Loading statistics…" for good; a popover's profile closing is ProfileTests'
    /// testEachViewerKeepsItsOwnProfile).
    func testTwoInspectorsInTwoWindowsKeepTheirOwnProfiles() {
        let app = mainRoom()
        openPlayers(app)
        let kim = any(app, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        kim.doubleClick()
        assertInspector(app, "kim", window: "players", list: "players.list")
        let players = app.windows["players"]
        let kimGames = stat(players, "gamesPlayed")
        XCTAssertNotEqual(kimGames, "<none>")

        let trophy = StatsUITests.trophy(app)
        XCTAssertTrue(trophy.waitForExistence(timeout: 5))
        trophy.tap()
        let hal = any(app, "leaderboard.row.hal")
        XCTAssertTrue(hal.waitForExistence(timeout: 8), "the leaderboard's rows")
        hal.doubleClick()
        assertInspector(app, "hal", window: "stats", list: "leaderboard.list", scopePicker: false)
        XCTAssertTrue(waitForStat(players, "gamesPlayed", kimGames, timeout: 3),
                      "the Players window's inspector still shows kim's numbers: \(stat(players, "gamesPlayed"))")
        XCTAssertFalse(any(players, "profile.loading").exists, "no spinner left in the first inspector")
        // closing the leaderboard's inspector leaves kim's too
        toggle(app, window: "stats").click()
        XCTAssertTrue(any(app.windows["stats"], "playerProfile").waitForNonExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(stat(players, "gamesPlayed"), kimGames, "kim's numbers stay after the other profile closed")
        XCTAssertTrue(any(players, "profile.report").exists, "and Report / Block with them")
        app.terminate()
    }

    // MARK: Report and Block from an inspector

    /// The inspector's own Report… and Block… answer in the Players window, once; a chat line's
    /// Report in the main window answers there, once, never in the inspector (review: an
    /// inspector counted as a covering sheet took every surface's answer).
    func testTheInspectorsReportAndBlockAnswerInItsWindowAndAChatLinesInTheMainWindow() {
        let app = mainRoom()
        openPlayers(app)
        let kim = any(app, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        kim.doubleClick()
        assertInspector(app, "kim", window: "players", list: "players.list")
        let players = app.windows["players"], main = Fixture.mainWindow(app)

        // a chat line's Report in the main window (brought forward: the Players window covers it)
        // the main window's toolbar strip left of the Players window (the main window is
        // larger and opens first, the Players window centred over it)
        raise(main, at: CGVector(dx: 0.3, dy: 0.02))
        let line = main.staticTexts["rematch?"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5), "kim's chat line in the main window")
        XCTAssertTrue(line.isHittable, "the main window in front")
        Fixture.openContextMenu(line)
        let reportUser = Fixture.menuItem(app, "Report User")
        XCTAssertTrue(reportUser.waitForExistence(timeout: 5))
        reportUser.tap()
        let chatReport = alert(in: main, "Report kim")
        XCTAssertTrue(chatReport.waitForExistence(timeout: 5), "the chat's report prompt on the main window")
        chatReport.buttons["Submit Report"].tap()
        let chatAnswer = alert(in: main, "Safety")
        XCTAssertTrue(chatAnswer.waitForExistence(timeout: 5), "the chat's answer on the main window")
        XCTAssertEqual(Fixture.alerts(app).count, 1, "one answer, one alert")
        XCTAssertFalse(alert(in: players, "Safety").exists, "never in the Players window's inspector")
        chatAnswer.buttons["OK"].tap()
        XCTAssertTrue(chatAnswer.waitForNonExistence(timeout: 3))

        // the inspector's Report…
        // the inspector's trailing edge, past the main window's
        raise(players, at: CGVector(dx: 0.97, dy: 0.6))
        XCTAssertTrue(any(players, "profile.report").isHittable, "the Players window in front")
        any(players, "profile.report").click()
        let report = alert(in: players, "Report kim")
        XCTAssertTrue(report.waitForExistence(timeout: 5), "the inspector's report prompt on the Players window")
        keep(players, "mac-profile-inspector-report")
        report.buttons["Submit Report"].tap()
        let answer = alert(in: players, "Safety")
        XCTAssertTrue(answer.waitForExistence(timeout: 5), "the inspector's answer on the Players window")
        XCTAssertEqual(Fixture.alerts(app).count, 1, "one answer, one alert")
        answer.buttons["OK"].tap()
        XCTAssertTrue(answer.waitForNonExistence(timeout: 3))

        // the inspector's Block…
        any(players, "profile.block").click()
        let confirm = alert(in: players, "Block kim?")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the block confirmation on the Players window")
        confirm.buttons["Block"].tap()
        let blocked = alert(in: players, "Safety")
        XCTAssertTrue(blocked.waitForExistence(timeout: 5), "the block's answer on the Players window")
        XCTAssertEqual(Fixture.alerts(app).count, 1, "one answer, one alert")
        XCTAssertFalse(alert(in: main, "Safety").exists, "never on the main window")
        blocked.buttons["OK"].tap()
        XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains("blockUser:kim"))
        app.terminate()
    }

    /// A Report… whose answer is still on its way when the selection moves to the next player
    /// (a new profile view per player) answers in the Players window all the same, never in the
    /// main window behind it (review, 2026-12-04: the claim went with kim's view). The fixture
    /// answers 3 s after the emit (`-uiSafetyDelay`).
    func testAnInspectorsReportAnswersInItsWindowAfterTheSelectionMoves() {
        let app = mainRoom(["-uiSafetyDelay", "3"])
        openPlayers(app)
        let kim = any(app, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        kim.doubleClick()
        assertInspector(app, "kim", window: "players", list: "players.list")
        let players = app.windows["players"], main = Fixture.mainWindow(app)
        any(players, "profile.report").click()
        let report = alert(in: players, "Report kim")
        XCTAssertTrue(report.waitForExistence(timeout: 5), "the inspector's report prompt")
        report.buttons["Submit Report"].tap()
        XCTAssertTrue(report.waitForNonExistence(timeout: 2))
        // before the answer: the selection moves to hal, and the inspector with it
        any(app, "online.hal").click()
        XCTAssertTrue(Fixture.hasProfile(app, "hal", within: 1.5), "the inspector shows hal before kim's answer came")
        XCTAssertFalse(alert(in: players, "Safety").exists, "no answer yet")
        let answer = alert(in: players, "Safety")
        XCTAssertTrue(answer.waitForExistence(timeout: 5), "kim's report answers in the Players window")
        XCTAssertEqual(Fixture.alerts(app).count, 1, "one answer, one alert")
        XCTAssertFalse(alert(in: main, "Safety").exists, "never on the main window")
        answer.buttons["OK"].tap()
        XCTAssertTrue(answer.waitForNonExistence(timeout: 3))
        XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains("reportUser:kim"))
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

        // a click on the row opens it again (since 2026-12-05; Return then lands on an open inspector)
        kim.click()
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 3), "Return opens kim's profile")
        XCTAssertTrue(any(app.windows["admin"], "playerProfile").exists, "in the Admin window's inspector")
        XCTAssertEqual(app.popovers.count, 0, "never a popover")
        t.click()
        XCTAssertTrue(any(app.windows["admin"], "playerProfile").waitForNonExistence(timeout: 3))

        // the row's View Profile
        Fixture.openContextMenu(kim)
        let view = Fixture.menuItem(app, "View Profile")
        XCTAssertTrue(view.waitForExistence(timeout: 3), "the row's View Profile")
        view.click()
        assertInspector(app, "kim", window: "admin", list: "admin.players.list")
        XCTAssertEqual(app.sheets.count, 0, "never a sheet")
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
        assertInspector(app, "kim", window: "stats", list: "leaderboard.list", scopePicker: false)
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

    /// The toolbar's scope with the inspector open: the profile follows it (no spinner left for
    /// good), and a player not on the new scope's board (hal has no bot games there) keeps their
    /// profile while the rows reload and after (review, 2026-12-04).
    func testTheLeaderboardsInspectorFollowsTheToolbarsScope() {
        let app = mainRoom()
        let trophy = StatsUITests.trophy(app)
        XCTAssertTrue(trophy.waitForExistence(timeout: 5))
        trophy.tap()
        let stats = app.windows["stats"]
        let hal = any(app, "leaderboard.row.hal")
        XCTAssertTrue(hal.waitForExistence(timeout: 8), "the leaderboard's rows")
        hal.doubleClick()
        assertInspector(app, "hal", window: "stats", list: "leaderboard.list", scopePicker: false)
        let humanGames = stat(stats, "gamesPlayed")
        let scope = StatsUITests.scopeControl(app)
        XCTAssertTrue(scope.waitForExistence(timeout: 3))
        StatsUITests.segments(scope)["Bot games"].click()
        XCTAssertTrue(waitForStat(stats, "gamesPlayed", "4"), "hal's bot games: \(stat(stats, "gamesPlayed"))")
        XCTAssertTrue(any(app, "leaderboard.row.ora").waitForExistence(timeout: 5), "the bot board")
        XCTAssertFalse(any(app, "leaderboard.row.hal").exists, "hal is not on the bot board")
        XCTAssertTrue(Fixture.hasProfile(app, "hal", within: 1), "yet the inspector keeps hal")
        XCTAssertFalse(any(stats, "profile.noSelection").exists)
        XCTAssertFalse(any(stats, "profile.loading").exists, "no spinner left")
        XCTAssertTrue(any(stats, "profile.scopeHeader").label.contains("Bot games") || any(stats, "profile.scopeHeader").shownText.contains("Bot games"),
                      "the section names the scope")
        keep(stats, "mac-profile-leaderboard-bots")
        StatsUITests.segments(scope)["Human games"].click()
        XCTAssertTrue(waitForStat(stats, "gamesPlayed", humanGames), "back to hal's human games")
        app.terminate()
    }

    // MARK: A single click (owner 2026-12-05: "single click is more appropriate")

    /// One click on a row opens the window's inspector; Hide Profile then a click on the same row
    /// opens it again; Show Profile after Hide shows the same player; a row with no profile of its
    /// own opens nothing. The Players window here, the Leaderboard and the Admin window's Players
    /// below.
    func testASingleClickOpensThePlayersWindowsInspector() {
        let app = mainRoom()
        openPlayers(app)
        let kim = any(app, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        kim.click()
        assertInspector(app, "kim", window: "players", list: "players.list")
        let players = toggle(app, window: "players")
        players.click()
        XCTAssertTrue(any(app.windows["players"], "playerProfile").waitForNonExistence(timeout: 3), "Hide Profile closes it")
        kim.click()
        assertInspector(app, "kim", window: "players", list: "players.list")
        players.click()
        XCTAssertTrue(any(app.windows["players"], "playerProfile").waitForNonExistence(timeout: 3))
        players.click()
        assertInspector(app, "kim", window: "players", list: "players.list")
        keep(app.windows["players"], "mac-profile-players-single-click")
        app.terminate()
    }

    func testASingleClickOpensTheLeaderboardsInspector() {
        let app = mainRoom()
        let trophy = StatsUITests.trophy(app)
        XCTAssertTrue(trophy.waitForExistence(timeout: 5))
        trophy.tap()
        let stats = app.windows["stats"]
        let population = any(app, "leaderboard.row.population")
        XCTAssertTrue(population.waitForExistence(timeout: 8), "the leaderboard's rows")
        population.click()
        XCTAssertFalse(any(stats, "playerProfile").waitForExistence(timeout: 1.5), "the population row opens nothing")
        let hal = any(app, "leaderboard.row.hal")
        hal.click()
        assertInspector(app, "hal", window: "stats", list: "leaderboard.list", scopePicker: false)
        let statsToggle = toggle(app, window: "stats")
        statsToggle.click()
        XCTAssertTrue(any(stats, "playerProfile").waitForNonExistence(timeout: 3))
        hal.click()
        assertInspector(app, "hal", window: "stats", list: "leaderboard.list", scopePicker: false)
        keep(stats, "mac-profile-leaderboard-single-click")
        app.terminate()
    }

    func testASingleClickOpensTheAdminWindowsInspector() {
        let app = mainRoom(["-uiAdmin", "ok"])
        let entry = app.buttons["mainRoom.admin"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "an admin has the Admin entry")
        entry.tap()
        XCTAssertTrue(Fixture.hasAdmin(app, within: 8), "the Admin window")
        let filter = app.windows["admin"].searchFields["admin.players.filter"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 8), "the Players filter")
        filter.tap()
        filter.typeText("kim")
        let kim2 = any(app, "admin.player.kim2")
        XCTAssertTrue(kim2.waitForExistence(timeout: 5), "the tombstone kim2")
        kim2.click()
        XCTAssertFalse(any(app.windows["admin"], "playerProfile").waitForExistence(timeout: 1.5), "a tombstone opens nothing")
        let adminKim = any(app, "admin.player.kim")
        adminKim.click()
        assertInspector(app, "kim", window: "admin", list: "admin.players.list")
        let adminToggle = toggle(app, window: "admin")
        adminToggle.click()
        XCTAssertTrue(any(app.windows["admin"], "playerProfile").waitForNonExistence(timeout: 3))
        adminKim.click()
        assertInspector(app, "kim", window: "admin", list: "admin.players.list")
        XCTAssertEqual(app.popovers.count, 0, "never a popover")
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

    /// The watching pill (a spectator watching jon's hand): the watched player's name opens
    /// their profile in a popover above the pill, the same Form (`MacProfileEntry.watchingPill`;
    /// the bottom seat has no avatar on the felt while watching).
    func testTheWatchingPillsProfileIsAPopoverAboveIt() {
        let app = Fixture.launch("spectator-mid-hand", extra: ["-uiShoulder", "4", "-uiSeatProfile", "jon"])
        XCTAssertTrue(Fixture.readyElement(app, "spectator-mid-hand").waitForExistence(timeout: 20))
        let pill = app.buttons["shoulder.pill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 8), "the watching pill")
        let popover = app.popovers.containing(.any, identifier: "profile.name").firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 8), "jon's profile opens in a popover")
        XCTAssertTrue(Fixture.hasProfile(app, "jon", within: 3))
        let games = any(popover, "profile.stat.gamesPlayed")
        XCTAssertTrue(games.waitForExistence(timeout: 6), "the Form's statistics rows")
        XCTAssertGreaterThan(games.frame.width, popover.frame.width * 0.6, "a Form row, not a tile")
        XCTAssertFalse(any(app, "profile.stats").exists, "no iOS tile grid")
        XCTAssertLessThanOrEqual(popover.frame.midY, pill.frame.minY, "above the pill: \(popover.frame) over \(pill.frame)")
        XCTAssertTrue(any(popover, "profile.close").exists, "a popover keeps its close button")
        keep(nil, "mac-profile-watching-pill-popover")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(popover.waitForNonExistence(timeout: 3), "Escape closes it")
        app.terminate()
    }
}
#endif
