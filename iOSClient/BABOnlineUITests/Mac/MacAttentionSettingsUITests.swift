#if os(macOS)
import XCTest

/// Settings > Table's attention section in its words since audit item 4 (2026-12-04: the game
/// gets attention at its start, at the cut's draw and when a bot takes my seat, not only on my
/// turn): "Bounce the Dock icon when the game needs me", "Notify me when the game needs me" and
/// the footer, all inside the Table pane. A UI test cannot see a Dock bounce, the badge or a
/// notification (GameAttentionTests covers the rules); this never turns notifications on, which
/// would bring up the system's permission prompt.
final class MacAttentionSettingsUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    func testTheTablePaneNamesEveryMomentTheGameNeedsMe() {
        let app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 15))
        XCTAssertTrue(Fixture.openAccount(app), "Settings")
        XCTAssertTrue(Fixture.settingsTab(app, "Table"), "the Table pane")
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
        let shot = XCTAttachment(screenshot: window.screenshot())
        shot.name = "mac-settings-table-attention"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
    }
}
#endif
