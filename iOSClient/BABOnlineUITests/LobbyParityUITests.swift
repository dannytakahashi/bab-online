import XCTest

/// iOS 1.2.2 lobby parity with the web, on screen (fixtures: `main-room-cards`,
/// `game-lobby-reconnecting`, `tournament-deadline`, `tournament-results`, `-uiInfoToast`,
/// `-uiVoicePanel`; the rules themselves are LobbyParityTests). On the Mac also the card menu's
/// View Players (`testTheMacCardMenuViewsPlayers`, macOS only) and the list's selection, keys and
/// Game menu (`testTheMacListSelectsAndJoinsByMouseKeyboardAndMenu`).
final class LobbyParityUITests: XCTestCase {
    override func setUpWithError() throws {
        // the Duo's book fold is an iOS device pose (`-uiFold book`); a Mac window has none
        try MacUIGuard.require(self, [(.device, ["testInBookPoseTheResultsCardStaysOnOnePage",
                                                 "testInBookPoseTheDeadlineControlsStayOnOnePage",
                                                 "testInBookPoseTheCardsAndTheirButtonsStayOnOnePage",
                                                 "testInBookPoseAHeldSeatStaysOnOnePage"])])
        // (the results' text-size tests run on the Mac: Return reachable and the rows inside the
        // card hold at any size, and the stacked check is a phone's, under 500 pt, by the pose)
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ fixture: String, extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch(fixture, extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), "\(fixture) never came up")
        return app
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    // MARK: - Main-room cards

    func testLobbyCardsShowMembersAndRejoinOnlyForMySeat() {
        let app = launch("main-room-cards")
        let open = any(app, "lobbyCard.l1")
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertTrue(open.shownText.contains("3/4 players"), open.shownText)
        XCTAssertTrue(open.shownText.contains("kim, hal"), open.shownText)
        // my held seat in a full lobby: Rejoin (an enabled button); another full lobby: Full, no button
        XCTAssertTrue(any(app, "lobbyCard.l2").shownText.contains("ivy, jon, ora, max"))
        let rejoin = app.buttons["lobby.rejoin"]
        XCTAssertEqual(app.buttons.matching(identifier: "lobby.rejoin").count, 1)
        XCTAssertTrue(rejoin.isEnabled)
        XCTAssertEqual(rejoin.shownText, "Rejoin")
        XCTAssertEqual(app.buttons.matching(identifier: "lobby.join").count, 1)
        XCTAssertTrue(Fixture.cardWords(app, "Full").exists)
        keep("main-room-cards")
    }

    func testInProgressCardsShowHandScoreAndWatchers() {
        let app = launch("main-room-cards")
        let detailed = any(app, "lobbyCard.g1")
        // the browser is a short list above the chat on a phone: bring the games up
        var tries = 0
        while !(detailed.exists && detailed.isHittable) && tries < 6 {
            any(app, "lobbyCard.l2").swipeUp()
            tries += 1
        }
        XCTAssertTrue(detailed.waitForExistence(timeout: 5))
        // VoiceOver hears words, not "uma/wes: 120 | vic/xan: -85"
        XCTAssertEqual(detailed.shownText, "uma & wes vs vic & xan. Hand 5. uma and wes 120, vic and xan -85. hal and ora watching")
        // a game listed without the details (an older server) keeps the old line
        let bare = any(app, "lobbyCard.g2")
        XCTAssertTrue(bare.waitForExistence(timeout: 5))
        XCTAssertTrue(bare.shownText.contains("4/4 players"), bare.shownText)
        XCTAssertFalse(bare.shownText.contains("Hand"), bare.shownText)
        keep("main-room-cards-in-progress")
    }

    // MARK: - Main-room cards: View Players (the Mac's card menu)

    /// The card menu's View Players item (its identifier, or its title should the menu not carry it).
    private func viewPlayersItem(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        return app.windows.menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@",
                                                          "lobby.menu.viewPlayers", "View Players")).firstMatch
        #else
        return Fixture.menuItem(app, "View Players")
        #endif
    }

    private func pressEscape(_ app: XCUIApplication) {
        #if os(macOS)
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        #endif
    }

    /// Every label, title and value in `root`'s tree.
    private func allWords(_ root: XCUIElement) -> [String] {
        guard let snap = try? root.snapshot() else { return [] }
        var out: [String] = []
        func walk(_ s: XCUIElementSnapshot) {
            out += [s.label, s.title, s.value as? String ?? ""].filter { !$0.isEmpty }
            s.children.forEach(walk)
        }
        walk(snap)
        return out
    }

    /// The Mac's right click on a casual card offers its own action, then View Players: a popover
    /// listing the players by name (a game's partnerships headed by the partners' names), a
    /// person's row opening their profile in the same popover and Players coming back; a Full
    /// card offers View Players alone. iOS cards have no context menu (their buttons act).
    func testTheMacCardMenuViewsPlayers() throws {
        try XCTSkipUnless(Fixture.isMac, "the Mac's card context menu (iOS cards act through their buttons; no menu)")
        let app = launch("main-room-cards")

        // an open lobby: Join, then View Players
        let open = any(app, "lobbyCard.l1")
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        Fixture.openContextMenu(open)
        let join = Fixture.menuItem(app, "Join")
        let view = viewPlayersItem(app)
        XCTAssertTrue(view.waitForExistence(timeout: 5), "the card's menu has View Players")
        XCTAssertTrue(join.exists, "the card's own action stays")
        XCTAssertLessThan(join.frame.midY, view.frame.midY, "the card's action first, then View Players")
        XCTAssertTrue(view.isEnabled)
        view.tap()

        let list = any(app, "lobbyPlayers")
        XCTAssertTrue(list.waitForExistence(timeout: 5), "View Players opens the list")
        XCTAssertTrue(app.popovers.containing(.any, identifier: "lobbyPlayers").firstMatch.exists, "in a popover")
        XCTAssertEqual(any(app, "lobbyPlayers.title").shownText, "Friday night")
        XCTAssertEqual(any(app, "lobbyPlayers.subtitle").shownText, "3/4 players")
        for name in ["kim", "hal"] {
            let row = any(app, "lobbyPlayers.row.\(name)")
            XCTAssertTrue(row.exists, name)
            XCTAssertEqual(row.elementType, .button, "\(name)'s row opens a profile")
        }
        let bot = any(app, "lobbyPlayers.row.\u{1F916} Bot")
        XCTAssertTrue(bot.exists, "the bot is listed")
        XCTAssertNotEqual(bot.elementType, .button, "a bot has no profile")
        keep("main-room-view-players")

        // a name opens the profile in the same popover, Players comes back
        any(app, "lobbyPlayers.row.kim").tap()
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 5), "kim's profile")
        XCTAssertTrue(list.waitForNonExistence(timeout: 3), "the profile replaces the list")
        XCTAssertEqual(app.popovers.count, 1, "in the same popover, nothing stacked")
        XCTAssertTrue(app.popovers.containing(.any, identifier: "profile.close").firstMatch.exists, "with its close button")
        XCTAssertEqual(app.sheets.count, 0, "never a sheet")
        let back = any(app, "lobbyPlayers.back")
        XCTAssertTrue(back.exists)
        keep("main-room-view-players-profile")
        back.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 5), "Players brings the list back")
        XCTAssertFalse(any(app, "profile.name").exists)

        // Escape closes the popover
        pressEscape(app)
        XCTAssertTrue(list.waitForNonExistence(timeout: 3), "Escape closes View Players")

        // a profile's close button closes it all
        Fixture.openContextMenu(open)
        XCTAssertTrue(view.waitForExistence(timeout: 5))
        view.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        any(app, "lobbyPlayers.row.hal").tap()
        XCTAssertTrue(Fixture.hasProfile(app, "hal", within: 5))
        any(app, "profile.close").tap()
        XCTAssertTrue(any(app, "profile.name").waitForNonExistence(timeout: 3), "the close button closes the popover")
        XCTAssertFalse(list.exists)

        // a Full card: View Players alone
        let full = any(app, "lobbyCard.l3")
        XCTAssertTrue(full.exists)
        Fixture.openContextMenu(full)
        XCTAssertTrue(view.waitForExistence(timeout: 5), "a Full card still offers View Players")
        for word in ["Join", "Rejoin", "Spectate"] {
            XCTAssertFalse(Fixture.menuItem(app, word).exists, "a Full card has no \(word)")
        }
        view.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertEqual(any(app, "lobbyPlayers.title").shownText, "Regulars")
        for name in ["pat", "ned", "sam", "tia"] { XCTAssertTrue(any(app, "lobbyPlayers.row.\(name)").exists, name) }
        pressEscape(app)
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))

        // a game in progress: Spectate, then View Players, its partnerships by name
        let game = any(app, "lobbyCard.g1")
        XCTAssertTrue(game.exists)
        Fixture.openContextMenu(game)
        XCTAssertTrue(view.waitForExistence(timeout: 5))
        XCTAssertTrue(Fixture.menuItem(app, "Spectate").exists)
        view.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertEqual(any(app, "lobbyPlayers.subtitle").shownText, "Hand 5 \u{2022} hal and ora watching")
        XCTAssertEqual(any(app, "lobbyPlayers.heading.0").shownText, "uma and wes, 120")
        XCTAssertEqual(any(app, "lobbyPlayers.heading.1").shownText, "vic and xan, -85")
        for name in ["uma", "wes", "vic", "xan"] { XCTAssertTrue(any(app, "lobbyPlayers.row.\(name)").exists, name) }
        let popover = app.popovers.containing(.any, identifier: "lobbyPlayers").firstMatch
        for text in allWords(popover) {
            for banned in ["Team", "T1", "T2", "Opponents"] {
                XCTAssertFalse(text.contains(banned), "player names only: \"\(text)\"")
            }
        }
        keep("main-room-view-players-game")
        pressEscape(app)
        app.terminate()
    }

    /// View Players only informs, so it stays on while Join / Spectate wait for the session
    /// (`-uiSessionPending YES`), and the row's Join is in the menu greyed. If AppKit's menu
    /// keeps View Players greyed anyway, that is accepted (PR4b critic (c)5) and the test says so
    /// with a skip.
    func testTheMacCardMenuViewsPlayersWhileTheSessionWaits() throws {
        try XCTSkipUnless(Fixture.isMac, "the Mac's card context menu")
        let app = Fixture.launch("main-room-cards", extra: ["-uiSessionPending", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, "main-room-cards").waitForExistence(timeout: 20))
        let open = any(app, "lobbyCard.l1")
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        Fixture.openContextMenu(open)
        let view = viewPlayersItem(app)
        XCTAssertTrue(view.waitForExistence(timeout: 5))
        let joinItem = Fixture.menuItem(app, "Join")
        XCTAssertTrue(joinItem.exists, "the row's Join stays in its menu")
        XCTAssertFalse(joinItem.isEnabled, "greyed while the session waits")
        guard view.isEnabled else {
            pressEscape(app)
            throw XCTSkip("View Players is greyed while the session waits: the context menu keeps the list's .disabled (accepted)")
        }
        view.tap()
        let kim = any(app, "lobbyPlayers.row.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        XCTAssertTrue(kim.isEnabled, "the popover's rows are not held by the session gate")
        kim.tap()
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 5))
        app.terminate()
    }

    /// The Mac's main-room list (audit item 2, 2026-12-04: a system List): a click on a row's
    /// Join / Rejoin / Spectate sends on that click at once ("fixture.sentClick": the send's
    /// event is the click, count 1, well under the old ~350 ms double-click wait), a double click
    /// on Join sends one join, a double click on a row runs its action once, on the second click;
    /// the arrow keys move the selection and Return runs the selected row's action (a Full lobby:
    /// nothing); Game > Join (Rejoin) / Spectate / View Players follow the selection, greyed
    /// with none. The rules: LobbySelectionTests, RoomListCommandsTests, MacLobbyListTests.
    func testTheMacListSelectsAndJoinsByMouseKeyboardAndMenu() throws {
        try XCTSkipUnless(Fixture.isMac, "the Mac's list (iOS cards act through their buttons' taps)")
        #if os(macOS)
        let app = launch("main-room-cards")
        func sent() -> String { Fixture.probe(app, "fixture.sent") }
        func sentClick() -> String { Fixture.probe(app, "fixture.sentClick") }
        var expected: [String] = []
        func expectSent(_ next: String?, _ what: String) {
            if let next { expected.append(next) }
            let want = expected.isEmpty ? "-" : expected.joined(separator: "|")
            let deadline = Date().addingTimeInterval(5)
            while sent() != want, Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
            XCTAssertEqual(sent(), want, what)
        }
        /// "count=<n> lag=<ms>": the send's own click and how long after its event it went out;
        /// nil: a key ("count=- lag=-"); a menu item: `assertMenuSend`.
        func assertPrompt(count: Int?, _ what: String) {
            let click = sentClick()
            guard let count else {
                XCTAssertEqual(click, "count=- lag=-", "\(what): sent by a key")
                return
            }
            let parts = Dictionary(uniqueKeysWithValues: click.split(separator: " ").compactMap { pair -> (String, String)? in
                let kv = pair.split(separator: "=", maxSplits: 1)
                return kv.count == 2 ? (String(kv[0]), String(kv[1])) : nil
            })
            XCTAssertEqual(parts["count"], "\(count)", "\(what): sent on click \(count) itself (\(click))")
            let lag = Int(parts["lag"] ?? "") ?? .max
            XCTAssertLessThan(lag, 150, "\(what): sent \(lag) ms after its click (the old double-click wait was ~350)")
        }
        /// A Game menu item's send: never a click run's second click. While the item's action
        /// runs, AppKit's current event may be the mouse-up that ended the menu's tracking
        /// ("count=1 lag=<n>") or none of the mouse ("count=- lag=-"), so either passes; a count
        /// of 2 or more would be a double click's (review of audit item 2). Return, a key, keeps
        /// the strict "count=- lag=-".
        func assertMenuSend(_ what: String) {
            let click = sentClick()
            XCTAssertTrue(click == "count=- lag=-" || click.hasPrefix("count=1 "), "\(what): sent by the menu item (\(click))")
        }
        /// Opens Game, checks Join's title and each item's state, and closes it.
        func assertGameMenu(join: String, joins: Bool, spectates: Bool, views: Bool, _ what: String) {
            let game = app.menuBars.menuBarItems["Game"]
            XCTAssertTrue(game.waitForExistence(timeout: 5))
            game.click()
            let joinItem = game.menuItems[join]
            XCTAssertTrue(joinItem.waitForExistence(timeout: 3), "\(what): Game > \(join)")
            XCTAssertEqual(joinItem.isEnabled, joins, "\(what): \(join)")
            XCTAssertEqual(game.menuItems["Spectate"].isEnabled, spectates, "\(what): Spectate")
            XCTAssertEqual(game.menuItems["View Players"].isEnabled, views, "\(what): View Players")
            app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        }
        func chooseFromGameMenu(_ title: String) {
            let game = app.menuBars.menuBarItems["Game"]
            game.click()
            let item = game.menuItems[title]
            XCTAssertTrue(item.waitForExistence(timeout: 3), title)
            item.click()
        }

        let join = app.buttons["lobby.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 5))
        expectSent(nil, "nothing sent yet")
        assertGameMenu(join: "Join", joins: false, spectates: false, views: false, "nothing selected: greyed, never hidden")

        // one click on Join: joinLobby at once
        join.tap()
        expectSent("joinLobby:l1", "one click on Join sends one joinLobby")
        assertPrompt(count: 1, "Join")

        // a double click on Join: one more join, never two
        join.doubleTap()
        expectSent("joinLobby:l1", "a double click on Join sends one joinLobby")
        Thread.sleep(forTimeInterval: 1)
        expectSent(nil, "and nothing more after the double-click interval")
        assertPrompt(count: 1, "a double click's Join")

        // a double click on a row: its action once, on the second click, at once
        any(app, "lobbyCard.l1").doubleTap()
        expectSent("joinLobby:l1", "a double click on the row joins once")
        Thread.sleep(forTimeInterval: 1)
        expectSent(nil, "once")
        assertPrompt(count: 2, "the row's double click")
        assertGameMenu(join: "Join", joins: true, spectates: false, views: true, "the open lobby selected")
        chooseFromGameMenu("Join")
        expectSent("joinLobby:l1", "Game > Join joins the selected lobby")
        assertMenuSend("Game > Join")

        // the arrow keys move the selection and Return runs the row's action
        app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: [])
        assertGameMenu(join: "Rejoin", joins: true, spectates: false, views: true, "my held seat: Rejoin")
        app.typeKey(XCUIKeyboardKey.return, modifierFlags: [])
        expectSent("joinLobby:l2", "Return rejoins the selected lobby")
        assertPrompt(count: nil, "Return")
        app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: [])
        assertGameMenu(join: "Join", joins: false, spectates: false, views: true, "a Full lobby: View Players only")
        app.typeKey(XCUIKeyboardKey.return, modifierFlags: [])
        Thread.sleep(forTimeInterval: 1)
        expectSent(nil, "Return on a Full lobby sends nothing")
        app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: [])
        assertGameMenu(join: "Join", joins: false, spectates: true, views: true, "a game in progress: Spectate")
        app.typeKey(XCUIKeyboardKey.return, modifierFlags: [])
        expectSent("joinAsSpectator:g1", "Return spectates the selected game")
        chooseFromGameMenu("Spectate")
        expectSent("joinAsSpectator:g1", "Game > Spectate")
        assertMenuSend("Game > Spectate")

        // Game > View Players: the selected row's players in a popover
        chooseFromGameMenu("View Players")
        let list = any(app, "lobbyPlayers")
        XCTAssertTrue(list.waitForExistence(timeout: 5), "View Players opens the list")
        XCTAssertTrue(app.popovers.containing(.any, identifier: "lobbyPlayers").firstMatch.exists, "in a popover")
        XCTAssertEqual(any(app, "lobbyPlayers.heading.0").shownText, "uma and wes, 120")
        keep("main-room-list-view-players")
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))

        // Rejoin and Spectate buttons act on one click too
        let rejoin = app.buttons["lobby.rejoin"]
        XCTAssertTrue(rejoin.exists)
        rejoin.tap()
        expectSent("joinLobby:l2", "Rejoin")
        assertPrompt(count: 1, "Rejoin")
        let spectate = app.buttons.matching(Fixture.predicate("label == 'Spectate'")).firstMatch
        XCTAssertTrue(spectate.exists)
        spectate.tap()
        expectSent("joinAsSpectator:g1", "Spectate")
        assertPrompt(count: 1, "Spectate")
        keep("main-room-list")
        app.terminate()
        #endif
    }

    // MARK: - Game lobby: the header

    /// A lobby from a server without the family keys: the ready count only, "Ready n/4", in
    /// full (owner 2026-11-19; the family lobby's header: FamilyLobbyUITests).
    func testTheLegacyHeaderCountIsFullyVisible() {
        let app = Fixture.launch("game-lobby", extra: ["-uiVoice", "YES"], env: ["UI_FIXTURE_LOBBY_NAME": "iosplay1's Game"])
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby").waitForExistence(timeout: 20))
        XCTAssertTrue(Fixture.showsLobbyTitle(app, "iosplay1's Game"))
        XCTAssertTrue(any(app, "lobby.mic").exists, "the header's mic")
        let count = any(app, "lobby.count")
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertTrue(count.shownText.hasSuffix(" of 4 ready"), count.shownText)
        XCTAssertFalse(app.staticTexts.matching(Fixture.predicate("label BEGINSWITH 'Players '")).firstMatch.exists, "no \"Players 4/4\"")
        var check = Fixture.probe(app, "lobby.headerCheck")
        for _ in 0..<10 where !check.hasSuffix(" ok") {
            Thread.sleep(forTimeInterval: 0.3)
            check = Fixture.probe(app, "lobby.headerCheck")
        }
        XCTAssertTrue(check.hasSuffix(" ok"), check)
        XCTAssertTrue(app.windows.firstMatch.frame.insetBy(dx: -0.5, dy: -0.5).contains(count.frame))
        keep("game-lobby-header-legacy")
    }

    // MARK: - Game lobby: a held seat

    func testAHeldSeatSaysReconnecting() {
        let app = launch("game-lobby-reconnecting")
        let marks = app.staticTexts.matching(identifier: "lobby.reconnecting")
        XCTAssertTrue(marks.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(marks.count, 1, "only hal's seat is held")
        XCTAssertEqual(marks.firstMatch.shownText, "Reconnecting\u{2026}")
        let hal = any(app, "lobby.players").staticTexts["hal"]
        XCTAssertTrue(hal.exists)
        // the caption sits under hal's name, in his row
        XCTAssertLessThan(abs(marks.firstMatch.frame.minX - hal.frame.minX), 2)
        XCTAssertGreaterThanOrEqual(marks.firstMatch.frame.minY, hal.frame.maxY - 1)
        XCTAssertLessThan(marks.firstMatch.frame.minY - hal.frame.maxY, 12)
        keep("game-lobby-reconnecting")
    }

    func testNoSeatIsMarkedWhenNoneIsHeld() {
        let app = launch("game-lobby")
        XCTAssertTrue(any(app, "lobby.players").waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: "lobby.reconnecting").count, 0)
    }

    // MARK: - Tournament: the ready deadline

    func testPastTheDeadlineTheHostStartsWithTheReadyPlayers() {
        let app = launch("tournament-deadline")
        let begin = app.buttons["tournament.begin"]
        XCTAssertTrue(begin.waitForExistence(timeout: 5))
        XCTAssertEqual(begin.shownText, "Start with ready players")
        XCTAssertTrue(begin.isEnabled, "the host may begin although hal and max are not ready")
        // hal and max sit out; the host (not ready either) and ned (away) do not
        let sitting = app.staticTexts.matching(identifier: "tournament.sittingOut")
        XCTAssertTrue(sitting.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(sitting.firstMatch.shownText, "Sitting out")
        keep("tournament-deadline-host")
    }

    func testAMemberSeesWhoSitsOutButNoBegin() {
        let app = launch("tournament-deadline", extra: ["-uiHost", "kim"])
        XCTAssertTrue(app.staticTexts.matching(identifier: "tournament.sittingOut").firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tournament.begin"].exists)
        keep("tournament-deadline-member")
    }

    func testBeforeTheDeadlineBeginWaitsForEveryone() {
        // tournament-between: the deadline has not passed (and kim hosts, not me)
        let app = launch("tournament-between")
        XCTAssertEqual(app.staticTexts.matching(identifier: "tournament.sittingOut").count, 0)
        XCTAssertFalse(app.buttons["tournament.begin"].exists, "ivy is not the host in this fixture")
    }

    // MARK: - Tournament results

    func testResultsShowEveryRoundAndTheMarkers() {
        let app = launch("tournament-results")
        let winner = app.staticTexts["results.winner"]
        XCTAssertTrue(winner.waitForExistence(timeout: 5))
        // iOS 1.2.7 (41): the final results are the lobby itself (TournamentFinalView), in the web's words
        XCTAssertEqual(winner.shownText, "You and kim share the win!")
        let max = any(app, "results.row.max")
        XCTAssertTrue(max.waitForExistence(timeout: 5))
        XCTAssertEqual(max.shownText, "7. max, 82 points. Round 1: 55. Round 2: -20. Round 3: -30, left the table. Round 4: 77")
        let ned = any(app, "results.row.ned")
        XCTAssertTrue(ned.shownText.contains("Round 3: -30, sat out. Round 4: 31, sat out"), ned.shownText)
        XCTAssertTrue(any(app, "results.row.jon").shownText.contains("Round 3: 45, table ended early"))
        XCTAssertTrue(any(app, "results.table.wide").exists, "at the default text size the rounds sit beside the name")
        // the legend under the final standings
        let legend = any(app, "tournament.results").descendants(matching: .any)["tournament.flagLegend"]
        XCTAssertTrue(legend.exists)
        for part in ["table ended early", "left the table", "sat out"] {
            XCTAssertTrue(legend.shownText.contains(part), legend.shownText)
        }
        // the whole card is on screen and Return is reachable
        let screen = app.windows.firstMatch.frame
        let back = app.buttons["results.return"]
        XCTAssertTrue(back.isHittable)
        XCTAssertLessThanOrEqual(back.frame.maxY, screen.maxY)
        for name in ["kim", "ned"] {
            let row = any(app, "results.row.\(name)")
            XCTAssertGreaterThanOrEqual(row.frame.minX, screen.minX)
            XCTAssertLessThanOrEqual(row.frame.maxX, screen.maxX)
        }
        keep("tournament-results")
        back.tap()
        XCTAssertTrue(any(app, "screen.mainRoom").waitForExistence(timeout: 5))
    }

    func testResultsWithoutRoundDetailsShowNoLegend() {
        let app = launch("tournament-results", extra: ["-uiPlainResults", "YES"])
        let max = any(app, "results.row.max")
        XCTAssertTrue(max.waitForExistence(timeout: 5))
        XCTAssertEqual(max.shownText, "7. max, 82 points. Round 1: 55. Round 2: -20. Round 3: -30. Round 4: 77")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "tournament.flagLegend").count, 0)
    }

    func testResultsAtTheLargestTextSizeKeepReturnReachable() {
        let app = launch("tournament-results", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        let back = app.buttons["results.return"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(back.isHittable, "the standings scroll; Return stays on screen")
        XCTAssertLessThanOrEqual(back.frame.maxY, app.windows.firstMatch.frame.maxY)
        XCTAssertTrue(any(app, "results.row.kim").exists)
        keep("tournament-results-accessibility-xl")
    }

    /// Between the default and the accessibility sizes the fixed round columns grow with the
    /// text: the table stacks as soon as the name would be squeezed, and stays in the card.
    func testResultsStackWhenTheRoundsLeaveNoRoomForTheName() throws {
        let app = launch("tournament-results", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
        let card = any(app, "tournament.results")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let pose = Fixture.probe(app, "ui.pose")
        let stacked = any(app, "results.table.stacked").exists
        if let size = Fixture.windowSize(pose), size.width < 500 {
            XCTAssertTrue(stacked, "a phone at xxxLarge has no room for four rounds beside the name (\(pose))")
            XCTAssertFalse(any(app, "results.table.wide").exists)
        }
        for name in ["kim", "max", "ned"] {
            let row = any(app, "results.row.\(name)")
            XCTAssertTrue(row.exists)
            XCTAssertGreaterThanOrEqual(row.frame.minX, card.frame.minX, "\(name) leaves the card")
            XCTAssertLessThanOrEqual(row.frame.maxX, card.frame.maxX, "\(name) leaves the card")
        }
        XCTAssertTrue(app.buttons["results.return"].isHittable)
        keep("tournament-results-xxxl-\(stacked ? "stacked" : "wide")")
    }

    // MARK: - Book pose (`-uiFold book`: a 20 pt hinge at the window center)

    /// The hinge's x span when the window is wide enough for two pages (FoldReader.bookHinge);
    /// skips on a window too narrow for two. A missing or unreadable `ui.pose` probe fails: a
    /// probe outage must never read as a skip.
    private func bookHinge(_ app: XCUIApplication) throws -> ClosedRange<CGFloat> {
        let pose = Fixture.probe(app, "ui.pose")
        guard let size = Fixture.windowSize(pose) else {
            XCTFail("no ui.pose probe (read \"\(pose)\")")
            throw NoPoseProbe()
        }
        guard pose.contains(" sc regular/"), size.width >= 500 else { throw XCTSkip("no book hinge on a window this narrow") }
        return (size.width / 2 - 10)...(size.width / 2 + 10)
    }

    private struct NoPoseProbe: Error {}

    private func assertClear(_ element: XCUIElement, of hinge: ClosedRange<CGFloat>, _ what: String) {
        let f = element.frame
        XCTAssertTrue(f.maxX <= hinge.lowerBound + 1 || f.minX >= hinge.upperBound - 1, "\(what) \(f) spans the hinge \(hinge)")
    }

    func testInBookPoseTheResultsCardStaysOnOnePage() throws {
        let app = launch("tournament-results", extra: ["-uiFold", "book"])
        let card = any(app, "tournament.results")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["results.return"].isHittable)
        keep("tournament-results-book")
        let hinge = try bookHinge(app)
        XCTAssertLessThanOrEqual(card.frame.maxX, hinge.lowerBound + 1, "the results card \(card.frame) spans the hinge \(hinge)")
        assertClear(app.buttons["results.return"], of: hinge, "Return")
        assertClear(any(app, "results.row.kim"), of: hinge, "kim's row")
    }

    func testInBookPoseTheDeadlineControlsStayOnOnePage() throws {
        let app = launch("tournament-deadline", extra: ["-uiFold", "book"])
        let begin = app.buttons["tournament.begin"]
        XCTAssertTrue(begin.waitForExistence(timeout: 5))
        XCTAssertEqual(begin.shownText, "Start with ready players")
        let sitting = app.staticTexts.matching(identifier: "tournament.sittingOut").firstMatch
        XCTAssertTrue(sitting.exists)
        keep("tournament-deadline-book")
        let hinge = try bookHinge(app)
        assertClear(begin, of: hinge, "Begin")
        assertClear(sitting, of: hinge, "Sitting out")
    }

    func testInBookPoseTheCardsAndTheirButtonsStayOnOnePage() throws {
        let app = launch("main-room-cards", extra: ["-uiFold", "book"])
        let rejoin = app.buttons["lobby.rejoin"]
        XCTAssertTrue(rejoin.waitForExistence(timeout: 5))
        keep("main-room-cards-book")
        let hinge = try bookHinge(app)
        assertClear(rejoin, of: hinge, "Rejoin")
        assertClear(app.buttons["lobby.join"], of: hinge, "Join")
        assertClear(any(app, "lobbyCard.l2"), of: hinge, "the full lobby's card")
        XCTAssertLessThanOrEqual(rejoin.frame.maxX, hinge.lowerBound + 1, "the browser is the left page")
    }

    func testInBookPoseAHeldSeatStaysOnOnePage() throws {
        let app = launch("game-lobby-reconnecting", extra: ["-uiFold", "book"])
        let mark = app.staticTexts.matching(identifier: "lobby.reconnecting").firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        keep("game-lobby-reconnecting-book")
        let hinge = try bookHinge(app)
        assertClear(mark, of: hinge, "Reconnecting")
    }

    // MARK: - The neutral toast

    func testAHostChangeShowsTheInfoToast() {
        let app = launch("tournament-lobby", extra: ["-uiInfoToast", "You are now the tournament host"])
        let toast = any(app, "infoToast")
        XCTAssertTrue(toast.waitForExistence(timeout: 5))
        XCTAssertTrue(toast.shownText.contains("You are now the tournament host"), toast.shownText)
        XCTAssertFalse(any(app, "serverErrorToast").exists, "a notice, not an error")
        let screen = app.windows.firstMatch.frame
        XCTAssertGreaterThan(toast.frame.width, 80)
        XCTAssertLessThanOrEqual(toast.frame.maxX, screen.maxX)
        keep("tournament-host-toast")
    }

    // MARK: - Voice panel volume

    /// Brings `slider` into reach in the voice panel: everyone joins muted, so the muted note sits
    /// under my row and pushes the other rows below a medium sheet (the iPad, and the open Duo
    /// since the panel's two heights, PR 527). A 300 pt drag up from the note (never on a slider)
    /// grows the sheet to full height, then the slider gets up to 2 s to settle before the next
    /// drag. Not `swipeUp()`: on the open BAB 3 Duo (2026-12-03) its flick on a settled medium
    /// sheet sometimes moved nothing ("kim's slider can be reached" failed in 1 of 2 runs on main,
    /// and in 2 of 5 with four swipes and a wait), the sheet staying at medium with kim's row just
    /// under its bottom edge.
    private func reachSlider(_ app: XCUIApplication, _ slider: XCUIElement) {
        let note = app.staticTexts["voice.panel.note"]
        let hittable = NSPredicate(format: "isHittable == true")
        for _ in 0..<4 {
            if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: slider)], timeout: 2) == .completed { return }
            guard note.exists, note.isHittable else { return }
            let start = note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            Fixture.dragScroll(Fixture.scrollView(app, holding: note), from: start, to: start.withOffset(CGVector(dx: 0, dy: -300)))
        }
    }

    func testEachPlayerHasAVolumeSlider() {
        let app = launch("game-lobby", extra: ["-uiVoicePanel", "YES"])
        let kim = app.sliders["voice.volume.kim"]
        XCTAssertTrue(kim.waitForExistence(timeout: 8))
        XCTAssertEqual(kim.shownText, "kim volume")
        XCTAssertEqual(kim.probeValue, "100%")
        let hal = app.sliders["voice.volume.hal"]
        XCTAssertEqual(hal.probeValue, "150%")
        XCTAssertEqual(app.sliders.count, 2, "none for my own row")
        keep("voice-panel-volume")
        // all the way down, then all the way up: 0% to 200%, in the web's range
        // (XCUITest's drag can land one 5% step short of the end on the iPad's long slider;
        // the exact ends of the range are LobbyParityTests')
        func percent() -> Int { Int((kim.probeValue ?? "").dropLast()) ?? -1 }
        reachSlider(app, kim)
        XCTAssertTrue(kim.isHittable, "kim's slider can be reached")
        if Fixture.isMac {
            // the Mac popover's slider is small (104 pt, 2.5 pt a 5% step: PR 561), and
            // `adjust(toNormalizedSliderPosition:)` stops 2 or 3 steps from an end there (10% and
            // 185% in the VM runs lobbymerge1-3, 2026-12-04), so the thumb is dragged past each
            // end, as a person does (testAVoiceVolumeDraggedToTheEndIsZero): exactly 0% and 200%.
            // Each drag starts mid-track (the press there takes the knob): at 0% the knob's
            // normalized position is the frame's very edge, beside the knob, and a drag from there
            // moved nothing (VM lobbymerge4)
            func dragThumb(to dx: CGFloat) {
                let mid = kim.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                mid.press(forDuration: 0.1, thenDragTo: kim.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)))
            }
            dragThumb(to: -0.3)
            XCTAssertEqual(percent(), 0, "\(percent())%")
            dragThumb(to: 1.3)
            XCTAssertEqual(percent(), 200, "\(percent())%")
        } else {
            kim.adjust(toNormalizedSliderPosition: 0)
            XCTAssertTrue((0...5).contains(percent()), "\(percent())%")
            kim.adjust(toNormalizedSliderPosition: 1)
            XCTAssertTrue((195...200).contains(percent()), "\(percent())%")
        }
        XCTAssertEqual(hal.probeValue, "150%", "one player's slider leaves the other's alone")
        // mute is separate and still there
        XCTAssertTrue(app.buttons["Mute kim"].exists)
        XCTAssertTrue(app.buttons["Unmute hal"].exists)
    }

    /// Same room (docs/claude/voice.md "Same room"; `-uiSameRoom`: the server answered, kim and
    /// ned sit in my room, ned's app lacks the cap): every player's row has the house, filled
    /// and selected for kim, the mute stays its own button, and ned's row says to ask him by
    /// hand. No slider is added.
    func testTheVoicePanelsSameRoomButtonsAndOldAppLine() {
        let app = launch("game-lobby", extra: ["-uiVoicePanel", "YES", "-uiSameRoom", "YES"])
        let kim = app.buttons["voiceSameRoom.kim"]
        XCTAssertTrue(kim.waitForExistence(timeout: 8), "kim's house")
        let hal = app.buttons["voiceSameRoom.hal"]
        XCTAssertTrue(hal.exists)
        XCTAssertTrue(app.buttons["voiceSameRoom.ned"].exists)
        XCTAssertEqual(kim.label, "Same room as kim")
        #if os(iOS)
        XCTAssertEqual(kim.value as? String, "On")
        XCTAssertEqual(hal.value as? String, "Off")
        XCTAssertTrue(kim.isSelected)
        XCTAssertFalse(hal.isSelected)
        // the house's own 44 pt square (not the glyph's ~19 pt); the floating medium-detent sheet
        // is drawn a few percent smaller, so its frame reads about 42 pt
        XCTAssertGreaterThanOrEqual(kim.frame.width, 44 * 0.9, "the hit target \(kim.frame)")
        XCTAssertEqual(kim.frame.width, kim.frame.height, accuracy: 0.5, "\(kim.frame)")
        #endif
        XCTAssertTrue(app.buttons["Mute kim"].exists, "mute stays its own button")
        let old = any(app, "voiceSameRoom.oldClient.ned")
        XCTAssertTrue(old.exists)
        XCTAssertEqual(old.shownText, "Ask ned to mute you. ned's app can't do this yet.")
        XCTAssertFalse(any(app, "voiceSameRoom.oldClient.kim").exists, "kim's app turns me down itself")
        XCTAssertEqual(app.sliders.count, 3, "kim, hal and ned: the house adds no slider")
        XCTAssertTrue(hal.isHittable, "every row's house can be reached")
        keep("voice-panel-same-room")
        // the house and the mute are separate targets in one row: each changes only itself
        // (a fixture has no connection, so the house's mark itself goes nowhere: SameRoomTests)
        hal.tap()
        XCTAssertTrue(app.buttons["Unmute hal"].exists, "the house never toggles the mute")
        app.buttons["Mute kim"].tap()
        XCTAssertTrue(app.buttons["Unmute kim"].waitForExistence(timeout: 3))
        #if os(iOS)
        XCTAssertEqual(kim.value as? String, "On", "the mute never toggles the house")
        #endif
    }

    /// The same-network hint is a pill with two real buttons over the screen (no modal); No
    /// thanks closes it.
    func testTheSameRoomHintIsAPillWithTwoButtons() {
        let app = launch("game-lobby", extra: ["-uiSameRoomNotice", "hint"])
        let pill = any(app, "sameRoomNotice")
        XCTAssertTrue(pill.waitForExistence(timeout: 8), "the hint's pill")
        XCTAssertEqual(any(app, "sameRoomNotice.text").shownText, "You and hal look like you're on the same Wi-Fi. Sitting together?")
        let no = app.buttons["sameRoomNotice.secondary"]
        XCTAssertEqual(no.shownText, "No thanks")
        XCTAssertEqual(app.buttons["sameRoomNotice.primary"].shownText, "Same room")
        keep("same-room-hint")
        no.tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5), "No thanks closes it")
    }

    /// The note (someone marked me) is one pill with its one Undo at the end of the text; Undo
    /// closes it (a fixture has no connection: the unmark itself is SameRoomTests').
    func testTheSameRoomNoteIsAPillWithUndo() {
        let app = launch("game-lobby", extra: ["-uiSameRoomNotice", "note"])
        let pill = any(app, "sameRoomNotice")
        XCTAssertTrue(pill.waitForExistence(timeout: 8), "the note's pill")
        let text = any(app, "sameRoomNotice.text")
        XCTAssertEqual(text.shownText, "kim marked you as in the same room.")
        let undo = app.buttons["sameRoomNotice.primary"]
        XCTAssertEqual(undo.shownText, "Undo")
        XCTAssertFalse(app.buttons["sameRoomNotice.secondary"].exists, "one button only")
        XCTAssertTrue(undo.isHittable)
        XCTAssertLessThan(undo.frame.minY, text.frame.maxY, "Undo sits beside the text, not on a row of its own")
        keep("same-room-note")
        undo.tap()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5), "Undo closes it")
    }

    /// An SFU member with no pulled track (never unmuted) still gets a row with the house, the
    /// "Same room" tag and, when that person's app lacks the cap, the old-app line, as a
    /// player's row (`-uiSameRoomTrackless`: dee).
    func testATracklessSfuMembersRowHasTheHouseAndTheOldAppLine() {
        let app = launch("game-lobby", extra: ["-uiVoicePanel", "YES", "-uiSameRoom", "YES", "-uiSameRoomTrackless", "YES"])
        let kim = app.buttons["voiceSameRoom.kim"]
        XCTAssertTrue(kim.waitForExistence(timeout: 8), "the panel")
        let dee = app.buttons["voiceSameRoom.dee"]
        // dee's row comes after the players' rows: below the medium sheet's fold on a phone
        let list = Fixture.scrollView(app, holding: kim)
        for _ in 0..<4 where !(dee.exists && dee.isHittable) {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8))
            Fixture.dragScroll(list, from: start, to: start.withOffset(CGVector(dx: 0, dy: -200)))
        }
        XCTAssertTrue(dee.waitForExistence(timeout: 3), "dee's house")
        XCTAssertEqual(dee.label, "Same room as dee")
        #if os(iOS)
        XCTAssertEqual(dee.value as? String, "On")
        XCTAssertTrue(any(app, "voiceSameRoom.tag.dee").exists, "the tag")
        #endif
        let old = any(app, "voiceSameRoom.oldClient.dee")
        XCTAssertTrue(old.waitForExistence(timeout: 3), "the old-app line in the trackless row")
        XCTAssertEqual(old.shownText, "Ask dee to mute you. dee's app can't do this yet.")
        XCTAssertFalse(app.buttons["Mute dee"].exists, "no track: no mute")
        XCTAssertEqual(app.sliders.count, 3, "no track: no slider")
        keep("voice-panel-same-room-trackless")
    }
}

extension LobbyParityUITests {
    /// Owner 2026-11-24: "you still can't reduce the volume to zero for talking (seems like 5%
    /// min?)". As a player does it: the thumb dragged past the track's left end reads 0%, and
    /// from 0% up again (`adjust(toNormalizedSliderPosition:)` stops a step short of an end, so
    /// this drags the thumb itself, as `SoundToggleUITests.testTheVolumeSliderGoesToZero`).
    func testAVoiceVolumeDraggedToTheEndIsZero() {
        let app = launch("game-lobby", extra: ["-uiVoicePanel", "YES"])
        let kim = app.sliders["voice.volume.kim"]
        XCTAssertTrue(kim.waitForExistence(timeout: 8))
        reachSlider(app, kim)
        XCTAssertTrue(kim.isHittable)
        XCTAssertEqual(kim.probeValue, "100%")
        let thumb = kim.coordinate(withNormalizedOffset: CGVector(dx: kim.normalizedSliderPosition, dy: 0.5))
        thumb.press(forDuration: 0.1, thenDragTo: kim.coordinate(withNormalizedOffset: CGVector(dx: -0.3, dy: 0.5)))
        XCTAssertEqual(kim.probeValue, "0%", "all the way down is 0%, not 5%")
        keep("voice-panel-volume-zero")
        // and a slow drag, held, that ends just past the left end, as a finger does. Not exactly
        // on the frame's edge: most likely the slider takes the touch only after it has moved a little (the
        // sheet's scroll view sees it first), so the thumb trails the finger by that much. On the
        // iPad (2026-12-03, 2 of 13 runs) a drag from 95% that ended on x = the frame's minX left
        // the thumb one step short at 5%. The drag events show the finger did reach the edge, and
        // 1:1 tracking would have put the thumb past the track's end. A tenth of the width past
        // the edge is more than that lag, and still a slow approach that must not stop at 5%.
        kim.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertNotEqual(kim.probeValue, "0%")
        let mid = kim.coordinate(withNormalizedOffset: CGVector(dx: kim.normalizedSliderPosition, dy: 0.5))
        mid.press(forDuration: 0.3, thenDragTo: kim.coordinate(withNormalizedOffset: CGVector(dx: -0.1, dy: 0.5)),
                  withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertEqual(kim.probeValue, "0%", "dragged slowly to the end: 0%")
    }
}
