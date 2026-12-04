#if os(macOS)
import XCTest

/// The Mac table's game log inspector as one stream (owner 2026-12-04: "we can have them together
/// in one stream like we do in ios and on the web? then we can remove the toggle at the top?"):
/// no Chat | Log switch; the game's rows and the chat lines in one list over the chat field, with
/// the sound toggle in its header, as the iOS drawer and the Duo's docked panel. Its unread count
/// is on the toolbar's log toggle while it is hidden, and showing it reads the line. The fixture's
/// `-uiChatWhileClosed YES` sends hal's line 1 s after each close (UIFixture+ChatUnread). The toggle
/// and View's item say "Show Chat" / "Hide Chat" (Opt-Cmd-I; audit item 6), and opening the chat
/// puts the cursor in its field, while an inspector shown at launch leaves the keys to the table. macOS
/// only (the whole file): iOS's drawer is SoundToggleUITests' and FaultRowsUITests'.
final class MacGameInspectorUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func unreadValue(_ e: XCUIElement) -> String { (e.value as? String) ?? "" }

    private func waitForValue(_ e: XCUIElement, _ words: String, timeout: TimeInterval = 6) -> Bool {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", words), object: e)
        return XCTWaiter().wait(for: [done], timeout: timeout) == .completed
    }

    private func hasKeyboardFocus(_ e: XCUIElement) -> Bool { (e.value(forKey: "hasKeyboardFocus") as? Bool) ?? false }

    private func waitFocus(_ e: XCUIElement, _ focused: Bool, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while hasKeyboardFocus(e) != focused && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        return hasKeyboardFocus(e) == focused
    }

    private func text(_ scope: XCUIElement, containing words: String) -> XCUIElement {
        scope.staticTexts.matching(Fixture.predicate("label CONTAINS %@", words)).firstMatch
    }

    func testTheInspectorIsOneStreamAndItsUnreadCountIsOnTheHiddenToggle() {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiChat", "2|good luck all", "-uiChatWhileClosed", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 15))
        let toggle = app.buttons["log"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the toolbar's log toggle")
        XCTAssertTrue(Fixture.inWindowToolbar(app, toggle), "the log toggle is in the window's toolbar")
        let inspector = app.descendants(matching: .any)["inspector"]
        // the table's own `macInspectorClosed` survives fixture launches: open it if a run closed it
        if inspector.waitForExistence(timeout: 3) {
            XCTAssertFalse(hasKeyboardFocus(inspector.textFields["Chat..."]), "shown at launch: the keys stay the table's")
        } else {
            toggle.tap()
        }
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "the inspector shows")
        XCTAssertEqual(toggle.shownText, "Hide Chat", "the toggle's words, as the lobbies' and the main room's")

        // one stream: no segmented switch, the game's rows and the chat line together, the field
        // with the sound toggle in the header
        XCTAssertFalse(app.descendants(matching: .any)["inspector.segment"].exists, "the Chat | Log switch is gone")
        XCTAssertEqual(app.segmentedPickers.count, 0, "no segmented control at the table")
        XCTAssertTrue(text(inspector, containing: "Game started!").waitForExistence(timeout: 5), "a game row")
        XCTAssertTrue(text(inspector, containing: "hal bid 4.").exists, "a bid row")
        XCTAssertTrue(text(inspector, containing: "good luck all").waitForExistence(timeout: 6), "a chat line beside them")
        XCTAssertTrue(inspector.textFields["Chat..."].exists, "the chat field")
        XCTAssertTrue(inspector.descendants(matching: .any)["sound"].exists, "the sound toggle in the inspector's header")
        XCTAssertTrue(text(inspector, containing: "Game Log").exists, "the log's header, as the Duo's docked panel")
        XCTAssertEqual(unreadValue(toggle), "", "the open inspector counts nothing")
        let open = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        open.name = "mac-table-inspector-one-stream"
        open.lifetime = .keepAlways
        add(open)

        // hidden: hal's line counts on the toolbar toggle
        toggle.tap()
        XCTAssertTrue(inspector.waitForNonExistence(timeout: 5), "the inspector did not close")
        XCTAssertEqual(toggle.shownText, "Show Chat")
        XCTAssertTrue(waitForValue(toggle, "1 unread"), "the hidden inspector's toggle reads \"\(unreadValue(toggle))\"")
        let bar = XCTAttachment(screenshot: Fixture.mainWindow(app).toolbars.firstMatch.screenshot())
        bar.name = "mac-table-unread-toolbar"
        bar.lifetime = .keepAlways
        add(bar)

        // shown again (the toolbar toggle): the line is there and read, the cursor in the field
        toggle.tap()
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "the inspector did not open")
        XCTAssertTrue(waitFocus(inspector.textFields["Chat..."], true), "the toggle's open puts the cursor in the chat field")
        XCTAssertTrue(text(inspector, containing: "you there? (1)").waitForExistence(timeout: 5), "hal's line in the stream")
        XCTAssertTrue(waitForValue(toggle, ""), "still \"\(unreadValue(toggle))\" with the inspector open")

        // the same by the menu's key (Opt-Cmd-I, View > Hide Chat / Show Chat)
        app.typeKey("i", modifierFlags: [.option, .command])
        XCTAssertTrue(inspector.waitForNonExistence(timeout: 5), "Opt-Cmd-I did not close it")
        XCTAssertTrue(waitForValue(toggle, "1 unread"), "the second close reads \"\(unreadValue(toggle))\"")
        app.typeKey("i", modifierFlags: [.option, .command])
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "Opt-Cmd-I did not open it")
        XCTAssertTrue(text(inspector, containing: "you there? (2)").waitForExistence(timeout: 5))
        XCTAssertTrue(waitForValue(toggle, ""), "Opt-Cmd-I left \"\(unreadValue(toggle))\"")
        XCTAssertTrue(waitFocus(inspector.textFields["Chat..."], true), "the menu key's open puts the cursor in the chat field")
        app.terminate()
    }
}
#endif
