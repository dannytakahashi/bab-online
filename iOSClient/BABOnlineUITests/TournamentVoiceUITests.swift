import XCTest

/// The tournament lobby's mic (iOS 1.2.6, tournament-room voice; docs/claude/voice.md
/// "Tournament voice"): the game lobby's header mic in the tournament lobby's header while voice
/// runs (`-uiVoice YES` in fixture mode, where voice itself never starts): muted at the start, a
/// tap unmutes, touch and hold opens the voice panel and toggles nothing, the voice panel tip
/// hangs under the header, and the mic coming and going never moves the lobby under it.
final class TournamentVoiceUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func launch(_ fixture: String, extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch(fixture, extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), fixture)
        return app
    }

    /// At the default and the largest text size, in the lobby phase and during a round: the mic is
    /// in the header, on screen, clear of the title, the round line, the count and Leave.
    func testTheHeaderHasTheMicClearOfEverythingElse() {
        for fixture in ["tournament-lobby", "tournament-round", "tournament-between"] {
            for (tag, size) in [("default", nil), ("ax5", "UICTContentSizeCategoryAccessibilityXXXL")] as [(String, String?)]
                where MacUIGuard.runsTextSize(size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []) {
                var extra = ["-uiVoice", "YES"]
                if let size { extra += ["-UIPreferredContentSizeCategoryName", size] }
                let app = launch(fixture, extra: extra)
                let mic = any(app, "tournament.mic")
                XCTAssertTrue(mic.waitForExistence(timeout: 5), "\(fixture) \(tag): the header's mic")
                XCTAssertEqual(mic.shownText, "Unmute microphone", "muted at the start")
                let window = Fixture.isMac ? Fixture.mainWindow(app).frame : app.windows.firstMatch.frame
                XCTAssertTrue(window.insetBy(dx: -0.5, dy: -0.5).contains(mic.frame), "\(fixture) \(tag): \(mic.frame) in \(window)")
                // a Mac toolbar pop-up reports isHittable false although a click on it works
                // (testATapUnmutesAndALongPressOnlyOpensThePanel clicks it); there the toolbar check below
                if !Fixture.isMac { XCTAssertTrue(mic.isHittable, "\(fixture) \(tag)") }
                if Fixture.isMac {
                    // the Mac's native lobby (2026-12-04 review): the name once, as the window's
                    // title; the mic, Leave and End in the window's toolbar, apart
                    XCTAssertEqual(Fixture.mainWindow(app).title, "Sunday Cup", "\(fixture): the window's title")
                    XCTAssertFalse(app.staticTexts["tournament.title"].exists, "\(fixture): no title in the content")
                    XCTAssertTrue(Fixture.inWindowToolbar(app, mic), "\(fixture): the toolbar's mic")
                    for other in [app.buttons["tournament.end"], app.buttons["tournament.leave"]] where other.exists {
                        XCTAssertTrue(Fixture.inWindowToolbar(app, other), "\(fixture): \(other.identifier) in the toolbar")
                        XCTAssertFalse(other.frame.intersects(mic.frame), "\(fixture): \(other.identifier) \(other.frame) on the mic \(mic.frame)")
                    }
                    keep("tournament-mic-\(fixture)-\(tag)")
                    app.terminate()
                    continue
                }
                // by its identifier: on the Mac the window is titled by the tournament too (Mac PR4),
                // so the words alone match the window's title as well
                let title = app.staticTexts["tournament.title"]
                XCTAssertTrue(title.exists)
                // at AX5 one row left the title a letter wide: it gets a row of its own there
                // ("Sunday Cup" is 96 pt wide at the default size, about 230 at AX5; from 1.2.7 the
                // header is never squeezed, so at AX5 on a phone it wraps to "Sunday" / "Cup",
                // about 190 wide, instead of being cut to "Sunday C…"; the Mac's smaller text: about 78)
                XCTAssertGreaterThan(title.frame.width, size == nil ? 90 * Fixture.bodyTextScale : 150, "\(fixture) \(tag): the title squeezed to \(title.frame)")
                for other in [title, app.staticTexts.matching(Fixture.predicate("label ENDSWITH ' players'")).firstMatch,
                              app.buttons["tournament.end"], app.buttons["Leave Tournament"]] where other.exists {
                    XCTAssertFalse(other.frame.intersects(mic.frame), "\(fixture) \(tag): \(other.shownText) \(other.frame) under the mic \(mic.frame)")
                }
                keep("tournament-mic-\(fixture)-\(tag)")
                app.terminate()
            }
        }
    }

    func testATapUnmutesAndALongPressOnlyOpensThePanel() {
        let app = launch("tournament-lobby", extra: ["-uiVoice", "YES"])
        // the first: on the Mac the toolbar's split control and its click half both carry the words
        let mic = app.buttons["Unmute microphone"].firstMatch
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        #if os(macOS)
        // the pull-down's chevron is its own element, as the table's (Fixture.openToolbarMicMenu)
        XCTAssertTrue(any(app, "tournament.mic").menuButtons.firstMatch.exists, "the toolbar mic's chevron")
        #endif
        Fixture.holdForVoicePanel(app, mic)
        XCTAssertTrue(Fixture.hasVoicePanel(app, within: 5), "the long press opens the voice panel")
        #if os(macOS)
        // the Mac: the popover hangs from the toolbar's mic (its arrow on it), never a sheet
        let bar = any(app, "tournament.mic")
        let panel = Fixture.voicePanel(app)
        XCTAssertTrue(Fixture.sheetTitles(app).isEmpty, "never a sheet: \(Fixture.sheetTitles(app))")
        XCTAssertGreaterThanOrEqual(panel.frame.minY, bar.frame.midY, "the popover \(panel.frame) under the mic \(bar.frame)")
        // centred on the mic, not on the corner fallback some 70 pt to its right
        XCTAssertLessThanOrEqual(abs(panel.frame.midX - bar.frame.midX), 30,
                                 "the popover \(panel.frame) centred on the mic \(bar.frame)")
        #endif
        XCTAssertTrue(Fixture.closeVoicePanel(app))
        XCTAssertTrue(app.buttons["Unmute microphone"].firstMatch.waitForExistence(timeout: 3), "still muted after the long press")
        Fixture.clickMic(app.buttons["Unmute microphone"].firstMatch)
        XCTAssertTrue(app.buttons["Mute microphone"].firstMatch.waitForExistence(timeout: 3), "a tap unmutes")
        Fixture.clickMic(app.buttons["Mute microphone"].firstMatch)
        XCTAssertTrue(app.buttons["Unmute microphone"].firstMatch.waitForExistence(timeout: 3), "a tap mutes")
        app.terminate()
    }

    /// No mic while voice is off (alone, a spectator, an older server): and the lobby under the
    /// header sits where it sits with the mic.
    func testTheMicNeverMovesTheLobby() {
        func playersTop(_ extra: [String]) -> (CGFloat, Bool) {
            let app = launch("tournament-lobby", extra: extra)
            let players = any(app, "tournament.players")
            XCTAssertTrue(players.waitForExistence(timeout: 5))
            let top = players.frame.minY
            let hasMic = any(app, "tournament.mic").exists
            app.terminate()
            return (top, hasMic)
        }
        let (without, micOff) = playersTop([])
        let (with, micOn) = playersTop(["-uiVoice", "YES"])
        XCTAssertFalse(micOff, "voice off: no mic")
        XCTAssertTrue(micOn)
        XCTAssertEqual(without, with, accuracy: 0.5, "the header keeps its height")
    }

    /// The voice panel tip (once per install) hangs just under the header, off the mic.
    func testTheVoicePanelTipHangsUnderTheHeader() {
        let app = launch("tournament-lobby", extra: ["-uiVoice", "YES", "-uiVoiceTip", "YES", "-uiVoiceTipFresh", "YES"])
        let tip = any(app, "voicePanelTip")
        XCTAssertTrue(tip.waitForExistence(timeout: 6), "the tip")
        let mic = any(app, "tournament.mic")
        XCTAssertTrue(mic.exists)
        XCTAssertFalse(tip.frame.intersects(mic.frame), "tip \(tip.frame) over the mic \(mic.frame)")
        XCTAssertGreaterThanOrEqual(tip.frame.minY, mic.frame.maxY - 0.5, "under the header's mic")
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.insetBy(dx: -0.5, dy: -0.5).contains(tip.frame))
        Thread.sleep(forTimeInterval: 1)  // past its slide in
        XCTAssertTrue(tip.isHittable, "drawn over the player list, not under it")
        keep("tournament-voice-tip")
        app.terminate()
    }
}
