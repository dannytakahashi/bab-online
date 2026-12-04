import XCTest

/// The Mac's native game lobby (2026-12-04; owner: "I think this page could also be given some
/// native macOS design thought? at least the ready button doesn't need to be so far toward the
/// bottom?"): Leave and the mic are the window toolbar's, the name is the window's title (once),
/// Ready sits with the content (right under the list, far from the window's bottom edge) and is
/// the default button: Return readies, but a Return in the chat field sends the line. macOS only;
/// the rules are MacGameLobbyTests.
final class MacGameLobbyUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        try XCTSkipUnless(Fixture.isMac, "the Mac's window toolbar and default button")
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func sent(_ app: XCUIApplication) -> [String] {
        Fixture.probe(app, "fixture.sent").components(separatedBy: "|")
    }

    /// The host alone in a new lobby (the owner's screenshot): the toolbar's Leave and mic, the
    /// name as the window's title only, Ready right under the list and Return readies.
    func testReadySitsWithTheListAndReturnReadies() {
        let app = Fixture.launch("game-lobby-family", extra: ["-uiMembers", "1", "-uiVoice", "YES"],
                                 env: ["UI_FIXTURE_LOBBY_NAME": "Zach's Game"])
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby-family").waitForExistence(timeout: 20))
        sleep(1)
        let window = Fixture.mainWindow(app)
        XCTAssertEqual(window.title, "Zach's Game", "the lobby's name is the window's title")
        XCTAssertFalse(app.staticTexts["Zach's Game"].exists && !Fixture.inWindowToolbar(app, app.staticTexts["Zach's Game"]),
                       "the name is not repeated in the content")

        let leave = app.buttons["Leave"]
        XCTAssertTrue(leave.exists)
        XCTAssertTrue(Fixture.inWindowToolbar(app, leave), "Leave is the toolbar's")
        let mic = any(app, "lobby.mic")
        XCTAssertTrue(mic.exists)
        XCTAssertTrue(Fixture.inWindowToolbar(app, mic), "the mic is the toolbar's")

        let ready = app.buttons["Ready"]
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        XCTAssertTrue(ready.isHittable)
        XCTAssertTrue(ready.isEnabled)
        // with the content, not at the window's bottom edge: right under the last row (the
        // Options section's Rotate partners, under the players and their empty seats)
        let seats = app.staticTexts.matching(identifier: "Waiting for player...").allElementsBoundByIndex
        XCTAssertEqual(seats.count, 3, "three empty seats")
        let rotate = any(app, "lobby.rotatePartners")
        XCTAssertTrue(rotate.exists)
        let last = rotate.frame
        XCTAssertGreaterThan(last.minY, seats.map(\.frame.maxY).max() ?? 0, "the options under the players")
        XCTAssertGreaterThan(ready.frame.minY, last.maxY, "Ready under the content")
        XCTAssertTrue(rotate.isHittable, "the last row in view, not scrolled under the buttons: \(last)")
        XCTAssertLessThan(ready.frame.minY - last.maxY, 48, "Ready right under the content: \(ready.frame) \(last)")
        XCTAssertGreaterThan(window.frame.maxY - ready.frame.maxY, 150, "Ready far from the window's bottom: \(ready.frame) in \(window.frame)")
        XCTAssertLessThan(ready.frame.width, 300, "a regular button, not a full-width slab: \(ready.frame)")
        // Add Bot beside it, leading
        let addBot = app.buttons["Add Bot"]
        XCTAssertTrue(addBot.exists)
        XCTAssertLessThan(addBot.frame.maxX, ready.frame.minX)
        XCTAssertLessThan(abs(addBot.frame.midY - ready.frame.midY), 2, "one button row")
        // the count is the Players header's
        let count = any(app, "lobby.count")
        XCTAssertEqual(count.shownText, "0 of 4 ready")
        XCTAssertLessThan(count.frame.maxY, ready.frame.minY)
        keep(app, "mac-lobby-host-alone")

        // Return is Ready (the window's default button), and Unready never is
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["Unready"].waitForExistence(timeout: 3), "Return readied: \(sent(app))")
        XCTAssertTrue(sent(app).contains("playerReady"), "\(sent(app))")
        app.typeKey(.return, modifierFlags: [])
        sleep(1)
        XCTAssertFalse(sent(app).contains("playerUnready"), "a Return never unreadies: \(sent(app))")
        XCTAssertTrue(app.buttons["Unready"].exists)
        keep(app, "mac-lobby-host-ready")
        app.buttons["Unready"].click()
        XCTAssertTrue(app.buttons["Ready"].waitForExistence(timeout: 3))
        XCTAssertTrue(sent(app).contains("playerUnready"))
        app.terminate()
    }

    /// A Return typed in the chat inspector's field sends the line, never Ready.
    func testReturnInTheChatSendsTheLineNotReady() {
        let app = Fixture.launch("game-lobby-family", extra: ["-uiMembers", "1"])
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby-family").waitForExistence(timeout: 20))
        let field = app.textFields["lobbyChatField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText("gl\r")
        let deadline = Date().addingTimeInterval(3)
        while !sent(app).contains("lobbyChat:gl") && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertTrue(sent(app).contains("lobbyChat:gl"), "\(sent(app))")
        XCTAssertFalse(sent(app).contains("playerReady"), "the chat's Return readied: \(sent(app))")
        XCTAssertTrue(app.buttons["Ready"].exists)
        app.terminate()
    }

    /// A bot's removal: its row's x button, and the same in the row's context menu.
    func testABotIsRemovedFromItsRowOrItsContextMenu() {
        let app = Fixture.launch("game-lobby-bots")
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby-bots").waitForExistence(timeout: 20))
        let removes = app.buttons.matching(identifier: "lobby.removeBot")
        XCTAssertEqual(removes.count, 2)
        keep(app, "mac-lobby-bots")
        app.staticTexts["🤖 Bot 2"].rightClick()
        let item = app.menuItems["Remove Bot 2"]
        XCTAssertTrue(item.waitForExistence(timeout: 3), "the row's context menu")
        item.click()
        XCTAssertTrue(app.staticTexts["🤖 Bot 2"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(sent(app).contains("removeBot:bot:fixture-2"), "\(sent(app))")
        app.buttons["Remove Bot"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["🤖 Bot"].waitForNonExistence(timeout: 3))
        app.terminate()
    }

    /// The fullest lobby (seven members, the voice line, Rotate partners) in the smallest
    /// window: the list scrolls and the button row stays in view under it, never cut off.
    func testInTheSmallestWindowTheButtonsStayInView() {
        let app = Fixture.launch("game-lobby-family", extra: ["-uiVoice", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby-family").waitForExistence(timeout: 20))
        let size = Fixture.resizeMainWindow(app, to: CGSize(width: 960, height: 640))
        XCTAssertLessThanOrEqual(size.height, 695, "the smallest window (640 pt of content and the toolbar): \(size)")
        sleep(1)
        let window = Fixture.mainWindow(app)
        let ready = app.buttons["Ready"]
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
        XCTAssertTrue(ready.isHittable, "Ready in view: \(ready.frame) in \(window.frame)")
        XCTAssertLessThanOrEqual(ready.frame.maxY, window.frame.maxY - 8, "Ready inside the window: \(ready.frame) in \(window.frame)")
        XCTAssertTrue(app.buttons["Add Bot"].isHittable || !app.buttons["Add Bot"].exists)
        keep(app, "mac-lobby-family-smallest")
        ready.click()
        XCTAssertTrue(app.buttons["Unready"].waitForExistence(timeout: 3))
        app.terminate()
    }

    /// The toolbar mic: a click mutes / unmutes, its menu ("Voice panel…") opens the voice panel
    /// and leaves the mute alone. The control's shape (a split button: the mic and its menu
    /// indicator) is written to the log and kept as screenshots.
    func testTheToolbarMicsMenuOpensTheVoicePanel() {
        let app = Fixture.launch("game-lobby", extra: ["-uiVoice", "YES"])
        let mic = any(app, "lobby.mic")
        XCTAssertTrue(mic.waitForExistence(timeout: 20))
        let parts = Fixture.mainWindow(app).toolbars.firstMatch.descendants(matching: .any).allElementsBoundByIndex
            .map { "\($0.elementType.rawValue) '\($0.label)' id=\($0.identifier) \($0.frame)" }
        let info = XCTAttachment(string: "mic: \(mic.elementType.rawValue) \(mic.frame)\ntoolbar:\n" + parts.joined(separator: "\n"))
        info.name = "mac-lobby-mic-parts"
        info.lifetime = .keepAlways
        add(info)
        XCTAssertEqual(mic.label, "Unmute microphone", "muted at the start")
        Fixture.holdForVoicePanel(app, mic)
        keep(app, "mac-lobby-mic-panel")
        XCTAssertTrue(Fixture.hasSheet(app, "Voice Chat", within: 5), "the mic's menu opens the panel")
        let sheet = Fixture.sheet(app, "Voice Chat")
        sheet.buttons["Done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertEqual(any(app, "lobby.mic").label, "Unmute microphone", "the menu left the mute alone")
        // the split control's click half carries the mic's words (VoiceOver), and a click there unmutes
        let toolbar = Fixture.mainWindow(app).toolbars.firstMatch
        XCTAssertTrue(toolbar.buttons["Unmute microphone"].exists,
                      "the click half's name: \(toolbar.buttons.allElementsBoundByIndex.map(\.label))")
        Fixture.clickMic(any(app, "lobby.mic"))
        let unmuted = Date().addingTimeInterval(3)
        while any(app, "lobby.mic").label != "Mute microphone" && Date() < unmuted { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertEqual(any(app, "lobby.mic").label, "Mute microphone", "a click on the mic unmutes")
        app.terminate()
    }

    /// The table filled without me: the disabled "Table full — you'll watch" in the same place.
    func testTheTableFullButtonIsARegularDisabledButton() {
        let app = Fixture.launch("game-lobby-family-full")
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby-family-full").waitForExistence(timeout: 20))
        let full = app.buttons["Table full \u{2014} you'll watch"]
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        XCTAssertFalse(full.isEnabled)
        XCTAssertLessThan(full.frame.width, 400, "\(full.frame)")
        let rotate = any(app, "lobby.rotatePartners")
        XCTAssertTrue(rotate.exists)
        XCTAssertLessThan(rotate.frame.maxY, full.frame.minY, "Ready at the foot of the content, under the options")
        keep(app, "mac-lobby-family-full")
        app.terminate()
    }
}
