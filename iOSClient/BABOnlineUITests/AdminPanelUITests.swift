import XCTest

/// The admin panel in fixture mode (`-uiFixture main-room -uiAdmin <mode>`; the replies
/// come from UIFixture+Admin, which keeps a small roster in memory and changes it the way
/// the server does). Covers the entry (admins only), every section, the confirmations
/// (yes / no alerts, a name typed exactly, the rename's two fields), a refusal staying in
/// its sheet, the one-time reset link, forbidden and self-removal closing the panel, and no
/// answer, the main room header's Admin button, and a reset link whose answer lands on
/// another section. Each state is also saved as a kept screenshot attachment `admin-<name>`
/// (export with iOSClient/scripts/ios-screenshots.sh). Runs on any device.
final class AdminPanelUITests: XCTestCase {
    override func setUpWithError() throws {
        // the Mac has no Dynamic Type: the text-size tests cannot apply there
        try MacUIGuard.require(self, .textSize, for: ["testAccessibilityTypeSize"])
    }

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "admin-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func launch(_ mode: String?, extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: (mode.map { ["-uiAdmin", $0] } ?? []) + extra)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        return app
    }

    /// The toast sits over the main room's header: a tap dismisses it.
    private func dismissToast(_ app: XCUIApplication) {
        for id in ["serverErrorToast", "infoToast"] {
            let toast = element(app, id)
            if toast.exists { toast.tap() }
            _ = toast.waitForNonExistence(timeout: 3)
        }
    }

    /// The gear, at the account's own rows (`account.changePassword`): the iOS Settings sheet's
    /// top level, the Mac's Settings > Account. Neither has an Admin row (owner 2026-12-18).
    private func openAccount(_ app: XCUIApplication) {
        XCTAssertTrue(Fixture.openAccountPane(app), "Settings, at the account's rows")
    }

    /// The Admin entry: the main room's shield (`mainRoom.admin`), the one entry on every
    /// platform (the header's on iOS, the toolbar's on the Mac).
    private func adminEntry(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["mainRoom.admin"].firstMatch
    }

    /// Main room -> the Admin entry (`adminEntry`) -> the panel.
    @discardableResult
    private func openAdmin(_ mode: String = "ok", extra: [String] = []) -> XCUIApplication {
        let app = launch(mode, extra: extra)
        let entry = adminEntry(app)
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "an admin has the Admin entry")
        entry.tap()
        XCTAssertTrue(Fixture.hasAdmin(app, within: 8), "the Admin entry opens the panel")
        return app
    }

    /// Scrolls the top-most sheet's list in short drags until `e` is built and can be tapped
    /// (lists build their rows lazily, and a long swipe on a small window can pass a row by);
    /// `towardTop` scrolls back up to a row the list has dropped above the visible part.
    ///
    /// The drag runs in the list's leading inset, where no row has a control, and above the
    /// keyboard. A swipe from the window's centre (as this used to do) starts on whatever is
    /// there: on the iPhone Duo, after Preview merge with the keyboard still up, that is the
    /// focused "merge these accounts" field, and the drag moves its text cursor instead of
    /// scrolling, so the confirm row was never built.
    ///
    /// macOS: hittable is not enough. An outline row laid out below the Admin window's bottom
    /// edge (the merge's confirm field at y 1142 under a window ending at 930, 2026-12-03) is
    /// "hittable", and the tap then lands outside the window and gives the field no focus, so
    /// the element must also lie inside the window that holds it. (Since then the Merge section
    /// is a stack on the Mac, `AdminForm`, whose rows have their real frames; the check stays
    /// for the sections that are Lists.)
    ///
    /// The loop stops at the first check that finds `e` in view: a `for ... where` (as this was)
    /// runs the check on every pass even after it holds, `drags` checks of several queries
    /// each (about 0.9 s on the Mac), some 20 s per reveal for nothing (2026-12-03).
    private func reveal(_ app: XCUIApplication, _ e: XCUIElement, towardTop: Bool = false, drags: Int = 24) {
        for _ in 0..<drags {
            if inView(app, e) { return }
            scrollList(app, towardTop: towardTop, toward: e)
        }
    }

    private func inView(_ app: XCUIApplication, _ e: XCUIElement) -> Bool {
        guard e.exists, e.isHittable else { return false }
        #if os(macOS)
        guard let f = (try? e.firstMatch.snapshot())?.frame, f.width > 2, f.height > 2 else { return false }
        let w = Fixture.visibleFrame(app, holding: e)
        return f.minY >= w.minY - 1 && f.maxY <= w.maxY + 1
        #else
        return true
        #endif
    }

    private func scrollList(_ app: XCUIApplication, towardTop: Bool, toward e: XCUIElement? = nil) {
        #if os(macOS)
        // the Admin window's scroll view (a List is an outline there, and windows.firstMatch
        // can be the main room's)
        Fixture.scroll(app, up: !towardTop, velocity: .slow, toward: e)
        return
        #else
        let window = app.windows.firstMatch
        // sheets are in the main window, after what they cover: the last list is the top-most
        let lists = window.collectionViews.allElementsBoundByIndex.filter { !$0.frame.isEmpty }
        guard let list = lists.last else {
            // (macOS: a List is an outline, not a collection view, so always this way)
            Fixture.scroll(app, up: !towardTop, velocity: .slow, toward: e)
            return
        }
        let frame = list.frame
        var bottom = frame.maxY
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, keyboard.frame.minY > frame.minY { bottom = min(bottom, keyboard.frame.minY) }
        let x = frame.minX + 6
        let low = frame.minY + (bottom - frame.minY) * 0.8, high = frame.minY + (bottom - frame.minY) * 0.2
        let origin = list.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: x - frame.minX, dy: (towardTop ? high : low) - frame.minY))
        let to = origin.withOffset(CGVector(dx: x - frame.minX, dy: (towardTop ? low : high) - frame.minY))
        // held before the lift: no fling past a row, and no pull that dismisses the sheet
        Fixture.dragScroll(list, from: from, to: to, velocity: .slow, hold: 0.2)
        #endif
    }

    private func status(_ app: XCUIApplication) -> String {
        let s = element(app, "admin.status")
        return s.waitForExistence(timeout: 5) ? s.label : "<no status>"
    }

    private func waitForStatus(_ app: XCUIApplication, containing text: String, timeout: TimeInterval = 6) {
        let s = app.staticTexts.matching(Fixture.predicate("identifier == 'admin.status' AND label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(s.waitForExistence(timeout: timeout), "status containing \"\(text)\"; it says: \(status(app))")
    }

    private func selectTab(_ app: XCUIApplication, _ title: String) {
        #if os(macOS)
        // the Mac's Admin window: a sidebar of sections (AdminWindow+macOS)
        let segment = app.windows["admin"].staticTexts["admin.sidebar.\(title.lowercased())"]
        #else
        let segment = app.segmentedPickers["admin.tabs"].segments[title]
        #endif
        XCTAssertTrue(segment.waitForExistence(timeout: 5), "tab \(title)")
        segment.tap()
    }

    /// The panel's Close: the sheet's button; on the Mac the Admin window's close button.
    private func closeButton(_ app: XCUIApplication) -> XCUIElement {
        Fixture.panelClose(app, "admin.close", window: "admin")
    }

    /// A text field by identifier; on the Mac the Players filter is the system search field
    /// (MacSearchField, an NSSearchField: a search field to XCUITest).
    private static func field(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        #if os(macOS)
        if id == "admin.players.filter" { return app.searchFields[id].firstMatch }
        #endif
        return app.textFields[id].firstMatch
    }

    private func type(_ app: XCUIApplication, _ id: String, _ text: String, replacing: Bool = false) {
        let field = Self.field(app, id)
        // a long sheet builds its lower rows only once they are scrolled to, and a short one
        // (the closed Duo, with the keyboard up) may have scrolled a field above its top
        if !(field.waitForExistence(timeout: 3) && inView(app, field)) {
            reveal(app, field)
            if !inView(app, field) { reveal(app, field, towardTop: true) }
        }
        XCTAssertTrue(field.exists, id)
        field.tap()
        #if os(macOS)
        // a grouped Form's field (Merge) right-aligns its text, so a click in its middle puts the
        // caret before the text and deletes would remove nothing: select it all, type over it
        if replacing, let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
            field.typeKey("a", modifierFlags: .command)
        }
        #else
        if replacing, let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        #endif
        field.typeText(text)
    }

    /// Narrows the Players list to `name` (rows are built lazily; this brings one on screen).
    private func filterPlayers(_ app: XCUIApplication, _ name: String) {
        XCTAssertTrue(element(app, "admin.players.count").waitForExistence(timeout: 8), "the list loaded")
        type(app, "admin.players.filter", name, replacing: true)
    }

    private func openMenu(_ app: XCUIApplication, _ name: String, item: String) {
        #if os(macOS)
        // the Mac's Players table: a row's actions are its context menu (AdminPlayersTable)
        let row = element(app, "admin.player.\(name)")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "row of \(name)")
        Fixture.openContextMenu(row)
        #else
        let menu = app.buttons["admin.player.menu.\(name)"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "menu of \(name)")
        menu.tap()
        #endif
        let entry = Fixture.menuItem(app, item)
        XCTAssertTrue(entry.waitForExistence(timeout: 3), "menu item \(item)")
        entry.tap()
    }

    /// The Mac's Players table has a cell per column (`admin.player.<name>.<cell>`: games,
    /// botGames, lastSeen, note, and online for the green dot); iOS has one row element.
    private func cell(_ app: XCUIApplication, _ name: String, _ cell: String) -> XCUIElement {
        element(app, "admin.player.\(name).\(cell)")
    }

    /// Admins: Remove admin… (iOS: the row's button; the Mac: the row's context menu).
    private func removeAdmin(_ app: XCUIApplication, _ name: String) {
        #if os(macOS)
        let row = element(app, "admin.admins.row.\(name)")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "admin row \(name)")
        Fixture.openContextMenu(row)
        let entry = Fixture.menuItem(app, "Remove admin…")
        XCTAssertTrue(entry.waitForExistence(timeout: 3), "Remove admin…")
        entry.tap()
        #else
        app.buttons["admin.admins.remove.\(name)"].tap()
        #endif
    }

    // MARK: - Entry

    func testNonAdminsHaveNoAdminEntry() {
        let app = launch(nil)
        openAccount(app)
        reveal(app, app.buttons["account.changePassword"])
        XCTAssertTrue(app.buttons["account.changePassword"].waitForExistence(timeout: 3))
        XCTAssertFalse(element(app, "account.admin").exists, "no Admin row in Settings")
        XCTAssertFalse(app.buttons["mainRoom.admin"].exists, "nor the header's button")
    }

    /// The panel and each of its sheets close by the system's icon (`SheetCloseButton`), which
    /// the closed Duo's vertical bar holds; a text Close / Cancel / Done stayed in the sheet's
    /// own navigation bar, the panel's at its top left (owner 2026-12-18). Each one still closes
    /// its sheet. iOS only: the Mac's Admin window and sheets keep their own buttons.
    func testThePanelAndItsSheetsCloseByTheIcon() throws {
        try MacUIGuard.skipOnMac(.device)
        let app = launch("ok")
        // the pose before any sheet covers the probe (TEST_RUNNER_BAB_POSE, as GameHistoryUITests)
        if let expected = ProcessInfo.processInfo.environment["BAB_POSE"] {
            XCTAssertEqual(Fixture.poseName(Fixture.probe(app, "ui.pose")), expected, "the simulator is not in the expected pose")
        }
        XCTAssertTrue(adminEntry(app).waitForExistence(timeout: 5))
        adminEntry(app).tap()
        XCTAssertTrue(Fixture.hasAdmin(app, within: 8), "the Admin entry opens the panel")
        Fixture.assertSheetCloseIsTheIcon(app, "admin.close", label: "Close admin panel")
        shot(app, "close-panel")

        filterPlayers(app, "alan2")
        openMenu(app, "alan2", item: "Rename…")
        XCTAssertTrue(Fixture.hasSheet(app, "Rename alan2", within: 5))
        shot(app, "close-rename")
        Fixture.assertSheetCloseIsTheIcon(app, "admin.rename.close", label: "Cancel").tap()
        XCTAssertTrue(app.navigationBars["Rename alan2"].waitForNonExistence(timeout: 5), "the icon closes the rename")

        filterPlayers(app, "pat")
        openMenu(app, "pat", item: "Delete account…")
        XCTAssertTrue(element(app, "admin.confirm.title").waitForExistence(timeout: 5))
        shot(app, "close-confirm")
        Fixture.assertSheetCloseIsTheIcon(app, "admin.confirm.close", label: "Cancel").tap()
        XCTAssertTrue(app.buttons["admin.confirm.submit"].waitForNonExistence(timeout: 5), "the icon closes the confirmation")
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("admin:deleteAccount:pat"), "nothing was sent")

        filterPlayers(app, "kim")
        openMenu(app, "kim", item: "Reset link")
        XCTAssertTrue(element(app, "admin.resetLink.url").waitForExistence(timeout: 5), "the link's sheet")
        shot(app, "close-reset-link")
        Fixture.assertSheetCloseIsTheIcon(app, "admin.resetLink.done").tap()
        XCTAssertTrue(element(app, "admin.resetLink.url").waitForNonExistence(timeout: 5), "the icon closes the link's sheet")

        Fixture.assertSheetCloseIsTheIcon(app, "admin.close", label: "Close admin panel").tap()
        XCTAssertTrue(Fixture.adminPanel(app).waitForNonExistence(timeout: 5), "the icon closes the panel")
    }

    // MARK: - Players

    func testPlayersListFilterSortAndResetLink() {
        let app = openAdmin()
        let count = element(app, "admin.players.count")
        XCTAssertTrue(count.waitForExistence(timeout: 8))
        // (the Mac: the window's subtitle, read from its DEBUG probe)
        XCTAssertEqual(count.shownText, Fixture.isMac ? "13 accounts" : "13 accounts.")
        // newest first: the top rows
        let first = element(app, "admin.player.AlanB")
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        #if os(macOS)
        XCTAssertEqual(cell(app, "AlanB", "games").shownText, "1")
        XCTAssertEqual(cell(app, "AlanB", "botGames").shownText, "1")
        XCTAssertTrue(cell(app, "ghost", "note").shownText.contains("deleted, name held until"), "a held name says so")
        #else
        XCTAssertTrue(first.shownText.contains("Games 1"), first.shownText)
        XCTAssertTrue(first.shownText.contains("Bot games 1"), first.shownText)
        XCTAssertTrue(element(app, "admin.player.ghost").shownText.contains("deleted, name held until"), "a held name says so")
        #endif
        shot(app, "players")

        // sort by player name: Alan first, then alan2
        #if os(macOS)
        // the Player column's header (a sort button of the table's header)
        let header = app.windows["admin"].buttons["Player"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 3), "the Player column's header")
        // a click at its middle: AppKit's accessibility hit test on the table's header view
        // answers the header view, not the column's button, so XCUITest calls the button not
        // hittable though a click on it sorts (VM 2026-12-04)
        header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        #else
        element(app, "admin.players.sortMenu").tap()
        Fixture.menuItem(app, "Player").tap()
        #endif
        let alan = element(app, "admin.player.Alan"), alan2 = element(app, "admin.player.alan2")
        XCTAssertTrue(alan.waitForExistence(timeout: 3))
        XCTAssertLessThan(alan.frame.minY, alan2.frame.minY)
        XCTAssertLessThan(alan2.frame.minY, element(app, "admin.player.AlanB").frame.minY)

        // filter: the name, or the account a tombstone points at
        filterPlayers(app, "kim")
        XCTAssertEqual(count.shownText, Fixture.isMac ? "2 of 13 accounts" : "2 of 13 accounts match \"kim\".")
        let kim = element(app, "admin.player.kim")
        XCTAssertTrue(kim.exists)
        #if os(macOS)
        XCTAssertTrue(cell(app, "kim", "online").exists, "the online dot")
        XCTAssertEqual(cell(app, "kim", "lastSeen").shownText, "now")
        XCTAssertEqual(cell(app, "kim2", "note").shownText, "merged into kim")
        #else
        XCTAssertTrue(kim.shownText.contains("online"), kim.shownText)
        XCTAssertTrue(kim.shownText.contains("Last seen now"), kim.shownText)
        XCTAssertTrue(element(app, "admin.player.kim2").shownText.contains("merged into kim"))
        #endif

        // the one-time link: shown once, with Copy and Share
        openMenu(app, "kim", item: "Reset link")
        let url = element(app, "admin.resetLink.url")
        XCTAssertTrue(url.waitForExistence(timeout: 5), "the link's sheet")
        // VoiceOver names the row and never reads the link (a bearer secret) aloud
        XCTAssertEqual(url.shownText, "Reset link")
        XCTAssertEqual(url.value as? String, "On screen. Use Copy or Share to pass it on.")
        XCTAssertTrue(app.staticTexts.matching(Fixture.predicate("label BEGINSWITH %@", "Shown once: copy it now. It works once, until ")).firstMatch.exists)
        XCTAssertTrue(app.buttons["admin.resetLink.share"].exists)
        shot(app, "reset-link")
        app.buttons["admin.resetLink.copy"].tap()
        XCTAssertTrue(app.staticTexts["Link copied. Text it to the player."].waitForExistence(timeout: 3))
        #if os(macOS)
        // the Mac's own sheet (AdminResetLinkSheet+macOS): one title, and Return is Done, the
        // default button
        XCTAssertEqual(element(app, "admin.resetLink.title").shownText, "Reset Link for kim")
        XCTAssertTrue(app.buttons["admin.resetLink.done"].isEnabled)
        app.typeKey(.return, modifierFlags: [])
        #else
        app.buttons["admin.resetLink.done"].tap()
        #endif
        waitForStatus(app, containing: "Reset link made for kim.")
        XCTAssertFalse(status(app).contains("reset#"), "the link is never in the status line")
        let sent = Fixture.probe(app, "fixture.sent")
        XCTAssertTrue(sent.contains("admin:createResetLink:kim"), sent)

        // a filter with no match
        filterPlayers(app, "zzzz")
        #if os(macOS)
        let empty = element(app, "admin.players.empty")
        XCTAssertTrue(empty.waitForExistence(timeout: 3))
        XCTAssertEqual(empty.shownText, "No account matches the filter.")
        #else
        XCTAssertTrue(app.staticTexts["No account matches the filter."].waitForExistence(timeout: 3))
        #endif
    }

    func testSignOutEverywhereAsksFirst() {
        let app = openAdmin()
        filterPlayers(app, "hal")
        openMenu(app, "hal", item: "Sign out everywhere…")
        let alert = Fixture.alert(app, "Sign hal out everywhere?")
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(alert.staticTexts.matching(Fixture.predicate("label CONTAINS %@", "goes back to the sign-in screen")).firstMatch.exists)
        shot(app, "confirm-sign-out")
        alert.buttons["Cancel"].tap()
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("signOutEverywhere"), "Cancel sends nothing")

        openMenu(app, "hal", item: "Sign out everywhere…")
        Fixture.alerts(app).firstMatch.buttons["Sign out everywhere"].tap()
        waitForStatus(app, containing: "hal is signed out: 2 saved session(s) revoked, 1 live connection(s) closed.")
        #if os(macOS)
        XCTAssertTrue(cell(app, "hal", "online").waitForNonExistence(timeout: 5), "the reloaded row")
        #else
        XCTAssertFalse(element(app, "admin.player.hal").shownText.contains("online"), "the reloaded row")
        #endif
    }

    func testDeleteNeedsTheExactNameAndARefusalStaysInTheSheet() {
        let app = openAdmin()
        // my own account: refused before anything is typed
        filterPlayers(app, "ivy")
        openMenu(app, "ivy", item: "Delete account…")
        waitForStatus(app, containing: "To delete your own account, use Delete account on your profile")
        XCTAssertFalse(element(app, "admin.confirm.field").exists)
        #if os(macOS)
        // a long status once raised the window content's minimum height past the window, which
        // drew the sidebar and the list above its top (AdminStatusLine); the filter is the
        // window toolbar's search field now (AdminWindow+macOS)
        let window = app.windows["admin"].frame
        XCTAssertTrue(window.contains(Self.field(app, "admin.players.filter").frame), "the filter stays in the window")
        XCTAssertTrue(window.contains(app.staticTexts["admin.sidebar.players"].frame), "the sidebar stays in the window")
        #endif

        filterPlayers(app, "hal")
        openMenu(app, "hal", item: "Delete account…")
        let submit = app.buttons["admin.confirm.submit"]
        XCTAssertTrue(element(app, "admin.confirm.title").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "admin.confirm.title").shownText, "Delete hal?")
        // the six consequences come first; the field and the button are below them
        reveal(app, submit)
        XCTAssertTrue(submit.exists)
        XCTAssertFalse(submit.isEnabled, "nothing typed")
        type(app, "admin.confirm.field", "Hal")
        XCTAssertFalse(submit.isEnabled, "capital letters count")
        type(app, "admin.confirm.field", "hal ", replacing: true)
        XCTAssertFalse(submit.isEnabled, "a trailing space counts")
        type(app, "admin.confirm.field", "hal", replacing: true)
        XCTAssertTrue(submit.isEnabled)
        shot(app, "delete-typed")
        submit.tap()
        // the fixture's hal is in a game: the server's refusal stays in the sheet
        let refusal = element(app, "admin.confirm.alert")
        XCTAssertTrue(refusal.waitForExistence(timeout: 5))
        XCTAssertTrue(refusal.shownText.contains("is in a game right now"), refusal.shownText)
        XCTAssertTrue(submit.exists, "the sheet stays open")
        shot(app, "delete-refused")
        reveal(app, app.buttons["admin.confirm.cancel"])
        app.buttons["admin.confirm.cancel"].tap()

        filterPlayers(app, "pat")
        openMenu(app, "pat", item: "Delete account…")
        type(app, "admin.confirm.field", "pat")
        // the button sits under the field, below the fold on a phone (iOS 27's taller rows put
        // the field at the bottom of an iPhone 18 Pro's sheet, the button's row not yet built)
        let patSubmit = app.buttons["admin.confirm.submit"]
        reveal(app, patSubmit)
        XCTAssertTrue(patSubmit.isEnabled, "the exact name")
        patSubmit.tap()
        waitForStatus(app, containing: "pat is deleted: 3 game record update(s) to [deleted], 1 report(s) marked, 0 live connection(s) closed.")
        XCTAssertFalse(app.buttons["admin.confirm.submit"].exists, "the sheet closed")
        XCTAssertTrue((Fixture.isMac ? cell(app, "pat", "note") : element(app, "admin.player.pat")).shownText
            .contains("deleted, name held until"), "the name is held")

        // the held name can be freed, with its own words
        openMenu(app, "pat", item: "Free name…")
        XCTAssertTrue(element(app, "admin.confirm.title").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "admin.confirm.title").shownText, "Free the name pat?")
        type(app, "admin.confirm.field", "pat")
        let freeSubmit = app.buttons["admin.confirm.submit"]
        reveal(app, freeSubmit)
        freeSubmit.tap()
        waitForStatus(app, containing: "The name pat is free again.")
    }

    func testRenameTakesTheNameTwice() {
        let app = openAdmin()
        filterPlayers(app, "alan2")
        openMenu(app, "alan2", item: "Rename…")
        let submit = app.buttons["admin.rename.submit"]
        XCTAssertTrue(Fixture.hasSheet(app, "Rename alan2", within: 5))
        reveal(app, submit)
        XCTAssertTrue(submit.exists)
        XCTAssertFalse(submit.isEnabled)
        type(app, "admin.rename.new", "kim")
        XCTAssertFalse(submit.isEnabled, "typed once")
        type(app, "admin.rename.again", "Kim")
        XCTAssertFalse(submit.isEnabled, "the second field must match exactly")
        type(app, "admin.rename.again", "kim", replacing: true)
        XCTAssertTrue(submit.isEnabled)
        // on a short screen (the closed Duo) the button's reveal left the summary above the
        // visible rows, where the list no longer builds it
        let summary = element(app, "admin.rename.summary")
        reveal(app, summary, towardTop: true)
        XCTAssertEqual(summary.shownText, "alan2 becomes kim")
        reveal(app, submit)
        submit.tap()
        let refusal = element(app, "admin.rename.alert")
        XCTAssertTrue(refusal.waitForExistence(timeout: 5))
        XCTAssertEqual(refusal.shownText, "That name is taken.")
        shot(app, "rename-refused")

        type(app, "admin.rename.new", "Alan Two", replacing: true)
        type(app, "admin.rename.again", "Alan Two", replacing: true)
        reveal(app, submit)
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        waitForStatus(app, containing: "alan2 is now called Alan Two: 1 live connection(s) signed out")
        // the old name stays as a redirect
        XCTAssertTrue(element(app, "admin.player.alan2").waitForExistence(timeout: 3))
        XCTAssertTrue((Fixture.isMac ? cell(app, "alan2", "note") : element(app, "admin.player.alan2")).shownText
            .contains("renamed to Alan Two"))

        // an unfinished rename is finished from its row
        filterPlayers(app, "max")
        XCTAssertTrue((Fixture.isMac ? cell(app, "max", "note") : element(app, "admin.player.max")).shownText
            .contains("rename unfinished"))
        openMenu(app, "max", item: "Finish rename")
        let alert = Fixture.alert(app, "Finish renaming maxx to max?")
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["Finish rename"].tap()
        waitForStatus(app, containing: "The rename of maxx to max is finished")
        #if os(macOS)
        // the finished rename clears the Merged cell, and SwiftUI leaves an empty Text out of
        // the tree: the note goes away rather than changing its words
        let maxNote = cell(app, "max", "note")
        let unfinished = Date().addingTimeInterval(5)
        while maxNote.exists && maxNote.shownText.contains("rename unfinished") && Date() < unfinished {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertTrue(!maxNote.exists || !maxNote.shownText.contains("rename unfinished"))
        #else
        XCTAssertFalse(element(app, "admin.player.max").shownText.contains("rename unfinished"))
        #endif
    }

    // MARK: - Reports

    func testReportsResolveWithANote() {
        let app = openAdmin()
        selectTab(app, "Reports")
        let first = String(format: "%024x", 9001)
        XCTAssertTrue(app.buttons["admin.report.resolve.\(first)"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Abusive chat"].exists)
        shot(app, "reports")
        let note = app.descendants(matching: .any)["admin.report.note.\(first)"].firstMatch
        note.tap()
        note.typeText("Warned in chat")
        app.buttons["admin.report.resolve.\(first)"].tap()
        waitForStatus(app, containing: "Report resolved.")
        XCTAssertFalse(app.buttons["admin.report.resolve.\(first)"].exists, "a closed report leaves the open list")

        #if os(macOS)
        // the window toolbar's segmented control (a radio group to XCUITest)
        app.radioGroups["admin.reports.filter"].radioButtons["All"].tap()
        #else
        app.segmentedPickers["admin.reports.filter"].segments["All"].tap()
        #endif
        let resolution = element(app, "admin.report.resolution.\(first)")
        XCTAssertTrue(resolution.waitForExistence(timeout: 5))
        XCTAssertTrue(resolution.shownText.hasPrefix("Resolved by ivy "), resolution.shownText)
        XCTAssertTrue(resolution.shownText.hasSuffix(": Warned in chat"), resolution.shownText)

        // the reported name opens that player under Players
        #if os(macOS)
        // (the Mac: the selected report's details hold it; the other report kept the selection)
        element(app, "admin.report.\(first)").tap()
        XCTAssertTrue(element(app, "admin.report.player.\(first)").waitForExistence(timeout: 3))
        #endif
        element(app, "admin.report.player.\(first)").tap()
        XCTAssertTrue(element(app, "admin.player.hal").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "admin.players.count").shownText,
                       Fixture.isMac ? "1 of 13 accounts" : "1 of 13 accounts match \"hal\".")
    }

    // MARK: - Admins

    func testAdminsRemoveAndRemovingMyselfClosesThePanel() {
        let app = openAdmin()
        selectTab(app, "Admins")
        let me = element(app, "admin.admins.row.ivy")
        XCTAssertTrue(me.waitForExistence(timeout: 8))
        XCTAssertTrue(me.shownText.contains("ivy (you)"), me.shownText)
        XCTAssertTrue(element(app, "admin.admins.row.jon").exists)
        shot(app, "admins")

        removeAdmin(app, "jon")
        let alert = Fixture.alert(app, "Remove jon's admin?")
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(alert.staticTexts["jon loses access to this panel at once."].exists)
        alert.buttons["Remove admin"].tap()
        waitForStatus(app, containing: "jon is no longer an admin.")
        XCTAssertFalse(element(app, "admin.admins.row.jon").exists)

        // the only admin left cannot remove themselves
        removeAdmin(app, "ivy")
        XCTAssertTrue(Fixture.alert(app, "Remove ivy's admin?").staticTexts["You will lose access to this panel at once."].waitForExistence(timeout: 3))
        Fixture.alerts(app).firstMatch.buttons["Remove admin"].tap()
        waitForStatus(app, containing: "\"ivy\" is the only admin. Make someone else an admin first.")
        XCTAssertTrue(Fixture.hasAdmin(app))

        // with another admin, removing myself closes the panel and hides the entry
        selectTab(app, "Players")
        filterPlayers(app, "kim")
        openMenu(app, "kim", item: "Make admin…")
        XCTAssertTrue(Fixture.alert(app, "Make kim an admin?").waitForExistence(timeout: 3))
        Fixture.alerts(app).firstMatch.buttons["Make admin"].tap()
        waitForStatus(app, containing: "kim is now an admin.")
        filterPlayers(app, "ivy")
        openMenu(app, "ivy", item: "Remove admin…")
        Fixture.alerts(app).firstMatch.buttons["Remove admin"].tap()
        // news I asked for: the info toast (toast audit 2026-11-18), not the refusal's
        let toast = element(app, "infoToast")
        XCTAssertTrue(toast.waitForExistence(timeout: 8))
        XCTAssertTrue(toast.shownText.contains("You are no longer an admin."), toast.shownText)
        XCTAssertTrue(Fixture.adminPanel(app).waitForNonExistence(timeout: 5), "the panel closed")
        dismissToast(app)
        XCTAssertFalse(app.buttons["mainRoom.admin"].exists, "the main room's shield is gone")
        openAccount(app)
        reveal(app, app.buttons["account.changePassword"])
        XCTAssertFalse(element(app, "account.admin").exists, "and no Admin row in Settings")
    }

    // MARK: - The header's entry, and a slow reset link

    func testTheMainRoomHeaderOpensThePanelForAdmins() {
        let app = launch("ok")
        let entry = app.buttons["mainRoom.admin"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "an admin's main room has the Admin button (the web's header)")
        XCTAssertEqual(entry.shownText, "Admin")
        shot(app, "header-entry")
        entry.tap()
        XCTAssertTrue(Fixture.hasAdmin(app, within: 8))
        XCTAssertTrue(element(app, "admin.players.count").waitForExistence(timeout: 8))
        closeButton(app).tap()
        // (on the Mac the main room's button never left: the panel is a window beside it)
        XCTAssertTrue(Fixture.adminPanel(app).waitForNonExistence(timeout: 5), "Close closed the panel")
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
    }

    /// The link's answer lands after the section changed: its sheet still comes up (the
    /// server has cancelled the player's earlier link by then), the panel cannot be closed
    /// while it is on its way, and the link is back after the app left the front.
    func testAResetLinkThatArrivesOnAnotherSectionIsStillShown() {
        let app = openAdmin(extra: ["-uiAdminLinkDelay", "8"])
        filterPlayers(app, "kim")
        openMenu(app, "kim", item: "Reset link")
        XCTAssertFalse(closeButton(app).isEnabled, "a change on its way: Close waits")
        #if os(macOS)
        // the row's context menu: every action off while the link is on its way
        Fixture.openContextMenu(element(app, "admin.player.kim"))
        let again = Fixture.menuItem(app, "Reset link")
        XCTAssertTrue(again.waitForExistence(timeout: 3))
        XCTAssertFalse(again.isEnabled, "no second link, no other dialog meanwhile")
        app.typeKey(.escape, modifierFlags: [])
        #else
        XCTAssertFalse(app.buttons["admin.player.menu.kim"].firstMatch.isEnabled, "no second link, no other dialog meanwhile")
        #endif
        selectTab(app, "Audit")
        let url = element(app, "admin.resetLink.url")
        XCTAssertTrue(url.waitForExistence(timeout: 20), "the link's sheet over the Audit section")
        shot(app, "reset-link-other-section")
        // shown once: only Done closes it, never a tap beside the sheet (the iPad) or a swipe
        // (the Mac: the Admin window's own top, never the main window's, whose toolbar (PR4b)
        // holds New Game's menu there)
        let beside = Fixture.isMac ? app.windows["admin"].firstMatch : Fixture.screen(app)
        beside.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)).tap()
        Fixture.scroll(app, up: false, velocity: .fast, swiping: app)
        XCTAssertTrue(url.waitForExistence(timeout: 3), "still there")
        #if os(macOS)
        // nor Escape: the Mac sheet has no cancel action, only Done
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(url.waitForExistence(timeout: 3), "Escape leaves it up")
        #endif

        Fixture.pressHome()
        app.activate()
        XCTAssertTrue(url.waitForExistence(timeout: 10), "in front again: the link is shown again")
        XCTAssertFalse(element(app, "admin.resetLink.covered").exists)
        app.buttons["admin.resetLink.done"].tap()
        XCTAssertTrue(closeButton(app).waitForExistence(timeout: 5))
        XCTAssertTrue(closeButton(app).isEnabled)
        let sent = Fixture.probe(app, "fixture.sent")
        XCTAssertEqual(sent.components(separatedBy: "admin:createResetLink").count - 1, 1, sent)
    }

    // MARK: - Audit

    func testAuditPagesBack() {
        let app = openAdmin()
        selectTab(app, "Audit")
        let newest = element(app, "admin.audit.row.\(String(format: "%024x", 1000))")
        XCTAssertTrue(newest.waitForExistence(timeout: 8))
        XCTAssertTrue(newest.shownText.contains("createResetLink"), newest.shownText)
        shot(app, "audit")
        let more = app.buttons["admin.audit.more"]
        #if os(macOS)
        // the Mac's Load more is in a bar under the table (AdminAuditTable), always in view; a
        // table builds only the rows in sight, so the second page's last row is scrolled to
        XCTAssertTrue(more.waitForExistence(timeout: 5) && more.isHittable, "50 rows, then Load more")
        more.doubleTap()  // the second tap asks nothing: one page, no row twice
        let oldest = element(app, "admin.audit.row.\(String(format: "%024x", 941))")
        XCTAssertTrue(more.waitForNonExistence(timeout: 8), "the second page came")
        for _ in 0..<20 where !oldest.exists { Fixture.scroll(app, velocity: .fast) }
        #else
        for _ in 0..<40 where !more.exists { Fixture.scroll(app, velocity: .fast) }
        XCTAssertTrue(more.exists, "50 rows, then Load more")
        more.doubleTap()  // the second tap asks nothing: one page, no row twice
        let oldest = element(app, "admin.audit.row.\(String(format: "%024x", 941))")
        for _ in 0..<20 where !oldest.exists { Fixture.scroll(app, velocity: .fast) }
        #endif
        XCTAssertTrue(oldest.exists, "the second page's last row")
        XCTAssertFalse(more.exists, "nothing more after the last page")
    }

    /// The Mac's Admin window: no pull to refresh there, so its toolbar's Refresh loads the
    /// section on screen again (and Merge, which has no list, has it off).
    func testTheMacWindowsRefreshLoadsTheSectionShown() throws {
        #if !os(macOS)
        throw XCTSkip("the Mac's Admin window toolbar; iOS pulls to refresh")
        #else
        let app = openAdmin()
        selectTab(app, "Reports")
        XCTAssertTrue(app.staticTexts["Abusive chat"].waitForExistence(timeout: 8))
        let asked = { Fixture.probe(app, "fixture.sent").components(separatedBy: "admin:listReports").count - 1 }
        let before = asked()
        XCTAssertGreaterThanOrEqual(before, 1, "opening Reports loaded it")
        let refresh = app.buttons["admin.refresh"].firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout: 3))
        XCTAssertTrue(refresh.isEnabled)
        refresh.tap()
        let deadline = Date().addingTimeInterval(5)
        while asked() == before && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        XCTAssertEqual(asked(), before + 1, "Refresh asked for the reports once more")
        selectTab(app, "Merge")
        XCTAssertFalse(refresh.isEnabled, "Merge has no list to refresh")
        #endif
    }

    // MARK: - Merge

    func testMergePreviewAndTypedApply() {
        let app = openAdmin()
        selectTab(app, "Merge")
        app.buttons["admin.merge.preview"].tap()
        waitForStatus(app, containing: "Name the account to keep and at least one account to merge into it.")

        app.buttons["admin.merge.findDuplicates"].tap()
        let use = app.buttons["admin.merge.use.0"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Alan (30 games, 2 bot), alan2 (4 games, 0 bot), AlanB (1 games, 1 bot)"].exists)
        use.tap()
        XCTAssertEqual(app.textFields["admin.merge.keep"].value as? String, "Alan")
        XCTAssertEqual(app.textFields["admin.merge.sources"].value as? String, "alan2, AlanB")
        app.buttons["admin.merge.preview"].tap()
        waitForStatus(app, containing: "Preview ready: 13 change(s).")

        let result = element(app, "admin.merge.account.result.Alan")
        reveal(app, result)
        XCTAssertTrue(result.exists)
        XCTAssertTrue(result.shownText.contains("Games 35"), result.shownText)
        XCTAssertTrue(result.shownText.contains("Bot games 3"), result.shownText)
        shot(app, "merge-plan")
        // (how much of the plan is built at once depends on the sheet's height)
        let stats = app.staticTexts["gamesPlayed: 30 → 35"], botStats = app.staticTexts["gamesPlayed: 2 → 3"]
        reveal(app, stats)
        XCTAssertTrue(stats.exists, "Stats that change")
        reveal(app, botStats)
        XCTAssertTrue(botStats.exists, "Bot-game stats that change")

        let apply = app.buttons["admin.merge.apply"]
        reveal(app, apply)
        XCTAssertTrue(apply.exists)
        XCTAssertTrue(app.staticTexts["13 change(s) planned."].exists)
        XCTAssertFalse(apply.isEnabled, "the kept name is not typed yet")
        type(app, "admin.merge.confirm", "alan")
        XCTAssertFalse(apply.isEnabled, "exactly: capital letters count")
        type(app, "admin.merge.confirm", "Alan", replacing: true)
        XCTAssertTrue(apply.isEnabled)
        shot(app, "merge-confirm")
        apply.tap()
        waitForStatus(app, containing: "Merged into Alan.")
        XCTAssertTrue(app.staticTexts["Retired: alan2, AlanB"].waitForExistence(timeout: 3))
        shot(app, "merge-done")
        let sent = Fixture.probe(app, "fixture.sent")
        XCTAssertTrue(sent.contains("admin:planMerge:Alan|admin:applyMerge:Alan"), sent)

        // the merged names are tombstones of Alan now
        selectTab(app, "Players")
        filterPlayers(app, "alan2")
        // (the Mac: the note is the row's Merged cell)
        XCTAssertTrue((Fixture.isMac ? cell(app, "alan2", "note") : element(app, "admin.player.alan2")).shownText
            .contains("merged into Alan"))
    }

    func testAStalePlanGoesBackToPreview() {
        let app = openAdmin("stale")
        selectTab(app, "Merge")
        type(app, "admin.merge.keep", "Alan")
        type(app, "admin.merge.sources", "alan2")
        app.buttons["admin.merge.preview"].tap()
        waitForStatus(app, containing: "Preview ready:")
        let apply = app.buttons["admin.merge.apply"]
        reveal(app, apply)
        type(app, "admin.merge.confirm", "Alan")
        reveal(app, apply)
        apply.tap()
        let note = element(app, "admin.merge.note")
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.shownText, "These accounts changed since the preview. Preview again before merging.")
        XCTAssertFalse(apply.exists, "the preview is spent")
        shot(app, "merge-stale")
    }

    func testAPlanWithErrorsShowsThemAndNothingToApply() {
        let app = openAdmin()
        selectTab(app, "Merge")
        type(app, "admin.merge.keep", "Alan")
        type(app, "admin.merge.sources", "jon, nobody")
        app.buttons["admin.merge.preview"].tap()
        waitForStatus(app, containing: "The merge cannot be done: see the errors.")
        XCTAssertTrue(app.staticTexts["Source \"jon\" is an admin. Remove their admin first."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["No account is named \"nobody\" (names are case-sensitive)."].exists)
        XCTAssertFalse(app.buttons["admin.merge.apply"].exists)
        shot(app, "merge-errors")
    }

    // MARK: - Access and connection

    func testForbiddenClosesThePanelAndHidesTheEntry() {
        let app = launch("forbidden")
        let entry = adminEntry(app)
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "an admin has the Admin entry")
        entry.tap()
        let toast = element(app, "serverErrorToast")
        XCTAssertTrue(toast.waitForExistence(timeout: 10))
        XCTAssertTrue(toast.shownText.contains("Admin access is not available on this connection."), toast.shownText)
        XCTAssertTrue(Fixture.adminPanel(app).waitForNonExistence(timeout: 5), "the panel closed")
        shot(app, "forbidden")
        dismissToast(app)
        XCTAssertFalse(app.buttons["mainRoom.admin"].exists, "the main room's shield is hidden")
        openAccount(app)
        reveal(app, app.buttons["account.changePassword"])
        XCTAssertFalse(element(app, "account.admin").exists, "and no Admin row in Settings")
    }

    func testNoAnswerIsSaidAndThePanelStays() {
        let app = openAdmin("silent")
        waitForStatus(app, containing: "No answer from the server. Check the connection and try again.")
        XCTAssertTrue(Fixture.hasAdmin(app))
        shot(app, "no-answer")
        closeButton(app).tap()
        XCTAssertTrue(Fixture.adminPanel(app).waitForNonExistence(timeout: 5))
    }

    func testTheCappedListSaysSo() {
        let app = openAdmin("capped")
        let cap = element(app, "admin.players.cap")
        XCTAssertTrue(cap.waitForExistence(timeout: 8))
        XCTAssertEqual(cap.shownText, "Showing the newest 13 of 333 accounts. Sorting and the filter cover only these.")
        XCTAssertEqual(element(app, "admin.players.count").shownText,
                       Fixture.isMac ? "13 of 333 accounts" : "13 accounts (of 333).")
    }

    /// The largest accessibility type size: the section control is a menu, a row's actions
    /// stay reachable and the typed confirmation still works.
    func testAccessibilityTypeSize() {
        let app = openAdmin(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(element(app, "admin.players.count").waitForExistence(timeout: 8))
        XCTAssertFalse(app.segmentedPickers["admin.tabs"].exists, "five segments would be cut: a menu instead")
        shot(app, "players-ax")
        let menu = app.buttons["admin.player.menu.AlanB"].firstMatch
        reveal(app, menu)
        XCTAssertTrue(menu.isHittable)
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(menu.frame.maxX, window.maxX, "the menu button is on screen")
        menu.tap()
        app.buttons["Delete account…"].firstMatch.tap()
        XCTAssertTrue(element(app, "admin.confirm.title").waitForExistence(timeout: 5))
        shot(app, "delete-typed-ax")
        // the consequences fill the sheet at this size: the field and the button are below
        let submit = app.buttons["admin.confirm.submit"]
        reveal(app, submit)
        XCTAssertTrue(submit.exists)
        XCTAssertFalse(submit.isEnabled)
        reveal(app, app.buttons["admin.confirm.cancel"])
        app.buttons["admin.confirm.cancel"].tap()

        let tabs = element(app, "admin.tabs")
        XCTAssertTrue(tabs.waitForExistence(timeout: 3))
        tabs.tap()
        app.buttons["Reports"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Abusive chat"].waitForExistence(timeout: 8))
        shot(app, "reports-ax")
    }
}
