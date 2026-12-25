import XCTest

/// At regular width (the iPad, the open Duo) in portrait the main room's and the lobbies' controls are
/// glass pills of symbols (`TopPills`) and "Chat" is level with them; on the Duo they are in the strip
/// beside the clock, where a tap must still reach them. XCTest cannot turn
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
            XCTAssertGreaterThanOrEqual(min(header.frame.width, header.frame.height), 43.5, "\(fixture): \(word)'s target \(header.frame)")
            XCTAssertLessThan(header.frame.width, 60, "\(fixture): \(word) is a symbol, no words: \(header.frame)")
            if window.width < 700 {  // the open Duo (669 pt); the iPads are wider
                XCTAssertLessThan(header.frame.maxY, 82, "\(fixture): \(word) is beside the clock: \(header.frame)")
            }
            app.terminate()
        }
    }

    func testThePillsTakeTaps() throws {
        let app = Fixture.launch("main-room")
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        let window = app.windows.firstMatch.frame
        guard window.width >= 600, window.height > window.width else {
            throw XCTSkip("regular width in portrait only (\(window.size))")
        }
        let newGame = app.buttons["New Game"].firstMatch, trophy = app.buttons["mainRoom.leaderboard"].firstMatch
        let online = app.buttons["7 online"].firstMatch, gear = app.buttons["Account settings"].firstMatch
        // side by side, in the bar's order
        XCTAssertLessThan(newGame.frame.maxX, trophy.frame.minX)
        XCTAssertLessThan(trophy.frame.minX - newGame.frame.maxX, 30, "New Game sits beside the others")
        XCTAssertLessThan(trophy.frame.midX, online.frame.midX)
        XCTAssertLessThan(online.frame.midX, gear.frame.midX)
        XCTAssertTrue(app.staticTexts["7 online"].exists, "the count beside Chat")
        gear.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "the gear opens Settings")
        app.terminate()

        let again = Fixture.launch("main-room")
        XCTAssertTrue(again.buttons["New Game"].firstMatch.waitForExistence(timeout: 20))
        again.buttons["New Game"].firstMatch.tap()
        XCTAssertTrue(again.buttons["newGame.tournament"].waitForExistence(timeout: 5), "the spade opens its menu")
    }
}
