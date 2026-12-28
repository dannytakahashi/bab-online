import XCTest

/// iOS 1.2.7 (41) around Cut for a buck, in fixture mode (UIFixture+Tournament, UIFixture+Profile,
/// UIFixture+Stats): the host's Rounds picker (`tournament-rounds`; the member's view with
/// `-uiHost kim -uiSettingsFrom kim:<n>`), the over-cap voice notice (`-uiVoiceFull <cap>`), the
/// profiles' Tournaments section between Statistics and Badges (`-uiTournaments`), and Lucky Buck
/// among the Records titles. `TEST_RUNNER_BAB_SHOTS=<folder>` also saves each screenshot there as
/// `e2-<name>.png`.
final class TournamentExtrasUITests: XCTestCase {
    override func setUpWithError() throws {
        // the Mac has no Dynamic Type: the text-size tests cannot apply there
        try MacUIGuard.require(self, .textSize, for: ["testThePickerAtTheLargestTextSize",
                                                      "testVoiceIsFullAtTheLargestTextSize",
                                                      "testMyTournamentHistoryAtTheLargestTextSize"])
    }

    private static let ax5 = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    override func setUp() {
        continueAfterFailure = false
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["BAB_SHOTS"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("e2-\(name).png"))
        }
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func text(_ app: XCUIApplication, containing s: String) -> XCUIElement {
        app.staticTexts.matching(Fixture.predicate("label CONTAINS %@", s)).firstMatch
    }

    private func lobby(_ extra: [String] = [], fixture: String = "tournament-rounds") -> XCUIApplication {
        let app = Fixture.launch(fixture, extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), "\(fixture) did not come up")
        return app
    }

    private func roundLine(_ app: XCUIApplication) -> String {
        element(app, "tournament.roundLine").shownText
    }

    private func waitFor(_ what: String, timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue(condition(), what)
    }

    /// Inside the window (on the Mac the popover or Settings window holding `e`:
    /// `Fixture.visibleFrame`).
    private func assertOnScreen(_ app: XCUIApplication, _ e: XCUIElement, _ what: String) {
        let window = Fixture.visibleFrame(app, holding: e)
        XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(e.frame), "\(what) \(e.frame) outside the window \(window)")
    }

    // MARK: - Rounds

    /// The host's segmented 1-5 in the header: a pick shows at once (round line, scoreboard
    /// columns), sends setTournamentRounds and gets the server's system line.
    func testTheHostPicksTheRounds() {
        let app = lobby()
        let picker = app.segmentedPickers["tournament.rounds"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "the host's picker")
        XCTAssertEqual(picker.segments.count, 5)
        XCTAssertTrue(picker.segments.element(boundBy: 3).isPickedSegment, "4 by default")
        XCTAssertEqual(roundLine(app), "Waiting to start · 4 rounds")
        XCTAssertTrue(app.staticTexts["R4"].exists)
        XCTAssertFalse(app.staticTexts["R5"].exists)
        // in the header under the round line (owner 2026-11-26), well above the one action slot
        let line = element(app, "tournament.roundLine")
        XCTAssertLessThanOrEqual(line.frame.maxY, picker.frame.minY + 1, "under \"Waiting to start · 4 rounds\"")
        let ready = element(app, "tournament.ready")
        XCTAssertTrue(ready.exists, "the host is not ready yet: the slot reads Ready")
        XCTAssertLessThan(picker.frame.maxY, app.staticTexts["Players"].frame.minY, "in the header, above the players")
        XCTAssertLessThan(picker.frame.maxY, ready.frame.minY)
        assertOnScreen(app, picker, "the picker")
        shot("rounds-host")

        picker.segments.element(boundBy: 2).tap()
        waitFor("the line follows the pick") { roundLine(app) == "Waiting to start · 3 rounds" }
        XCTAssertTrue(app.staticTexts["R3"].exists)
        XCTAssertFalse(app.staticTexts["R4"].exists, "the columns follow the count")
        XCTAssertTrue(text(app, containing: "ivy set the tournament to 3 rounds.").waitForExistence(timeout: 3), "the server's line")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "setTournamentRounds:3")

        picker.segments.element(boundBy: 0).tap()
        waitFor("one round") { roundLine(app) == "Waiting to start · 1 round" }
        XCTAssertFalse(app.staticTexts["R2"].exists)
        XCTAssertTrue(text(app, containing: "set the tournament to 1 round.").waitForExistence(timeout: 3))
        // the same count again sends nothing
        picker.segments.element(boundBy: 0).tap()
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "setTournamentRounds:3|setTournamentRounds:1")
        shot("rounds-host-picked")
        app.terminate()
    }

    /// A member has no picker; the host's tournamentSettingsUpdated moves the round line and the
    /// columns, and the chat says who changed it.
    func testAMemberSeesTheHostsCount() {
        let app = lobby(["-uiHost", "kim", "-uiSettingsFrom", "kim:5"])
        XCTAssertFalse(app.segmentedPickers["tournament.rounds"].exists, "only the host picks")
        XCTAssertFalse(element(app, "tournament.rounds").exists)
        waitFor("the host's count arrives", timeout: 6) { roundLine(app) == "Waiting to start · 5 rounds" }
        XCTAssertTrue(app.staticTexts["R5"].exists)
        XCTAssertTrue(text(app, containing: "kim set the tournament to 5 rounds.").waitForExistence(timeout: 3))
        shot("rounds-member")
        app.terminate()
    }

    /// The largest text size: a "Rounds: 4" menu instead of five letter-wide segments, inside the
    /// screen, and its pick works.
    func testThePickerAtTheLargestTextSize() {
        let app = lobby(Self.ax5)
        let menu = element(app, "tournament.rounds")
        for _ in 0..<6 where !(menu.exists && menu.isHittable) { Fixture.scroll(app, velocity: .slow, toward: menu) }
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertFalse(app.segmentedPickers["tournament.rounds"].exists, "a menu at AX5")
        XCTAssertEqual(menu.value as? String, "4 rounds")
        assertOnScreen(app, menu, "the rounds menu")
        shot("rounds-host-ax5")
        menu.tap()
        let five = app.buttons["5 rounds"].firstMatch
        XCTAssertTrue(five.waitForExistence(timeout: 3), "the menu's choices")
        shot("rounds-menu-ax5")
        five.tap()
        waitFor("the menu's pick") { (menu.value as? String) == "5 rounds" }
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "setTournamentRounds:5")
        app.terminate()
    }

    // MARK: - Rename

    /// The name as this screen shows it: the header's title, or the Mac's Name row.
    private func shownName(_ app: XCUIApplication) -> String {
        #if os(macOS)
        element(app, "tournament.name").shownText
        #else
        element(app, "tournament.title").shownText
        #endif
    }

    /// The host's pencil (the Mac: the Name row's Rename…): the alert holds the name, typing
    /// replaces it, Save sends it once and the server's answer changes the lobby. Cancel sends nothing.
    func testTheHostRenamesTheTournament() {
        let app = lobby()
        let rename = element(app, "tournament.rename")
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "the host's rename")
        XCTAssertEqual(shownName(app), "Sunday Cup")
        assertOnScreen(app, rename, "the rename button")
        shot("rename-host")

        rename.tap()
        let field = app.textFields["tournament.rename.field"].exists ? app.textFields["tournament.rename.field"] : dialog(app).textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the name's field")
        XCTAssertEqual(field.value as? String, "Sunday Cup")
        shot("rename-alert")
        dialog(app).buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "-", "Cancel sends nothing")

        rename.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))  // the old name is selected
        field.typeText("Friday night")
        XCTAssertEqual(field.value as? String, "Friday night", "typing replaces the old name")
        shot("rename-typed")
        dialog(app).buttons["Save"].firstMatch.tap()
        waitFor("the lobby has the new name") { shownName(app) == "Friday night" }
        XCTAssertTrue(text(app, containing: "renamed the tournament to \"Friday night\".").waitForExistence(timeout: 3), "the server's line")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "renameTournament:Friday night")
        shot("rename-done")
        app.terminate()
    }

    private func dialog(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.dialogs.firstMatch
        #else
        app.alerts.firstMatch
        #endif
    }

    /// A long name gives way to the pencil and the header's controls, never the reverse.
    func testALongNameLeavesThePencil() {
        let app = lobby(["-uiTournamentName", "The Fifth Annual Virtual Family Invitational Cup 2"])
        let rename = element(app, "tournament.rename")
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        XCTAssertTrue(rename.isHittable)
        assertOnScreen(app, rename, "the rename button")
        shot("rename-long")
        app.terminate()
    }

    /// Only the host renames.
    func testAMemberCannotRename() {
        let app = lobby(["-uiHost", "kim"])
        XCTAssertFalse(element(app, "tournament.rename").exists)
        app.terminate()
    }

    // MARK: - Voice is full

    /// Waiting in line for a full tournament voice room: "Voice is full (20 people)" under the
    /// round line until the server lets this member in.
    func testVoiceIsFullUntilLetIn() {
        let app = lobby(["-uiVoiceFull", "20", "-uiVoiceAdmit", "5"], fixture: "tournament-lobby")
        let note = element(app, "tournament.voiceFull")
        XCTAssertTrue(note.waitForExistence(timeout: 3))
        XCTAssertEqual(note.shownText, "Voice is full (20 people)")
        assertOnScreen(app, note, "the notice")
        shot("voice-full")
        XCTAssertTrue(note.waitForNonExistence(timeout: 8), "let in: the notice goes")
        app.terminate()
    }

    func testVoiceIsFullAtTheLargestTextSize() {
        let app = lobby(["-uiVoiceFull", "20"] + Self.ax5, fixture: "tournament-lobby")
        let note = element(app, "tournament.voiceFull")
        XCTAssertTrue(note.waitForExistence(timeout: 3))
        XCTAssertEqual(note.shownText, "Voice is full (20 people)")
        assertOnScreen(app, note, "the notice")
        XCTAssertTrue(element(app, "tournament.roundLine").exists)
        shot("voice-full-ax5")
        app.terminate()
    }

    // MARK: - Profiles

    private func openOwnProfile(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        // the Settings sheet's Profile page; on the Mac Settings > Profile
        XCTAssertTrue(Fixture.openOwnProfile(app), "my profile: the Settings sheet's Profile page")
        return app
    }

    /// Rows are about 300 to 400 pt tall at AX5: short drags until all of `e` is on screen, up
    /// when it hangs below the window, down when a swipe carried it past the top (the closed
    /// Duo: "(44.0, -22.67, 318.0, 401.0) outside the window").
    private func dragFullyIn(_ app: XCUIApplication, _ e: XCUIElement) {
        let window = Fixture.visibleFrame(app, holding: e)
        for _ in 0..<8 {
            let f = e.frame
            let dy: CGFloat
            if f.maxY > window.maxY - 20 {
                dy = -min(160, f.maxY - window.maxY + 40)
            } else if f.minY < window.minY {
                dy = min(160, window.minY - f.minY + 40)
            } else {
                break
            }
            let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: dy < 0 ? 0.75 : 0.4))
            Fixture.dragScroll(Fixture.scrollView(app, holding: e), from: start, to: start.withOffset(CGVector(dx: 0, dy: dy)))
        }
    }

    /// Swipes until `e` is hittable, then short drags until all of it is in the window (a swipe
    /// may stop with a row half under the bottom edge).
    private func reveal(_ app: XCUIApplication, _ e: XCUIElement, swipes: Int = 10) {
        for _ in 0..<swipes where !(e.exists && e.isHittable) { Fixture.scroll(app, velocity: .slow, toward: e) }
        if e.exists { dragFullyIn(app, e) }
    }

    /// My Tournaments section: after my statistics, before my badges; the stats, five results
    /// with the cut lines in the owner's words.
    func testMyTournamentHistoryBetweenStatsAndBadges() {
        let app = openOwnProfile()
        // the Mac's Settings > Profile is a grouped Form: the statistics' last row (HSI), and the
        // Tournaments section's first row
        let stats = element(app, Fixture.isMac ? "profile.stat.hsi" : "profile.stats")
        XCTAssertTrue(stats.waitForExistence(timeout: 6))
        let section = element(app, Fixture.isMac ? "profile.tournamentStat.played" : "profile.tournaments")
        reveal(app, element(app, "profile.tournamentStat.cut"))
        XCTAssertTrue(section.waitForExistence(timeout: 5), "my history")
        XCTAssertEqual(element(app, "profile.tournamentStat.played").value as? String, "6")
        XCTAssertEqual(element(app, "profile.tournamentStat.won").value as? String, "2")
        XCTAssertEqual(element(app, "profile.tournamentStat.cut").value as? String, "2 of 3")
        if stats.exists, stats.hasLaidOutFrame {
            XCTAssertGreaterThan(section.frame.minY, stats.frame.maxY - 1, "after the statistics")
        }
        shot("history-account")
        let first = element(app, "profile.tournament.0")
        reveal(app, first)
        XCTAssertTrue(first.shownText.hasPrefix("Sunday Cup, Won (tied), "), first.shownText)
        XCTAssertTrue(first.shownText.hasSuffix("6 players · 3 rounds, Won cut for a buck"), first.shownText)
        let second = element(app, "profile.tournament.1")
        reveal(app, second)
        XCTAssertTrue(second.shownText.contains("2nd of 8"), second.shownText)
        XCTAssertTrue(second.shownText.hasSuffix("Cut for a buck: kim"), second.shownText)
        let last = element(app, "profile.tournament.4")
        reveal(app, last)
        XCTAssertTrue(last.shownText.hasPrefix("Practice, Finished"), last.shownText)
        assertOnScreen(app, last, "the last result")
        shot("history-account-results")
        // the badges follow (ios/badges' rows sit below the new section)
        let felted = element(app, "profile.badge.felted")
        reveal(app, felted)
        XCTAssertTrue(felted.exists)
        XCTAssertGreaterThan(felted.frame.minY, last.frame.maxY - 1, "badges after the history")
        assertOnScreen(app, felted, "the first badge")
        shot("history-then-badges")
        app.terminate()
    }

    func testMyTournamentHistoryAtTheLargestTextSize() {
        let app = openOwnProfile(Self.ax5)
        let cut = element(app, "profile.tournamentStat.cut")
        reveal(app, cut, swipes: 20)
        XCTAssertTrue(cut.waitForExistence(timeout: 6))
        assertOnScreen(app, cut, "the cut stat")
        shot("history-account-ax5")
        let first = element(app, "profile.tournament.0")
        reveal(app, first, swipes: 10)
        let window = Fixture.visibleFrame(app, holding: first)
        dragFullyIn(app, first)
        assertOnScreen(app, first, "the first result")
        XCTAssertLessThanOrEqual(first.frame.maxX, window.maxX + 1, "wraps, never runs off the side")
        shot("history-results-ax5")
        let felted = element(app, "profile.badge.felted")
        reveal(app, felted, swipes: 30)
        XCTAssertTrue(felted.exists)
        dragFullyIn(app, felted)
        assertOnScreen(app, felted, "the first badge")
        shot("history-then-badges-ax5")
        app.terminate()
    }

    /// Another player's sheet: kim's history (one cut won, a long tournament name) between the
    /// statistics and the badges; ora, who never finished a tournament, gets no section; a
    /// server without the history none either.
    func testAnotherPlayersHistory() {
        var app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        let online = app.buttons.matching(Fixture.predicate("label ENDSWITH %@", " online")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        online.tap()
        var row = element(app, "online.kim")
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        Fixture.openPlayerRow(row)
        XCTAssertTrue(Fixture.profileStats(app).waitForExistence(timeout: 6))
        let cut = element(app, "profile.tournamentStat.cut")
        reveal(app, cut)
        XCTAssertEqual(cut.value as? String, "1 of 1")
        let second = element(app, "profile.tournament.1")
        reveal(app, second)
        XCTAssertTrue(second.shownText.hasPrefix("The Extremely Long Tournament Name For Testing, Won, "), second.shownText)
        assertOnScreen(app, second, "the long name's row")
        let first = element(app, "profile.tournament.0")
        XCTAssertTrue(first.shownText.hasSuffix("Won cut for a buck"), "kim won that cut: " + first.shownText)
        shot("history-player-kim")
        let chemistry = element(app, "profile.badge.chemistry")
        reveal(app, chemistry)
        XCTAssertGreaterThan(chemistry.frame.minY, second.frame.maxY - 1, "badges after the history")
        Fixture.closeProfile(app)

        row = element(app, "online.ora")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        Fixture.openPlayerRow(row)
        XCTAssertTrue(Fixture.profileStats(app).waitForExistence(timeout: 6))
        let empty = element(app, "profile.badgesEmpty")
        reveal(app, empty)
        XCTAssertTrue(empty.exists, "the badges section is there")
        XCTAssertFalse(element(app, "profile.tournaments").exists, "no finished tournament: no section")
        app.terminate()

        app = openOwnProfile(["-uiTournaments", "absent"])
        let felted = element(app, "profile.badge.felted")
        reveal(app, felted)
        XCTAssertTrue(felted.exists)
        XCTAssertFalse(element(app, Fixture.isMac ? "profile.tournamentStat.played" : "profile.tournaments").exists,
                       "a server without the history")
        app.terminate()
    }
}
