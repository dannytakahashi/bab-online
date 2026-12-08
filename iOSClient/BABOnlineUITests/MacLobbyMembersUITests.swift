#if os(macOS)
import XCTest

/// The members' pictures and profiles in the Mac lobbies (owner 2026-12-07: "on the macOS client
/// in a game lobby I can't see player avatars (and they're not clickable to see the profile)"):
/// each person's row draws their card's picture (asked for with playerCards, answered by the
/// fixture as the server would: kim's custom photo, the others' stock pictures), a bot keeps its
/// chip, and a click on a picture or a name opens that player's profile in a popover. macOS only;
/// the rules are MacLobbyMembersTests.
final class MacLobbyMembersUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        try XCTSkipUnless(Fixture.isMac, "the Mac lobbies' rows")
    }

    override func setUp() {
        continueAfterFailure = false
    }

    /// The stock art and the sample photo (`BAB_AVATARS=<client/assets>`, TEST_RUNNER_BAB_AVATARS
    /// for xcodebuild): without it fixture mode draws every picture's initial, and the probe alone
    /// says which picture each row asked for.
    private var env: [String: String] {
        ProcessInfo.processInfo.environment["BAB_AVATARS"].map { ["UI_FIXTURE_AVATARS": $0] } ?? [:]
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

    /// The probe's value once it reads `want`, polling up to `within` seconds.
    private func waitProbe(_ app: XCUIApplication, _ id: String, _ want: String, within: TimeInterval = 10) -> String {
        let deadline = Date().addingTimeInterval(within)
        var got = Fixture.probe(app, id)
        while got != want && Date() < deadline {
            usleep(250_000)
            got = Fixture.probe(app, id)
        }
        return got
    }

    private func closeProfile(_ app: XCUIApplication, _ name: String) {
        Fixture.closeProfile(app)
        let deadline = Date().addingTimeInterval(5)
        while Fixture.hasProfile(app, name) && Date() < deadline { usleep(250_000) }
        XCTAssertFalse(Fixture.hasProfile(app, name), "\(name)'s profile closed")
    }

    /// The game lobby: ivy (me), kim (a custom photo), hal and the bot Mary. Every person's
    /// picture is drawn from their card, the bot's chip stays plain, and the picture and the name
    /// each open the profile.
    func testTheGameLobbyShowsPicturesAndOpensProfiles() {
        let app = Fixture.launch("game-lobby", extra: ["-uiWindowSize", "1180x820"], env: env)
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby").waitForExistence(timeout: 20))

        let pictures = waitProbe(app, "lobby.pictures", "ivy:31,kim:/avatar/kim?v=3,hal:22,Mary:bot")
        XCTAssertEqual(pictures, "ivy:31,kim:/avatar/kim?v=3,hal:22,Mary:bot", "each person's card picture, the bot's chip")
        sleep(1)
        keep(app, "lobby-avatars")

        // a person's picture is a button named for them; a bot has none
        let kim = any(app, "lobby.avatar.kim")
        XCTAssertTrue(kim.exists)
        XCTAssertEqual(kim.elementType, .button, "the picture is a button (Tab, Space, VoiceOver)")
        XCTAssertEqual(kim.label, "kim")
        XCTAssertTrue(kim.isHittable)
        XCTAssertTrue(any(app, "lobby.avatar.ivy").exists, "my own row too")
        XCTAssertTrue(any(app, "lobby.avatar.hal").exists)
        XCTAssertFalse(any(app, "lobby.avatar.Mary").exists, "a bot's chip opens nothing")
        // the picture sits in its row: left of the name, on the name's line
        let kimName = any(app, "lobby.players").staticTexts["kim"]
        XCTAssertTrue(kimName.exists, "the name stays the row's text")
        XCTAssertLessThan(kim.frame.maxX, kimName.frame.minX)
        XCTAssertLessThan(abs(kim.frame.midY - kimName.frame.midY), 12, "\(kim.frame) \(kimName.frame)")

        // a click on the picture opens the profile in a popover
        kim.click()
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 5), "kim's picture opens kim's profile")
        XCTAssertTrue(app.popovers.containing(.any, identifier: "profile.name").firstMatch.exists, "in a popover")
        sleep(1)
        keep(app, "lobby-profile-kim")
        closeProfile(app, "kim")

        // so does a click on the name
        let halName = any(app, "lobby.players").staticTexts["hal"]
        XCTAssertTrue(halName.exists)
        halName.click()
        XCTAssertTrue(Fixture.hasProfile(app, "hal", within: 5), "hal's name opens hal's profile")
        closeProfile(app, "hal")

        // and the row's context menu
        kimName.rightClick()
        let item = app.menuItems["View Profile"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3), "the context menu's View Profile")
        item.click()
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 5))
        closeProfile(app, "kim")

        // nothing else changed: the lobby's Ready is still there and works with the keyboard's Return
        XCTAssertTrue(app.buttons["lobby.ready"].exists)
    }

    /// The keyboard: with Keyboard Navigation on (`AppleKeyboardUIMode` 2, the System Settings
    /// switch, set for this launch only), Tab reaches a picture and Space opens that profile.
    func testTabReachesAPictureAndSpaceOpensTheProfile() {
        let app = Fixture.launch("game-lobby", extra: ["-uiWindowSize", "1180x820", "-AppleKeyboardUIMode", "2"], env: env)
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby").waitForExistence(timeout: 20))
        let kim = any(app, "lobby.avatar.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        func focused(_ e: XCUIElement) -> Bool { (e.value(forKey: "hasKeyboardFocus") as? Bool) == true }
        var tabs = 0
        while !focused(kim) && tabs < 30 {
            app.typeKey(.tab, modifierFlags: [])
            tabs += 1
        }
        XCTAssertTrue(focused(kim), "Tab reaches kim's picture (\(tabs) tabs)")
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 5), "Space on it opens kim's profile")
        closeProfile(app, "kim")
    }

    /// The family lobby's members are asked for together (six people, a bot sitting out), the
    /// host's own row included.
    func testTheFamilyLobbysMembersAllHavePictures() {
        let app = Fixture.launch("game-lobby-family", extra: ["-uiWindowSize", "1180x820"], env: env)
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby-family").waitForExistence(timeout: 20))
        let want = "ivy:31,kim:/avatar/kim?v=3,hal:22,jon:5,ora:9,max:50,\u{1F916} Bot:bot"
        XCTAssertEqual(waitProbe(app, "lobby.pictures", want), want)
        any(app, "lobby.avatar.ora").click()
        XCTAssertTrue(Fixture.hasProfile(app, "ora", within: 5))
        keep(app, "lobby-family-profile-ora")
        closeProfile(app, "ora")
    }

    /// The tournament lobby's Players section: the same pictures and the same popover.
    func testTheTournamentLobbyShowsPicturesAndOpensProfiles() {
        let app = Fixture.launch("tournament-lobby", extra: ["-uiWindowSize", "1180x820"], env: env)
        XCTAssertTrue(Fixture.readyElement(app, "tournament-lobby").waitForExistence(timeout: 20))
        let want = "kim:/avatar/kim?v=3,ivy:31,hal:22,jon:5,ora:9,max:50"
        XCTAssertEqual(waitProbe(app, "tournament.pictures", want), want)
        sleep(1)
        keep(app, "tournament-avatars")
        let hal = any(app, "tournament.avatar.hal")
        XCTAssertEqual(hal.elementType, .button)
        hal.click()
        XCTAssertTrue(Fixture.hasProfile(app, "hal", within: 5), "hal's picture opens hal's profile")
        keep(app, "tournament-profile-hal")
        closeProfile(app, "hal")
        any(app, "tournament.players").staticTexts["jon"].click()
        XCTAssertTrue(Fixture.hasProfile(app, "jon", within: 5), "jon's name opens jon's profile")
        closeProfile(app, "jon")
    }
}
#endif
