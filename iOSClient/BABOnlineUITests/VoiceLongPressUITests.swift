import XCTest

/// Touching and holding the mic / headphones opens the voice panel and does nothing else
/// (owner 2026-11-18: a spectator's long press on the headphones also turned the mic on, and a
/// player's unmuted them). VoiceMuteButton skips the Button action SwiftUI fires when that
/// long press lifts; a plain tap still mutes and unmutes. Voice starts muted (build 16).
final class VoiceLongPressUITests: XCTestCase {
    override func setUpWithError() throws {
        // my seat's and a spectator's pill are at the table
        try MacUIGuard.require(self, .table, for: ["testAtMySeatALongPressNeverTogglesTheMic",
                                                   "testOnASpectatorsPillALongPressNeverTogglesTheMic"])
        // the Mac lobby's mic is the toolbar's split control: no press and hold at all (its
        // chevron's "Voice Panel…" opens the panel's popover, and that leaving the mute alone is
        // MacGameLobbyUITests.testTheToolbarMicsMenuOpensTheVoicePanel; 2026-12-04 review)
        try XCTSkipIf(Fixture.isMac && name.contains("testInTheLobbyHeaderALongPressNeverTogglesTheMic"),
                      "macOS: the lobby's toolbar mic has no press and hold; its menu is MacGameLobbyUITests")
    }

    override func setUp() {
        continueAfterFailure = false
    }

    /// The panel opened (iOS: the sheet; the Mac: the popover) and closes (Done; the Mac: Esc).
    private func closePanel(_ app: XCUIApplication) {
        XCTAssertTrue(Fixture.hasVoicePanel(app, within: 5), "the long press opens the panel")
        XCTAssertTrue(Fixture.closeVoicePanel(app), "the panel closed")
    }

    /// At my seat: voice starts muted. Holding the mic twice leaves it muted, then a tap
    /// unmutes and a tap mutes; unmuted, a long press keeps it unmuted.
    func testAtMySeatALongPressNeverTogglesTheMic() {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiVoice", "YES"])
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        for _ in 0..<2 {
            let mic = app.buttons["Unmute microphone"]
            XCTAssertTrue(mic.waitForExistence(timeout: 5), "muted at the start")
            Fixture.holdForVoicePanel(app, mic)
            closePanel(app)
            XCTAssertTrue(app.buttons["Unmute microphone"].waitForExistence(timeout: 3), "still muted after the long press")
            XCTAssertFalse(app.buttons["Mute microphone"].exists, "the long press unmuted the mic")
        }
        app.buttons["Unmute microphone"].tap()
        XCTAssertTrue(app.buttons["Mute microphone"].waitForExistence(timeout: 3), "a tap unmutes")
        app.buttons["Mute microphone"].tap()
        XCTAssertTrue(app.buttons["Unmute microphone"].waitForExistence(timeout: 3), "a tap mutes")
        // Unmuted, a long press keeps it unmuted
        app.buttons["Unmute microphone"].tap()
        let live = app.buttons["Mute microphone"]
        XCTAssertTrue(live.waitForExistence(timeout: 3))
        Fixture.holdForVoicePanel(app, live)
        closePanel(app)
        XCTAssertTrue(app.buttons["Mute microphone"].waitForExistence(timeout: 3), "still unmuted after the long press")
        app.terminate()
    }

    /// The game lobby's header mic: the same button, the same rule.
    func testInTheLobbyHeaderALongPressNeverTogglesTheMic() {
        let app = Fixture.launch("game-lobby", extra: ["-uiVoice", "YES"])
        let mic = app.buttons["Unmute microphone"].firstMatch
        XCTAssertTrue(mic.waitForExistence(timeout: 20), "muted at the start")
        Fixture.holdForVoicePanel(app, mic)
        closePanel(app)
        XCTAssertTrue(app.buttons["Unmute microphone"].waitForExistence(timeout: 3), "still muted after the long press")
        XCTAssertFalse(app.buttons["Mute microphone"].exists)
        Fixture.clickMic(app.buttons["Unmute microphone"].firstMatch)
        XCTAssertTrue(app.buttons["Mute microphone"].waitForExistence(timeout: 3), "a tap unmutes")
        app.terminate()
    }

    /// A spectator's pill button (muted at the start) and, after a refused mic, its headphones:
    /// a long press opens the panel and changes nothing.
    func testOnASpectatorsPillALongPressNeverTogglesTheMic() {
        let app = Fixture.launch("spectator-mid-hand", extra: ["-uiSpectatorVoice", "muted"])
        let mic = app.buttons["Unmute microphone"]
        XCTAssertTrue(mic.waitForExistence(timeout: 20))
        Fixture.holdForVoicePanel(app, mic)
        closePanel(app)
        XCTAssertTrue(app.buttons["Unmute microphone"].waitForExistence(timeout: 3), "still muted after the long press")
        app.terminate()

        let denied = Fixture.launch("spectator-mid-hand", extra: ["-uiSpectatorVoice", "denied"])
        let phones = denied.buttons["Listening only (no mic access)"]
        XCTAssertTrue(phones.waitForExistence(timeout: 20))
        Fixture.holdForVoicePanel(denied, phones)
        closePanel(denied)
        XCTAssertTrue(denied.buttons["Listening only (no mic access)"].waitForExistence(timeout: 3))
        denied.terminate()
    }
}
