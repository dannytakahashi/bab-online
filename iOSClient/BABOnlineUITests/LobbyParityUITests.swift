import XCTest

/// iOS 1.2.2 lobby parity with the web, on screen (fixtures: `main-room-cards`,
/// `game-lobby-reconnecting`, `tournament-deadline`, `tournament-results`, `-uiInfoToast`,
/// `-uiVoicePanel`; the rules themselves are LobbyParityTests).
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
        XCTAssertEqual(detailed.shownText, "uma & wes vs vic & xan. Hand 5. uma and wes 120, vic and xan -85. 2 watching")
        // a game listed without the details (an older server) keeps the old line
        let bare = any(app, "lobbyCard.g2")
        XCTAssertTrue(bare.waitForExistence(timeout: 5))
        XCTAssertTrue(bare.shownText.contains("4/4 players"), bare.shownText)
        XCTAssertFalse(bare.shownText.contains("Hand"), bare.shownText)
        keep("main-room-cards-in-progress")
    }

    // MARK: - Game lobby: the header

    /// A lobby from a server without the family keys: the ready count only, "Ready n/4", in
    /// full (owner 2026-11-19; the family lobby's header: FamilyLobbyUITests).
    func testTheLegacyHeaderCountIsFullyVisible() {
        let app = Fixture.launch("game-lobby", extra: ["-uiVoice", "YES"], env: ["UI_FIXTURE_LOBBY_NAME": "iosplay1's Game"])
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby").waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["iosplay1's Game"].exists)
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
        XCTAssertEqual(kim.value as? String, "100%")
        let hal = app.sliders["voice.volume.hal"]
        XCTAssertEqual(hal.value as? String, "150%")
        XCTAssertEqual(app.sliders.count, 2, "none for my own row")
        keep("voice-panel-volume")
        // all the way down, then all the way up: 0% to 200%, in the web's range
        // (XCUITest's drag can land one 5% step short of the end on the iPad's long slider;
        // the exact ends of the range are LobbyParityTests')
        func percent() -> Int { Int((kim.value as? String ?? "").dropLast()) ?? -1 }
        reachSlider(app, kim)
        XCTAssertTrue(kim.isHittable, "kim's slider can be reached")
        kim.adjust(toNormalizedSliderPosition: 0)
        XCTAssertTrue((0...5).contains(percent()), "\(percent())%")
        kim.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue((195...200).contains(percent()), "\(percent())%")
        XCTAssertEqual(hal.value as? String, "150%", "one player's slider leaves the other's alone")
        // mute is separate and still there
        XCTAssertTrue(app.buttons["Mute kim"].exists)
        XCTAssertTrue(app.buttons["Unmute hal"].exists)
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
        XCTAssertEqual(kim.value as? String, "100%")
        let thumb = kim.coordinate(withNormalizedOffset: CGVector(dx: kim.normalizedSliderPosition, dy: 0.5))
        thumb.press(forDuration: 0.1, thenDragTo: kim.coordinate(withNormalizedOffset: CGVector(dx: -0.3, dy: 0.5)))
        XCTAssertEqual(kim.value as? String, "0%", "all the way down is 0%, not 5%")
        keep("voice-panel-volume-zero")
        // and a slow drag, held, that ends just past the left end, as a finger does. Not exactly
        // on the frame's edge: most likely the slider takes the touch only after it has moved a little (the
        // sheet's scroll view sees it first), so the thumb trails the finger by that much. On the
        // iPad (2026-12-03, 2 of 13 runs) a drag from 95% that ended on x = the frame's minX left
        // the thumb one step short at 5%. The drag events show the finger did reach the edge, and
        // 1:1 tracking would have put the thumb past the track's end. A tenth of the width past
        // the edge is more than that lag, and still a slow approach that must not stop at 5%.
        kim.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertNotEqual(kim.value as? String, "0%")
        let mid = kim.coordinate(withNormalizedOffset: CGVector(dx: kim.normalizedSliderPosition, dy: 0.5))
        mid.press(forDuration: 0.3, thenDragTo: kim.coordinate(withNormalizedOffset: CGVector(dx: -0.1, dy: 0.5)),
                  withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertEqual(kim.value as? String, "0%", "dragged slowly to the end: 0%")
    }
}
