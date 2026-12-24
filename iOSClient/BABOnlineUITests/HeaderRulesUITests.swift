import XCTest

/// At regular width (the iPad, the open Duo) in portrait, the header beside the chat and the chat's
/// title row are equally tall, so the rules under them are one line: "Chat" is level with the
/// header's own words in the main room, the game lobby and the tournament lobby. XCTest cannot turn
/// the Duo: stand it open in portrait first (docs/ios-table-store.md, Pose procedure), else it skips.
final class HeaderRulesUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.device)
        continueAfterFailure = true
        Fixture.setOrientation(.portrait)
    }

    func testTheChatTitleIsLevelWithTheHeader() throws {
        for (fixture, word) in [("main-room", "New Game"), ("game-lobby", "Leave"), ("tournament-lobby", "Leave")] {
            let app = Fixture.launch(fixture)
            XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), fixture)
            let window = app.windows.firstMatch.frame
            guard window.width >= 600, window.height > window.width else {
                app.terminate()
                throw XCTSkip("regular width in portrait only (\(window.size))")
            }
            let chat = app.staticTexts["Chat"].firstMatch
            let header = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", word)).firstMatch
            XCTAssertTrue(chat.waitForExistence(timeout: 5), "\(fixture): the chat's title")
            XCTAssertTrue(header.exists, "\(fixture): \(word)")
            XCTAssertGreaterThan(chat.frame.minX, header.frame.maxX, "\(fixture): the chat is beside the header")
            XCTAssertEqual(chat.frame.midY, header.frame.midY, accuracy: 2, "\(fixture): Chat level with \(word)")
            app.terminate()
        }
    }
}
