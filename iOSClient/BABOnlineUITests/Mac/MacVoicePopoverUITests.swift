#if os(macOS)
import XCTest

/// The Mac's voice panel is a popover from my mic, not a sheet (Mac native design audit
/// 2026-12-04, "Do next" 3; Views/Game/VoicePanelPopover+macOS.swift): it hangs from the mic
/// with its arrow on it, closes on Esc and on a click outside, and leaves the table playable
/// while it is up (the bid panel's digits, the hand's arrows, Home and End, then Esc closes the
/// popover before it clears the bid).
/// Voice never starts in fixtures, so the mic comes from `-uiVoice YES` and the held `` ` `` and
/// the Voice menu's item (both need a voice session) are the unit tests' (VoicePanelPopoverTests,
/// TableKeyboardMacTests).
final class MacVoicePopoverUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The popover hangs under `mic` (its arrow on it): below the mic's middle, centred on it. The
    /// centre tells the mic from the corner fallback (VoicePanelPlacement's `.corner`, 24 pt from
    /// the toolbar's trailing end, some 70 pt right of the mic), which a wide popover also spans.
    private func assertHangsFrom(_ panel: XCUIElement, _ mic: XCUIElement, _ what: String) {
        let p = panel.frame, m = mic.frame
        XCTAssertGreaterThanOrEqual(p.minY, m.midY, "\(what): the popover \(p) under the mic \(m)")
        XCTAssertLessThanOrEqual(abs(p.midX - m.midX), 30, "\(what): the popover \(p) centred on the mic \(m)")
    }

    /// The game lobby's mic (the native lobby's toolbar mic, `lobby.mic`): its pull-down's "Voice
    /// Panel…" opens the popover at the mic (no sheet), Esc closes it, the mic stays muted.
    func testTheLobbyMicOpensAPopoverThatEscCloses() {
        let app = Fixture.launch("game-lobby", extra: ["-uiVoice", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby").waitForExistence(timeout: 20))
        let mic = any(app, "lobby.mic")
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        Fixture.holdForVoicePanel(app, mic)
        XCTAssertTrue(Fixture.hasVoicePanel(app, within: 5), "the mic's pull-down opens the popover: \(app.debugDescription)")
        XCTAssertTrue(Fixture.sheetTitles(app).isEmpty, "never a sheet: \(Fixture.sheetTitles(app))")
        let panel = Fixture.voicePanel(app)
        assertHangsFrom(panel, mic, "the lobby's mic")
        XCTAssertEqual(any(app, "voice.panel.title").shownText, "Voice Chat")
        XCTAssertTrue(any(app, "voice.panel.note").shownText.hasPrefix("Muted"), any(app, "voice.panel.note").shownText)
        keep(app, "voice-popover-lobby")
        XCTAssertTrue(Fixture.closeVoicePanel(app), "Esc closes it")
        XCTAssertTrue(app.buttons["Unmute microphone"].waitForExistence(timeout: 3), "still muted")
        app.terminate()
    }

    /// A click outside the popover closes it (a transient popover), and the compact rows are there:
    /// each player's slider and speaker, no Done button.
    func testAClickOutsideClosesItAndTheRowsAreCompact() {
        let app = Fixture.launch("game-lobby", extra: ["-uiVoicePanel", "YES"])
        XCTAssertTrue(Fixture.hasVoicePanel(app, within: 10), "the fixture opens the panel")
        let panel = Fixture.voicePanel(app)
        XCTAssertTrue(app.sliders["voice.volume.kim"].exists)
        XCTAssertTrue(app.sliders["voice.volume.hal"].exists)
        XCTAssertTrue(app.buttons["Mute kim"].exists)
        XCTAssertTrue(app.buttons["Unmute hal"].exists)
        XCTAssertFalse(panel.buttons["Done"].exists, "a popover has no Done")
        XCTAssertLessThanOrEqual(panel.frame.width, 360, "Control Center's width: \(panel.frame)")
        // every row is in view at once, nothing to scroll to
        XCTAssertTrue(app.sliders["voice.volume.hal"].isHittable)
        keep(app, "voice-popover-rows")
        // a click on the lobby, away from the popover
        let window = Fixture.mainWindow(app)
        let spot = window.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.85))
        XCTAssertFalse(panel.frame.contains(spot.screenPoint), "the click is outside the popover")
        spot.click()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "a click outside closes it")
        app.terminate()
    }

    /// At the table (bidding-mid: my bid turn): the window toolbar's mic opens the popover from
    /// its pull-down ("Voice Panel…", the Voice menu's name) with its arrow on the mic; with it up
    /// a digit still highlights my bid (the sheet froze the table's keys); Esc closes the popover
    /// first and keeps the bid, an arrow then still moves my hand; the next Esc clears the bid, as before.
    func testAtTheTableTheToolbarMicsPopoverLeavesTheBidKeysWorking() {
        let app = Fixture.launch("bidding-mid", extra: ["-uiVoice", "YES", "-cardActivation", "clickPlays"])
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20), "the table is up")
        _ = Fixture.settledState(app)
        let mic = any(app, "voice.bar")
        XCTAssertTrue(mic.waitForExistence(timeout: 5), "the toolbar's mic")
        XCTAssertTrue(Fixture.inWindowToolbar(app, mic), "in the window's toolbar: \(mic.frame)")
        Fixture.holdForVoicePanel(app, mic)
        XCTAssertTrue(Fixture.hasVoicePanel(app, within: 5), "its pull-down's Voice Panel… opens the popover: \(app.debugDescription)")
        XCTAssertTrue(Fixture.sheetTitles(app).isEmpty, "never a sheet")
        let panel = Fixture.voicePanel(app)
        assertHangsFrom(panel, mic, "the toolbar's mic")
        keep(app, "voice-popover-table")

        app.typeKey("3", modifierFlags: [])
        XCTAssertEqual(waitBid(app, "3"), "3", "a digit highlights my bid with the popover up")
        XCTAssertTrue(panel.exists, "the popover stays up while I bid")
        // the hand's arrows reach the table from the popover, every one of them (review
        // 2026-12-04: only the first did, once the table's SKView had its window's keys)
        app.typeKey(.rightArrow, modifierFlags: [])
        let stop = handFocus(app) { $0 != "-" }
        XCTAssertNotEqual(stop, "-", "the first arrow focuses a card: \(Fixture.probe(app, "table.keys"))")
        app.typeKey(.home, modifierFlags: [])
        let first = handFocus(app) { $0 != stop }
        app.typeKey(.end, modifierFlags: [])
        let last = handFocus(app) { $0 != first }
        XCTAssertNotEqual(last, first, "Home then End move the focus with the popover up: \(Fixture.probe(app, "table.keys"))")
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertNotEqual(handFocus(app) { $0 != last }, last, "a later arrow still moves it")
        XCTAssertTrue(panel.exists, "the popover stays up while I move through my hand")
        XCTAssertEqual(selectedBid(app), "3", "the bid stays highlighted")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "Esc closes the popover")
        XCTAssertEqual(selectedBid(app), "3", "and keeps the bid")
        // the keys come back to the table with the popover gone (its mic had the table window's
        // keys under Full Keyboard Access: VoicePanelPresenter.releaseKeys)
        let before = handFocus(app) { _ in true }
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertNotEqual(handFocus(app) { $0 != before }, before, "an arrow after the popover closed: \(Fixture.probe(app, "table.keys"))")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(waitBid(app, "-"), "-", "the next Esc clears the bid")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "-", "nothing sent")
        app.terminate()
    }

    /// The hand's focused card from the probe "table.keys" ("-": none), polled until `ok` holds.
    private func handFocus(_ app: XCUIApplication, timeout: TimeInterval = 5, _ ok: (String) -> Bool) -> String {
        func focus() -> String {
            Fixture.probe(app, "table.keys").split(separator: " ").first { $0.hasPrefix("focus=") }
                .map { String($0.dropFirst("focus=".count)) } ?? "<no focus>"
        }
        var now = focus()
        let deadline = Date().addingTimeInterval(timeout)
        while !ok(now) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            now = focus()
        }
        return now
    }

    private func selectedBid(_ app: XCUIApplication) -> String {
        let panel = any(app, "bidOverlay").firstMatch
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
}
#endif
