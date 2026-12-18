#if os(macOS)
import XCTest

/// Settings > Notifications' attention section (in Settings > Table until 2026-12-18) in its words since audit item 4 (2026-12-04: the game
/// gets attention at its start, at the cut's draw and when a bot takes my seat, not only on my
/// turn): "Bounce the Dock icon when the game needs me", "Notify me when the game needs me" and
/// the footer, all inside the Notifications pane, with the New games switch below it and none of them left in Table. A UI test cannot see a Dock bounce, the badge or a
/// notification (GameAttentionTests covers the rules); this never turns notifications on, which
/// would bring up the system's permission prompt.
final class MacAttentionSettingsUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    func testTheNotificationsPaneNamesEveryMomentTheGameNeedsMe() {
        let app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
        XCTAssertTrue(Fixture.openNotificationSettings(app), "Settings > Notifications")
        let window = Fixture.settingsWindow(app)
        let bounce = window.descendants(matching: .any).matching(identifier: "settings.bounceOnTurn").firstMatch
        let notify = window.descendants(matching: .any).matching(identifier: "settings.notifyOnTurn").firstMatch
        XCTAssertTrue(bounce.waitForExistence(timeout: 5))
        XCTAssertTrue(notify.exists)
        // a grouped Form draws a Toggle as its words beside a bare switch: the switch carries the
        // id with an empty label, the words are a text of their own in the same row
        let text = { (words: String) in
            window.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", words, words)).firstMatch
        }
        let bounceWords = text("Bounce the Dock icon when the game needs me")
        let notifyWords = text("Notify me when the game needs me")
        XCTAssertTrue(bounceWords.exists, "the bounce switch's words")
        XCTAssertTrue(notifyWords.exists, "the notify switch's words")
        XCTAssertEqual(bounceWords.frame.midY, bounce.frame.midY, accuracy: 12, "the words sit in the bounce switch's row")
        XCTAssertEqual(notifyWords.frame.midY, notify.frame.midY, accuracy: 12, "the words sit in the notify switch's row")
        let footer = window.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@",
                                                             "Your turn, your draw", "Your turn, your draw")).firstMatch
        XCTAssertTrue(footer.exists, "the footer names the moments")
        // the whole section shows in the pane, unscrolled
        for e in [bounce, notify, bounceWords, notifyWords, footer] {
            XCTAssertTrue(window.frame.contains(e.frame), "\(e.identifier) inside the Settings window")
        }
        // New games is this pane's too, below the attention section
        let newGames = window.descendants(matching: .any).matching(identifier: "settings.newGamePush").firstMatch
        XCTAssertTrue(newGames.exists, "the New games switch")
        XCTAssertGreaterThan(newGames.frame.minY, notify.frame.maxY, "below the attention section")
        XCTAssertTrue(window.frame.contains(newGames.frame), "inside the Settings window")
        XCTAssertFalse(window.descendants(matching: .any).matching(identifier: "settings.notifyDenied").firstMatch.exists,
                       "no refused line while nothing was refused")
        func shot(_ name: String) {
            let shot = XCTAttachment(screenshot: window.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        shot("mac-settings-notifications")

        // Table keeps Cards only
        XCTAssertTrue(Fixture.settingsTab(app, "Table"), "the Table pane")
        XCTAssertTrue(window.descendants(matching: .any).matching(identifier: "settings.hoverLift").firstMatch.waitForExistence(timeout: 5))
        for moved in ["settings.bounceOnTurn", "settings.notifyOnTurn", "settings.newGamePush"] {
            XCTAssertFalse(window.descendants(matching: .any).matching(identifier: moved).firstMatch.exists, "\(moved) left Table")
        }
        shot("mac-settings-table")

        // the five panes, each under its own title, and the gear's pane first
        for title in ["Sound & Voice", "Account", "Profile"] {
            XCTAssertTrue(Fixture.settingsTab(app, title), "the \(title) pane")
            shot("mac-settings-" + title.lowercased().replacingOccurrences(of: " & ", with: "-"))
        }
        app.terminate()
    }

    /// "Send Test Notification" (`-uiTestPush`: the New games switch on, a server that answers
    /// it, each press answered 0.6 s later): the native button sits under the New games switch,
    /// enabled; a click goes through it (the fixture counts the testPush) and the answer shows in
    /// the row. Read through the accessibility tree, as VoiceOver would, never from pixels.
    func testTheTestNotificationButtonAnswersInTheRow() {
        for (answer, words) in [("sent", "Sent. It should arrive in a few seconds."), ("failed", "The server couldn't get it to Apple. Try again later.")] {
            let app = Fixture.launch("main-room", extra: ["-uiTestPush", answer])
            XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
            XCTAssertTrue(Fixture.openNotificationSettings(app), "Settings > Notifications")
            let window = Fixture.settingsWindow(app)
            let newGames = window.descendants(matching: .any).matching(identifier: "settings.newGamePush").firstMatch
            let button = window.buttons["settings.testPush"]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(answer): the test button while the switch is on")
            XCTAssertTrue(button.isEnabled, answer)
            XCTAssertTrue(button.title == "Send Test Notification" || button.label == "Send Test Notification",
                          "\(answer): \(button.title) / \(button.label)")
            XCTAssertGreaterThan(button.frame.minY, newGames.frame.maxY - 1, "\(answer): under the New games switch")
            XCTAssertTrue(window.frame.contains(button.frame), "\(answer): inside the Settings window")
            let result = window.descendants(matching: .any).matching(identifier: "settings.testPushResult").firstMatch
            XCTAssertFalse(result.exists, "\(answer): no answer before a press")
            button.click()
            XCTAssertTrue(result.waitForExistence(timeout: 5), "\(answer): the answer")
            let shown = [result.label, result.value as? String ?? "", result.title]
            XCTAssertTrue(shown.contains(words), "\(answer): \(shown)")
            XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains("testPush"), "\(answer): the click sent testPush")
            XCTAssertTrue(button.isEnabled, "\(answer): ready for another press")
            let shot = XCTAttachment(screenshot: window.screenshot())
            shot.name = "mac-settings-test-push-\(answer)"
            shot.lifetime = .keepAlways
            add(shot)
            app.terminate()
        }
    }
}
#endif
