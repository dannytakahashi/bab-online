#if os(macOS)
import XCTest

/// The Mac table played by the keyboard alone (iOSClient/CLAUDE.md "macOS app", Next: "a live Mac
/// play-through by keyboard only"), against the table fixtures (no server): nothing here clicks
/// or moves the pointer; every step is a key press (`typeKey` / `typeText`) on the app, as a
/// person with no mouse would play.
///
/// The table's keys (read from the app, 2026-12-04):
/// - The hand (HandKeyboard, the scene's `keyDown`; TableKeyboard hands them to the scene while
///   no control has the keys): Left / Up and Right / Down move the focus, Home and End jump, the
///   first navigation key reaches the hand's one stop (the first playable card), Return and Space
///   do what a click does (click plays on the Mac), a dimmed card answers with its reason, Esc
///   clears the focus.
/// - My bid panel (TableKeys / BidKeyEntry): a digit highlights that bid, two digits within 0.8 s
///   a bid of 10 to 13, B the bore, Return submits the highlighted bid, Esc clears it.
/// - Bare M mutes, a held `` ` `` shows the voice panel (voice is off in fixtures: not here).
/// - The menus (BABCommands): Cmd-/ Ask a Bot for Advice, Cmd-L Show / Hide Game Log, Opt-Cmd-I
///   the inspector, Cmd-Delete Leave Game… (the "Exit game?" alert: Escape keeps, Cmd-Delete exits;
///   Return is never the destructive choice).
///
/// Each step is checked through the DEBUG probes: "table.keys" (the keys' owner, the hand's
/// focus, its ring), "bidOverlay.value" (the highlighted bid), "fixture.sent" (what the app
/// sent: `playerBid:<bid>`, `playCard:<rank>_<suit>`, chat lines), "table.state".
final class MacKeyboardPlayUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    // MARK: - Helpers

    /// A table fixture, its table up and its probes settled; click plays (the Mac's default,
    /// pinned so a stored preference from another run cannot change it).
    private func launch(_ fixture: String, _ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch(fixture, extra: ["-cardActivation", "clickPlays", "-uiToasts", "YES"] + extra)
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20), "\(fixture): the table is up")
        _ = Fixture.settledState(app)
        // where the keys are before any key press (the log shows it for a failure's diagnosis)
        print("MacKeyboardPlay: \(fixture) at launch: \(Fixture.probe(app, "table.keys"))")
        return app
    }

    private func press(_ app: XCUIApplication, _ key: XCUIKeyboardKey, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: modifiers)
    }

    private func press(_ app: XCUIApplication, _ key: String, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: modifiers)
    }

    /// Polls probe `id` until `ok` holds (up to `timeout`); returns its last value.
    @discardableResult
    private func waitProbe(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 5, _ ok: (String) -> Bool) -> String {
        var value = Fixture.probe(app, id)
        let deadline = Date().addingTimeInterval(timeout)
        while !ok(value) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            value = Fixture.probe(app, id)
        }
        return value
    }

    /// One field of "table.keys" ("focus", "ring", "responder", "lifted", "first").
    private func keysField(_ app: XCUIApplication, _ name: String) -> String {
        field(Fixture.probe(app, "table.keys"), name)
    }

    private func field(_ probe: String, _ name: String) -> String {
        probe.split(separator: " ").first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) } ?? "<no \(name)>"
    }

    /// The bid panel's highlighted bid ("-": none).
    private func selectedBid(_ app: XCUIApplication) -> String {
        let panel = app.descendants(matching: .any)["bidOverlay"].firstMatch
        return panel.waitForExistence(timeout: 5) ? (panel.probeValue ?? "<nil>") : "<no bidOverlay>"
    }

    private func waitBid(_ app: XCUIApplication, _ bid: String, timeout: TimeInterval = 3) -> String {
        var now = selectedBid(app)
        let deadline = Date().addingTimeInterval(timeout)
        while now != bid && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            now = selectedBid(app)
        }
        return now
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: - The hand

    /// trick-mid-lead3 (I am seat 1, my turn; clubs led, I hold clubs): the first arrow reaches
    /// my first playable card, the arrows, Home and End move the focus with its ring, Esc clears
    /// it, Return on a dimmed card says why, Return on a playable card plays it.
    func testTheArrowsMoveTheHandAndReturnPlaysACard() {
        let app = launch("trick-mid-lead3")
        XCTAssertEqual(keysField(app, "focus"), "-", "nothing focused before a key: \(Fixture.probe(app, "table.keys"))")

        // the first arrow reaches the hand's one stop: my first playable card (a club)
        press(app, .rightArrow)
        let first = waitProbe(app, "table.keys") { field($0, "focus") != "-" }
        let stop = field(first, "focus")
        XCTAssertTrue(stop.hasSuffix("_clubs"), "the first arrow focuses the first playable card (a club): \(first)")
        XCTAssertEqual(field(first, "ring"), "1", "the focus ring shows: \(first)")
        XCTAssertEqual(field(first, "responder"), "table", "the table has the keys now: \(first)")
        attach(app, "kb-hand-focus")

        // Home and End jump to the ends; Right / Left step
        press(app, .home)
        let home = field(waitProbe(app, "table.keys") { field($0, "focus") != stop }, "focus")
        XCTAssertNotEqual(home, stop, "Home moves to the hand's first card")
        press(app, .end)
        let end = field(waitProbe(app, "table.keys") { field($0, "focus") != home }, "focus")
        XCTAssertNotEqual(end, home, "End moves to the hand's last card")
        press(app, .leftArrow)
        let left = field(waitProbe(app, "table.keys") { field($0, "focus") != end }, "focus")
        XCTAssertNotEqual(left, end, "Left steps back")

        // Esc clears the focus; the next arrow comes back to the stop
        press(app, .escape)
        XCTAssertEqual(field(waitProbe(app, "table.keys") { field($0, "focus") == "-" }, "focus"), "-", "Esc clears the focus")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "-", "moving the focus sends nothing")

        // with nothing focused any navigation key only reaches the stop (the web's one tab stop)
        press(app, .home)
        XCTAssertEqual(field(waitProbe(app, "table.keys") { field($0, "focus") != "-" }, "focus"), stop,
                       "the first key after Esc reaches the stop again")
        // then Home: the hand's first card, the 5 of Spades, dimmed (I must follow clubs): Return says why
        press(app, .home)
        let dimmed = field(waitProbe(app, "table.keys") { field($0, "focus") != stop }, "focus")
        XCTAssertEqual(dimmed, "5_spades", "Home: the hand's first card")
        press(app, .return)
        let toast = app.descendants(matching: .any).matching(Fixture.predicate("label CONTAINS %@", "Must follow suit")).firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "Return on the dimmed \(dimmed) says why")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "-", "a dimmed card plays nothing")
        XCTAssertTrue(Fixture.settledState(app).contains("hand=12"), Fixture.probe(app, "table.state"))

        // to the first playable card, then Return plays it (click plays)
        var steps = 0
        while keysField(app, "focus") != stop && steps < 13 {
            press(app, .rightArrow)
            steps += 1
        }
        XCTAssertEqual(keysField(app, "focus"), stop, "the arrows reach \(stop)")
        press(app, .return)
        let sent = waitProbe(app, "fixture.sent") { $0.contains("playCard:") }
        XCTAssertEqual(sent, "playCard:\(stop)", "Return plays the focused card")
        let state = waitProbe(app, "table.state", timeout: 5) { $0.contains("hand=11") }
        XCTAssertTrue(state.contains("hand=11") && state.contains("trick=3"), "the card left my hand for the trick: \(state)")
        attach(app, "kb-hand-played")
        app.terminate()
    }

    // MARK: - The bid panel

    /// bidding-mid (I am seat 4, my bid turn, 12 cards): a digit highlights its bid, Esc clears
    /// it, two digits typed together make 12, Return submits it.
    func testDigitsChooseABidAndReturnSubmitsIt() {
        let app = launch("bidding-mid")
        XCTAssertEqual(selectedBid(app), "-", "nothing highlighted at first")

        press(app, "3")
        XCTAssertEqual(waitBid(app, "3"), "3", "3 highlights the bid 3")
        press(app, .escape)
        XCTAssertEqual(waitBid(app, "-"), "-", "Esc clears it")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "-", "choosing sends nothing")

        // two digits within the 0.8 s window: 12 (my whole hand)
        app.typeText("12")
        XCTAssertEqual(waitBid(app, "12"), "12", "1 then 2 highlights 12")
        attach(app, "kb-bid-12")
        press(app, .return)
        let sent = waitProbe(app, "fixture.sent") { $0.contains("playerBid:") }
        XCTAssertEqual(sent, "playerBid:12", "Return submits the highlighted bid")
        app.terminate()
    }

    // MARK: - The menus' keys

    /// Cmd-/ asks a bot (the fixture answers /help as the server does); Cmd-L shows the game log:
    /// from the inspector closed it opens on Log, from the inspector open on Chat it switches to
    /// Log (the old Cmd-L hid it), and on Log it hides it; Opt-Cmd-I shows and hides the
    /// inspector, all with the keys alone. A fixture launch starts the segment on Chat
    /// (`UIFixture.resetMacInspectors`), so a remembered Log never decides the result.
    func testAskAndTheLogByTheirShortcuts() {
        var app = launch("bidding-mid", ["-uiAssist", "YES"])
        press(app, "/", .command)
        let sent = waitProbe(app, "fixture.sent") { $0.contains("/help") }
        XCTAssertTrue(sent.contains("/help"), "Cmd-/ asks a bot for advice: \(sent)")

        // from the inspector closed (the table remembers it across launches) on Chat
        var inspector = app.descendants(matching: .any)["inspector"].firstMatch
        if inspector.exists {
            press(app, "i", [.option, .command])
            XCTAssertTrue(inspector.waitForNonExistence(timeout: 3), "Opt-Cmd-I hides the inspector")
        }
        press(app, "l", .command)
        XCTAssertTrue(inspector.waitForExistence(timeout: 3), "Cmd-L shows the game log")
        XCTAssertTrue(picked(inspector, "Log"), "on its Log segment, from Chat")
        attach(app, "kb-log")
        press(app, "l", .command)
        XCTAssertTrue(inspector.waitForNonExistence(timeout: 3), "Cmd-L again hides it")
        app.terminate()

        // a new launch: the segment is back on Chat; the inspector open on Chat, Cmd-L picks Log
        app = launch("bidding-mid")
        inspector = app.descendants(matching: .any)["inspector"].firstMatch
        if !inspector.exists {
            press(app, "i", [.option, .command])
            XCTAssertTrue(inspector.waitForExistence(timeout: 3), "Opt-Cmd-I shows the inspector")
        }
        XCTAssertTrue(picked(inspector, "Chat"), "a fixture launch starts on Chat")
        press(app, "l", .command)
        XCTAssertTrue(picked(inspector, "Log"), "Cmd-L switches the open inspector to Log")
        XCTAssertTrue(inspector.exists, "and keeps it open")
        press(app, "l", .command)
        XCTAssertTrue(inspector.waitForNonExistence(timeout: 3), "Cmd-L on Log hides it")
        press(app, "i", [.option, .command])
        XCTAssertTrue(inspector.waitForExistence(timeout: 3), "Opt-Cmd-I shows the inspector")
        press(app, "i", [.option, .command])
        XCTAssertTrue(inspector.waitForNonExistence(timeout: 3), "Opt-Cmd-I hides it again")
        app.terminate()
    }

    /// The inspector's segment whose title starts with `title` ("Chat" may read "Chat (1)") is
    /// the picked one (polled up to 3 s).
    private func picked(_ inspector: XCUIElement, _ title: String) -> Bool {
        let segment = inspector.radioButtons.matching(NSPredicate(format: "title BEGINSWITH %@ OR label BEGINSWITH %@", title, title)).firstMatch
        let deadline = Date().addingTimeInterval(3)
        repeat {
            if segment.exists && segment.isPickedSegment { return true }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return false
    }

    // MARK: - Leaving

    /// Cmd-Delete opens the "Exit game?" alert; Escape keeps the seat (nothing sent); Cmd-Delete
    /// again, then Return (never the destructive choice) and Cmd-D (not its key) do nothing, and a
    /// fresh Cmd-Delete (the HIG's key for the destructive button) sends /leave.
    func testCmdDeleteLeavesThroughTheExitAlert() {
        let app = launch("trick-mid-lead3")
        press(app, .delete, .command)
        let alert = Fixture.alert(app, "Exit game?")
        XCTAssertTrue(alert.waitForExistence(timeout: 8), "Cmd-Delete asks first")
        attach(app, "kb-exit-alert")
        press(app, .escape)
        XCTAssertTrue(alert.waitForNonExistence(timeout: 3), "Escape keeps the seat")
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("/leave"), "keeping sends nothing")
        XCTAssertTrue(app.buttons["leave"].exists, "still at the table")

        press(app, .delete, .command)
        XCTAssertTrue(alert.waitForExistence(timeout: 8), "Cmd-Delete asks again")
        press(app, .return)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(alert.exists, "Return is never the destructive choice")
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("/leave"))
        press(app, "d", .command)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(alert.exists, "Cmd-D is not the destructive choice's key")
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("/leave"))
        press(app, .delete, .command)
        let sent = waitProbe(app, "fixture.sent") { $0.contains("/leave") }
        XCTAssertTrue(sent.contains("/leave"), "Cmd-Delete exits the game: \(sent)")
        XCTAssertTrue(alert.waitForNonExistence(timeout: 3), "the alert is gone")
        app.terminate()
    }
}
#endif
