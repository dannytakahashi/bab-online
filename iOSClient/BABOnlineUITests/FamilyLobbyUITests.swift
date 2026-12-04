import XCTest

/// Family lobbies of up to 8 and spectator voice on screen (1.2.2, build 12). Fixtures:
/// `game-lobby-family` (7 members, me the host; `-uiHost kim`: someone else),
/// `game-lobby-family-full` (the table filled without me), `main-room-family` (the n/8 cards),
/// `spectator-mid-hand -uiSpectatorVoice muted|denied|full`, `game-lobby -uiVoicePanel YES`.
/// Since 2026-11-18 there is no "Spectators can talk" switch anywhere and voice starts muted.
/// The rules are FamilyLobbyTests.
final class FamilyLobbyUITests: XCTestCase {
    override func setUpWithError() throws {
        // the lobby and main-room tests run on the Mac; the spectator ones are at the table
        try MacUIGuard.require(self, .table, for: ["testAMutedSpectatorsButtonUnmutesAndOpensThePanelByLongPress",
                                                   "testARefusedMicListensOnly",
                                                   "testASpectatorHasOnlyThePillsMicButton",
                                                   "testTheVoicePanelOpensAtMediumAndGrowsToLarge",
                                                   "testVoiceFullSaysSo"])
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ fixture: String, extra: [String] = [], env: [String: String] = [:]) -> XCUIApplication {
        let app = Fixture.launch(fixture, extra: extra, env: env)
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

    /// Scrolls the lobby until `e` can be tapped (7 rows and the Voice section overflow a phone).
    private func reveal(_ app: XCUIApplication, _ e: XCUIElement) {
        for _ in 0..<8 where !(e.exists && e.isHittable) { Fixture.scroll(app, velocity: .slow, toward: e) }
    }

    // MARK: - The lobby

    func testSevenMemberLobbyRowsAndTheVoiceLine() {
        let app = launch("game-lobby-family")
        let count = any(app, "lobby.count")
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        // the ready count only (owner 2026-11-19: the rows show who is here)
        XCTAssertEqual(count.shownText, "2 of 4 ready")
        XCTAssertFalse(app.staticTexts.matching(Fixture.predicate("label BEGINSWITH 'Players '")).firstMatch.exists, "no \"Players 7/8\"")
        XCTAssertTrue(app.staticTexts["Ready 2/4"].exists)
        // every member has a row (not the first 4), with Playing / Sitting out
        for name in ["ivy", "kim", "hal", "jon", "ora", "max", "🤖 Bot"] {
            XCTAssertTrue(app.staticTexts[name].exists, "\(name)'s row")
        }
        XCTAssertEqual(any(app, "lobby.status.kim").shownText, "Playing")
        XCTAssertEqual(any(app, "lobby.status.🤖 Bot").shownText, "Sitting out")
        XCTAssertFalse(any(app, "lobby.status.jon").exists, "jon may still take a seat")
        XCTAssertEqual(app.staticTexts.matching(identifier: "lobby.host").count, 1, "one (host)")
        XCTAssertFalse(app.staticTexts[Fixture.emptySeatText].exists, "no empty seats with 7 members")
        XCTAssertFalse(app.buttons["Add Bot"].exists, "Add Bot stays below 4 members")
        keep("family-lobby-host")

        // no host switch (owner 2026-11-18): one line, spectators always may talk
        let hint = any(app, "lobby.voiceHint")
        reveal(app, hint)
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        XCTAssertEqual(hint.shownText, "The first 4 to \(Fixture.isMac ? "click" : "tap") Ready play; everyone else watches and can talk")
        XCTAssertFalse(app.switches["lobby.spectatorsCanTalk"].exists, "no switch")
        XCTAssertFalse(app.switches.matching(Fixture.predicate("label CONTAINS 'Spectators can talk'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(Fixture.predicate("label CONTAINS 'can only listen'")).firstMatch.exists)
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("setSpectatorsCanTalk"), Fixture.probe(app, "fixture.sent"))
        keep("family-lobby-voice-line")
        app.terminate()
    }

    // MARK: - The header's count (owner 2026-11-16, build 12 on an iPhone 17: "4/8 · Rea...")

    /// The count is never cut off or covered: a real lobby's title ("iosplay1's Game"), the mic
    /// button (`-uiVoice YES`) and Leave, at the default and the largest text size, on the
    /// device the suite runs on. The "lobby.headerCheck" probe compares each piece of the count
    /// (and a one-line title) with a hidden copy at its full width, and checks that nothing in
    /// the header overlaps or leaves it (LobbyHeaderProbe); the frames are checked here too.
    func testTheHeaderCountIsFullyVisibleWithTheMicAndALongTitle() {
        for (tag, size) in [("default", nil), ("ax5", "UICTContentSizeCategoryAccessibilityXXXL")] as [(String, String?)]
            where MacUIGuard.runsTextSize(size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []) {
            var extra = ["-uiVoice", "YES"]
            if let size { extra += ["-UIPreferredContentSizeCategoryName", size] }
            let app = launch("game-lobby-family", extra: extra, env: ["UI_FIXTURE_LOBBY_NAME": "iosplay1's Game"])
            XCTAssertTrue(Fixture.showsLobbyTitle(app, "iosplay1's Game"), "\(tag): the title")
            let check = headerCheck(app)
            let pose = Fixture.probe(app, "ui.pose")
            XCTAssertTrue(check.hasSuffix(" ok"), "\(tag): \(check) (\(pose))")

            let count = any(app, "lobby.count")
            XCTAssertTrue(count.waitForExistence(timeout: 5))
            XCTAssertEqual(count.shownText, "2 of 4 ready", "VoiceOver hears the ready count in full")
            let window = app.windows.firstMatch.frame
            XCTAssertTrue(window.insetBy(dx: -0.5, dy: -0.5).contains(count.frame), "\(tag): \(count.frame) leaves \(window)")
            let mic = any(app, "lobby.mic")
            XCTAssertTrue(mic.exists, "\(tag): the header's mic")
            XCTAssertFalse(count.frame.intersects(mic.frame), "\(tag): the count under the mic")
            let leave = app.buttons["Leave"]
            if leave.exists { XCTAssertFalse(count.frame.intersects(leave.frame), "\(tag): the count under Leave") }

            // which form: never wrapped at the default size (one row where it fits: since the
            // count is only "Ready 2/4" (2026-11-19) that is a 402 pt phone too; else the count
            // under the title), wrapped at accessibility sizes on a phone
            let width = Fixture.windowSize(pose)?.width ?? 0
            if size == nil {
                XCTAssertFalse(check.hasPrefix("wrapped"), "\(tag) at \(width) pt: \(check)")
            } else if width < 500 {
                XCTAssertTrue(check.hasPrefix("wrapped"), "\(tag) at \(width) pt: \(check)")
            }
            keep("family-lobby-header-\(tag)")
            app.terminate()
        }
    }

    /// Without the mic, and with the table full ("Ready 4/4"), the count still shows in full.
    func testTheHeaderCountIsFullyVisibleWithoutTheMic() {
        let app = launch("game-lobby-family-full", env: ["UI_FIXTURE_LOBBY_NAME": "iosplay1's Game"])
        let check = headerCheck(app)
        XCTAssertTrue(check.hasSuffix(" ok"), check)
        XCTAssertEqual(any(app, "lobby.count").shownText, "4 of 4 ready")
        app.terminate()
    }

    /// The probe once the header has been laid out (the first pass may not have every frame).
    private func headerCheck(_ app: XCUIApplication) -> String {
        var value = Fixture.probe(app, "lobby.headerCheck")
        let deadline = Date().addingTimeInterval(5)
        while !value.hasSuffix(" ok") && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.3)
            value = Fixture.probe(app, "lobby.headerCheck")
        }
        return value
    }

    func testOthersSeeTheSameLine() {
        let app = launch("game-lobby-family", extra: ["-uiHost", "kim"])
        let hint = any(app, "lobby.voiceHint")
        reveal(app, hint)
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        XCTAssertTrue(hint.shownText.hasSuffix("watches and can talk"), hint.shownText)
        XCTAssertFalse(any(app, "lobby.spectatorsCanTalk.readOnly").exists, "no On / Off line")
        XCTAssertFalse(app.staticTexts.matching(Fixture.predicate("label BEGINSWITH 'Spectators can talk'")).firstMatch.exists)
        app.terminate()
    }

    func testTheTableFilledWithoutMe() {
        let app = launch("game-lobby-family-full")
        XCTAssertEqual(any(app, "lobby.count").shownText, "4 of 4 ready")
        XCTAssertEqual(any(app, "lobby.status.ivy").shownText, "Will watch")
        XCTAssertEqual(any(app, "lobby.status.max").shownText, "Will watch")
        XCTAssertEqual(any(app, "lobby.status.ora").shownText, "Playing")
        if Fixture.isMac {
            // the Mac: secondary words with a symbol where Ready goes, never a disabled button
            // (2026-12-04 review)
            let note = any(app, "lobby.tableFull")
            XCTAssertTrue(note.waitForExistence(timeout: 5))
            XCTAssertEqual(note.shownText, "Table full \u{2014} you'll watch")
            XCTAssertFalse(app.buttons["Table full \u{2014} you'll watch"].exists, "not a button")
        } else {
            let ready = app.buttons["Table full \u{2014} you'll watch"]
            reveal(app, ready)
            XCTAssertTrue(ready.waitForExistence(timeout: 5))
            XCTAssertFalse(ready.isEnabled, "Ready would be refused: the table is full")
        }
        XCTAssertFalse(app.buttons["Ready"].exists)
        keep("family-lobby-table-full")
        app.terminate()
    }

    func testMainRoomCardsCountEveryMember() {
        let app = launch("main-room-family")
        let six = any(app, "lobbyCard.l1")
        XCTAssertTrue(six.waitForExistence(timeout: 5))
        XCTAssertTrue(six.shownText.contains("6/8 players"), six.shownText)
        XCTAssertTrue(any(app, "lobbyCard.l2").shownText.contains("8/8 players"))
        // the full 8/8 still holds my seat as member 7: Rejoin; the capacity-4 one is Full
        XCTAssertEqual(app.buttons.matching(identifier: "lobby.rejoin").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "lobby.join").count, 1)
        XCTAssertTrue(any(app, "lobbyCard.l3").shownText.contains("4/4 players"))
        XCTAssertTrue(Fixture.cardWords(app, "Full").exists)
        keep("family-main-room")
        app.terminate()
    }

    // MARK: - Spectator voice

    /// A spectator joins voice muted, as everyone does: the pill reads "Spectating" (not
    /// listening only), its button "Unmute microphone", never disabled; a long press opens the
    /// voice panel with a "Watching" section and the muted note, and a tap unmutes. On the Duo's
    /// vertical bar the mic is a bar item: the hold opens the mic's menu, whose "Voice panel…"
    /// opens the panel (VoiceBarButton, owner 2026-11-22), and a tap still unmutes.
    func testAMutedSpectatorsButtonUnmutesAndOpensThePanelByLongPress() {
        let app = launch("spectator-mid-hand", extra: ["-uiSpectatorVoice", "muted"])
        XCTAssertTrue(app.staticTexts["Spectating"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Spectating (listening only)"].exists, "muted is not listening only")
        let mic = app.buttons["Unmute microphone"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        XCTAssertTrue(mic.isEnabled, "not .disabled: that would also kill the long press")
        XCTAssertTrue(mic.isHittable)
        keep("spectator-voice-muted")
        Fixture.holdForVoicePanel(app, mic)
        XCTAssertTrue(Fixture.hasSheet(app, "Voice Chat", within: 5), "the long press opens the panel")
        XCTAssertFalse(any(app, "voice.panel.listenOnly").exists)
        XCTAssertTrue(any(app, "voice.panel.note").shownText.hasPrefix("Muted"), any(app, "voice.panel.note").shownText)
        XCTAssertTrue(app.staticTexts["Watching"].exists || app.staticTexts["WATCHING"].exists, "the watchers' section")
        // The panel opens at the medium detent over a List, which builds only the rows in view: where
        // the window is short (the open Duo in landscape, 669 pt: the sheet is about 385 pt) the
        // watchers' rows start below the fold, under the player's row and its volume slider
        // (2026-12-02), so drag up to them rather than expect them in the tree at once: the first
        // drag grows the sheet to its large detent (owner 2026-12-02: medium and large), a later
        // one scrolls the list. The drag starts 150 pt under the title (the list's top rows),
        // never at the sheet's foot, where a swipe up is the system's home gesture.
        XCTAssertTrue(app.staticTexts["ivy"].exists, "the player's row")
        let watcherRow = app.staticTexts["(watching)"]
        let title = app.navigationBars["Voice Chat"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<3 where !watcherRow.exists {
            title.withOffset(CGVector(dx: 0, dy: 150)).press(forDuration: 0.05, thenDragTo: title)
        }
        XCTAssertTrue(watcherRow.exists, "a watcher's row: \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["lou"].exists)
        XCTAssertFalse(app.switches["voice.spectatorsCanTalk"].exists, "no in-game switch")
        keep("spectator-voice-panel")
        Fixture.sheet(app, "Voice Chat").buttons["Done"].tap()
        XCTAssertTrue(Fixture.sheet(app, "Voice Chat").waitForNonExistence(timeout: 5))
        app.buttons["Unmute microphone"].tap()
        XCTAssertTrue(app.buttons["Mute microphone"].waitForExistence(timeout: 3), "a tap unmutes")
        app.terminate()
    }

    /// The voice panel opens at the medium detent with the drag indicator, and dragging its top up
    /// grows it to the large detent, where the watchers' section is on screen without scrolling the
    /// list (owner 2026-12-02: on the open Duo in landscape half height hid the watchers).
    /// Passed 2026-12-02 on the open Duo in landscape (951 x 669), the closed Duo, the iPad Air 11
    /// (820 x 1180: a bottom sheet with detents there too) and the iPhone 17. Where SwiftUI shows the
    /// sheet as a form sheet that ignores detents (no grabber and its top already high: an iPhone
    /// in landscape, a larger iPad window), only the watchers' row is checked.
    func testTheVoicePanelOpensAtMediumAndGrowsToLarge() {
        let app = launch("spectator-mid-hand", extra: ["-uiSpectatorVoice", "muted"])
        let mic = app.buttons["Unmute microphone"]
        XCTAssertTrue(mic.waitForExistence(timeout: 10))
        Fixture.holdForVoicePanel(app, mic)
        let bar = app.navigationBars["Voice Chat"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "the long press opens the panel")
        sleep(1)  // the sheet's presentation settles
        let window = app.windows.firstMatch.frame
        let medium = bar.frame
        let grabber = app.descendants(matching: .any)["Sheet Grabber"]
        let indicator = grabber.exists ? "grabber" : "none"
        print("[VoicePanel] medium bar \(medium) window \(window) indicator \(indicator)")
        let watcherRow = app.staticTexts["(watching)"]
        if !grabber.exists && medium.minY <= window.minY + window.height * 0.3 {
            // a form sheet: no detents to grow through, so scroll the list to the watchers instead
            print("[VoicePanel] form sheet: detents do not apply here")
            let title = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            for _ in 0..<4 where !(watcherRow.exists && watcherRow.isHittable) {
                title.withOffset(CGVector(dx: 0, dy: 150)).press(forDuration: 0.05, thenDragTo: title)
            }
            XCTAssertTrue(watcherRow.exists && watcherRow.isHittable, "a watcher's row in the form sheet: \(app.debugDescription)")
            keep("voice-panel-form-sheet")
            bar.buttons["Done"].tap()
            XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
            return app.terminate()
        }
        // medium: the sheet's top about half way down the window (never the large detent's top)
        XCTAssertGreaterThan(medium.minY, window.minY + window.height * 0.3, "opens at medium: bar \(medium) window \(window)")
        XCTAssertTrue(grabber.exists, "the drag indicator shows: \(app.debugDescription)")
        // drag the sheet's top (its navigation bar) up to the window's top
        let from = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))
        from.press(forDuration: 0.1, thenDragTo: to)
        sleep(1)
        let large = bar.frame
        print("[VoicePanel] large bar \(large)")
        XCTAssertLessThan(large.minY, medium.minY - 100, "the sheet grew: \(medium) -> \(large)")
        XCTAssertLessThan(large.minY, window.minY + window.height * 0.25, "large: bar \(large) window \(window)")
        // the watchers' section, now on screen without scrolling the list
        XCTAssertTrue(watcherRow.waitForExistence(timeout: 3), "a watcher's row at large: \(app.debugDescription)")
        XCTAssertTrue(watcherRow.isHittable, "the watcher's row is on screen")
        keep("voice-panel-large")
        bar.buttons["Done"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        app.terminate()
    }

    /// After a refused mic: headphones, "Listening only (no mic access)", the pill says so, and
    /// the panel's own row and note too. The hold goes through the bar mic's "Voice panel…" on
    /// the Duo's vertical bar (VoiceBarButton), as above.
    func testARefusedMicListensOnly() {
        let app = launch("spectator-mid-hand", extra: ["-uiSpectatorVoice", "denied"])
        XCTAssertTrue(app.staticTexts["Spectating (listening only)"].waitForExistence(timeout: 5))
        let mic = app.buttons["Listening only (no mic access)"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        XCTAssertTrue(mic.isEnabled)
        keep("spectator-voice-denied")
        Fixture.holdForVoicePanel(app, mic)
        XCTAssertTrue(Fixture.hasSheet(app, "Voice Chat", within: 5), "the hold opens the panel")
        XCTAssertEqual(any(app, "voice.panel.listenOnly").shownText, "listening only (no mic access)")
        XCTAssertTrue(any(app, "voice.panel.note").shownText.contains("allow the microphone"), any(app, "voice.panel.note").shownText)
        app.terminate()
    }

    /// A pure spectator in voice has one mic button, the pill's: the seat row is the watched
    /// seat's (`-uiVoice` would draw the seat-row button were the spectator check missing).
    /// On the felt the pill's button keeps the 44 pt target. On the Duo's vertical bar (the probe
    /// "table.voice" reads at=bar) the one mic is the bar's item instead (owner 2026-11-22), and
    /// the system draws and sizes bar items itself (38 pt, as Exit and the log beside it): the app
    /// cannot size them, so there the check is that the bar's mic is hittable. At accessibility
    /// text sizes the felt keeps the mic (at=felt), so the 44 pt check still runs there.
    func testASpectatorHasOnlyThePillsMicButton() {
        let app = launch("spectator-mid-hand", extra: ["-uiSpectatorVoice", "muted", "-uiVoice", "YES"])
        let mic = app.buttons["Unmute microphone"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(Fixture.predicate("label == 'Unmute microphone'")).count, 1,
                       "no seat-row button in the watched seat's row")
        XCTAssertFalse(app.buttons["Mute microphone"].exists)
        let at = Fixture.probe(app, "table.voice")
        if at.hasPrefix("at=bar") {
            // the Duo's vertical bar draws its own items (38 pt); the 44 pt target is the felt pill's
            XCTAssertTrue(mic.isHittable, "the bar's mic (the system sizes bar items): \(mic.frame)")
        } else {
            XCTAssertTrue(at.hasPrefix("at=felt"), "the pill's mic is on the felt: \(at)")
            XCTAssertGreaterThanOrEqual(mic.frame.width, 44 - 0.5, "\(mic.frame)")
            XCTAssertGreaterThanOrEqual(mic.frame.height, 44 - 0.5, "\(mic.frame)")
        }
        app.terminate()
    }

    func testVoiceFullSaysSo() {
        let app = launch("spectator-mid-hand", extra: ["-uiSpectatorVoice", "full"])
        XCTAssertTrue(app.staticTexts["Spectating \u{2022} Voice is full (8 people)"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Unmute microphone"].exists)
        XCTAssertFalse(app.buttons["Listening only (no mic access)"].exists)
        app.terminate()
    }

    /// The voice panel: no "Spectators can talk" switch; my own row starts muted, with its note.
    func testThePanelStartsMutedWithNoSwitch() {
        let app = launch("game-lobby", extra: ["-uiVoicePanel", "YES"])
        XCTAssertTrue(Fixture.hasSheet(app, "Voice Chat", within: 5))
        XCTAssertFalse(app.switches["voice.spectatorsCanTalk"].exists)
        XCTAssertFalse(app.switches.matching(Fixture.predicate("label CONTAINS 'Spectators can talk'")).firstMatch.exists)
        // the panel's own row (on the Mac the toolbar's mic carries the same words)
        #if os(macOS)
        let panel: XCUIElement = Fixture.sheet(app, "Voice Chat")
        #else
        let panel: XCUIElement = app
        #endif
        let me = panel.buttons["Unmute microphone"]
        XCTAssertTrue(me.waitForExistence(timeout: 5), "my row starts muted")
        XCTAssertTrue(any(app, "voice.panel.note").shownText.hasPrefix("Muted"))
        me.tap()
        XCTAssertTrue(panel.buttons["Mute microphone"].waitForExistence(timeout: 3), "a tap unmutes")
        XCTAssertFalse(any(app, "voice.panel.note").exists, "no muted note once unmuted")
        keep("voice-panel-muted")
        app.terminate()
    }

    /// A lobby of the host alone (owner 2026-12-02, the closed Duo): no voice line, no line
    /// under Rotate partners, and Ready on screen without scrolling.
    func testTheHostAloneSeesNoVoiceLineAndReady() {
        let app = launch("game-lobby-family", extra: ["-uiMembers", "1"])
        XCTAssertTrue(app.staticTexts["ivy"].waitForExistence(timeout: 5))
        XCTAssertTrue(any(app, "lobby.rotatePartners").waitForExistence(timeout: 5), "the switch is there")
        XCTAssertFalse(any(app, "lobby.voiceHint").exists, "no voice line with one member")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'least recently'")).firstMatch.exists)
        let ready = app.buttons["Ready"]
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        XCTAssertTrue(ready.isHittable, "Ready on screen")
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(ready.frame.maxY, window.maxY + 0.5, "Ready inside the window: \(ready.frame) in \(window)")
        keep("family-lobby-host-alone")
        app.terminate()
    }

}
