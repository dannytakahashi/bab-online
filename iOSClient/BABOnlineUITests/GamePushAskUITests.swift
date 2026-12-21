import XCTest

/// The main room's one-time game notifications question (`GamePushAskCard`), through the
/// `-uiGamePushAsk YES` fixture flag (any other fixture never shows it): at the top of the game
/// list, over the empty room and over lobby cards, and Not Now takes it away. iOS and the Mac
/// (its native bar). Screenshots kept.
final class GamePushAskUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func press(_ e: XCUIElement) {
        #if os(macOS)
        e.click()
        #else
        e.tap()
        #endif
    }

    private func shoot(_ app: XCUIApplication, _ name: String) {
        #if os(macOS)
        let shot = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        #else
        let shot = XCTAttachment(screenshot: app.screenshot())
        #endif
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTheCardOverTheEmptyRoomAndNotNow() {
        let app = Fixture.launch("main-room-empty", extra: ["-uiGamePushAsk", "YES"])
        let card = element(app, "mainRoom.pushAsk")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the question")
        let text = element(app, "mainRoom.pushAsk.text")
        XCTAssertTrue(text.label.hasPrefix("Get a notification when someone starts a game?"), text.label)
        let turnOn = element(app, "mainRoom.pushAsk.turnOn")
        let notNow = element(app, "mainRoom.pushAsk.notNow")
        XCTAssertTrue(turnOn.isHittable, "Turn On")
        XCTAssertTrue(notNow.isHittable, "Not Now")
        // the empty room still shows under it
        #if os(macOS)
        XCTAssertTrue(element(app, "mainRoom.emptyTitle").exists, "the empty room")
        #else
        XCTAssertTrue(app.staticTexts["No games available"].exists, "the empty room")
        #endif
        shoot(app, "push-ask-empty")
        press(notNow)
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "Not Now takes it away")
        shoot(app, "push-ask-gone")
    }

    func testTheCardAboveTheLobbies() {
        let app = Fixture.launch("main-room-cards", extra: ["-uiGamePushAsk", "YES"])
        let card = element(app, "mainRoom.pushAsk")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the question")
        let firstLobby = app.descendants(matching: .any).matching(Fixture.predicate("identifier BEGINSWITH %@", "lobbyCard.")).firstMatch
        XCTAssertTrue(firstLobby.waitForExistence(timeout: 5), "a lobby card")
        XCTAssertLessThanOrEqual(card.frame.maxY, firstLobby.frame.minY + 1, "above the first lobby")
        shoot(app, "push-ask-lobbies")
    }
}
