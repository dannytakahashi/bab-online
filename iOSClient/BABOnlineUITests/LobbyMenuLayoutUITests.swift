import XCTest

/// The tournament lobby's layout (owner 2026-11-26): one action slot at the bottom (Ready ->
/// Unready; the host's Begin once allowed; the button never moves and nothing is under it, my own
/// check in the player list unreadies me, owner 2026-11-28), the host's Rounds picker in the
/// header, Leave / Stop Watching as the game lobby's back chevron with its word (owner 2026-11-27) on
/// the header's leading side before the title, the host's End Tournament an icon on the trailing
/// side (owner 2026-11-26: one action = one icon; the "…" menu only where an accessibility controls
/// row cannot fit Leave's words and End's icon, which no tested device reaches; in the Duo's vertical
/// bar Leave alone in the top pill as the game lobby's, End in its own pill under it), each confirmed
/// by a centred alert; and New Game
/// as a native menu with each choice's words under its name (Tournament among them), the trophy
/// opening the leaderboard. Fixture mode; run on the iPhone 18 Pro, the iPad and the iPhone Duo
/// closed and open (where the buttons are vertical bar items).
/// `TEST_RUNNER_BAB_SHOTS=<folder>` (+ `TEST_RUNNER_BAB_DEVICE=<tag>`) saves PNGs.
final class LobbyMenuLayoutUITests: XCTestCase {
    override func setUpWithError() throws {
        // the Mac has no Dynamic Type: the text-size tests cannot apply there
        // (testTheSlotAtLargeTextSizes runs: the slot pinned and on screen, the caption, the
        // host's buttons hold at any size; only "it grows with the text" is iOS's)
        try MacUIGuard.require(self, .textSize, for: ["testTheHostsWordsAtAccessibilitySizes",
                                                      "testTheMainRoomHeaderAtAX5"])
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private static let xxxl = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
    private static let ax5 = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        let env = ProcessInfo.processInfo.environment
        if let dir = env["BAB_SHOTS"], !dir.isEmpty {
            let tag = env["BAB_DEVICE"].map { "\($0)-" } ?? ""
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(tag)\(name).png"))
        }
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func lobby(_ fixture: String, _ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch(fixture, extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), "\(fixture) did not come up")
        return app
    }

    private func sent(_ app: XCUIApplication) -> String { Fixture.probe(app, "fixture.sent") }

    private func waitFor(_ what: String, timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue(condition(), what)
    }

    /// Inside the window and not under another element of the slot.
    private func assertOnScreen(_ app: XCUIApplication, _ e: XCUIElement, _ what: String) {
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(e.exists, "\(what) is missing")
        XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(e.frame), "\(what) \(e.frame) outside the window \(window)")
    }

    /// The confirmations' words (TournamentLobbyMenu.Copy and confirmMessage; the UI tests do not
    /// link the app).
    private enum TournamentCopy {
        static let endInTheLobby = "The tournament ends for everyone before it starts."
        static let endOnceBegun = "The tournament ends for everyone, and any games still in play stop now."
        static let hostLeavesTheLobby = "You can join again while it's waiting to start. Another player becomes the host."
        static let memberLeavesTheLobby = "You can join again while it's waiting to start."
        static let noWayBack = "You can't come back to this tournament, and you won't be among the winners."
        static let stopWatching = "You go back to the main room."
    }

    /// The fallback "…" menu (only where a header row cannot fit the host's two icons).
    private var more: (XCUIApplication) -> XCUIElement {
        { $0.buttons.matching(Fixture.predicate("identifier == %@ OR label == %@", "tournament.more", "More")).firstMatch }
    }

    // MARK: - The slot

    /// Host, lobby phase: Ready (primary), then Unready with what Begin waits for; once everyone
    /// is ready Begin Tournament, which sends beginTournament, with nothing under it: the host
    /// unreadies with the check on their own row (owner 2026-11-28).
    func testTheHostsSlotFromReadyToBegin() {
        var app = lobby("tournament-rounds")
        let slot = element(app, "tournament.ready")
        XCTAssertTrue(slot.waitForExistence(timeout: 5))
        XCTAssertEqual(slot.shownText, "Ready")
        XCTAssertFalse(element(app, "tournament.begin").exists, "one action at a time")
        XCTAssertTrue(endButton(app).exists && leaveButton(app).exists, "the host's two icons")
        XCTAssertFalse(more(app).exists, "no menu")
        assertOnScreen(app, slot, "Ready")
        shot("lobby-host")
        slot.tap()
        waitFor("Unready after Ready") { element(app, "tournament.ready").shownText == "Unready" }
        XCTAssertEqual(element(app, "tournament.slotCaption").shownText, "Waiting for 1 player to ready up, then you can begin")
        XCTAssertEqual(sent(app), "tournamentReady")
        shot("lobby-host-ready")
        element(app, "tournament.ready").tap()
        waitFor("Ready again") { element(app, "tournament.ready").shownText == "Ready" }
        XCTAssertEqual(sent(app), "tournamentReady|tournamentUnready")
        app.terminate()

        app = lobby("tournament-rounds", ["-uiAllReady", "YES"])
        let begin = element(app, "tournament.begin")
        XCTAssertTrue(begin.waitForExistence(timeout: 5))
        XCTAssertEqual(begin.shownText, "Begin Tournament")
        // the host takes it back with the check on their own row (owner 2026-11-28): nothing under Begin
        XCTAssertFalse(element(app, "tournament.readyToggle").exists, "no text toggle under Begin")
        XCTAssertFalse(app.buttons["Mark me not ready"].exists, "no text toggle under Begin")
        let mine = element(app, "tournament.myReady")
        XCTAssertEqual(mine.shownText, "Ready")
        XCTAssertTrue(mine.elementType == .button, "my check is a button")
        XCTAssertFalse(element(app, "tournament.ready").exists)
        shot("lobby-host-canbegin")
        begin.tap()
        waitFor("beginTournament sent") { sent(app) == "beginTournament" }
        mine.tap()
        waitFor("Unready from my check") { sent(app) == "beginTournament|tournamentUnready" }
        waitFor("back to the Ready slot") { element(app, "tournament.ready").shownText == "Ready" }
        XCTAssertEqual(mine.shownText, "Not ready")
        app.terminate()
    }

    /// The frame of `e` once it stops moving (the slot animates its changes over 0.2 s).
    private func settledFrame(_ e: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        var last = e.frame
        let end = Date().addingTimeInterval(5)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            let now = e.frame
            if now == last { return now }
            last = now
        }
        XCTFail("\(e) never settled", file: file, line: line)
        return last
    }

    /// Nothing of the slot under the button (its caption above it, no second control).
    private func assertNothingBelow(_ app: XCUIApplication, _ button: CGRect, _ what: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(element(app, "tournament.readyToggle").exists, "\(what): no toggle", file: file, line: line)
        let caption = element(app, "tournament.slotCaption")
        if caption.exists {
            if Fixture.isMac {
                // the Mac's native slot: the caption beside the button, on its leading side, in one row
                XCTAssertLessThanOrEqual(caption.frame.maxX, button.minX + 0.5,
                                         "\(what): the caption leading of the button, \(caption.frame) \(button)", file: file, line: line)
                XCTAssertGreaterThan(caption.frame.maxY, button.minY, "\(what): one row, \(caption.frame) \(button)", file: file, line: line)
                XCTAssertLessThan(caption.frame.minY, button.maxY, "\(what): one row, \(caption.frame) \(button)", file: file, line: line)
            } else {
                XCTAssertLessThanOrEqual(caption.frame.maxY, button.minY + 0.5,
                                         "\(what): the caption above the button, \(caption.frame) \(button)", file: file, line: line)
            }
        }
        if Fixture.isMac {
            // nothing of the lobby's own under the slot: the Mac's form ends above it
            let players = element(app, "tournament.players")
            if players.exists {
                XCTAssertLessThanOrEqual(players.frame.maxY, button.minY + 0.5, "\(what): the form above the slot", file: file, line: line)
            }
        }
    }

    /// The bottom button is a fixed anchor (owner 2026-11-28 on the open Duo: Begin moved up when
    /// Ready turned into it, since "Mark me not ready" sat under it): exactly the same frame as
    /// Ready, Begin Tournament, Unready and Ready again, at the default size and AX5; my own check
    /// in the player list is the button for my flag (the host's unready: Begin goes back to Ready).
    func testTheBottomButtonStaysPut() {
        for (tag, size) in [("default", [String]()), ("ax5", Self.ax5)] where MacUIGuard.runsTextSize(size) {
            // the host, everyone else ready: Ready -> Begin Tournament -> (my check) Ready -> (my check) Begin
            var app = lobby("tournament-rounds", size + ["-uiAllReady", "YES", "-uiMeReady", "NO"])
            let ready = element(app, "tournament.ready"), begin = element(app, "tournament.begin")
            let mine = element(app, "tournament.myReady")
            XCTAssertTrue(ready.waitForExistence(timeout: 5), "\(tag) host: Ready")
            XCTAssertEqual(ready.shownText, "Ready")
            let anchor = settledFrame(ready)
            assertOnScreen(app, ready, "\(tag) host Ready")
            assertNothingBelow(app, anchor, "\(tag) host Ready")
            ready.tap()
            waitFor("\(tag) host: Begin after Ready") { begin.exists }
            XCTAssertEqual(settledFrame(begin), anchor, "\(tag) host: Begin Tournament where Ready was")
            assertNothingBelow(app, anchor, "\(tag) host Begin")
            XCTAssertTrue(mine.waitForExistence(timeout: 5), "\(tag) host: my check")
            XCTAssertEqual(mine.shownText, "Ready", "\(tag) host: my check reads ready")
            // iOS: a 44 pt target; the Mac's pointer: the 28 pt square of a list row's control
            let target: CGFloat = Fixture.isMac ? 27.5 : 43.5
            XCTAssertGreaterThanOrEqual(mine.frame.width, target, "\(tag): a \(target) pt target")
            XCTAssertGreaterThanOrEqual(mine.frame.height, target, "\(tag): a \(target) pt target")
            mine.tap()
            waitFor("\(tag) host: Ready again after my check") { ready.exists && ready.shownText == "Ready" }
            XCTAssertEqual(sent(app), "tournamentReady|tournamentUnready")
            XCTAssertFalse(begin.exists, "\(tag) host: no Begin once unready")
            XCTAssertEqual(mine.shownText, "Not ready")
            XCTAssertEqual(settledFrame(ready), anchor, "\(tag) host: Ready where Begin was")
            mine.tap()
            waitFor("\(tag) host: Begin from my check") { begin.exists }
            XCTAssertEqual(sent(app), "tournamentReady|tournamentUnready|tournamentReady")
            XCTAssertEqual(settledFrame(begin), anchor, "\(tag) host: Begin again in the same place")
            app.terminate()

            // a member: Ready -> Unready (with its caption above) -> (my check) Ready
            app = lobby("tournament-lobby", size)
            let mReady = element(app, "tournament.ready"), mMine = element(app, "tournament.myReady")
            XCTAssertTrue(mReady.waitForExistence(timeout: 5), "\(tag) member: Ready")
            XCTAssertEqual(mReady.shownText, "Ready")
            let mAnchor = settledFrame(mReady)
            mReady.tap()
            waitFor("\(tag) member: Unready") { mReady.shownText == "Unready" }
            XCTAssertEqual(settledFrame(mReady), mAnchor, "\(tag) member: Unready where Ready was")
            XCTAssertTrue(element(app, "tournament.slotCaption").exists, "\(tag) member: the caption")
            assertNothingBelow(app, mAnchor, "\(tag) member Unready")
            XCTAssertEqual(mMine.shownText, "Ready")
            mMine.tap()
            waitFor("\(tag) member: Ready after my check") { mReady.shownText == "Ready" }
            XCTAssertEqual(sent(app), "tournamentReady|tournamentUnready")
            XCTAssertEqual(settledFrame(mReady), mAnchor, "\(tag) member: Ready again in the same place")
            app.terminate()
        }
    }

    /// Member, lobby phase: no picker, the count in the round line; Ready -> Unready, waiting.
    func testAMembersSlot() {
        let app = lobby("tournament-lobby")
        XCTAssertFalse(app.segmentedPickers["tournament.rounds"].exists, "only the host picks")
        XCTAssertEqual(element(app, "tournament.roundLine").shownText, "Waiting to start · 4 rounds")
        let slot = element(app, "tournament.ready")
        XCTAssertEqual(slot.shownText, "Ready")
        XCTAssertFalse(element(app, "tournament.begin").exists)
        shot("lobby-member")
        slot.tap()
        waitFor("Unready") { element(app, "tournament.ready").shownText == "Unready" }
        XCTAssertTrue(element(app, "tournament.slotCaption").shownText.hasPrefix("Waiting for"))
        shot("lobby-member-ready")
        app.terminate()
    }

    /// Between rounds: the host's Begin Next Round once everyone is ready (Start with ready
    /// players past the deadline: LobbyParityUITests); a member's Unready; nothing in a round.
    func testBetweenRoundsAndDuringARound() {
        var app = lobby("tournament-between", ["-uiHost", "ivy", "-uiAllReady", "YES"])
        let begin = element(app, "tournament.begin")
        XCTAssertTrue(begin.waitForExistence(timeout: 5))
        XCTAssertEqual(begin.shownText, "Begin Next Round")
        XCTAssertFalse(app.segmentedPickers["tournament.rounds"].exists, "no picker once begun")
        shot("between-host-canbegin")
        begin.tap()
        waitFor("beginNextRound sent") { sent(app) == "beginNextRound" }
        app.terminate()

        app = lobby("tournament-between", ["-uiHost", "ivy"])
        XCTAssertEqual(element(app, "tournament.ready").shownText, "Unready")
        XCTAssertTrue(element(app, "tournament.slotCaption").shownText.hasSuffix("then you can begin"))
        shot("between-host")
        app.terminate()

        app = lobby("tournament-between")
        XCTAssertEqual(element(app, "tournament.ready").shownText, "Unready", "ivy is ready in this fixture")
        XCTAssertFalse(element(app, "tournament.begin").exists)
        shot("between-member")
        app.terminate()

        for host in ["kim", "ivy"] {
            app = lobby("tournament-round", ["-uiHost", host])
            XCTAssertFalse(element(app, "tournament.ready").exists, "no Ready during a round (\(host))")
            XCTAssertFalse(element(app, "tournament.begin").exists, "no Begin during a round (\(host))")
            // the host keeps Leave and End Tournament, a member the Leave button alone
            XCTAssertTrue(leaveButton(app).exists, "Leave stays (\(host))")
            XCTAssertEqual(endButton(app).exists, host == "ivy", "End only for the host (\(host))")
            app.terminate()
        }
    }

    // MARK: - Leave / End Tournament / Stop Watching

    /// A Leave / End / Stop Watching button (before any alert is up: the alert has a "Leave
    /// Tournament" button too), by its identifier or its VoiceOver label (the vertical bar's item).
    private func entryButton(_ app: XCUIApplication, _ id: String, _ label: String) -> XCUIElement {
        app.buttons.matching(Fixture.predicate("identifier == %@ OR label == %@", id, label)).firstMatch
    }

    private func leaveButton(_ app: XCUIApplication) -> XCUIElement {
        entryButton(app, "tournament.leave", "Leave Tournament")
    }

    private func endButton(_ app: XCUIApplication) -> XCUIElement {
        entryButton(app, "tournament.end", "End Tournament")
    }

    /// A header as the game lobby's (owner 2026-11-27): the back control (Leave / Stop Watching)
    /// on the leading side before the title, End Tournament (the host's) on the trailing side
    /// after it; at the accessibility sizes both in the controls row above the title, Leave at its
    /// leading end and End after it. (The header is the left column's on a wide lobby, so this
    /// compares with the title, not the window.) In the vertical bar, nothing to check here.
    private func assertHeaderOrder(_ app: XCUIApplication, back: XCUIElement, end: XCUIElement? = nil,
                                   file: StaticString = #filePath, line: UInt = #line) {
        guard !Fixture.usesVerticalBar(app) else { return }
        if Fixture.isMac {
            // the Mac's native lobby: the tournament's name is the window's title (no title in the
            // content), Leave / Stop Watching the toolbar's navigation item, End a toolbar item
            // after it (2026-12-04 review)
            XCTAssertFalse(element(app, "tournament.title").exists, "no title in the content", file: file, line: line)
            XCTAssertTrue(Fixture.inWindowToolbar(app, back), "the back control in the toolbar: \(back.frame)", file: file, line: line)
            if let end {
                XCTAssertTrue(Fixture.inWindowToolbar(app, end), "End in the toolbar: \(end.frame)", file: file, line: line)
                XCTAssertLessThan(back.frame.maxX, end.frame.minX, "Leave leading, End trailing", file: file, line: line)
            }
            return
        }
        let title = element(app, "tournament.title")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the title", file: file, line: line)
        let window = app.windows.firstMatch.frame
        let b = back.frame, t = title.frame
        XCTAssertTrue(window.contains(b), "the back control on screen: \(b)", file: file, line: line)
        XCTAssertLessThan(b.minX, t.minX, "the back control on the leading side: \(b) \(t)", file: file, line: line)
        let oneRow = b.maxY > t.minY && b.minY < t.maxY
        if oneRow {
            XCTAssertLessThan(b.maxX, t.minX, "the back control, then the title: \(b) \(t)", file: file, line: line)
        } else {
            XCTAssertLessThan(b.maxY, t.minY + 1, "the controls row above the title: \(b) \(t)", file: file, line: line)
        }
        if let end {
            let e = end.frame
            XCTAssertTrue(window.contains(e), "End on screen: \(e)", file: file, line: line)
            XCTAssertLessThan(b.maxX, e.minX, "Leave leading, End trailing: \(b) \(e)", file: file, line: line)
            if oneRow { XCTAssertGreaterThan(e.minX, t.maxX, "the title, then End: \(t) \(e)", file: file, line: line) }
        }
    }

    /// Brings the entry point into reach (at AX5 the header can sit above a scrolled list).
    private func reach(_ app: XCUIApplication, _ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 5), "the entry point")
        for _ in 0..<4 where !e.isHittable { Fixture.scroll(app, up: false, velocity: .slow, toward: e, swiping: app) }
    }

    /// The host's two buttons, Leave and End Tournament (owner 2026-11-26: "tournament host should
    /// get two separate icons"): both reachable; in a header Leave on the leading side before the
    /// title and End on the trailing side (owner 2026-11-27, as the game lobby), in the Duo's bar a
    /// column, a pill each; no "…" menu (the fallback never shows on a tested device), nothing
    /// asked yet.
    @discardableResult
    private func hostButtons(_ app: XCUIApplication, file: StaticString = #filePath,
                             line: UInt = #line) -> (leave: XCUIElement, end: XCUIElement) {
        let leave = leaveButton(app), end = endButton(app)
        reach(app, end)
        XCTAssertTrue(leave.isHittable, "Leave is reachable", file: file, line: line)
        XCTAssertTrue(end.isHittable, "End Tournament is reachable", file: file, line: line)
        XCTAssertFalse(more(app).exists, "two icons, no menu", file: file, line: line)
        XCTAssertEqual(leave.shownText, "Leave Tournament", "VoiceOver hears the whole choice", file: file, line: line)
        XCTAssertEqual(end.shownText, "End Tournament", file: file, line: line)
        let l = leave.frame, e = end.frame
        XCTAssertFalse(l.intersects(e.insetBy(dx: 1, dy: 1)), "apart: \(l) \(e)", file: file, line: line)
        let row = abs(l.midY - e.midY) < 2, column = abs(l.midX - e.midX) < 2
        XCTAssertTrue(row || column, "side by side: \(l) \(e)", file: file, line: line)
        if row { assertHeaderOrder(app, back: leave, end: end, file: file, line: line) }
        if column {
            XCTAssertLessThan(l.maxY, e.minY + 1, "Leave on top in the bar", file: file, line: line)
            // Leave alone in the top pill as the game's Exit, End in its own pill under it (owner
            // 2026-11-27): on the open Duo (iOS 27.2) two items of one pill sit 14 pt apart, two
            // pills 22 pt
            XCTAssertGreaterThan(e.minY - l.maxY, 18, "End in its own pill: \(l) \(e)", file: file, line: line)
        }
        XCTAssertEqual(Fixture.alerts(app).count, 0, "nothing asked yet", file: file, line: line)
        return (leave, end)
    }

    /// The alert a choice opens: centred (no popover), its question and the consequence.
    private func openedAlert(_ app: XCUIApplication, _ question: String, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let alert = Fixture.alert(app, question)
        XCTAssertTrue(alert.waitForExistence(timeout: 4), "the alert \(question)", file: file, line: line)
        XCTAssertTrue(alert.staticTexts[message].exists, "it says what happens: \(message)", file: file, line: line)
        XCTAssertEqual(app.popovers.count, 0, "no popover", file: file, line: line)
        XCTAssertEqual(Fixture.alerts(app).count, 1, "one alert", file: file, line: line)
        // never a menu behind it
        XCTAssertFalse(app.buttons["End Tournament…"].exists, "no menu behind the alert", file: file, line: line)
        // UIKit lays the alert out: at AX5 on the closed Duo it is centred in the content beside the
        // vertical bar and overhangs the leading edge by about 10 pt (its message and buttons
        // scroll inside it); it is never wider than the window and its centre is on screen
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(alert.frame.width, window.width, "the alert \(alert.frame) fits \(window)", file: file, line: line)
        XCTAssertTrue(window.contains(CGPoint(x: alert.frame.midX, y: alert.frame.midY)), "the alert \(alert.frame) on \(window)", file: file, line: line)
        return alert
    }

    /// The alert's destructive button (`tournament.confirm`) and keep button (`tournament.keep`):
    /// UIAlertAction's accessibilityIdentifier, which XCUITest reads (the alert's tree lists each
    /// button twice, so the first match).
    private func confirm(_ alert: XCUIElement) -> XCUIElement { alert.buttons["tournament.confirm"].firstMatch }
    private func keep(_ alert: XCUIElement) -> XCUIElement { alert.buttons["tournament.keep"].firstMatch }

    private func waitGone(_ alert: XCUIElement, _ what: String) {
        waitFor(what) { !alert.exists }
    }

    /// End Tournament: the host's stop icon, a centred alert "End tournament?" with the
    /// consequence; Keep Tournament sends nothing; End Tournament sends cancelTournament (the wire
    /// event keeps its name).
    func testEndAsksInAnAlertAndKeepSendsNothing() {
        let app = lobby("tournament-rounds")
        let buttons = hostButtons(app)
        shot("host-icons")
        buttons.end.tap()
        var alert = openedAlert(app, "End tournament?", TournamentCopy.endInTheLobby)
        XCTAssertEqual(confirm(alert).shownText, "End Tournament")
        XCTAssertEqual(keep(alert).shownText, "Keep Tournament", "never a bare Cancel")
        XCTAssertEqual(sent(app), "-", "nothing sent before the confirmation")
        shot("alert-host-end")
        keep(alert).tap()
        waitGone(alert, "Keep Tournament closed the alert")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(sent(app), "-", "Keep Tournament keeps the tournament")
        XCTAssertTrue(element(app, "tournament.ready").exists, "still in the lobby")

        hostButtons(app).end.tap()
        alert = openedAlert(app, "End tournament?", TournamentCopy.endInTheLobby)
        confirm(alert).tap()
        waitFor("cancelTournament sent") { sent(app) == "cancelTournament" }
        app.terminate()
    }

    /// The host's Leave: its own icon, the alert says the role passes on; Stay keeps me there,
    /// Leave Tournament sends leaveTournament.
    func testTheHostsLeaveAsksInAnAlert() {
        let app = lobby("tournament-rounds")
        hostButtons(app).leave.tap()
        var alert = openedAlert(app, "Leave tournament?", TournamentCopy.hostLeavesTheLobby)
        XCTAssertEqual(confirm(alert).shownText, "Leave Tournament")
        XCTAssertEqual(keep(alert).shownText, "Stay")
        keep(alert).tap()
        waitGone(alert, "Stay closed the alert")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(sent(app), "-", "Stay keeps me in the tournament")
        hostButtons(app).leave.tap()
        alert = openedAlert(app, "Leave tournament?", TournamentCopy.hostLeavesTheLobby)
        shot("alert-host-leave")
        confirm(alert).tap()
        waitFor("leaveTournament sent") { sent(app) == "leaveTournament" }
        app.terminate()
    }

    /// End Tournament waits for the session (`-uiSessionPending YES`): disabled, while Leave never
    /// waits and still asks.
    func testEndWaitsForTheSessionAndLeaveDoesNot() {
        let app = lobby("tournament-rounds", ["-uiSessionPending", "YES"])
        let leave = leaveButton(app), end = endButton(app)
        reach(app, end)
        XCTAssertFalse(end.isEnabled, "End Tournament waits for the session")
        XCTAssertTrue(leave.isEnabled, "Leave never waits")
        shot("host-icons-session-pending")
        leave.tap()
        let alert = openedAlert(app, "Leave tournament?", TournamentCopy.hostLeavesTheLobby)
        keep(alert).tap()
        waitGone(alert, "Stay closed the alert")
        XCTAssertEqual(sent(app), "-")
        app.terminate()
    }

    /// During the cut the host has only Leave: one button, no End, no menu.
    func testTheHostDuringTheCutHasOnlyLeave() {
        let app = lobby("tournament-cut", ["-uiCut", "8 drawing", "-uiHost", "ivy"])
        let leave = leaveButton(app)
        reach(app, leave)
        XCTAssertFalse(endButton(app).exists, "no End during the cut")
        XCTAssertFalse(more(app).exists)
        app.terminate()
    }

    /// A member has ONE choice: Leave is a button (no "…", no menu), straight to its alert; Stay
    /// keeps me there, Leave Tournament sends leaveTournament.
    func testAMembersLeaveIsAButtonThatAsksFirst() {
        let app = lobby("tournament-between")
        let button = leaveButton(app)
        reach(app, button)
        XCTAssertFalse(more(app).exists, "no menu for one choice")
        XCTAssertEqual(button.shownText, "Leave Tournament", "VoiceOver hears the whole choice")
        XCTAssertFalse(endButton(app).exists, "only the host ends it")
        assertHeaderOrder(app, back: button)
        shot("member-button")
        button.tap()
        // between rounds a member who leaves is gone for good, never "a missed round scores..."
        var alert = openedAlert(app, "Leave tournament?", TournamentCopy.noWayBack)
        XCTAssertEqual(confirm(alert).shownText, "Leave Tournament")
        XCTAssertEqual(keep(alert).shownText, "Stay")
        shot("alert-member-leave")
        keep(alert).tap()
        waitGone(alert, "Stay closed the alert")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(sent(app), "-", "Stay keeps me in the tournament")
        XCTAssertTrue(leaveButton(app).exists, "still in the lobby")
        leaveButton(app).tap()
        alert = openedAlert(app, "Leave tournament?", TournamentCopy.noWayBack)
        confirm(alert).tap()
        waitFor("leaveTournament sent") { sent(app) == "leaveTournament" }
        app.terminate()
    }

    /// A spectator's Stop Watching is a button; its alert's Keep Watching keeps watching.
    func testASpectatorsStopWatchingIsAButtonThatAsksFirst() {
        let app = lobby("tournament-pairings", ["-uiSpectator", "YES"])
        let button = entryButton(app, "tournament.stopWatching", "Stop Watching")
        reach(app, button)
        XCTAssertFalse(more(app).exists, "no menu for one choice")
        XCTAssertFalse(leaveButton(app).exists)
        assertHeaderOrder(app, back: button)
        button.tap()
        var alert = openedAlert(app, "Stop watching?", TournamentCopy.stopWatching)
        XCTAssertEqual(confirm(alert).shownText, "Stop Watching")
        XCTAssertEqual(keep(alert).shownText, "Keep Watching")
        shot("alert-spectator")
        keep(alert).tap()
        waitGone(alert, "Keep Watching closed the alert")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(sent(app), "-")
        entryButton(app, "tournament.stopWatching", "Stop Watching").tap()
        alert = openedAlert(app, "Stop watching?", TournamentCopy.stopWatching)
        confirm(alert).tap()
        waitFor("leaveTournament sent") { sent(app) == "leaveTournament" }
        app.terminate()
    }

    /// A host hand-off while End's alert is up (`-uiHandOffOnAlert kim`, 3 s after it opens): End
    /// is no longer mine, so its alert goes with nothing sent, and only the member's Leave is left.
    func testAHostHandOffRemovesEndsAlert() {
        let app = lobby("tournament-rounds", ["-uiHandOffOnAlert", "kim"])
        hostButtons(app).end.tap()
        let alert = openedAlert(app, "End tournament?", TournamentCopy.endInTheLobby)
        waitFor("the hand-off took End's alert away", timeout: 6) { !alert.exists }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(Fixture.alerts(app).count, 0, "no other alert in its place")
        XCTAssertEqual(sent(app), "-", "nothing sent")
        XCTAssertTrue(leaveButton(app).waitForExistence(timeout: 3), "a member now: the Leave button")
        waitFor("no End for a member") { !endButton(app).exists }
        XCTAssertFalse(more(app).exists)
        app.terminate()
    }

    /// The role coming to me while Leave's alert is up (`-uiHost kim -uiHandOffOnAlert ivy`): the
    /// same alert stays and its consequence gains "Another player becomes the host." in place.
    func testAHandOffChangesLeavesWordsInPlace() {
        let app = lobby("tournament-rounds", ["-uiHost", "kim", "-uiHandOffOnAlert", "ivy"])
        let button = leaveButton(app)
        reach(app, button)
        button.tap()
        let alert = openedAlert(app, "Leave tournament?", TournamentCopy.memberLeavesTheLobby)
        let frame = alert.frame
        var seenGone = false
        let end = Date().addingTimeInterval(6)
        while !alert.staticTexts[TournamentCopy.hostLeavesTheLobby].exists && Date() < end {
            if Fixture.alerts(app).count == 0 { seenGone = true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertTrue(alert.staticTexts[TournamentCopy.hostLeavesTheLobby].exists, "the host's consequence")
        XCTAssertFalse(seenGone, "never closed and opened again")
        XCTAssertEqual(Fixture.alerts(app).count, 1)
        XCTAssertEqual(alert.frame.midX, frame.midX, accuracy: 1, "the same alert, where it was")
        shot("alert-handoff-in-place")
        confirm(alert).tap()
        waitFor("leaveTournament sent") { sent(app) == "leaveTournament" }
        app.terminate()
    }

    /// The tournament gone under Leave's alert with no screen change (`-uiResetOnAlert`: the state
    /// is reset 3 s after it opens): the alert goes with nothing sent, never "The tournament ends,
    /// since nobody else has joined." in place (review of PR #437).
    func testTheTournamentGoneRemovesTheAlert() {
        let app = lobby("tournament-between", ["-uiResetOnAlert", "YES"])
        let button = leaveButton(app)
        reach(app, button)
        button.tap()
        let alert = openedAlert(app, "Leave tournament?", TournamentCopy.noWayBack)
        waitFor("the tournament going took the alert away", timeout: 6) { !alert.exists }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(Fixture.alerts(app).count, 0, "no alert with new words in its place")
        XCTAssertEqual(sent(app), "-", "nothing sent")
        app.terminate()
    }

    /// A re-entry under End's alert (`-uiRejoinOnAlert`: 3 s after it opens, for 3 s): the same
    /// alert stays, its End Tournament disabled while the re-entry waits (as the icon is), then
    /// enabled again; it sends cancelTournament once tapped (review of PR #437: it closed the alert
    /// and sent nothing).
    func testEndsConfirmWaitsForTheReentry() {
        let app = lobby("tournament-rounds", ["-uiRejoinOnAlert", "YES"])
        hostButtons(app).end.tap()
        let alert = openedAlert(app, "End tournament?", TournamentCopy.endInTheLobby)
        XCTAssertTrue(confirm(alert).isEnabled, "enabled while the session is up")
        XCTAssertTrue(keep(alert).isEnabled)
        waitFor("disabled during the re-entry", timeout: 6) { !confirm(alert).isEnabled }
        XCTAssertTrue(alert.exists, "the same alert stays")
        XCTAssertTrue(keep(alert).isEnabled, "Keep Tournament never waits")
        shot("alert-end-waits")
        waitFor("enabled once the re-entry is answered", timeout: 6) { confirm(alert).isEnabled }
        XCTAssertEqual(sent(app), "-")
        confirm(alert).tap()
        waitFor("cancelTournament sent") { sent(app) == "cancelTournament" }
        app.terminate()
    }

    /// Screenshots of the buttons and each alert at the default size and AX5
    /// (`TEST_RUNNER_BAB_SHOTS`): the host in the lobby (its two icons: End, Leave), the host between
    /// rounds (End), a member between rounds (the Leave button), a spectator. Each alert must read
    /// whole in the picture.
    func testConfirmScreenshots() {
        // (who, launch, fixture, the button's identifier, question, message, file tag)
        let cases: [(String, [String], String, String, String, String, String)] = [
            ("host-lobby", [], "tournament-rounds", "tournament.end", "End tournament?", TournamentCopy.endInTheLobby, "end"),
            ("host-lobby", [], "tournament-rounds", "tournament.leave", "Leave tournament?", TournamentCopy.hostLeavesTheLobby, "leave"),
            ("host-between", ["-uiHost", "ivy"], "tournament-between", "tournament.end", "End tournament?", TournamentCopy.endOnceBegun, "end"),
            ("member-between", [], "tournament-between", "tournament.leave", "Leave tournament?", TournamentCopy.noWayBack, "leave"),
            ("spectator", ["-uiSpectator", "YES"], "tournament-pairings", "tournament.stopWatching", "Stop watching?", TournamentCopy.stopWatching, "stop"),
        ]
        for (size, args) in [("default", [String]()), ("ax5", Self.ax5)] where MacUIGuard.runsTextSize(args) {
            for (who, extra, fixture, id, question, message, tag) in cases {
                let app = lobby(fixture, extra + args)
                let label = ["tournament.end": "End Tournament", "tournament.leave": "Leave Tournament"][id] ?? "Stop Watching"
                let button = entryButton(app, id, label)
                if who.hasPrefix("host") { hostButtons(app) } else { reach(app, button); assertHeaderOrder(app, back: button) }
                XCTAssertTrue(button.isHittable, "\(size) \(who): the button")
                // one line in the AX controls row (review of PR #437: "Stop / Watching" was 132 pt)
                XCTAssertLessThan(button.frame.height, 100, "\(size) \(who): one line, \(button.frame)")
                shot("\(size)-\(who)-\(tag)-button")
                button.tap()
                let alert = openedAlert(app, question, message)
                XCTAssertTrue(confirm(alert).isHittable, "\(size) \(who): the confirm")
                XCTAssertTrue(keep(alert).isHittable, "\(size) \(who): the keep button")
                shot("\(size)-\(who)-\(tag)-alert")
                app.terminate()
            }
        }
    }

    /// The results: no menu, no Leave and no slot; the back control reads Main Room.
    func testNoMenuOnTheResults() {
        let app = lobby("tournament-results", ["-uiPlainResults", "YES"])
        XCTAssertTrue(app.buttons["Main Room"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(more(app).exists)
        XCTAssertFalse(leaveButton(app).exists)
        XCTAssertFalse(endButton(app).exists)
        XCTAssertFalse(element(app, "tournament.ready").exists)
        app.terminate()
    }

    // MARK: - Text sizes

    /// XXXL and AX5: the slot's button and caption are whole and on screen without scrolling
    /// (pinned: at AX5 the host's Rounds picker scrolls with the players, review of PR #430),
    /// the host's two buttons reachable, and the picker still there under the header.
    func testTheSlotAtLargeTextSizes() {
        for (tag, size) in [("xxxl", Self.xxxl), ("ax5", Self.ax5)] {
            let app = lobby("tournament-rounds", size + ["-uiMeReady", "YES"])
            let slot = element(app, "tournament.ready")
            XCTAssertTrue(slot.waitForExistence(timeout: 5), "\(tag): the slot")
            XCTAssertTrue(slot.isHittable, "\(tag): the slot is pinned, on screen at once")
            assertOnScreen(app, slot, "\(tag) slot")
            if MacUIGuard.applies(.textSize) {  // the Mac's text does not grow
                XCTAssertGreaterThan(slot.frame.height, 44, "\(tag): it grows with the text")
            }
            let caption = element(app, "tournament.slotCaption")
            assertOnScreen(app, caption, "\(tag) caption")
            XCTAssertTrue(endButton(app).exists && leaveButton(app).exists, "\(tag): the host's two buttons")
            XCTAssertFalse(more(app).exists, "\(tag): two icons fit, no menu")
            XCTAssertTrue(element(app, "tournament.rounds").exists, "\(tag): the host's Rounds picker")
            shot("lobby-host-ready-\(tag)")
            app.terminate()
        }
    }

    /// The accessibility sizes' controls row (review of PR #438: at every AX size the host's words
    /// went straight to two bare icons, while a member's Leave kept its word): in a header row the
    /// host's Leave keeps its word on the leading side and End Tournament shows its words where they
    /// fit (capped, TournamentLobbyMenu.wordCaps), with the mic on and off, End apart from the mic.
    /// In the Duo's vertical bar (a column) they are the bar's items.
    func testTheHostsWordsAtAccessibilitySizes() {
        let sizes = [("ax1", "UICTContentSizeCategoryAccessibilityM"), ("ax3", "UICTContentSizeCategoryAccessibilityXL"),
                     ("ax5", "UICTContentSizeCategoryAccessibilityXXXL")]
        for (tag, category) in sizes {
            for voice in [false, true] {
                let what = "\(tag)\(voice ? " voice" : "")"
                let app = lobby("tournament-between", ["-uiHost", "ivy", "-UIPreferredContentSizeCategoryName", category]
                                + (voice ? ["-uiVoice", "YES"] : []))
                let (leave, end) = hostButtons(app)
                let l = leave.frame, e = end.frame
                print("\(what): leave \(l) end \(e)")
                if abs(l.midY - e.midY) < 2 {
                    // End's words are known to fit at AX1 (with or without the mic) and at AX3
                    // without it on every tested width; at AX3 with the mic and at AX5 the
                    // documented trade-off lets End fall back to its icon, so those only print.
                    let showsWords = e.width > e.height * 2.5
                    if tag == "ax1" || (tag == "ax3" && !voice) {
                        XCTAssertTrue(showsWords, "\(what): End Tournament shows its words, \(e)")
                    } else {
                        print("\(what): End \(showsWords ? "words" : "icon")")
                    }
                    XCTAssertGreaterThan(l.width, l.height * 1.6, "\(what): Leave shows its word, \(l)")
                    let window = app.windows.firstMatch.frame
                    XCTAssertTrue(window.contains(e) && window.contains(l), "\(what): both whole on screen")
                    XCTAssertLessThan(l.height, 100, "\(what): one line")
                    if voice {
                        let mic = element(app, "tournament.mic")
                        XCTAssertTrue(mic.exists, "\(what): the mic")
                        print("\(what): mic \(mic.frame)")
                        XCTAssertLessThan(mic.frame.maxX, e.minX, "\(what): the mic, then End")
                        XCTAssertLessThan(l.maxX, mic.frame.minX, "\(what): Leave, then the mic")
                        XCTAssertLessThan(abs(mic.frame.midY - e.midY), 8, "\(what): one row")
                    }
                }
                shot("\(tag)\(voice ? "-voice" : "")-host-words")
                app.terminate()
            }
        }
    }

    /// The default one-row header with the mic (review of PR #438: a stop beside a mic): Leave
    /// leading, then the title, the mic and the count as the game lobby's, then End Tournament.
    func testTheHostsIconsBesideTheMic() {
        let app = lobby("tournament-between", ["-uiHost", "ivy", "-uiVoice", "YES"])
        let (leave, end) = hostButtons(app)
        let mic = element(app, "tournament.mic")
        if abs(leave.frame.midY - end.frame.midY) < 2 {
            XCTAssertTrue(mic.exists, "the mic")
            XCTAssertLessThan(mic.frame.maxX, end.frame.minX, "the mic, then End")
            XCTAssertLessThan(leave.frame.maxX, mic.frame.minX, "Leave, then the mic")
            print("mic \(mic.frame) end \(end.frame) leave \(leave.frame)")
        }
        shot("default-voice-host-icons")
        app.terminate()
    }

    // MARK: - New Game and the trophy

    private func mainRoom(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
        return app
    }

    private func subtitle(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(Fixture.predicate("label CONTAINS %@", words)).firstMatch
    }

    /// New Game is a native menu: each choice with its words as the subtitle (the item's label
    /// reads both), Tournament the third; nothing is sent until one is picked.
    func testNewGameIsAMenuWithSubtitles() {
        let app = mainRoom()
        Fixture.newGameButton(app).tap()
        let classic = Fixture.newGameChoice(app, "classic"), gyb = Fixture.newGameChoice(app, "gyb")
        let tournament = Fixture.newGameChoice(app, "tournament")
        XCTAssertTrue(classic.waitForExistence(timeout: 5))
        XCTAssertTrue(gyb.exists)
        XCTAssertTrue(tournament.exists, "Tournament is New Game's third choice")
        XCTAssertLessThan(gyb.frame.minY, tournament.frame.minY, "after the two games")
        XCTAssertTrue(subtitle(app, "4 players in two teams").exists, "Back Alley Bridge's subtitle")
        XCTAssertTrue(subtitle(app, "Score only by taking exactly what you bid").exists, "Get Your Bid's subtitle")
        XCTAssertTrue(subtitle(app, "Several rounds, a new partner each round. The top score wins.").exists,
                      "Tournament's subtitle, the web's words")
        XCTAssertFalse(app.staticTexts["New Game"].exists && app.buttons["Cancel"].exists, "no dialog with a Cancel")
        XCTAssertEqual(sent(app), "-")
        shot("newgame-menu")
        gyb.tap()
        waitFor("createLobby:gyb") { sent(app) == "createLobby:gyb" }
        app.terminate()
    }

    /// New Game's Tournament sends what creating a tournament always sent (createTournament).
    func testNewGamesTournamentCreatesATournament() {
        let app = mainRoom()
        Fixture.newGameButton(app).tap()
        let tournament = Fixture.newGameChoice(app, "tournament")
        XCTAssertTrue(tournament.waitForExistence(timeout: 5))
        tournament.tap()
        waitFor("createTournament sent") { sent(app) == "createTournament" }
        app.terminate()
    }

    /// New Game, and with it a tournament, waits for the session; the trophy (a sheet) does not.
    func testNewGameWaitsForTheSessionAndTheTrophyDoesNot() {
        let app = mainRoom(["-uiSessionPending", "YES"])
        XCTAssertFalse(Fixture.newGameButton(app).isEnabled)
        XCTAssertTrue(trophy(app).isEnabled)
        app.terminate()
    }

    /// The main room's header at AX5: whichever ViewThatFits form fits (words, New Game's word
    /// with the trophy's icon, or icons), New Game and the trophy are on screen and reachable.
    func testTheMainRoomHeaderAtAX5() {
        let app = mainRoom(Self.ax5)
        let newGame = Fixture.newGameButton(app), button = trophy(app)
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(newGame.isHittable, "New Game")
        XCTAssertTrue(button.isHittable, "the trophy")
        assertOnScreen(app, newGame, "New Game")
        assertOnScreen(app, button, "the trophy")
        XCTAssertFalse(newGame.frame.intersects(button.frame.insetBy(dx: 1, dy: 1)), "\(newGame.frame) \(button.frame)")
        print("ax5 header: New Game \(newGame.frame) trophy \(button.frame)")
        shot("mainroom-header-ax5")
        button.tap()
        XCTAssertTrue(Fixture.hasStats(app, "Leaderboard", within: 5))
        app.terminate()
    }

    private func trophy(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(Fixture.predicate("identifier == %@ OR label == %@", "mainRoom.leaderboard", "Leaderboard")).firstMatch
    }

    /// The open Duo's bar (owner 2026-11-27): New Game alone in the top pill; the trophy starts the
    /// bottom pill, above Players and the settings. A pill break is a wider gap than the spacing
    /// inside a pill.
    func testTheBarPutsTheTrophyInTheBottomPill() {
        let app = mainRoom()
        // only where the bar shows (the iPad's pose reads "vbar -")
        guard Fixture.usesVerticalBar(app) else { app.terminate(); return }
        let newGame = app.buttons.matching(Fixture.predicate("label BEGINSWITH %@", "New Game")).firstMatch
        let cup = trophy(app)
        let players = app.buttons.matching(Fixture.predicate("label CONTAINS %@", "online")).firstMatch
        let settings = app.buttons.matching(Fixture.predicate("label == %@", "Account settings")).firstMatch
        for (e, name) in [(newGame, "New Game"), (cup, "trophy"), (players, "Players"), (settings, "settings")] {
            XCTAssertTrue(e.waitForExistence(timeout: 5), name)
        }
        let n = newGame.frame, t = cup.frame, p = players.frame, s = settings.frame
        XCTAssertLessThan(n.midY, t.midY, "New Game above the trophy")
        XCTAssertLessThan(t.midY, p.midY, "the trophy above Players")
        XCTAssertLessThan(p.midY, s.midY, "Players above the settings")
        let pillBreak = t.minY - n.maxY, inside = p.minY - t.maxY
        XCTAssertGreaterThan(pillBreak, inside + 4, "New Game and the trophy in different pills (gap \(pillBreak) vs \(inside))")
        shot("bar-trophy-bottom-pill")
        app.terminate()
    }

    /// The trophy opens the leaderboard and records (the Stats sheet); there is no Stats icon and
    /// no Tournament button any more (header and the Duo's bar).
    func testTheTrophyOpensTheLeaderboardAndThereIsNoStatsIcon() {
        let app = mainRoom()
        let button = trophy(app)
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the trophy")
        XCTAssertEqual(button.shownText, "Leaderboard")
        XCTAssertTrue(button.isHittable)
        XCTAssertEqual(app.buttons.matching(Fixture.predicate("label == %@", "Stats")).count, 0, "no Stats icon")
        XCTAssertEqual(app.buttons.matching(Fixture.predicate("label == %@", "Tournament")).count, 0,
                       "a tournament is New Game's choice")
        shot("mainroom-header")
        button.tap()
        XCTAssertTrue(Fixture.hasStats(app, "Leaderboard", within: 5), "the leaderboard's sheet, titled as its button")
        XCTAssertFalse(Fixture.hasStats(app, "Stats"))
        XCTAssertTrue(Fixture.statsTab(app, "Leaderboard").exists, "the Leaderboard tab")
        XCTAssertTrue(Fixture.statsTab(app, "Records").exists, "Records is there too")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("leaderboard-from-trophy")
        XCTAssertEqual(sent(app), "-", "the trophy sends nothing of its own (the sheet asks for the rows)")
        app.terminate()
    }

    /// Mac PR4b: the main room's controls are the window toolbar's items: New Game (the spade
    /// menu, Tournament among its choices) and the trophy leading, with their words; the online
    /// count, Admin (admins only), the gear and the chat toggle trailing, in that order. The
    /// content has no header row of its own (no second New Game under the main room's screen),
    /// there is no Tournament or Stats button and no avatar, and the gear opens Settings on its
    /// Account tab.
    func testTheMacMainRoomControlsAreInTheWindowToolbar() throws {
        #if !os(macOS)
        throw XCTSkip("the Mac's window toolbar; iOS keeps the header row (testTheMainRoomHeaderAtAX5 and LobbyControlsTests)")
        #else
        for admin in [false, true] {
            let app = mainRoom(admin ? ["-uiAdmin", "ok"] : [])
            let newGame = Fixture.newGameButton(app), cup = trophy(app)
            let online = app.buttons.matching(Fixture.predicate("identifier == %@ OR label == %@", "mainRoom.online", "7 online")).firstMatch
            let shield = app.buttons["mainRoom.admin"].firstMatch
            let gear = Fixture.accountGear(app), chat = app.buttons["mainRoom.inspector"].firstMatch
            var controls = [(newGame, "New Game"), (cup, "the trophy"), (online, "the online count")]
            if admin { controls.append((shield, "Admin")) }
            controls += [(gear, "the gear"), (chat, "the chat toggle")]
            for (e, name) in controls {
                XCTAssertTrue(e.waitForExistence(timeout: 5), "\(name) (admin \(admin))")
                XCTAssertTrue(Fixture.inWindowToolbar(app, e), "\(name) in the window toolbar: \(e.frame) (admin \(admin))")
                XCTAssertTrue(e.isHittable, "\(name) (admin \(admin))")
            }
            XCTAssertEqual(shield.exists, admin, "the shield only for an admin")
            // leading, then trailing, each in order
            let x = controls.map { $0.0.frame.midX }
            XCTAssertEqual(x, x.sorted(), "left to right: \(controls.map(\.1)) at \(x)")
            // New Game and the trophy on the window's left half, the rest on its right (without the
            // title's gap the trailing group slid left beside New Game)
            let mid = Fixture.mainWindow(app).frame.midX
            for (e, name) in controls {
                let leading = e == newGame || e == cup
                XCTAssertEqual(e.frame.midX < mid, leading, "\(name) on the \(leading ? "left" : "right") half: \(e.frame) vs \(mid)")
            }
            XCTAssertGreaterThan(newGame.frame.width, 80, "New Game shows its word: \(newGame.frame)")
            XCTAssertEqual(cup.shownText, "Leaderboard", "the trophy shows its word")
            XCTAssertEqual(online.shownText, "7 online")
            // no "BAB Online" title in the toolbar after the two controls; the window keeps it
            XCTAssertEqual(Fixture.mainWindow(app).title, "BAB Online", "the window's title, for the Window menu")
            let titles = Fixture.mainWindow(app).staticTexts.matching(Fixture.predicate("label == %@ OR value == %@", "BAB Online", "BAB Online"))
            let shownTitles = titles.allElementsBoundByIndex.filter { $0.exists && Fixture.inWindowToolbar(app, $0) }
            XCTAssertTrue(shownTitles.isEmpty, "no title text in the main room's toolbar: \(shownTitles.map(\.frame))")
            XCTAssertEqual(gear.label, "Account settings", "the gear keeps the label every test reads")
            // one of each, none in the content
            let types = [XCUIElement.ElementType.menuButton, .popUpButton, .button].map(\.rawValue)
            let newGames = NSPredicate(format: "elementType IN %@ AND (title == %@ OR label == %@)", types, "New Game", "New Game")
            XCTAssertEqual(app.descendants(matching: .any).matching(newGames).count, 1, "one New Game")
            let screen = app.descendants(matching: .any).matching(identifier: "screen.mainRoom").firstMatch
            XCTAssertTrue(screen.exists, "the main room's screen")
            XCTAssertEqual(screen.descendants(matching: .any).matching(newGames).count, 0, "no header row in the content")
            XCTAssertEqual(screen.buttons.matching(Fixture.predicate("label == %@", "Account settings")).count, 0,
                           "no gear in the content")
            for word in ["Tournament", "Stats"] {
                XCTAssertEqual(app.buttons.matching(Fixture.predicate("label == %@", word)).count, 0, "no \(word) button")
            }
            shot(admin ? "mac-mainroom-toolbar-admin" : "mac-mainroom-toolbar")
            // the gear: Settings on its Profile pane (selected even when another pane was left open)
            gear.tap()
            XCTAssertTrue(Fixture.hasAccount(app, within: 5), "the gear opens Settings > Profile")
            XCTAssertTrue(Fixture.settingsWindow(app).exists, "a Settings window, not a sheet")
            XCTAssertEqual(Fixture.settingsWindow(app).title, "Profile")
            XCTAssertFalse(app.sheets.firstMatch.exists, "no Settings sheet on the Mac")
            if !admin {
                // leave Settings on Sound & Voice: the gear still opens Profile
                XCTAssertTrue(Fixture.settingsTab(app, "Sound & Voice"))
                Fixture.accountClose(app).tap()
                XCTAssertTrue(Fixture.settingsWindow(app).waitForNonExistence(timeout: 5))
                gear.tap()
                XCTAssertTrue(Fixture.settingsWindow(app).waitForExistence(timeout: 5))
                XCTAssertTrue(Fixture.hasAccount(app, within: 5), "the gear selects Profile over the remembered Sound & Voice")
            }
            XCTAssertEqual(app.buttons.matching(Fixture.predicate("label == %@", "Admin")).count
                           + app.buttons.matching(NSPredicate(format: "identifier == %@", "account.admin")).count,
                           admin ? 1 : 0, "the shield is the Mac's one Admin entry (no row in Settings)")
            app.terminate()
        }
        #endif
    }
}
