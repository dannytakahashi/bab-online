import XCTest

/// The main room's Stats sheet in fixture mode (`-uiFixture main-room`; the replies come from
/// UIFixture+Stats, `-uiStats` picks them): the Leaderboard tab with the web's columns, sort
/// and population row, the Records tab with the web's periods and labels, and the loading,
/// empty, error, rate-limited and failed-refresh states. Runs on any device: the leaderboard's
/// table and the records' cards follow the width the sheet gets (the iPad and the open Duo the
/// table and the cards side by side, phones and the closed Duo the list and one card at a time).
final class StatsUITests: XCTestCase {
    override func setUpWithError() throws {
        // the Mac has no Dynamic Type: the text-size tests cannot apply there (its refresh is the
        // toolbar's Refresh, so the failed refresh runs there too)
        try MacUIGuard.require(self, [(.textSize, ["testLargeTypeUsesTheList", "testRecordsSuperlativesLargeType"])])
    }

    override func setUp() {
        continueAfterFailure = false
    }

    /// The main room's trophy, which opens this sheet.
    static func trophy(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(Fixture.predicate("identifier == %@ OR label == %@", "mainRoom.leaderboard", "Leaderboard")).firstMatch
    }

    private func openStats(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        #if os(iOS)
        // a run for a Duo pose (TEST_RUNNER_BAB_POSE) checks the simulator is in it
        if let expected = ProcessInfo.processInfo.environment["BAB_POSE"], !expected.isEmpty {
            XCTAssertEqual(Fixture.poseName(Fixture.probe(app, "ui.pose")), expected, "the simulator is not in the expected pose")
        }
        #endif
        // the trophy (owner 2026-11-26: "the trophy could be for the leaderboard/records")
        let stats = Self.trophy(app)
        XCTAssertTrue(stats.waitForExistence(timeout: 5))
        stats.tap()
        // titled by the tab on screen, Leaderboard at first (review of PR #438: not "Stats")
        XCTAssertTrue(tabsControl(app).waitForExistence(timeout: 5), "the trophy opens the Stats sheet (the Mac: its window)")
        let tab = pickedTab(app)
        XCTAssertTrue(Fixture.hasStats(app, tab, within: 2), "the sheet is titled by its tab, \(tab)")
        XCTAssertFalse(Fixture.hasStats(app, "Stats"), "never \"Stats\" under the Leaderboard button")
        return app
    }

    /// The Stats tabs: iOS the sheet's segmented control (in the bar's centre, or a row under it
    /// at accessibility sizes); macOS the Stats window's toolbar, a segmented control in its
    /// centre (a radio group to XCUITest).
    private func tabsControl(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        return app.radioGroups["stats.tabs"]
        #else
        return app.segmentedPickers["stats.tabs"]
        #endif
    }

    /// Shows `title`'s tab (Leaderboard / Records).
    private func selectTab(_ app: XCUIApplication, _ title: String) {
        #if os(macOS)
        tabsControl(app).radioButtons[title].click()
        #else
        app.segmentedPickers["stats.tabs"].segments[title].tap()
        #endif
    }

    /// Whether `title`'s tab is the one shown.
    private func isPickedTab(_ app: XCUIApplication, _ title: String) -> Bool {
        #if os(macOS)
        return tabsControl(app).radioButtons[title].isPickedSegment
        #else
        return app.segmentedPickers["stats.tabs"].segments[title].isPickedSegment
        #endif
    }

    /// The tab shown, by its title ("-" for none).
    private func pickedTab(_ app: XCUIApplication) -> String {
        ["Leaderboard", "Records"].first { isPickedTab(app, $0) } ?? "-"
    }

    /// The games counted (Human games / Bot games / All games): iOS the bar's filter menu (its
    /// label "Games counted, Human games": a bar button drops an accessibility value); macOS the
    /// Stats window toolbar's pop-up button (its value the choice).
    static func scopeControl(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        return app.windows["stats"].popUpButtons["stats.scope"].firstMatch
        #else
        return app.buttons["stats.scope"].firstMatch
        #endif
    }

    private func scopeControl(_ app: XCUIApplication) -> XCUIElement { Self.scopeControl(app) }

    /// A choice's words on this platform: iOS "Bot games", the Mac's menus "Bot Games".
    static func scopeTitle(_ spoken: String) -> String {
        #if os(macOS)
        return spoken.replacingOccurrences(of: " games", with: " Games")
        #else
        return spoken
        #endif
    }

    /// The choice shown, by its iOS words ("Human games"): the filter's label after "Games
    /// counted, " (the Mac: the pop-up's value).
    static func pickedScope(_ app: XCUIApplication) -> String {
        #if os(macOS)
        let v = (scopeControl(app).value as? String) ?? ""
        return v.replacingOccurrences(of: " Games", with: " games")
        #else
        let label = scopeControl(app).label
        let prefix = "Games counted, "
        return label.hasPrefix(prefix) ? String(label.dropFirst(prefix.count)) : ""
        #endif
    }

    /// Opens the games menu (the bar's filter; the Mac's pop-up) and returns `spoken`'s item.
    @discardableResult
    static func openScopeMenu(_ app: XCUIApplication, _ spoken: String, from control: XCUIElement? = nil) -> XCUIElement {
        let opener = control ?? scopeControl(app)
        XCTAssertTrue(opener.waitForExistence(timeout: 5), "the games menu's button")
        #if os(macOS)
        opener.click()
        let item = app.windows["stats"].menuItems[scopeTitle(spoken)].firstMatch
        #else
        opener.tap()
        let item = app.buttons[spoken].firstMatch
        #endif
        XCTAssertTrue(item.waitForExistence(timeout: 3), "the menu's \(spoken)")
        return item
    }

    /// Picks `spoken` (Human games / Bot games / All games) from the games menu.
    static func chooseScope(_ app: XCUIApplication, _ spoken: String, from control: XCUIElement? = nil) {
        let item = openScopeMenu(app, spoken, from: control)
        #if os(macOS)
        item.click()
        #else
        item.tap()
        #endif
        let picked = NSPredicate { _, _ in pickedScope(app) == spoken }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: picked, object: nil)], timeout: 3), .completed,
                       "\(spoken) chosen (shows \(pickedScope(app)))")
    }

    private func chooseScope(_ app: XCUIApplication, _ spoken: String) { Self.chooseScope(app, spoken) }

    /// The Stats panel's close: the sheet's Close (iOS), the window's close button (macOS).
    private func closeStats(_ app: XCUIApplication) {
        Fixture.panelClose(app, "stats.close", window: "stats").tap()
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// Row identifiers top to bottom.
    private func rowOrder(_ app: XCUIApplication) -> [String] {
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'leaderboard.row.'"))
            .allElementsBoundByIndex.filter { $0.exists && $0.hasLaidOutFrame }
        var seen = Set<String>()
        return rows.sorted { $0.frame.minY < $1.frame.minY }.compactMap {
            let id = String($0.identifier.dropFirst("leaderboard.row.".count))
            return seen.insert(id).inserted ? id : nil
        }
    }

    private func isTable(_ app: XCUIApplication) -> Bool {
        Fixture.isMac || element(app, "leaderboard.sort.winRate").exists
    }

    #if os(macOS)
    /// The Mac's Leaderboard is a native Table (2026-12-04): a stat column's header, by its title.
    /// Clicked at its middle (AppKit's hit test on the header view answers the header view, so
    /// XCUITest calls the column's button not hittable though a click sorts: AdminPanelUITests).
    private func clickHeader(_ app: XCUIApplication, _ title: String) {
        let header = app.windows["stats"].buttons[title].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 3), "the \(title) column's header")
        header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// A Records row (`records.<period>.<id>`) or header, scrolled into the table's view: a
    /// Table makes only the rows in sight, so one further down (or up) exists once scrolled to.
    @discardableResult
    private func revealRecord(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let e = element(app, id)
        let list = element(app, "records.list")
        for step in 0..<20 {
            if e.exists, e.isHittable { break }
            if e.exists {
                Fixture.scroll(app, toward: e)
            } else {
                // down first, then back up past the top
                Fixture.macScroll(list, by: step < 6 ? -220 : 220)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        return e
    }
    #endif

    /// Sorts by `column` the way the layout offers it: a header tap, or the menu.
    private func sort(_ app: XCUIApplication, _ column: String, title: String) {
        #if os(macOS)
        clickHeader(app, title)
        sleep(1)
        return
        #else
        if isTable(app) {
            element(app, "leaderboard.sort.\(column)").tap()
        } else {
            element(app, "leaderboard.sortMenu").tap()
            let item = Fixture.menuItem(app, title)
            XCTAssertTrue(item.waitForExistence(timeout: 3), "menu item \(title)")
            item.tap()
        }
        sleep(1)
        #endif
    }

    private func flipOrder(_ app: XCUIApplication, _ column: String, title: String) {
        #if os(macOS)
        clickHeader(app, title)
        #else
        if isTable(app) { element(app, "leaderboard.sort.\(column)").tap() } else { element(app, "leaderboard.sortOrder").tap() }
        #endif
        sleep(1)
    }

    /// Shows `title`'s card: a segment tap where one card fits across (phones), else nothing
    /// (every card is on screen).
    private func showPeriod(_ app: XCUIApplication, _ title: String) {
        let picker = app.segmentedPickers["records.periods"]
        if picker.exists {
            picker.segments[title].tap()
            XCTAssertTrue(picker.segments[title].isPickedSegment, title)
        }
    }

    /// The Records tab has its data on screen: a period card (every layout shows one).
    @discardableResult
    private func waitForRecords(_ app: XCUIApplication, timeout: TimeInterval = 5) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'records.period.'"))
            .firstMatch.waitForExistence(timeout: timeout)
    }

    /// The game count shown for `period` (allTime / thisYear / thisMonth): one card at a time
    /// shows the selected period's under the control ("records.total"; `title` is selected
    /// first), side by side or stacked cards each show their own ("records.count.<period>").
    /// nil when no count is shown for it.
    private func countLabel(_ app: XCUIApplication, _ period: String, title: String) -> String? {
        if app.segmentedPickers["records.periods"].exists {
            showPeriod(app, title)
            let line = element(app, "records.total")
            return line.waitForExistence(timeout: 2) ? line.shownText : nil
        }
        #if os(macOS)
        // the period's header may be out of the table's view: scrolled to by its title
        revealRecord(app, "records.period.\(period)")
        #endif
        let line = element(app, "records.count.\(period)")
        return line.exists ? line.shownText : nil
    }

    /// Waits until the All Time count reads `label` (a reply landing after a scope switch).
    private func waitForAllTimeCount(_ app: XCUIApplication, _ label: String, timeout: TimeInterval = 5) -> Bool {
        app.descendants(matching: .any)
            .matching(Fixture.predicate("(identifier == 'records.total' OR identifier == 'records.count.allTime') AND label == %@", label))
            .firstMatch.waitForExistence(timeout: timeout)
    }

    /// Keeps a screenshot in the result (and as a PNG in `TEST_RUNNER_BAB_SHOTS`, if set). The
    /// open Duo lights its inner display, the last screen (`TEST_RUNNER_BAB_POSE`).
    private func keepScreenshot(_ app: XCUIApplication, _ name: String) {
        let pose = ProcessInfo.processInfo.environment["BAB_POSE"] ?? ""
        let screen = pose.isEmpty || pose == "closed" ? XCUIScreen.main : (XCUIScreen.screens.last ?? XCUIScreen.main)
        let image = screen.screenshot()
        let shot = XCTAttachment(screenshot: image)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        if let dir = ProcessInfo.processInfo.environment["BAB_SHOTS"], !dir.isEmpty {
            try? image.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func testLeaderboardRowsColumnsAndSort() {
        let app = openStats()
        XCTAssertTrue(isPickedTab(app, "Leaderboard"), "Leaderboard is the first tab")
        XCTAssertTrue(Fixture.hasStats(app, "Leaderboard"), "the trophy's word is the sheet's title")
        XCTAssertTrue(element(app, "leaderboard.row.kim").waitForExistence(timeout: 5), "rows from the reply")
        keepScreenshot(app, "stats-leaderboard")
        if Fixture.isPad {
            XCTAssertTrue(isTable(app), "the iPad shows the eight-column table")
        }
        // the server's order is win rate descending; the population row sits among the players,
        // unranked; a row with only a name is kept (zeros), a row without one dropped
        XCTAssertEqual(Array(rowOrder(app).prefix(5)), ["Christopher Johnson1", "kim", "ivy", "max", "population"])
        XCTAssertTrue(element(app, "leaderboard.row.pat").exists, "a row with only its name")
        XCTAssertEqual(element(app, "leaderboard.row.population").shownText, "Population average")
        XCTAssertEqual(element(app, "leaderboard.row.kim").shownText, "Rank 2, kim")
        XCTAssertEqual(element(app, "leaderboard.row.ivy").shownText, "Rank 3, ivy, you", "the signed-in player")
        XCTAssertEqual(element(app, "leaderboard.row.hal").shownText, "Rank 5, hal", "the population row takes no rank")

        // Set % sorts ascending first (the web's defaultAscending), a second tap flips it
        sort(app, "setRate", title: "Set %")
        XCTAssertEqual(rowOrder(app).first, "pat", "set rate ascending: 0.0% first")
        flipOrder(app, "setRate", title: "Set %")
        XCTAssertEqual(rowOrder(app).first, "jon", "set rate descending: 17.8% first")
        // Games sorts descending first
        sort(app, "gamesPlayed", title: "Games")
        XCTAssertEqual(rowOrder(app).first, "ivy", "games descending: 51 first")

        if Fixture.isMac {
            // the default window holds every column: Avg HSI, the last, inside the window (it sat
            // past the edge behind a horizontal scroller at the first 916 pt width)
            let hsi = element(app, "leaderboard.cell.kim.avgHSI"), window = Fixture.statsPanel(app).frame
            XCTAssertTrue(hsi.exists, "the Avg HSI cell")
            XCTAssertTrue(window.contains(hsi.frame), "Avg HSI \(hsi.frame) inside the window \(window)")
            XCTAssertEqual(hsi.shownText, "Hand strength index 7.7")
            // a native Table (2026-12-04): a cell per stat, each read with its column's name
            XCTAssertEqual(element(app, "leaderboard.cell.kim.tricksPerBid").shownText, "Tricks per bid 1.05")
            XCTAssertEqual(element(app, "leaderboard.cell.kim.winRate").shownText, "Win rate 64.3%")
            XCTAssertEqual(element(app, "leaderboard.cell.population.gamesPlayed").shownText, "Games played 27")
        } else if isTable(app) {
            XCTAssertTrue(element(app, "leaderboard.sort.gamesPlayed").isSelected, "the sorted header is selected")
            // each header sits over its column: the rows' cells end 24 pt in from the list's
            // edge (the card's 16 pt inset, the row's own 8 pt), and so must the last header;
            // the first starts where the eight equal columns start
            let list = element(app, "leaderboard.list").frame
            let first = element(app, "leaderboard.sort.gamesPlayed").frame, last = element(app, "leaderboard.sort.avgHSI").frame
            XCTAssertEqual(last.maxX, list.maxX - 24, accuracy: 1, "HSI header over its column (\(last) in \(list))")
            XCTAssertEqual(first.minX, last.maxX - first.width * 8, accuracy: 1, "Games header over its column")
            XCTAssertTrue(element(app, "leaderboard.row.kim").value.map { "\($0)" }?.contains("Tricks per bid 1.05") == true)
        } else {
            // a list row expands to every column
            element(app, "leaderboard.row.kim").tap()
            let details = element(app, "leaderboard.details.kim")
            XCTAssertTrue(details.waitForExistence(timeout: 3), "the row expands")
            for label in ["Games played 42", "Win rate 64.3%", "Points per game 225.0", "Bids per game 12.4",
                          "Tricks per bid 1.05", "Set rate 11.2%", "Drag 58.1", "Hand strength index 7.7"] {
                XCTAssertTrue(app.descendants(matching: .any).matching(Fixture.predicate("label == %@", label)).count > 0, label)
            }
            keepScreenshot(app, "stats-leaderboard-expanded")
        }
        app.terminate()
    }

    func testRecordsTab() {
        #if os(macOS)
        macRecordsTab()
        #else
        let app = openStats()
        selectTab(app, "Records")
        XCTAssertTrue(waitForRecords(app))
        XCTAssertTrue(Fixture.hasStats(app, "Records", within: 2), "the title follows the tab")
        XCTAssertFalse(Fixture.hasStats(app, "Leaderboard"))
        XCTAssertTrue(waitForAllTimeCount(app, "1,234 games played"), "All Time's count")
        let picker = app.segmentedPickers["records.periods"]
        // The layout follows the width the tab gets, never the device (RecordsView.columns: as many
        // 230 pt cards as fit at the default text size, at most three). One across (phones, the
        // closed Duo) shows the period picker; two or three across (the iPad, the open Duo at about
        // 951 pt, a Mac window) every card. Keyed off the idiom, this failed on the open Duo, a
        // phone as wide as a small iPad (2026-12-02). "records.list" is the full-width scroll view
        // whose width RecordsView feeds to `columns(for:)`.
        let width = element(app, "records.list").frame.width
        let oneAcross = width < 508  // (width - 2 * 16 + 16) / (230 + 16) < 2
        if Fixture.isPad { XCTAssertFalse(oneAcross, "the iPad fits more than one card (\(width) pt)") }
        if oneAcross {
            XCTAssertTrue(picker.exists, "one card across shows one period at a time (\(width) pt)")
            XCTAssertTrue(picker.segments["All Time"].isPickedSegment, "All Time first, as the web")
            XCTAssertFalse(element(app, "records.period.thisMonth").exists, "one card at a time")
        } else {
            XCTAssertFalse(picker.exists, "cards side by side: no picker (\(width) pt)")
            for period in ["allTime", "thisYear", "thisMonth"] {
                XCTAssertTrue(element(app, "records.period.\(period)").exists, period)
            }
        }
        let allTime = element(app, "records.period.allTime")
        // one card at a time: the control names the period and the card opens with its count;
        // side by side each card keeps its title over its count
        // by label: untitled, the count's accessibility value is the period's name
        XCTAssertEqual(allTime.staticTexts.matching(Fixture.predicate("label == %@", "All Time")).firstMatch.exists, !oneAcross,
                       "the card's title only beside the others")
        if oneAcross {
            let total = element(app, "records.total")
            XCTAssertTrue(total.exists && total.frame.minY >= allTime.frame.minY && total.frame.maxY <= allTime.frame.maxY,
                          "the count is the card's header line")
            XCTAssertEqual(total.value as? String, "All Time", "the card's one heading names its period to VoiceOver")
        }
        XCTAssertEqual(allTime.descendants(matching: .any)["records.Highest Score"].shownText, "Highest Score, 610 pts, kim & ora")
        XCTAssertEqual(allTime.descendants(matching: .any)["records.Lowest Score"].shownText, "Lowest Score, -240 pts, jon & pat")
        XCTAssertEqual(allTime.descendants(matching: .any)["records.Biggest Win"].shownText,
                       "Biggest Win, 705 pt margin, 610 - -95, winners kim & ora, losers pat & hal")
        XCTAssertEqual(allTime.descendants(matching: .any)["records.Least Bags"].shownText, "Least Bags, 0 bags, jon & hal")
        keepScreenshot(app, "stats-records")
        // superlatives (additive 2026-11-20): under the records, rendered from the reply alone
        XCTAssertTrue(allTime.descendants(matching: .any)["records.superlatives"].exists, "the Superlatives header")
        XCTAssertEqual(allTime.descendants(matching: .any)["records.superlative.bagBoy"].shownText, "Bag Boy, kim, 2.4 bags a game")
        XCTAssertEqual(allTime.descendants(matching: .any)["records.superlative.helpFromFriends"].shownText,
                       "A little help from my friends, ivy, 37 /help uses")
        XCTAssertFalse(allTime.descendants(matching: .any)["records.superlative.botFriends"].exists, "absent from the reply")
        XCTAssertEqual(allTime.descendants(matching: .any)["records.superlative.luckyBuck"].shownText, "Lucky Buck, kim, 3 wins in 7 cuts",
                       "a title the app has no code for shows as the server sent it")
        let anchor = allTime.descendants(matching: .any)["records.superlative.anchor"]
        for _ in 0..<4 where !anchor.isHittable { element(app, "records.list").swipeUp() }
        keepScreenshot(app, "stats-records-superlatives")
        element(app, "records.list").swipeDown()
        element(app, "records.list").swipeDown()
        // owner 2026-11-14: each period says its own count (the one total never changed)
        XCTAssertEqual(countLabel(app, "thisYear", title: "This Year"), "317 games played")
        if picker.exists { keepScreenshot(app, "stats-records-this-year") }
        XCTAssertEqual(countLabel(app, "thisMonth", title: "This Month"), "0 games played")
        XCTAssertEqual(countLabel(app, "allTime", title: "All Time"), "1,234 games played")
        showPeriod(app, "This Year")
        let thisYear = element(app, "records.period.thisYear")
        XCTAssertEqual(thisYear.descendants(matching: .any)["records.Most Bags"].shownText, "Most Bags, no games yet",
                       "legacy games have no bag records")
        XCTAssertEqual(thisYear.descendants(matching: .any)["records.superlative.bagBoy"].shownText,
                       "Bag Boy, hal, kim, ned, 2.1 bags a game (+2 more)", "a tie: names joined with commas")
        if picker.exists {
            let yearAnchor = thisYear.descendants(matching: .any)["records.superlative.anchor"]
            for _ in 0..<4 where !yearAnchor.isHittable { element(app, "records.list").swipeUp() }
            keepScreenshot(app, "stats-records-this-year-superlatives")
            element(app, "records.list").swipeDown()
            element(app, "records.list").swipeDown()
        }
        showPeriod(app, "This Month")
        let thisMonth = element(app, "records.period.thisMonth")
        XCTAssertFalse(thisMonth.descendants(matching: .any)["records.superlatives"].exists, "no games: no Superlatives section")
        XCTAssertEqual(thisMonth.staticTexts.matching(Fixture.predicate("label == %@", "This Month")).firstMatch.exists, !picker.exists,
                       "titled only beside the others")
        XCTAssertTrue(thisMonth.staticTexts["No games yet"].exists, "a period without games")
        if picker.exists { keepScreenshot(app, "stats-records-this-month") }
        // the tab (and the period) is kept for the session
        closeStats(app)
        XCTAssertTrue(Fixture.statsPanel(app).waitForNonExistence(timeout: 5))
        Self.trophy(app).tap()
        XCTAssertTrue(waitForRecords(app), "reopens on Records")
        if picker.exists {
            XCTAssertTrue(picker.segments["This Month"].isPickedSegment, "and on the period last shown")
            XCTAssertEqual(element(app, "records.total").shownText, "0 games played", "with that period's count")
        }
        app.terminate()
        #endif
    }

    #if os(macOS)
    /// The Mac's Records (2026-12-04): one native Table in grouped sections, a period's records
    /// (its count in the header) then its superlatives; each row one label with the iOS card's
    /// words, `records.<period>.<label>` / `records.<period>.superlative.<id>`.
    private func macRecordsTab() {
        let app = openStats()
        selectTab(app, "Records")
        XCTAssertTrue(waitForRecords(app))
        XCTAssertTrue(isPickedTab(app, "Records"))
        XCTAssertTrue(Fixture.hasStats(app, "Records", within: 2), "the title follows the tab")
        XCTAssertFalse(Fixture.hasStats(app, "Leaderboard"))
        XCTAssertTrue(waitForAllTimeCount(app, "1,234 games played"), "All Time's count, in its header")
        XCTAssertFalse(app.radioGroups["records.periods"].exists, "every period in one table: no period control")
        XCTAssertEqual(element(app, "records.period.allTime").shownText, "All Time")
        for (id, label) in [("Highest Score", "Highest Score, 610 pts, kim & ora"),
                            ("Lowest Score", "Lowest Score, -240 pts, jon & pat"),
                            ("Biggest Win", "Biggest Win, 705 pt margin, 610 - -95, winners kim & ora, losers pat & hal"),
                            ("Least Bags", "Least Bags, 0 bags, jon & hal")] {
            XCTAssertEqual(revealRecord(app, "records.allTime.\(id)").shownText, label)
        }
        keepScreenshot(app, "stats-records")
        // superlatives (additive 2026-11-20): their own section after the period's records
        XCTAssertEqual(revealRecord(app, "records.allTime.superlatives").shownText, "All Time Superlatives")
        XCTAssertEqual(revealRecord(app, "records.allTime.superlative.bagBoy").shownText, "Bag Boy, kim, 2.4 bags a game")
        XCTAssertEqual(revealRecord(app, "records.allTime.superlative.helpFromFriends").shownText,
                       "A little help from my friends, ivy, 37 /help uses")
        XCTAssertEqual(revealRecord(app, "records.allTime.superlative.luckyBuck").shownText, "Lucky Buck, kim, 3 wins in 7 cuts",
                       "a title the app has no code for shows as the server sent it")
        XCTAssertFalse(element(app, "records.allTime.superlative.botFriends").exists, "absent from the reply")
        keepScreenshot(app, "stats-records-superlatives")
        // owner 2026-11-14: each period says its own count
        XCTAssertEqual(countLabel(app, "thisYear", title: "This Year"), "317 games played")
        XCTAssertEqual(revealRecord(app, "records.thisYear.Most Bags").shownText, "Most Bags, no games yet",
                       "legacy games have no bag records")
        XCTAssertEqual(revealRecord(app, "records.thisYear.superlative.bagBoy").shownText,
                       "Bag Boy, hal, kim, ned, 2.1 bags a game (+2 more)", "a tie: names joined with commas")
        XCTAssertEqual(countLabel(app, "thisMonth", title: "This Month"), "0 games played")
        XCTAssertEqual(revealRecord(app, "records.thisMonth.none").shownText, "No games yet", "a period without games")
        XCTAssertFalse(element(app, "records.thisMonth.superlatives").exists, "no games: no Superlatives section")
        keepScreenshot(app, "stats-records-this-month")
        XCTAssertEqual(countLabel(app, "allTime", title: "All Time"), "1,234 games played")
        // the tab is kept for the session
        closeStats(app)
        XCTAssertTrue(Fixture.statsPanel(app).waitForNonExistence(timeout: 5))
        Self.trophy(app).tap()
        XCTAssertTrue(waitForRecords(app), "reopens on Records")
        XCTAssertTrue(isPickedTab(app, "Records"))
        app.terminate()
    }
    #endif

    /// The games counted: one menu for both tabs (Human games, Bot games, All games), Human games
    /// first with the filter unfilled and no line, each scope's numbers (UIFixture+Stats), the
    /// "Showing ..." line and its Change (iOS), the choice kept across launches.
    func testScopePicker() {
        var app = openStats()
        let scope = scopeControl(app)
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertEqual(Self.pickedScope(app), "Human games", "Human games by default")
        XCTAssertTrue(element(app, "leaderboard.row.ivy").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "stats.showing").exists, "no line at the default")
        keepScreenshot(app, "stats-scope-humans")
        // the menu holds the three choices in their full words
        Self.openScopeMenu(app, "Human games")
        for other in ["Bot games", "All games"] {
            #if os(macOS)
            XCTAssertTrue(app.windows["stats"].menuItems[Self.scopeTitle(other)].exists, other)
            #else
            XCTAssertTrue(app.buttons[other].exists, other)
            #endif
        }
        keepScreenshot(app, "stats-scope-menu")
        #if os(macOS)
        app.typeKey(.escape, modifierFlags: [])
        #else
        app.buttons["Human games"].firstMatch.tap()
        #endif

        chooseScope(app, "Bot games")
        XCTAssertTrue(element(app, "leaderboard.row.ora").waitForExistence(timeout: 5), "the bot-game rows")
        XCTAssertFalse(element(app, "leaderboard.row.ivy").exists, "no human-game row under Bots")
        #if os(iOS)
        XCTAssertEqual(element(app, "stats.showing").shownText, "Showing bot games", "one line says what is shown")
        #endif
        keepScreenshot(app, "stats-scope-bots")
        selectTab(app, "Records")
        XCTAssertTrue(waitForRecords(app))
        XCTAssertEqual(Self.pickedScope(app), "Bot games", "one choice for both tabs")
        XCTAssertTrue(waitForAllTimeCount(app, "6 games played"))
        XCTAssertFalse(element(app, "records.botsNote").exists, "the note is for an empty page")
        keepScreenshot(app, "stats-scope-bots-records")
        // the solo-games title appears only where the reply has it (Bots), rendered like any other
        #if os(macOS)
        // the Mac's grouped Table: each period's row has its own id, scrolled into view
        let botFriends = revealRecord(app, "records.allTime.superlative.botFriends")
        #else
        let botFriends = element(app, "records.superlative.botFriends")
        #endif
        XCTAssertEqual(botFriends.shownText, "Some of my best friends are bots, ora, 4 solo games")

        #if os(macOS)
        chooseScope(app, "All games")
        #else
        // the line's Change opens the same menu
        Self.chooseScope(app, "All games", from: element(app, "stats.scopeChange"))
        XCTAssertEqual(element(app, "stats.showing").shownText, "Showing all games")
        #endif
        XCTAssertTrue(waitForAllTimeCount(app, "1,240 games played"), "All asks again")
        XCTAssertEqual(countLabel(app, "thisYear", title: "This Year"), "323 games played")
        XCTAssertEqual(countLabel(app, "thisMonth", title: "This Month"), "6 games played")
        showPeriod(app, "All Time")
        app.terminate()

        app = Fixture.launch("main-room", extra: ["-uiStatsKeepScope", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        Self.trophy(app).tap()
        XCTAssertTrue(scopeControl(app).waitForExistence(timeout: 5))
        XCTAssertEqual(Self.pickedScope(app), "All games", "the choice is saved")
        XCTAssertTrue(element(app, "leaderboard.row.ora").waitForExistence(timeout: 5), "All's rows: human and bot games")
        XCTAssertTrue(element(app, "leaderboard.row.ivy").exists)
        app.terminate()
    }

    #if os(macOS)
    /// View > Leaderboard (Cmd-1) / Records (Cmd-2) / Games Counted while the Stats window is key
    /// (StatsCommands+macOS.swift): each moves the window's toolbar with it, and with another
    /// window key the three are greyed, never hidden (the submenu's check is StatsScopeTests').
    func testTheViewMenuSwitchesThePageAndTheGamesCounted() {
        let app = openStats()
        let view = app.menuBars.menuBarItems["View"]
        func item(_ title: String) -> XCUIElement { view.menuItems[title].firstMatch }
        func waitFor(_ what: String, timeout: TimeInterval = 5, _ condition: () -> Bool) {
            let end = Date().addingTimeInterval(timeout)
            while !condition() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
            XCTAssertTrue(condition(), what)
        }

        view.click()
        XCTAssertTrue(item("Records").waitForExistence(timeout: 3), "View > Records")
        XCTAssertTrue(item("Records").isEnabled && item("Leaderboard").isEnabled && item("Games Counted").isEnabled,
                      "enabled while the Stats window is key")
        keepScreenshot(app, "stats-view-menu")
        item("Records").click()
        waitFor("View > Records shows Records (shows \(pickedTab(app)))") { isPickedTab(app, "Records") }
        XCTAssertTrue(waitForRecords(app))
        XCTAssertTrue(Fixture.hasStats(app, "Records", within: 2), "the window's title follows")

        app.typeKey("1", modifierFlags: .command)
        waitFor("Cmd-1 shows the Leaderboard (shows \(pickedTab(app)))") { isPickedTab(app, "Leaderboard") }
        XCTAssertTrue(element(app, "leaderboard.row.ivy").waitForExistence(timeout: 5))

        view.click()
        item("Games Counted").hover()
        XCTAssertTrue(item("Bot Games").waitForExistence(timeout: 3), "View > Games Counted > Bot Games")
        item("Bot Games").click()
        waitFor("the menu's Bot Games is the toolbar's (shows \(Self.pickedScope(app)))") { Self.pickedScope(app) == "Bot games" }
        XCTAssertTrue(element(app, "leaderboard.row.ora").waitForExistence(timeout: 5), "the bot-game rows")
        XCTAssertFalse(element(app, "leaderboard.row.ivy").exists, "no human-game row")

        app.typeKey("2", modifierFlags: .command)
        waitFor("Cmd-2 shows Records (shows \(pickedTab(app)))") { isPickedTab(app, "Records") }
        XCTAssertTrue(waitForAllTimeCount(app, "6 games played"), "Records counts bot games too: one choice for both pages")

        // the main window key (a click on its toolbar's empty middle, between the trophy and
        // "online", unless the Stats window covers it; the Window menu lists no windows here):
        // the items stay, greyed
        let statsFrame = Fixture.statsPanel(app).frame
        let trophy = app.buttons["mainRoom.leaderboard"].firstMatch.frame, online = app.buttons["mainRoom.online"].firstMatch.frame
        let spot = CGPoint(x: (trophy.maxX + online.minX) / 2, y: trophy.midY)
        if online.minX > trophy.maxX + 40, !statsFrame.insetBy(dx: -4, dy: -4).contains(spot) {
            let main = Fixture.mainWindow(app), origin = main.frame.origin
            main.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: spot.x - origin.x, dy: spot.y - origin.y)).click()
        } else {
            app.typeKey("`", modifierFlags: .command)  // cycle the windows
        }
        waitFor("the Stats items grey out with the main window key") {
            view.click()
            defer { app.typeKey(.escape, modifierFlags: []) }
            return item("Records").waitForExistence(timeout: 2) && !item("Records").isEnabled
        }
        view.click()
        XCTAssertFalse(item("Leaderboard").isEnabled, "Leaderboard greyed")
        // AppKit keeps a submenu's own item enabled: its choices are the ones greyed (the saved
        // Bot Games checked, StatsMenuItems.checkedScope; the screenshot shows it)
        item("Games Counted").hover()
        XCTAssertTrue(item("Bot Games").waitForExistence(timeout: 3), "Games Counted's choices")
        for choice in ["Human Games", "Bot Games", "All Games"] {
            XCTAssertFalse(item(choice).isEnabled, "\(choice) greyed")
        }
        keepScreenshot(app, "stats-view-menu-greyed")
        app.typeKey(.escape, modifierFlags: [])
        app.terminate()
    }
    #endif

    /// A slow Humans reply (no echo, as the scoped server answers a request without a payload)
    /// that lands after the switch to Bots stays on Humans: Bots keeps its own rows, and Humans
    /// shows its rows when selected again, with no "didn't answer" error. The reply comes 6 s
    /// after the sheet asks (under the 10 s timeout): with 3 s it raced the first check on the
    /// Mac, where opening the sheet and its checks take about 3 s (failed 1 in 4 in the tart
    /// guest, 2026-12-03); the wait under Bots outlasts it from the switch on either platform.
    func testLateHumansReplyStaysOnHumans() {
        let app = openStats(["-uiStatsHumanDelay", "6"])
        let scope = scopeControl(app)
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "leaderboard.row.ivy").exists, "Humans is still waiting")
        chooseScope(app, "Bot games")
        XCTAssertTrue(element(app, "leaderboard.row.ora").waitForExistence(timeout: 5), "the bot-game rows")
        // the Humans reply lands about 6 s after the sheet opened, while Bots shows
        XCTAssertFalse(element(app, "leaderboard.row.ivy").waitForExistence(timeout: 8), "no human-game row under Bots")
        XCTAssertTrue(element(app, "leaderboard.row.ora").exists)
        chooseScope(app, "Human games")
        XCTAssertTrue(element(app, "leaderboard.row.ivy").waitForExistence(timeout: 5), "the late reply filled Humans")
        XCTAssertFalse(element(app, "leaderboard.row.ora").exists)
        XCTAssertFalse(element(app, "stats.error").exists)
        app.terminate()
    }

    /// A server from before periodGames: All Time keeps the all-time total; This Year and This
    /// Month show no count rather than the all-time one.
    func testRecordsWithoutPeriodGames() {
        let app = openStats(["-uiStats", "noPeriodGames"])
        selectTab(app, "Records")
        XCTAssertTrue(waitForRecords(app))
        XCTAssertTrue(waitForAllTimeCount(app, "1,234 games played"))
        XCTAssertNil(countLabel(app, "thisYear", title: "This Year"), "no count known for This Year")
        XCTAssertTrue(element(app, "records.period.thisYear").exists, "the records still show")
        XCTAssertNil(countLabel(app, "thisMonth", title: "This Month"))
        XCTAssertEqual(countLabel(app, "allTime", title: "All Time"), "1,234 games played")
        app.terminate()
    }

    /// Bots with no games yet: bot games count from the server update on.
    func testScopeEmptyStates() {
        let app = openStats(["-uiStats", "empty"])
        let scope = scopeControl(app)
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        chooseScope(app, "Bot games")
        XCTAssertTrue(app.staticTexts["No Bot Games Yet"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Games with bots count from this update on."].exists)
        keepScreenshot(app, "stats-scope-bots-empty")
        selectTab(app, "Records")
        XCTAssertTrue(element(app, "records.botsNote").waitForExistence(timeout: 5))
        XCTAssertTrue(waitForAllTimeCount(app, "0 games played"))
        chooseScope(app, "Human games")
        XCTAssertTrue(element(app, "records.botsNote").waitForNonExistence(timeout: 5), "no note under Humans")
        app.terminate()
    }

    func testEmptyStates() {
        let app = openStats(["-uiStats", "empty"])
        let empty = element(app, "stats.empty")
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No players have completed games yet."].exists)
        selectTab(app, "Records")
        XCTAssertTrue(waitForRecords(app))
        XCTAssertTrue(waitForAllTimeCount(app, "0 games played"))
        if app.segmentedPickers["records.periods"].exists {
            for title in ["All Time", "This Year", "This Month"] {
                showPeriod(app, title)
                XCTAssertEqual(app.staticTexts.matching(Fixture.predicate("label == %@", "No games yet")).count, 1, title)
                XCTAssertEqual(element(app, "records.total").shownText, "0 games played", title)
            }
        } else {
            XCTAssertEqual(app.staticTexts.matching(Fixture.predicate("label == %@", "No games yet")).count, 3)
        }
        app.terminate()
    }

    /// The sheet rebuilds a tab on every switch: the sort (and an expanded list row) stay.
    func testSortSurvivesATabSwitch() {
        let app = openStats()
        XCTAssertTrue(element(app, "leaderboard.row.kim").waitForExistence(timeout: 5))
        sort(app, "setRate", title: "Set %")
        XCTAssertEqual(rowOrder(app).first, "pat", "set rate ascending")
        let table = isTable(app)
        if !table {
            element(app, "leaderboard.row.kim").tap()
            XCTAssertTrue(element(app, "leaderboard.details.kim").waitForExistence(timeout: 3))
        }
        selectTab(app, "Records")
        XCTAssertTrue(waitForRecords(app))
        selectTab(app, "Leaderboard")
        XCTAssertTrue(element(app, "leaderboard.row.kim").waitForExistence(timeout: 5))
        XCTAssertEqual(rowOrder(app).first, "pat", "still sorted by set rate, ascending")
        if Fixture.isMac {
            // the Table's header shows the sort; the order above is the check
        } else if table {
            XCTAssertTrue(element(app, "leaderboard.sort.setRate").isSelected)
        } else {
            XCTAssertEqual(element(app, "leaderboard.sortMenu").value as? String, "Set rate")
            XCTAssertTrue(element(app, "leaderboard.details.kim").exists, "the expanded row stays open")
        }
        app.terminate()
    }

    func testErrorAndRateLimitedStates() {
        var app = openStats(["-uiStats", "error"])
        let error = element(app, "stats.error")
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Couldn't Load Leaderboard"].exists)
        XCTAssertTrue(app.staticTexts["Database error"].exists, "the server's message")
        XCTAssertTrue(app.buttons["Try Again"].isHittable)
        keepScreenshot(app, "stats-error")
        selectTab(app, "Records")
        XCTAssertTrue(app.staticTexts["Couldn't Load Records"].waitForExistence(timeout: 5))
        app.terminate()

        app = openStats(["-uiStats", "rateLimited"])
        XCTAssertTrue(element(app, "stats.rateLimited").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Too Many Requests"].exists)
        app.terminate()
    }

    /// No answer: the spinner, then after the 10 s timeout an error with Try Again.
    func testLoadingThenTimeout() {
        let app = openStats(["-uiStats", "silent"])
        XCTAssertTrue(element(app, "stats.loading").waitForExistence(timeout: 3), "loading state")
        XCTAssertTrue(element(app, "stats.error").waitForExistence(timeout: 15), "timeout error")
        XCTAssertTrue(app.staticTexts["The server didn't answer. Check your connection and try again."].exists)
        app.terminate()
    }

    /// A failed refresh keeps the rows and says so above them (the Mac: in a bar under them); pull
    /// to refresh asks again (the Mac: the toolbar's Refresh).
    func testFailedRefreshKeepsRows() {
        let app = openStats(["-uiStats", "refreshFail"])
        XCTAssertTrue(element(app, "leaderboard.row.kim").waitForExistence(timeout: 5))
        #if os(macOS)
        // the Mac's refresh is the window toolbar's Refresh
        app.windows["stats"].buttons["stats.refresh"].firstMatch.click()
        #else
        // a quick pull (a slow drag of the same length does not reach the refresh threshold on the iPad)
        let start = element(app, "leaderboard.list").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 500)))
        #endif
        XCTAssertTrue(element(app, "stats.refreshError").waitForExistence(timeout: 5), "the failed refresh is shown")
        XCTAssertTrue(element(app, "leaderboard.row.kim").exists, "the rows stay")
        keepScreenshot(app, "stats-refresh-failed")
        app.terminate()
    }

    /// Accessibility type: the list (never the eight-column table), every row reachable, and
    /// where the system shows the Duo's vertical bar no sheet control reaches into it.
    func testLargeTypeUsesTheList() {
        let app = openStats(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        XCTAssertTrue(element(app, "leaderboard.row.kim").waitForExistence(timeout: 5))
        XCTAssertFalse(isTable(app), "no table at accessibility sizes")
        XCTAssertTrue(element(app, "leaderboard.sortMenu").isHittable)
        keepScreenshot(app, "stats-large-type")
        // the sort bar is not pinned at these sizes: it scrolls away with the rows
        let bar = element(app, "leaderboard.sortMenu").frame.minY
        element(app, "leaderboard.list").swipeUp()
        sleep(1)
        let menu = element(app, "leaderboard.sortMenu")
        XCTAssertTrue(!menu.exists || menu.frame.minY < bar - 100, "the sort bar scrolled with the rows")
        app.terminate()
    }

    /// The Records tab at the largest accessibility size: the cards stack (no period control) and
    /// every superlative row is reachable, inside the window's width (it wraps, never runs off
    /// the side) and keeps its one VoiceOver label.
    func testRecordsSuperlativesLargeType() {
        let app = openStats(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        selectTab(app, "Records")
        XCTAssertTrue(waitForRecords(app))
        XCTAssertFalse(app.segmentedPickers["records.periods"].exists, "accessibility sizes stack the cards")
        let window = app.windows.firstMatch.frame
        let allTime = element(app, "records.period.allTime")
        let expected = [
            ("bagBoy", "Bag Boy, kim, 2.4 bags a game"),
            ("luckyDuck", "Lucky Duck, ora, 141.2 avg HSI"),
            ("cursed", "Cursed, jon, 98.7 avg HSI"),
            ("helpFromFriends", "A little help from my friends, ivy, 37 /help uses"),
            ("anchor", "Anchor, hal, 31% of hands set"),
            // the Cut for a buck title (1.2.7 server), drawn generically like the rest
            ("luckyBuck", "Lucky Buck, kim, 3 wins in 7 cuts"),
        ]
        var shot = false
        for (id, label) in expected {
            let row = allTime.descendants(matching: .any)["records.superlative.\(id)"]
            for _ in 0..<12 where !row.isHittable { element(app, "records.list").swipeUp() }
            XCTAssertTrue(row.isHittable, "\(id) reachable")
            XCTAssertEqual(row.shownText, label)
            XCTAssertGreaterThanOrEqual(row.frame.minX, window.minX, "\(id) inside the window")
            XCTAssertLessThanOrEqual(row.frame.maxX, window.maxX, "\(id) inside the window")
            if id == "helpFromFriends", !shot { keepScreenshot(app, "stats-records-superlatives-ax5"); shot = true }
        }
        let tie = element(app, "records.period.thisYear").descendants(matching: .any)["records.superlative.bagBoy"]
        for _ in 0..<12 where !tie.isHittable { element(app, "records.list").swipeUp() }
        XCTAssertEqual(tie.shownText, "Bag Boy, hal, kim, ned, 2.1 bags a game (+2 more)")
        XCTAssertLessThanOrEqual(tie.frame.maxX, window.maxX)
        // short drags until the whole tie (names and the wrapped detail) is on screen for the shot
        let list = element(app, "records.list")
        for _ in 0..<6 where tie.frame.maxY > window.maxY - 40 {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            Fixture.dragScroll(list, from: start, to: start.withOffset(CGVector(dx: 0, dy: -220)))
        }
        keepScreenshot(app, "stats-records-superlatives-ax5-tie")
        app.terminate()
    }

    /// The sheet's controls stay out of the vertical bar's column (the Duo closed / open landscape).
    func testSheetClearOfVerticalBar() throws {
        try MacUIGuard.skipOnMac(.device)  // a Mac has no vertical bar: Stats is its own window
        let app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        sleep(1)
        let pose = Fixture.probe(app, "ui.pose")  // read before the sheet covers the probes
        Self.trophy(app).tap()
        XCTAssertTrue(element(app, "leaderboard.row.kim").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["stats.close"].isHittable, "the close button")
        XCTAssertTrue(Self.scopeControl(app).isHittable, "the games filter")
        guard let edge = pose.split(separator: " ").last, edge != "-", pose.contains(" vbar "),
              let size = Fixture.windowSize(pose), let insets = Fixture.insets(pose) else { app.terminate(); return }
        let column: ClosedRange<CGFloat> = edge == "leading" ? 0...insets.left : (size.width - insets.right)...size.width
        keepScreenshot(app, "stats-vbar")
        // the main room's own bar items stay in the column beside the sheet (LobbyControlsTests)
        let barItems = ["New Game", "online", "Account settings"]
        // where the system puts the sheet's toolbar in the vertical bar (the closed Duo) the games
        // filter sits there under the close button; elsewhere (a page sheet with its own bar) neither does
        let close = app.buttons["stats.close"].frame, filter = Self.scopeControl(app).frame
        let inColumn = { (f: CGRect) in f.maxX > column.lowerBound + 1 && f.minX < column.upperBound - 1 }
        if inColumn(close) {
            XCTAssertTrue(inColumn(filter) && filter.minY >= close.maxY, "the filter in the bar under the close button (\(filter), close \(close))")
        }
        let sheetBarItems = inColumn(close) ? ["stats.close", "stats.scope"] : ["stats.close"]
        for e in app.buttons.allElementsBoundByIndex where e.exists && !e.frame.isEmpty && !sheetBarItems.contains(e.identifier)
            && e.identifier != "mainRoom.leaderboard" && !barItems.contains(where: { e.shownText.contains($0) }) {
            let f = e.frame
            XCTAssertFalse(f.maxX > column.lowerBound + 1 && f.minX < column.upperBound - 1,
                           "\(e.shownText) at \(f) reaches into the vertical bar \(column)")
        }
        app.terminate()
    }
}
