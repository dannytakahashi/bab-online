import XCTest

/// The main room's Players sheet (owner 2026-11-27; the Mac: the Players window, 2026-12-04;
/// fixture mode: UIFixture+PlayerSearch answers
/// searchPlayers, `-uiPlayerSearch` picks how): an empty field lists who is online; typing shows
/// matches with their avatar and an online dot, and a row (my own too) opens that player's profile; nothing
/// found and offline are quiet lines. And the leaderboard: a tap on a row's avatar opens that
/// player's profile while a tap on the rest of the row still expands it. Runs on any device,
/// at any text size (`-UIPreferredContentSizeCategoryName`, or the `TEST_RUNNER_BAB_TYPE_SIZE`
/// environment, e.g. `UICTContentSizeCategoryAccessibilityXXXL`).
///
/// With `TEST_RUNNER_BAB_SHOTS=<folder>` (and `TEST_RUNNER_BAB_DEVICE=<tag>`) each `shot` is
/// also written there as a PNG.
final class PlayersSearchUITests: XCTestCase {
    override func setUpWithError() throws {
        // the Mac has no Dynamic Type: the text-size tests cannot apply there
        try MacUIGuard.require(self, .textSize, for: ["testAtAccessibilitySizesTheStatsUnderTheAvatarStillExpandTheRow"])
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private var typeSize: [String] {
        ProcessInfo.processInfo.environment["BAB_TYPE_SIZE"].map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []
    }

    private var env: [String: String] {
        ProcessInfo.processInfo.environment["BAB_AVATARS"].map { ["UI_FIXTURE_AVATARS": $0] } ?? [:]
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["BAB_SHOTS"] {
            let device = ProcessInfo.processInfo.environment["BAB_DEVICE"]
                ?? (Fixture.isPad ? "ipad" : "iphone")
            let size = ProcessInfo.processInfo.environment["BAB_TYPE_SIZE"] == nil ? "" : "-ax"
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)\(size)-\(name).png"))
        }
    }

    /// On the Mac (2026-12-04) the profile a Players row or a leaderboard row opens is the
    /// window's inspector on the trailing side of its list (never a popover or a sheet), the
    /// native Form (a statistic is a row as wide as most of the inspector, not a tile), with no
    /// close button. iOS: nothing (the sheet's checks are the test's own).
    private func assertProfileInspectorOnMac(_ app: XCUIApplication, _ name: String, window: String = "players",
                                             list: String = "players.list",
                                             file: StaticString = #filePath, line: UInt = #line) {
        guard Fixture.isMac else { return }
        let panel = app.windows[window].descendants(matching: .any)["playerProfile"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "\(name)'s profile is the \(window) window's inspector", file: file, line: line)
        XCTAssertTrue(Fixture.hasProfile(app, name, within: 3), "the inspector shows \(name)", file: file, line: line)
        XCTAssertFalse(app.popovers.containing(.any, identifier: "profile.name").firstMatch.exists, "no popover", file: file, line: line)
        XCTAssertFalse(Fixture.hasSheet(app, name), "not a sheet titled \(name)", file: file, line: line)
        let listFrame = app.windows[window].descendants(matching: .any)[list].firstMatch.frame
        XCTAssertGreaterThanOrEqual(panel.frame.minX, listFrame.maxX - 1, "trailing the list: \(panel.frame) by \(listFrame)", file: file, line: line)
        XCTAssertFalse(panel.descendants(matching: .any)["profile.close"].exists, "no close button in an inspector", file: file, line: line)
        let games = panel.descendants(matching: .any)["profile.stat.gamesPlayed"].firstMatch
        if games.waitForExistence(timeout: 6) {
            XCTAssertGreaterThan(games.frame.width, panel.frame.width * 0.6, "a Form row, not a tile: \(games.frame) in \(panel.frame)",
                                 file: file, line: line)
        } else {
            XCTFail("\(name)'s statistics rows", file: file, line: line)
        }
        XCTAssertFalse(app.descendants(matching: .any)["profile.stats"].exists, "no iOS tile grid", file: file, line: line)
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// The main room, then the Players sheet from "7 online" (the header's, or the vertical bar's).
    private func openPlayers(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: extra + typeSize, env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        let online = app.buttons.matching(Fixture.predicate("label == %@", "7 online")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 5), "the online count")
        online.tap()
        // the sheet (iOS) or the Players window (macOS, 2026-12-04)
        XCTAssertTrue(Fixture.hasPlayers(app, within: 5), "the Players sheet")
        return app
    }

    private func searchField(_ app: XCUIApplication) -> XCUIElement {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the search field")
        return field
    }

    private func type(_ app: XCUIApplication, _ text: String) {
        let field = searchField(app)
        field.tap()
        field.typeText(text)
    }

    /// Clears the field (its clear button, else deleting what was typed). On the Mac the toolbar's
    /// search field's first button is its magnifying glass, so the field is emptied by the keyboard.
    private func clear(_ app: XCUIApplication) {
        let field = searchField(app)
        #if os(macOS)
        field.typeKey("a", modifierFlags: .command)
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        #else
        let clearButton = field.buttons.firstMatch
        if clearButton.exists && clearButton.isHittable {
            clearButton.tap()
        } else {
            let value = field.value as? String ?? ""
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        #endif
    }

    /// Brings `e` on screen in the sheet's list (large text pushes rows down).
    /// Scrolls the list down (never up: a pull at the top would close the sheet) until `e` is
    /// wholly on screen, a quarter of the list at a time: at accessibility sizes a row (with its
    /// avatar over the name) can be taller than a swipe would move, so a swipe could carry a row
    /// past the top before it was ever wholly on screen (the closed iPhone Duo's outer screen).
    private func reveal(_ app: XCUIApplication, _ e: XCUIElement, in container: XCUIElement? = nil) {
        let list = container ?? element(app, "players.list")
        // the Mac's Players list is a window of its own
        let window = (container == nil && Fixture.isMac ? app.windows["players"] : app.windows.firstMatch).frame
        for _ in 0..<24 {
            if e.exists && e.isHittable && window.contains(e.frame) { break }
            let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            Fixture.dragScroll(list, from: from, to: to, velocity: .slow, hold: 0.3)
        }
    }

    func testAnEmptyFieldListsWhoIsOnline() {
        let app = openPlayers()
        XCTAssertEqual(searchField(app).placeholderValue, "Type a username...", "the web's prompt")
        let header = element(app, "players.onlineHeader")
        XCTAssertTrue(header.waitForExistence(timeout: 3))
        XCTAssertEqual(header.shownText, "Online now \u{00B7} 7")
        shot("players-empty")
        for name in ["kim", "hal", "jon", "ora", "max", "pat"] {
            let row = element(app, "online.\(name)")
            reveal(app, row)
            XCTAssertTrue(row.exists, name)
        }
        // my own row is a row like the others (owner 2026-11-28), still marked as mine
        XCTAssertEqual(element(app, "online.ivy").shownText, "ivy, you, online", "my own row opens my profile too")
        // the last row (in view after the walk down the list)
        let pat = element(app, "online.pat")
        XCTAssertEqual(pat.shownText, "pat, online")
        reveal(app, pat)
        Fixture.openPlayerRow(pat)
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "an online row opens the profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "pat")
        assertProfileInspectorOnMac(app, "pat")
        app.terminate()
    }

    /// The sheet closes by the system's icon (`players.done`, `SheetCloseButton`), which the
    /// closed Duo's vertical bar holds; a text Done stayed in the sheet's own navigation bar
    /// (owner 2026-12-18). iOS only: the Mac's Players window has its close button.
    func testTheSheetClosesByTheIcon() throws {
        try MacUIGuard.skipOnMac(.device)
        // the pose before the sheet covers the probe (TEST_RUNNER_BAB_POSE, as GameHistoryUITests)
        if let expected = ProcessInfo.processInfo.environment["BAB_POSE"] {
            let probe = Fixture.launch("main-room")
            XCTAssertTrue(Fixture.readyElement(probe, "main-room").waitForExistence(timeout: 20))
            XCTAssertEqual(Fixture.poseName(Fixture.probe(probe, "ui.pose")), expected, "the simulator is not in the expected pose")
            probe.terminate()
        }
        let app = openPlayers()
        shot("players-close")
        Fixture.assertSheetCloseIsTheIcon(app, "players.done").tap()
        XCTAssertTrue(app.navigationBars["Players"].waitForNonExistence(timeout: 5), "the icon closes the sheet")
        app.terminate()
    }

    // MARK: - The online list's pictures (playerCards, 2026-11-27)

    private func probe(_ app: XCUIApplication, _ id: String) -> String {
        let e = element(app, id)
        guard e.waitForExistence(timeout: 3) else { return "" }
        return e.value as? String ?? ""
    }

    /// Waits until the "players.onlinePictures" probe satisfies `ok` (true when it did).
    private func waitForPictures(_ app: XCUIApplication, timeout: TimeInterval = 5, _ ok: (String) -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if ok(probe(app, "players.onlinePictures")) { return true }
            usleep(200_000)
        } while Date() < end
        return false
    }

    func testTheOnlineListShowsEachPlayersPicture() {
        let app = openPlayers()
        XCTAssertTrue(element(app, "players.onlineHeader").waitForExistence(timeout: 3))
        let all = "ivy:31,kim:/avatar/kim?v=3,hal:22,jon:5,ora:9,max:50,pat:-"
        XCTAssertTrue(waitForPictures(app) { $0 == all }, "the cards' pictures (kim's custom one by its URL), pat (no account) its initial: \(probe(app, "players.onlinePictures"))")
        XCTAssertEqual(probe(app, "players.cardsSent"), "ivy,kim,hal,jon,ora,max,pat", "one request on open, every listed name")
        sleep(1)
        shot("players-online-avatars")
        // labels and my own row unchanged
        let kim = element(app, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 3))
        XCTAssertEqual(kim.shownText, "kim, online")
        XCTAssertEqual(element(app, "online.ivy").shownText, "ivy, you, online", "my own row, marked as mine")
        // the same row height with a picture (kim) or an initial (pat, the last row)
        let kimHeight = kim.frame.height
        let pat = element(app, "online.pat")
        reveal(app, pat)
        XCTAssertEqual(pat.frame.height, kimHeight, accuracy: 0.5, "a picture and an initial take the same room")
        app.terminate()
    }

    func testTheInitialsComeFirstAndThePicturesReplaceThemInPlace() {
        let app = openPlayers(["-uiPlayerCards", "slow"])
        XCTAssertTrue(element(app, "players.onlineHeader").waitForExistence(timeout: 3))
        let initials = "ivy:-,kim:-,hal:-,jon:-,ora:-,max:-,pat:-"
        XCTAssertEqual(probe(app, "players.onlinePictures"), initials, "initials until the cards come")
        shot("players-online-initials")
        // the rows on screen (at accessibility sizes only the first ones)
        let rows = ["kim", "hal", "jon", "ora", "max"].map { element(app, "online.\($0)") }.filter(\.exists)
        XCTAssertFalse(rows.isEmpty)
        let before = rows.map(\.frame)
        // still the initials after the frames were read: `before` is the layout before the
        // pictures, so the comparison below spans their arrival (review of PR #454: under load at
        // AX5 the frames were read after a shorter delay's pictures had already come)
        XCTAssertEqual(probe(app, "players.onlinePictures"), initials, "the frames were read before the pictures came")
        XCTAssertTrue(waitForPictures(app, timeout: 25) { $0.contains("kim:/avatar/kim?v=3") && $0.contains("hal:22") })
        XCTAssertEqual(rows.map(\.frame), before, "nothing moved when the pictures came")
        app.terminate()
    }

    func testARefusedRequestIsAskedOnceMoreAndThePicturesCome() {
        let app = openPlayers(["-uiPlayerCards", "refuse"])
        XCTAssertTrue(element(app, "players.onlineHeader").waitForExistence(timeout: 3))
        let all = "ivy:31,kim:/avatar/kim?v=3,hal:22,jon:5,ora:9,max:50,pat:-"
        XCTAssertTrue(waitForPictures(app, timeout: 10) { $0 == all }, "the retry's pictures: \(probe(app, "players.onlinePictures"))")
        XCTAssertEqual(probe(app, "players.cardsSent"), "ivy,kim,hal,jon,ora,max,pat|ivy,kim,hal,jon,ora,max,pat", "refused, then asked once more")
        XCTAssertFalse(element(app, "serverErrorToast").exists, "never a toast")
        sleep(3)
        XCTAssertEqual(probe(app, "players.cardsSent").split(separator: "|").count, 2, "and nothing after")
        app.terminate()
    }

    func testAServerThatNeverAnswersLeavesTheInitialsQuietly() {
        let app = openPlayers(["-uiPlayerCards", "silent"])
        XCTAssertTrue(element(app, "players.onlineHeader").waitForExistence(timeout: 3))
        sleep(3)
        XCTAssertEqual(probe(app, "players.onlinePictures"), "ivy:-,kim:-,hal:-,jon:-,ora:-,max:-,pat:-")
        XCTAssertEqual(probe(app, "players.cardsSent"), "ivy,kim,hal,jon,ora,max,pat", "asked once, never again")
        XCTAssertFalse(Fixture.alerts(app).firstMatch.exists, "never an error")
        // the rows still open profiles
        let kim = element(app, "online.kim")
        Fixture.openPlayerRow(kim)
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5))
        app.terminate()
    }

    func testTypingANameShowsResultsAndARowOpensTheProfile() {
        let app = openPlayers()
        type(app, "ki")
        let kim = element(app, "players.result.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5), "results as you type")
        XCTAssertEqual(kim.shownText, "kim, online", "the online dot, spoken")
        XCTAssertEqual(element(app, "players.result.kimberly").shownText, "kimberly", "offline: no dot")
        XCTAssertTrue(element(app, "players.result.kip").exists)
        XCTAssertFalse(element(app, "players.result.ora").exists, "only matches")
        XCTAssertFalse(element(app, "players.onlineHeader").exists, "the online list gives way to the results")
        app.typeText("m")
        XCTAssertTrue(element(app, "players.result.kimberly").waitForExistence(timeout: 3))
        sleep(1)
        XCTAssertFalse(element(app, "players.result.kip").exists, "the latest query's results")
        shot("players-results")
        // the keyboard down, then the row
        if app.keyboards.firstMatch.exists { Fixture.scroll(app, up: false, velocity: .slow, swiping: app) }
        reveal(app, kim)
        Fixture.openPlayerRow(kim)
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "a result opens the profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "kim")
        assertProfileInspectorOnMac(app, "kim")
        XCTAssertTrue(Fixture.profileStats(app).waitForExistence(timeout: 5))
        shot("players-profile")
        app.terminate()
    }

    func testNothingFoundThenClearedShowsTheOnlineListAgain() {
        let app = openPlayers()
        type(app, "zzz")
        let none = element(app, "players.noResults")
        XCTAssertTrue(none.waitForExistence(timeout: 5))
        XCTAssertEqual(none.shownText, noResults("zzz"))
        clear(app)
        XCTAssertTrue(element(app, "players.onlineHeader").waitForExistence(timeout: 3), "an empty field: the online list")
        XCTAssertFalse(none.exists)
        app.terminate()
    }

    /// Return in the field searches and leaves the sheet up (iOS: the keyboard's Search; the Mac:
    /// the Players window's toolbar search field, 2026-12-04).
    func testReturnSearchesAndLeavesTheSheetUp() {
        let app = openPlayers()
        type(app, "zz\n")
        sleep(1)
        XCTAssertTrue(Fixture.hasPlayers(app, within: 2), "Return leaves the Players sheet up")
        // (an iPhone: the search stays active after Return, and its bar shows the field and its
        // close button in place of the title row and Done, as on main; seen 2026-12-03)
        let none = element(app, "players.noResults")
        XCTAssertTrue(none.waitForExistence(timeout: 5), "Return searches")
        XCTAssertEqual(none.shownText, noResults("zz"))
        XCTAssertEqual(searchField(app).value as? String, "zz", "the field keeps what was typed")
        app.terminate()
    }

    /// My own result opens my profile, as anyone's (owner 2026-11-28), with no Report or Block.
    func testMyOwnResultOpensMyProfile() {
        let app = openPlayers()
        type(app, "ivy")
        let me = element(app, "players.result.ivy")
        XCTAssertTrue(me.waitForExistence(timeout: 5), "my own result is a row like the others")
        XCTAssertEqual(me.shownText, "ivy, you, online")
        if app.keyboards.firstMatch.exists { Fixture.scroll(app, up: false, velocity: .slow, swiping: app) }
        reveal(app, me)
        Fixture.openPlayerRow(me)
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "my result opens my profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "ivy")
        assertProfileInspectorOnMac(app, "ivy")
        XCTAssertTrue(Fixture.profileStats(app).waitForExistence(timeout: 5), "my stats load")
        XCTAssertFalse(element(app, "profile.report").exists, "no Report for myself")
        XCTAssertFalse(element(app, "profile.block").exists, "no Block for myself")
        shot("players-own-result-profile")
        app.terminate()
    }

    /// My own online row opens my profile (owner 2026-11-28), with no Report or Block.
    func testMyOwnOnlineRowOpensMyProfile() {
        let app = openPlayers()
        let me = element(app, "online.ivy")
        XCTAssertTrue(me.waitForExistence(timeout: 5), "my own row is a row like the others")
        reveal(app, me)
        Fixture.openPlayerRow(me)
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "my row opens my profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "ivy")
        assertProfileInspectorOnMac(app, "ivy")
        XCTAssertTrue(Fixture.profileStats(app).waitForExistence(timeout: 5), "my stats load")
        XCTAssertFalse(element(app, "profile.report").exists, "no Report for myself")
        XCTAssertFalse(element(app, "profile.block").exists, "no Block for myself")
        shot("players-own-row-profile")
        app.terminate()
    }

    /// The Mac (2026-12-04): a row's profile is the window's inspector, which follows the
    /// selection while open (a click on another row shows that player), closes and opens again by
    /// the toolbar's Hide / Show Profile, and leaves the Players window up.
    func testTheMacProfileInspectorFollowsTheSelectionAndItsToggle() throws {
        try XCTSkipUnless(Fixture.isMac, "the Mac's inspector (iOS: the profile sheet, the tests above)")
        #if os(macOS)
        let app = openPlayers()
        let kim = element(app, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        Fixture.openPlayerRow(kim)
        assertProfileInspectorOnMac(app, "kim")
        shot("players-mac-profile-inspector")
        // a click on another row: the inspector follows the selection
        let ora = element(app, "online.ora")
        reveal(app, ora)
        ora.click()
        XCTAssertTrue(Fixture.hasProfile(app, "ora", within: 3), "the inspector follows the selection to ora")
        XCTAssertEqual(element(app, "profile.name").shownText, "ora")
        assertProfileInspectorOnMac(app, "ora")
        // the toolbar's toggle hides it, and shows the selected player again
        let toggle = app.windows["players"].descendants(matching: .any)["profile.inspectorToggle"].firstMatch
        XCTAssertTrue(toggle.exists, "the toolbar's inspector toggle")
        XCTAssertEqual(toggle.label, "Hide Profile")
        toggle.click()
        XCTAssertTrue(element(app, "playerProfile").waitForNonExistence(timeout: 3), "Hide Profile closes the inspector")
        XCTAssertTrue(Fixture.hasPlayers(app, within: 2), "the Players window stays")
        XCTAssertEqual(toggle.label, "Show Profile")
        toggle.click()
        assertProfileInspectorOnMac(app, "ora")
        app.terminate()
        #endif
    }

    /// The Mac's Players window (owner 2026-12-04, "doesn't feel like native macOS design
    /// language"): a system List. A click on a row selects it and opens the profile inspector on
    /// it (owner 2026-12-05, "single click is more appropriate"; a double click until then); the
    /// context menu's View Profile opens it too; the window closes by its close button and the
    /// main room stays usable meanwhile (no sheet).
    func testTheMacListOpensTheProfileOnAClickOrItsMenu() throws {
        try XCTSkipUnless(Fixture.isMac, "the Mac's window (iOS: a row is a button, the tests above)")
        #if os(macOS)
        let app = openPlayers()
        XCTAssertTrue(Fixture.sheetTitles(app).isEmpty, "a window, not a sheet over the main room")
        XCTAssertTrue(app.windows["players"].searchFields.firstMatch.waitForExistence(timeout: 3), "the search field in the window's toolbar")
        let kim = element(app, "online.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        kim.click()
        assertProfileInspectorOnMac(app, "kim")
        shot("players-mac-selected")
        Fixture.closeProfile(app)
        XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 2), "Hide Profile closes it")
        let hal = element(app, "online.hal")
        hal.rightClick()
        let view = app.menuItems["View Profile"].firstMatch
        XCTAssertTrue(view.waitForExistence(timeout: 3), "the row's context menu")
        shot("players-mac-context-menu")
        view.click()
        assertProfileInspectorOnMac(app, "hal")
        XCTAssertEqual(element(app, "profile.name").shownText, "hal")
        Fixture.closePlayers(app)
        XCTAssertFalse(Fixture.hasPlayers(app, within: 0), "the close button closes the window")
        XCTAssertTrue(app.windows["players"].waitForNonExistence(timeout: 3))
        app.terminate()
        #endif
    }

    /// "No players found" (iOS), or the Mac window's empty state's description for `query`.
    private func noResults(_ query: String) -> String {
        Fixture.isMac ? "No username matches \u{201C}\(query)\u{201D}." : "No players found"
    }

    func testOfflineIsAQuietLine() {
        let app = openPlayers(["-uiPlayerSearch", "offline"])
        type(app, "kim")
        let line = element(app, "players.unavailable")
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertEqual(line.shownText, "Search is available once you're connected.")
        XCTAssertFalse(Fixture.alerts(app).firstMatch.exists, "never an error alert")
        // typing on: the line stays, never blank, never "Searching..."
        for letter in ["b", "e", "r"] {
            app.typeText(letter)
            XCTAssertTrue(line.exists, "the line stays at \(letter)")
            XCTAssertFalse(element(app, "players.searching").exists, "no spinner with no search to send")
        }
        sleep(1)
        XCTAssertTrue(line.exists)
        XCTAssertFalse(element(app, "players.searching").exists)
        app.terminate()
    }

    func testASlowSearchShowsItIsWorking() {
        let app = openPlayers(["-uiPlayerSearch", "slow"])
        type(app, "kim")
        XCTAssertTrue(element(app, "players.searching").waitForExistence(timeout: 2), "a spinner once it waits")
        XCTAssertTrue(element(app, "players.result.kim").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "players.searching").exists)
        app.terminate()
    }

    // MARK: - Leaderboard avatars

    private func openLeaderboard(_ size: [String]? = nil) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: size ?? typeSize, env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        let trophy = StatsUITests.trophy(app)
        XCTAssertTrue(trophy.waitForExistence(timeout: 5))
        trophy.tap()
        XCTAssertTrue(element(app, "leaderboard.row.kim").waitForExistence(timeout: 8), "the leaderboard's rows")
        return app
    }

    /// Each row's avatar target (in its row's points) from the fixture probe.
    private func avatarTargets(_ app: XCUIApplication) -> [String: CGRect] {
        let probe = element(app, "leaderboard.avatarTargets")
        guard probe.waitForExistence(timeout: 3), let value = probe.value as? String, !value.isEmpty else { return [:] }
        var out: [String: CGRect] = [:]
        for part in value.split(separator: ";") {
            guard let colon = part.lastIndex(of: ":") else { continue }
            let n = part[part.index(after: colon)...].split(separator: " ").compactMap { Double($0) }
            guard n.count == 4 else { continue }
            out[String(part[..<colon])] = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
        }
        return out
    }

    /// A tap at `point` in `element`'s own points.
    private func tap(_ element: XCUIElement, at point: CGPoint) {
        element.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
    }

    func testTheLeaderboardAvatarOpensAProfileAndTheRowStillExpands() {
        let app = openLeaderboard()
        #if os(macOS)
        macLeaderboardProfiles(app)
        #else
        let row = element(app, "leaderboard.row.kim")
        let targets = avatarTargets(app)
        guard let kim = targets["kim"] else { return XCTFail("no avatar target for kim: \(targets)") }
        XCTAssertNotNil(targets["ivy"], "my own row offers my profile too")
        XCTAssertNil(targets["Population"], "nor the population row")
        XCTAssertGreaterThanOrEqual(kim.width, 44, "a 44 pt target")
        XCTAssertGreaterThanOrEqual(kim.height, 44)
        let rowFrame = row.frame
        let isTable = element(app, "leaderboard.sort.winRate").exists
        if ProcessInfo.processInfo.environment["BAB_TYPE_SIZE"]?.contains("Accessibility") == true && !isTable {
            // the row stacks its stats under the name: the target is the name's line only
            XCTAssertLessThan(kim.maxY, rowFrame.height - 20, "the stats under the avatar are not the target")
        } else {
            XCTAssertEqual(kim.height, rowFrame.height, accuracy: 1, "the row's full height")
        }
        XCTAssertTrue(CGRect(origin: .zero, size: rowFrame.size).insetBy(dx: -1, dy: -1).contains(kim), "inside the row: \(kim) in \(rowFrame)")
        XCTAssertLessThan(kim.minX, rowFrame.width / 3, "over the avatar's column, near the leading edge")

        // the avatar: kim's profile
        tap(row, at: CGPoint(x: kim.midX, y: kim.midY))
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "the avatar opens the profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "kim")
        XCTAssertFalse(element(app, "leaderboard.details.kim").exists, "the avatar tap did not expand the row")
        shot("leaderboard-avatar-profile")
        element(app, "profile.close").tap()
        XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 2))

        // the rest of the row: expands as before (the list; the iPad's table has no expansion)
        tap(row, at: CGPoint(x: rowFrame.width - 40, y: rowFrame.height / 2))
        if isTable {
            XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 2), "the table row's body opens nothing")
        } else {
            XCTAssertTrue(element(app, "leaderboard.details.kim").waitForExistence(timeout: 3), "the row body still expands")
            XCTAssertFalse(element(app, "profile.name").exists)
            // and folds again from the same spot
            tap(row, at: CGPoint(x: rowFrame.width - 40, y: rowFrame.height / 2))
            sleep(1)
            XCTAssertFalse(element(app, "leaderboard.details.kim").exists, "folds again")
        }
        // my own row's avatar opens my profile (owner 2026-11-28), with no Report or Block
        let me = element(app, "leaderboard.row.ivy")
        reveal(app, me, in: element(app, "leaderboard.list"))
        guard let mine = avatarTargets(app)["ivy"] else { return XCTFail("no avatar target for my row") }
        tap(me, at: CGPoint(x: mine.midX, y: mine.midY))
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "my own avatar opens my profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "ivy")
        XCTAssertFalse(element(app, "profile.report").exists, "no Report for myself")
        XCTAssertFalse(element(app, "profile.block").exists, "no Block for myself")
        XCTAssertFalse(element(app, "leaderboard.details.ivy").exists, "the avatar tap did not expand my row")
        app.terminate()
        #endif
    }

    #if os(macOS)
    /// The Mac's Leaderboard is a native Table (2026-12-04): no avatar target. A row's double
    /// click, Return and its context menu's View Profile open the profile in the Stats window's
    /// inspector, which follows the selection; my own row too (no Report or Block); the
    /// population row is no player.
    private func macLeaderboardProfiles(_ app: XCUIApplication) {
        XCTAssertFalse(element(app, "leaderboard.avatarTargets").exists, "no avatar targets on the Mac's table")
        let kim = element(app, "leaderboard.row.kim")
        kim.doubleClick()
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "a double click opens the profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "kim")
        assertProfileInspectorOnMac(app, "kim", window: "stats", list: "leaderboard.list")
        shot("leaderboard-doubleclick-profile")
        Fixture.closeProfile(app)
        XCTAssertTrue(element(app, "profile.name").waitForNonExistence(timeout: 3))

        // my own row from its context menu, with no Report or Block
        let me = element(app, "leaderboard.row.ivy")
        Fixture.openContextMenu(me)
        let item = Fixture.menuItem(app, "View Profile")
        XCTAssertTrue(item.waitForExistence(timeout: 3), "the row's context menu offers View Profile")
        item.tap()
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "my own row opens my profile")
        XCTAssertTrue(Fixture.hasProfile(app, "ivy", within: 3))
        assertProfileInspectorOnMac(app, "ivy", window: "stats", list: "leaderboard.list")
        XCTAssertFalse(element(app, "profile.report").exists, "no Report for myself")
        XCTAssertFalse(element(app, "profile.block").exists, "no Block for myself")

        // while open it follows the selection: a click on kim's row
        kim.click()
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 3), "the inspector follows the selection")
        // the population row: no player
        let population = element(app, "leaderboard.row.population")
        population.click()
        XCTAssertTrue(element(app, "profile.notFound").waitForExistence(timeout: 3), "the population row is no player")
        Fixture.closeProfile(app)
        XCTAssertFalse(element(app, "profile.notFound").waitForExistence(timeout: 1))

        // a click on the row opens it again (since 2026-12-05; Return then lands on an open inspector)
        kim.click()
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "Return opens the selected row's profile")
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 3))
        Fixture.closeProfile(app)
        XCTAssertTrue(element(app, "profile.name").waitForNonExistence(timeout: 3))

        // the population row opens nothing and offers nothing
        population.doubleClick()
        XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 2), "the population row opens no profile")
        XCTAssertFalse(element(app, "playerProfile").exists)
        Fixture.openContextMenu(population)
        XCTAssertFalse(Fixture.menuItem(app, "View Profile").waitForExistence(timeout: 1), "nor offers one")
        app.typeKey(.escape, modifierFlags: [])
        app.terminate()
    }
    #endif

    /// Accessibility sizes stack each row's stats under the name (on every device: the table
    /// is never used there). A tap on those stats, under the avatar, still expands the row.
    func testAtAccessibilitySizesTheStatsUnderTheAvatarStillExpandTheRow() {
        let app = openLeaderboard(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertFalse(element(app, "leaderboard.sort.winRate").exists, "the list, not the table")
        // the first row, on screen without a scroll on every device (the open Duo's screen is
        // short, and XCUITest's window points there differ from the app's)
        let name = "Christopher Johnson1"
        let row = element(app, "leaderboard.row.\(name)")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        guard let target = avatarTargets(app)[name] else { return XCTFail("no avatar target for \(name)") }
        let rowFrame = row.frame
        XCTAssertGreaterThanOrEqual(target.width, 44)
        XCTAssertGreaterThanOrEqual(target.height, 44)
        XCTAssertLessThan(target.maxY, rowFrame.height - 20, "the target is the name's line: \(target) in \(rowFrame)")
        shot("leaderboard-ax5")
        // the stats, straight under the avatar: the row expands, no profile
        tap(row, at: CGPoint(x: target.midX, y: (target.maxY + rowFrame.height) / 2))
        XCTAssertTrue(element(app, "leaderboard.details.\(name)").waitForExistence(timeout: 3), "the stats under the avatar expand the row")
        XCTAssertFalse(element(app, "profile.name").exists, "no profile from the stats")
        shot("leaderboard-ax5-stats-expand")
        // the avatar itself still opens the profile
        tap(row, at: CGPoint(x: target.midX, y: target.midY))
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "the avatar opens the profile")
        XCTAssertEqual(element(app, "profile.name").shownText, name)
        app.terminate()
    }

    /// The row stays one element (the "View profile" action and the expand hint are checked in
    /// PlayerSearchTests: XCUITest cannot read them).
    func testTheLeaderboardRowStaysOneElement() {
        let app = openLeaderboard()
        let row = element(app, "leaderboard.row.kim")
        XCTAssertEqual(row.shownText, "Rank 2, kim", "one element, as before")
        // the clear target adds no element of its own: nothing but the row is named kim
        let named = app.descendants(matching: .any).matching(Fixture.predicate("label CONTAINS[c] 'kim'"))
            .allElementsBoundByIndex.filter { $0.exists && $0.identifier.hasPrefix("leaderboard") }
        XCTAssertEqual(Set(named.map(\.identifier)), ["leaderboard.row.kim"])
        app.terminate()
    }
}
