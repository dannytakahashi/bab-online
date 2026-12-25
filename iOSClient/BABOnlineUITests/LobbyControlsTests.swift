import XCTest

/// The main room's and the lobbies' header controls. Where the system shows the
/// vertical bar (the Duo closed, open in landscape, book pose) they are toolbar
/// items in that column ("vbar <edge>" in "ui.pose") and no content control
/// reaches into it; elsewhere they are the header row. Either way each control
/// exists exactly once and works.
final class LobbyControlsTests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
    }

    override func setUp() {
        continueAfterFailure = false
    }

    /// The vertical bar's column in screen points, nil where the system shows none.
    private func verticalBarColumn(_ app: XCUIApplication) -> ClosedRange<CGFloat>? {
        let pose = Fixture.probe(app, "ui.pose")
        // the Duo's poses with a vertical bar (TEST_RUNNER_BAB_POSE, as FixtureScreenshotTests)
        if let expected = ProcessInfo.processInfo.environment["BAB_POSE"], ["closed", "open-landscape"].contains(expected) {
            XCTAssertFalse(pose.hasSuffix("vbar -"), "no vertical bar reported in \(expected): \(pose)")
        }
        guard let edge = pose.split(separator: " ").last, edge != "-", pose.contains(" vbar "),
              let size = Fixture.windowSize(pose), let insets = Fixture.insets(pose) else { return nil }
        switch edge {
        case "trailing": return (size.width - insets.right)...size.width
        case "leading": return 0...insets.left
        default:
            XCTFail("unexpected vertical bar edge in \(pose)")
            return nil
        }
    }

    private func buttons(_ app: XCUIApplication, _ predicate: String, _ arg: String) -> [XCUIElement] {
        app.buttons.matching(Fixture.predicate(predicate, arg)).allElementsBoundByIndex
    }

    /// Exactly one button with this label; in the column where there is a vertical bar.
    @discardableResult
    private func assertControl(_ app: XCUIApplication, _ predicate: String, _ arg: String,
                               column: ClosedRange<CGFloat>?, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement? {
        let found = buttons(app, predicate, arg)
        XCTAssertEqual(found.count, 1, "\(arg): \(found.map(\.shownText))", file: file, line: line)
        guard let e = found.first else { return nil }
        XCTAssertTrue(e.isHittable, "\(arg) is not hittable", file: file, line: line)
        if let column {
            XCTAssertTrue(column.contains(e.frame.midX), "\(arg) at \(e.frame) is not in the vertical bar \(column)", file: file, line: line)
        }
        return e
    }

    /// With a vertical bar no other button reaches into its column.
    private func assertContentClear(_ app: XCUIApplication, column: ClosedRange<CGFloat>?, barLabels: [String],
                                    file: StaticString = #filePath, line: UInt = #line) {
        guard let column else { return }
        for e in app.buttons.allElementsBoundByIndex where e.exists && !e.frame.isEmpty {
            if barLabels.contains(where: { e.shownText.contains($0) }) { continue }
            let f = e.frame
            let overlaps = f.maxX > column.lowerBound + 1 && f.minX < column.upperBound - 1
            XCTAssertFalse(overlaps, "\(e.shownText) at \(f) reaches into the vertical bar \(column)", file: file, line: line)
        }
    }

    func testMainRoomControls() {
        let app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        sleep(1)
        let column = verticalBarColumn(app)
        // New Game (the spade menu, Tournament among its choices) and the trophy (the leaderboard);
        // no Tournament or Stats button any more (owner 2026-11-26)
        let labels = ["New Game", "Leaderboard", "7 online", "Account settings"]
        for label in labels {
            assertControl(app, "label == %@", label, column: column)
        }
        assertContentClear(app, column: column, barLabels: labels)
        XCTAssertTrue(buttons(app, "label == %@", "Stats").isEmpty, "no Stats icon")
        XCTAssertTrue(buttons(app, "label == %@", "Tournament").isEmpty, "no Tournament button")

        buttons(app, "label == %@", "Leaderboard").first?.tap()
        XCTAssertTrue(Fixture.hasStats(app, "Leaderboard", within: 5), "the trophy opens the leaderboard")
        app.terminate()
    }

    /// "New Game" keeps its word wherever the main room has its header (every phone) at the default
    /// text size; only the trophy drops to its icon when the row is tight. The vertical bar, the
    /// iPad's column and the top pills draw symbols only (`HeaderRulesUITests` checks the pills).
    func testNewGameKeepsItsWord() throws {
        let app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        sleep(1)
        if verticalBarColumn(app) != nil { throw XCTSkip("the vertical bar shows symbols only") }
        if app.windows.firstMatch.frame.width >= 600 { throw XCTSkip("the top pills and the iPad's column show symbols only") }
        let newGame = try XCTUnwrap(buttons(app, "label == %@", "New Game").first)
        let stats = try XCTUnwrap(buttons(app, "label == %@", "Leaderboard").first)
        // an icon-only button is 44 pt wide (headerButton's minWidth); with its word it is far wider
        XCTAssertGreaterThan(newGame.frame.width, 80, "New Game shows its word: \(newGame.frame)")
        // where the row is tight the trophy drops to its icon and New Game keeps its word (with two
        // actions the whole row fits with words on most screens since 2026-11-26)
        if stats.frame.width < 60 {
            XCTAssertGreaterThan(newGame.frame.width, stats.frame.width + 20, "New Game is wider than an icon: \(newGame.frame) vs \(stats.frame)")
        }
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "main-room-header"
        a.lifetime = .keepAlways
        add(a)
        app.terminate()
    }

    func testGameLobbyLeave() {
        lobbyLeave("game-lobby")
    }

    /// The tournament lobby's Leave (owner 2026-11-26): a member's is a button ("Leave Tournament"),
    /// the host's two buttons are Leave Tournament and End Tournament (one action = one icon); in the
    /// vertical bar on the Duo, in the header elsewhere.
    func testTournamentLobbyLeave() {
        lobbyLeave("tournament-lobby", label: "Leave Tournament")
        lobbyLeave("tournament-rounds", labels: ["Leave Tournament", "End Tournament"])
    }

    /// Regular width (the iPad, the open Duo): the lobby chat is the right-hand
    /// column, its field right of the player list; compact: under the players.
    func testGameLobbyChatPlacement() {
        chatPlacement("game-lobby", players: "lobby.players", field: "lobbyChatField")
    }

    /// Compact: the chat is pinned under the players, which scroll above it when
    /// they are taller than their share (their frame then runs on under the chat).
    func testTournamentLobbyChatPlacement() {
        chatPlacement("tournament-lobby", players: "tournament.players", field: "tournamentChatField", playersScroll: true)
        chatPlacement("tournament-round", players: "tournament.players", field: "tournamentChatField", playersScroll: true)
    }

    /// On regular width a second launch with a synthetic book fold (`-uiFold book`,
    /// 20 pt at the window center) checks that neither column spans the hinge.
    private func chatPlacement(_ fixture: String, players playersId: String, field fieldId: String, playersScroll: Bool = false) {
        // the book pose (`-uiFold book`) is the iPhone Duo's: a Mac window has none
        if chatPlacement(fixture, players: playersId, field: fieldId, playersScroll: playersScroll, book: false),
           MacUIGuard.applies(.device) {
            _ = chatPlacement(fixture, players: playersId, field: fieldId, playersScroll: playersScroll, book: true)
        }
    }

    /// Returns whether the window reports regular width.
    private func chatPlacement(_ fixture: String, players playersId: String, field fieldId: String,
                               playersScroll: Bool, book: Bool) -> Bool {
        let app = Fixture.launch(fixture, extra: book ? ["-uiFold", "book"] : [])
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20))
        sleep(1)
        let pose = Fixture.probe(app, "ui.pose")
        let players = app.descendants(matching: .any)[playersId]
        let field = app.textFields[fieldId]
        XCTAssertTrue(players.waitForExistence(timeout: 5), "\(fixture): no \(playersId)")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "\(fixture): no \(fieldId)")
        let p = players.windowFrame, f = field.windowFrame
        let wide = pose.contains(" sc regular/")
        if Fixture.isPad {
            XCTAssertTrue(wide, "the iPad reports regular width: \(pose)")
        }
        if wide {
            XCTAssertGreaterThanOrEqual(f.minX, p.maxX - 1, "\(fixture) \(pose): the chat field \(f) is not right of the players \(p)")
            if let size = Fixture.windowSize(pose) {
                XCTAssertLessThanOrEqual(f.maxX, size.width + 1, "\(fixture): the chat field \(f) leaves the window \(size)")
                if book {
                    let hinge = (size.width / 2 - 10)...(size.width / 2 + 10)
                    XCTAssertLessThanOrEqual(p.maxX, hinge.lowerBound + 1, "\(fixture) book: the players \(p) span the hinge \(hinge)")
                    XCTAssertGreaterThanOrEqual(f.minX, hinge.upperBound - 1, "\(fixture) book: the chat field \(f) starts in the hinge \(hinge)")
                }
            }
        } else if playersScroll && p.maxY > f.minY + 1 {
            // the players scroll in their capped section: they start above the
            // chat and run on under it, clipped, never over the field
            XCTAssertLessThan(p.minY, f.minY - 40, "\(fixture) \(pose): the chat field \(f) is not under the players \(p)")
            XCTAssertTrue(field.isHittable, "\(fixture) \(pose): the players \(p) cover the chat field \(f)")
        } else {
            XCTAssertGreaterThanOrEqual(f.minY, p.maxY - 1, "\(fixture) \(pose): the chat field \(f) is not under the players \(p)")
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "\(Fixture.poseName(pose))-\(fixture)-chat-placement\(book ? "-book" : "")"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
        return wide
    }

    /// Compact (phones, the closed Duo): the chat is pinned under the players, so
    /// with 8 players and the standings (`tournament-round`) its field is inside
    /// the window and hittable without scrolling; after typing it stays hittable,
    /// above the software keyboard when one shows (none where the simulator has
    /// a hardware keyboard attached), and keeps the draft. Regular width too.
    ///
    /// The keyboard-overlap check (the compact layout's keyboard padding) only
    /// runs where a software keyboard shows in the window: neither UI-plan
    /// destination does (the closed Duo has a hardware keyboard attached, its
    /// software keyboard parked below the window; the iPad is wide), so
    /// the verification recipe adds an iPhone 17 run of this one test
    /// (docs/ios-table-store.md, lobby section). Elsewhere the skip is recorded
    /// as an activity in the result bundle.
    func testTournamentChatFieldOnScreen() {
        let fixture = "tournament-round"
        let app = Fixture.launch(fixture)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20))
        sleep(1)
        let pose = Fixture.probe(app, "ui.pose")
        guard let size = Fixture.windowSize(pose), let insets = Fixture.insets(pose) else {
            return XCTFail("no window size in \(pose)")
        }
        let window = CGRect(origin: .zero, size: size)
        let visible = CGRect(x: insets.left, y: insets.top, width: size.width - insets.left - insets.right,
                             height: size.height - insets.top - insets.bottom)
        let field = app.textFields["tournamentChatField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no tournamentChatField")
        let f = field.windowFrame
        XCTAssertTrue(window.contains(f), "\(pose): the chat field \(f) is not inside the window \(window)")
        XCTAssertTrue(visible.insetBy(dx: -1, dy: -1).contains(f), "\(pose): the chat field \(f) leaves the safe area \(visible)")
        XCTAssertTrue(field.isHittable, "\(pose): the chat field \(f) is not hittable")
        // the players are still there above it (compact) or beside it (wide)
        XCTAssertTrue(app.descendants(matching: .any)["tournament.players"].exists)

        field.tap()
        field.typeText("gl all")
        let kb = app.keyboards.firstMatch
        let typed = app.textFields["tournamentChatField"]
        // On an iPad 13 sim the lobby moves the field above the keyboard 2-5 s after typing
        // (measured the same on 6aab8f5), so wait for it to settle instead of a fixed 1 s.
        let settle = Date().addingTimeInterval(8)
        sleep(1)
        while Date() < settle {
            let up = kb.exists && !kb.frame.isEmpty && kb.frame.minY < window.maxY - 1
            if typed.isHittable && (!up || typed.frame.maxY <= kb.frame.minY + 1) { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        let t = typed.windowFrame
        XCTAssertTrue(typed.isHittable, "\(pose): with the keyboard up the chat field \(t) is not hittable")
        XCTAssertTrue(window.contains(t), "\(pose): with the keyboard up the chat field \(t) leaves the window")
        // with a hardware keyboard attached the software one still exists, parked
        // below the window (closed Duo: y 722 in a 678 pt window), so only a
        // keyboard that reaches into the window counts as showing
        if kb.exists && !kb.frame.isEmpty && kb.frame.minY < window.maxY - 1 {
            XCTAssertLessThanOrEqual(t.maxY, kb.frame.minY + 1, "\(pose): the keyboard \(kb.frame) covers the chat field \(t)")
        } else {
            XCTContext.runActivity(named: "\(pose): no software keyboard, keyboard-overlap check skipped (run on an iPhone)") { _ in }
        }
        XCTAssertEqual(typed.value as? String, "gl all", "the draft")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "\(Fixture.poseName(pose))-\(fixture)-chat-keyboard"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
    }

    // MARK: - The Mac's lobby chat inspectors (PR4b)

    /// The Mac: the game lobby's and the tournament lobby's chat is the window's inspector. Its one
    /// toolbar toggle closes it (the field goes, the toggle reads "Show Chat", the players and Leave
    /// stay in reach), and View > Show Chat (Opt-Cmd-I) opens it again with the draft kept and the
    /// cursor in its field (audit item 6), as the toggle's open does.
    func testLobbyChatInspectorToggles() throws {
        #if !os(macOS)
        throw XCTSkip("the Mac's window inspector; iOS lays the chat out in the lobby")
        #else
        chatInspectorToggles("game-lobby", toggle: "lobby.inspector", field: "lobbyChatField", players: "lobby.players")
        chatInspectorToggles("tournament-lobby", toggle: "tournament.inspector", field: "tournamentChatField", players: "tournament.players")
        #endif
    }

    /// The Mac: the lobbies' "chat closed" choice is remembered (UserDefaults
    /// `macLobbyInspectorClosed`, shared by both lobbies) and apart from the main room's
    /// (`macMainRoomInspectorClosed`). Launch arguments set it (the argument domain, which a click
    /// cannot overwrite, so nothing here clicks the toggle).
    func testLobbyChatRemembersClosed() throws {
        #if !os(macOS)
        throw XCTSkip("the Mac's window inspector; iOS lays the chat out in the lobby")
        #else
        let closed = ["-macLobbyInspectorClosed", "YES"]
        for (fixture, toggleId, fieldId) in [("game-lobby", "lobby.inspector", "lobbyChatField"),
                                             ("tournament-lobby", "tournament.inspector", "tournamentChatField")] {
            let app = Fixture.launch(fixture, extra: closed)
            XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), fixture)
            let toggle = app.buttons[toggleId]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), "\(fixture): no \(toggleId)")
            XCTAssertEqual(toggle.shownText, "Show Chat", "\(fixture): the chat starts closed")
            XCTAssertFalse(app.textFields[fieldId].exists, "\(fixture): the closed chat's field shows")
            app.terminate()
        }
        // the main room keeps its own choice: the lobbies' closed chat leaves it open...
        let room = Fixture.launch("main-room", extra: closed)
        XCTAssertTrue(Fixture.readyElement(room, "main-room").waitForExistence(timeout: 20))
        XCTAssertTrue(room.textFields["mainRoomChatField"].waitForExistence(timeout: 5), "the main room's chat follows its own key")
        XCTAssertFalse(Self.waitFocus(room.textFields["mainRoomChatField"], timeout: 1),
                       "the main room's chat shown at launch took the cursor (audit item 6: only the player's open does)")
        room.terminate()
        // ...and the main room's closed chat leaves the lobby's open
        let lobby = Fixture.launch("game-lobby", extra: ["-macMainRoomInspectorClosed", "YES"])
        XCTAssertTrue(Fixture.readyElement(lobby, "game-lobby").waitForExistence(timeout: 20))
        XCTAssertTrue(lobby.textFields["lobbyChatField"].waitForExistence(timeout: 5), "the lobby's chat follows its own key")
        XCTAssertEqual(lobby.buttons["lobby.inspector"].shownText, "Hide Chat")
        lobby.terminate()
        #endif
    }

    /// The Mac: a hidden lobby chat counts other people's lines on its toggle (`MacChatUnread`):
    /// the lobby's history never badges, a line from someone else while it is hidden reads
    /// "1 unread" (VoiceOver's value; the badge on the toolbar button), never mine or the room's
    /// System line, opening the chat clears it, and hiding it again counts from there. The fixture's
    /// `-uiChatWhileClosed YES` sends System, my own and hal's line 1 s after each close.
    func testAHiddenLobbyChatCountsUnreadLines() throws {
        #if !os(macOS)
        throw XCTSkip("the Mac's window inspector; iOS lays the chat out in the lobby")
        #else
        hiddenChatCountsUnread("game-lobby", toggle: "lobby.inspector", field: "lobbyChatField")
        hiddenChatCountsUnread("tournament-lobby", toggle: "tournament.inspector", field: "tournamentChatField")
        #endif
    }

    /// The Mac: a player who hid the lobby chat once arrives in every later lobby with it hidden
    /// (`macLobbyInspectorClosed` persists). Arriving counts as seeing, so the lobby's history (four
    /// lines from kim, hal and jon in the fixture) never badges: the toggle has no value on arrival,
    /// and when the fixture's System, my own and hal's lines come (5 s after launch), it reads
    /// "1 unread", not "5 unread". Nothing toggles the chat, so only the arrival marks the history seen.
    func testALobbyChatHiddenOnArrivalCountsNoHistory() throws {
        #if !os(macOS)
        throw XCTSkip("the Mac's window inspector; iOS lays the chat out in the lobby")
        #else
        for (fixture, toggleId, fieldId) in [("game-lobby", "lobby.inspector", "lobbyChatField"),
                                             ("tournament-lobby", "tournament.inspector", "tournamentChatField")] {
            let app = Fixture.launch(fixture, extra: ["-macLobbyInspectorClosed", "YES", "-uiChatWhileClosed", "YES"])
            XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), fixture)
            let toggle = app.buttons[toggleId]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), "\(fixture): no \(toggleId)")
            XCTAssertEqual(toggle.shownText, "Show Chat", "\(fixture): the chat starts hidden")
            XCTAssertFalse(app.textFields[fieldId].exists, "\(fixture): the hidden chat's field shows")
            XCTAssertEqual(unreadValue(toggle), "", "\(fixture): the lobby's history counts on arrival")
            XCTAssertTrue(waitForUnread(toggle, "1 unread", timeout: 12),
                          "\(fixture): after hal's line the hidden chat's value is \"\(unreadValue(toggle))\"")
            app.terminate()
        }
        #endif
    }

    #if os(macOS)
    private func unreadValue(_ e: XCUIElement) -> String { (e.value as? String) ?? "" }

    private func waitForUnread(_ e: XCUIElement, _ words: String, timeout: TimeInterval = 6) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", words), object: e)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    private func hiddenChatCountsUnread(_ fixture: String, toggle toggleId: String, field fieldId: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        let app = Fixture.launch(fixture, extra: ["-uiChatWhileClosed", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), fixture, file: file, line: line)
        sleep(1)
        let toggle = app.buttons[toggleId]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "\(fixture): no \(toggleId)", file: file, line: line)
        XCTAssertEqual(toggle.shownText, "Hide Chat", "\(fixture): open at a fixture launch", file: file, line: line)
        XCTAssertEqual(unreadValue(toggle), "", "\(fixture): the open chat (its history) counts nothing", file: file, line: line)

        // hidden: hal's line counts, mine and the System line do not
        toggle.tap()
        XCTAssertTrue(app.textFields[fieldId].waitForNonExistence(timeout: 5), "\(fixture): the chat did not close", file: file, line: line)
        XCTAssertTrue(waitForUnread(toggle, "1 unread"), "\(fixture): the hidden chat's value is \"\(unreadValue(toggle))\"",
                      file: file, line: line)
        XCTAssertEqual(app.buttons.matching(identifier: toggleId).count, 1, "\(fixture): the toggle keeps its id", file: file, line: line)
        XCTAssertEqual(toggle.shownText, "Show Chat", file: file, line: line)
        XCTAssertTrue(Fixture.inWindowToolbar(app, toggle), "\(fixture): the toggle left the toolbar", file: file, line: line)
        let bar = XCTAttachment(screenshot: Fixture.mainWindow(app).toolbars.firstMatch.screenshot())
        bar.name = "mac-\(fixture)-unread-toolbar"
        bar.lifetime = .keepAlways
        add(bar)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "mac-\(fixture)-unread-window"
        shot.lifetime = .keepAlways
        add(shot)

        // opening it clears the count
        toggle.tap()
        XCTAssertTrue(app.textFields[fieldId].waitForExistence(timeout: 5), "\(fixture): the chat did not open", file: file, line: line)
        XCTAssertTrue(waitForUnread(toggle, ""), "\(fixture): still \"\(unreadValue(toggle))\" with the chat open", file: file, line: line)

        // hidden again (by the menu's key): counts from what was seen, so hal's new line is the one
        app.typeKey("i", modifierFlags: [.option, .command])
        XCTAssertTrue(app.textFields[fieldId].waitForNonExistence(timeout: 5), "\(fixture): Opt-Cmd-I did not close it", file: file, line: line)
        XCTAssertTrue(waitForUnread(toggle, "1 unread"), "\(fixture): the second close reads \"\(unreadValue(toggle))\"",
                      file: file, line: line)
        app.typeKey("i", modifierFlags: [.option, .command])
        XCTAssertTrue(app.textFields[fieldId].waitForExistence(timeout: 5), "\(fixture): Opt-Cmd-I did not open it", file: file, line: line)
        XCTAssertTrue(waitForUnread(toggle, ""), "\(fixture): Opt-Cmd-I left \"\(unreadValue(toggle))\"", file: file, line: line)
        app.terminate()
    }

    private func chatInspectorToggles(_ fixture: String, toggle toggleId: String, field fieldId: String, players playersId: String,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let app = Fixture.launch(fixture)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), fixture, file: file, line: line)
        sleep(1)
        // one toggle, in the window's toolbar, on this screen only (never the main room's)
        let toggles = app.buttons.matching(identifier: toggleId).allElementsBoundByIndex
        XCTAssertEqual(toggles.count, 1, "\(fixture): \(toggleId) x\(toggles.count)", file: file, line: line)
        XCTAssertFalse(app.buttons["mainRoom.inspector"].exists, "\(fixture): the main room's toggle", file: file, line: line)
        let toggle = app.buttons[toggleId]
        XCTAssertTrue(Fixture.inWindowToolbar(app, toggle), "\(fixture): \(toggleId) is not in the window's toolbar", file: file, line: line)
        XCTAssertEqual(toggle.shownText, "Hide Chat", "\(fixture): open at a fixture launch", file: file, line: line)

        // a draft in the inspector's field
        let field = app.textFields[fieldId]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "\(fixture): no \(fieldId)", file: file, line: line)
        // shown by itself at launch (a fixture launch opens the lobbies' chat): no cursor in it
        XCTAssertFalse(Self.waitFocus(field, timeout: 1), "\(fixture): the chat shown at launch took the cursor", file: file, line: line)
        let players = app.descendants(matching: .any)[playersId]
        XCTAssertTrue(players.waitForExistence(timeout: 5), "\(fixture): no \(playersId)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(field.windowFrame.minX, players.windowFrame.maxX - 1,
                                    "\(fixture): the chat \(field.windowFrame) is not right of the players \(players.windowFrame)", file: file, line: line)
        field.tap()
        field.typeText("gl")
        XCTAssertEqual(field.value as? String, "gl", "\(fixture): the draft", file: file, line: line)

        // the toggle closes it; the lobby stays usable
        toggle.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "\(fixture): the field outlived the closed chat", file: file, line: line)
        XCTAssertEqual(app.buttons[toggleId].shownText, "Show Chat", "\(fixture): the toggle's words", file: file, line: line)
        XCTAssertTrue(players.exists, "\(fixture): the players went with the chat", file: file, line: line)
        let leave = buttons(app, "label CONTAINS %@", "Leave")
        XCTAssertEqual(leave.count, 1, "\(fixture): Leave \(leave.map(\.shownText))", file: file, line: line)
        XCTAssertTrue(leave.first?.isHittable ?? false, "\(fixture): Leave is not hittable with the chat closed", file: file, line: line)

        // View > Show Chat (Opt-Cmd-I) opens it again, the draft kept, the cursor in the field
        app.menuBars.menuBarItems["View"].click()
        XCTAssertTrue(Self.menuItem(app, "Show Chat").waitForExistence(timeout: 3), "\(fixture): View's item has the toggle's words", file: file, line: line)
        XCTAssertFalse(Self.menuItem(app, "Show Inspector").exists, "\(fixture): never \"Show Inspector\"", file: file, line: line)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("i", modifierFlags: [.option, .command])
        let back = app.textFields[fieldId]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "\(fixture): Opt-Cmd-I did not open the chat", file: file, line: line)
        XCTAssertEqual(back.value as? String, "gl", "\(fixture): the draft after closing and opening", file: file, line: line)
        XCTAssertEqual(app.buttons[toggleId].shownText, "Hide Chat", file: file, line: line)
        XCTAssertTrue(Self.waitFocus(back), "\(fixture): Opt-Cmd-I's open puts the cursor in the chat field", file: file, line: line)
        app.typeText("!")
        XCTAssertEqual(back.value as? String, "gl!", "\(fixture): typing goes to the chat at once", file: file, line: line)
        // the toolbar toggle's open does the same
        app.typeKey(.escape, modifierFlags: [])
        app.buttons[toggleId].tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 5), file: file, line: line)
        app.buttons[toggleId].tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(Self.waitFocus(back), "\(fixture): the toggle's open puts the cursor in the chat field", file: file, line: line)

        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "mac-\(fixture)-chat-inspector"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
    }
    #endif

    /// The Mac's Game menu leaves a lobby as its Leave does (audit item 6, 2026-12-04: the item
    /// "Exit Game…" at the table has a match for a lobby or tournament): the game lobby's "Leave
    /// Lobby" (Cmd-Delete; no question, as its button), the tournament member's "Leave
    /// Tournament…" (Cmd-Delete, its alert), the host's "End Tournament…" (its alert), the results'
    /// "Return to Main Room" (Cmd-Delete, as its button). The menu never says "Leave Game…" or
    /// "Show Game Log".
    func testTheGameMenuLeavesTheLobbies() throws {
        #if !os(macOS)
        throw XCTSkip("the Mac's menu bar")
        #else
        let lobby = Fixture.launch("game-lobby")
        XCTAssertTrue(Fixture.readyElement(lobby, "game-lobby").waitForExistence(timeout: 20))
        sleep(1)
        lobby.typeKey(.escape, modifierFlags: [])  // a chat field with the cursor gives it up (Cmd-Delete is its then)
        Self.openGameMenu(lobby)
        XCTAssertTrue(Self.menuItem(lobby, "Leave Lobby").isEnabled, "Game > Leave Lobby")
        XCTAssertFalse(Self.menuItem(lobby, "End Tournament\u{2026}").isEnabled, "no End Tournament in a game lobby")
        XCTAssertFalse(Self.menuItem(lobby, "Leave Game\u{2026}").exists)
        XCTAssertFalse(Self.menuItem(lobby, "Show Game Log").exists)
        lobby.typeKey(.escape, modifierFlags: [])
        lobby.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(Self.waitSent(lobby, "leaveLobby"), "Cmd-Delete leaves the lobby: \(Fixture.probe(lobby, "fixture.sent"))")
        lobby.terminate()

        // a member: Leave Tournament…, through its alert; Escape keeps
        let member = Fixture.launch("tournament-lobby")
        XCTAssertTrue(Fixture.readyElement(member, "tournament-lobby").waitForExistence(timeout: 20))
        sleep(1)
        member.typeKey(.escape, modifierFlags: [])
        Self.openGameMenu(member)
        XCTAssertTrue(Self.menuItem(member, "Leave Tournament\u{2026}").isEnabled, "Game > Leave Tournament…")
        XCTAssertFalse(Self.menuItem(member, "End Tournament\u{2026}").isEnabled, "a member has no End")
        member.typeKey(.escape, modifierFlags: [])
        member.typeKey(.delete, modifierFlags: .command)
        let ask = Fixture.alert(member, "Leave tournament?")
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "Cmd-Delete asks first")
        member.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(ask.waitForNonExistence(timeout: 3), "Escape keeps the tournament")
        XCTAssertFalse(Fixture.probe(member, "fixture.sent").contains("leaveTournament"), "keeping sends nothing")
        member.terminate()

        // the host: End Tournament…, through its alert
        let host = Fixture.launch("tournament-rounds")
        XCTAssertTrue(Fixture.readyElement(host, "tournament-rounds").waitForExistence(timeout: 20))
        sleep(1)
        Self.openGameMenu(host)
        let end = Self.menuItem(host, "End Tournament\u{2026}")
        XCTAssertTrue(end.isEnabled, "the host's Game > End Tournament…")
        XCTAssertTrue(Self.menuItem(host, "Leave Tournament\u{2026}").isEnabled, "and Leave Tournament…")
        end.click()
        let endAsk = Fixture.alert(host, "End tournament?")
        XCTAssertTrue(endAsk.waitForExistence(timeout: 5), "End asks first")
        host.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(endAsk.waitForNonExistence(timeout: 3))
        XCTAssertFalse(Fixture.probe(host, "fixture.sent").contains("cancelTournament"), "keeping sends nothing")
        host.terminate()

        // the results: the item is the screen's Return to Main Room (no Leave there), enabled, and
        // Cmd-Delete goes back to the main room as the button does, asking nothing
        let results = Fixture.launch("tournament-results", extra: ["-uiPlainResults", "YES"])
        XCTAssertTrue(Fixture.readyElement(results, "tournament-results").waitForExistence(timeout: 20))
        sleep(1)
        results.typeKey(.escape, modifierFlags: [])
        Self.openGameMenu(results)
        XCTAssertTrue(Self.menuItem(results, "Return to Main Room").isEnabled, "Game > Return to Main Room on the results")
        XCTAssertFalse(Self.menuItem(results, "Leave Tournament\u{2026}").exists, "no greyed Leave on the results")
        XCTAssertFalse(Self.menuItem(results, "End Tournament\u{2026}").isEnabled)
        results.typeKey(.escape, modifierFlags: [])
        results.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(results.descendants(matching: .any)["screen.mainRoom"].waitForExistence(timeout: 5),
                      "Cmd-Delete returns to the main room")
        results.terminate()
        #endif
    }

    #if os(macOS)
    /// An item of the menu bar's menus (never a window's menu).
    static func menuItem(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.menuBars.menuItems[title].firstMatch
    }

    static func openGameMenu(_ app: XCUIApplication) {
        app.menuBars.menuBarItems["Game"].click()
    }

    static func waitFocus(_ e: XCUIElement, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        func focused() -> Bool { (e.value(forKey: "hasKeyboardFocus") as? Bool) ?? false }
        while !focused() && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        return focused()
    }

    static func waitSent(_ app: XCUIApplication, _ words: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !Fixture.probe(app, "fixture.sent").contains(words) && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        return Fixture.probe(app, "fixture.sent").contains(words)
    }
    #endif

    private func lobbyLeave(_ fixture: String, label: String = "Leave") {
        lobbyLeave(fixture, labels: [label])
    }

    private func lobbyLeave(_ fixture: String, labels: [String]) {
        let app = Fixture.launch(fixture)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20))
        sleep(1)
        let column = verticalBarColumn(app)
        for label in labels { assertControl(app, "label CONTAINS %@", label, column: column) }
        assertContentClear(app, column: column, barLabels: labels)
        app.terminate()
    }
}
