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
        let words = { (e: XCUIElement) in [e.label, e.title, e.value as? String ?? ""].joined(separator: " ") }
        XCTAssertTrue(words(bounce).contains("Bounce the Dock icon when the game needs me"), words(bounce))
        XCTAssertTrue(words(notify).contains("Notify me when the game needs me"), words(notify))
        let footer = window.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@",
                                                             "Your turn, your draw", "Your turn, your draw")).firstMatch
        XCTAssertTrue(footer.exists, "the footer names the moments")
        // the whole section shows in the pane, unscrolled
        for e in [bounce, notify, footer] {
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
