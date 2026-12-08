#if os(macOS)
import XCTest

/// The members' pictures and profiles in the Mac lobbies (owner 2026-12-07: "on the macOS client
/// in a game lobby I can't see player avatars (and they're not clickable to see the profile)"):
/// each person's row draws their card's picture (asked for with playerCards, answered by the
/// fixture as the server would: kim's custom photo, the others' stock pictures), a bot keeps its
/// chip, and a person's row has System Settings' trailing ⓘ, which (like the row's context menu's
/// View Profile) opens that player's profile in a popover. macOS only; the rules are
/// MacLobbyMembersTests.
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
    /// picture is drawn from their card, the bot's chip stays plain, and a person's ⓘ opens the
    /// profile; the picture and the name stay plain.
    func testTheGameLobbyShowsPicturesAndOpensProfiles() {
        let app = Fixture.launch("game-lobby", extra: ["-uiWindowSize", "1180x820"], env: env)
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby").waitForExistence(timeout: 20))

        let pictures = waitProbe(app, "lobby.pictures", "ivy:31,kim:/avatar/kim?v=3,hal:22,Mary:bot")
        XCTAssertEqual(pictures, "ivy:31,kim:/avatar/kim?v=3,hal:22,Mary:bot", "each person's card picture, the bot's chip")
        sleep(1)
        keep(app, "lobby-avatars")

        // a person's row has the ⓘ, named for them; a bot's has none
        let kim = any(app, "lobby.profile.kim")
        XCTAssertTrue(kim.exists)
        XCTAssertEqual(kim.elementType, .button, "the ⓘ is a button (Tab, Space, VoiceOver)")
        XCTAssertEqual(kim.label, "View profile for kim")
        XCTAssertTrue(kim.isHittable)
        XCTAssertTrue(any(app, "lobby.profile.ivy").exists, "my own row too")
        XCTAssertTrue(any(app, "lobby.profile.hal").exists)
        XCTAssertFalse(any(app, "lobby.profile.Mary").exists, "a bot has no profile")
        XCTAssertFalse(any(app, "lobby.avatar.kim").exists, "the picture is not a button")
        // the ⓘ trails the name on its line
        let kimName = any(app, "lobby.players").staticTexts["kim"]
        XCTAssertTrue(kimName.exists, "the name stays the row's text")
        XCTAssertGreaterThan(kim.frame.minX, kimName.frame.maxX)
        XCTAssertLessThan(abs(kim.frame.midY - kimName.frame.midY), 12, "\(kim.frame) \(kimName.frame)")

        // a click on the ⓘ opens the profile in a popover
        kim.click()
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 5), "kim's ⓘ opens kim's profile")
        XCTAssertTrue(app.popovers.containing(.any, identifier: "profile.name").firstMatch.exists, "in a popover")
        sleep(1)
        keep(app, "lobby-profile-kim")
        closeProfile(app, "kim")

        // a click on the name opens nothing (a list row's text)
        let halName = any(app, "lobby.players").staticTexts["hal"]
        XCTAssertTrue(halName.exists)
        halName.click()
        sleep(1)
        XCTAssertFalse(Fixture.hasProfile(app, "hal"), "the name is plain")

        // the row's context menu's View Profile opens the same popover
        halName.rightClick()
        let item = app.menuItems["View Profile"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3), "the context menu's View Profile")
        item.click()
        XCTAssertTrue(Fixture.hasProfile(app, "hal", within: 5))
        closeProfile(app, "hal")

        // nothing else changed
        XCTAssertTrue(app.buttons["lobby.ready"].exists)
    }

    /// The keyboard: with Keyboard Navigation on (`AppleKeyboardUIMode` 2, the System Settings
    /// switch, set for this launch only), Tab reaches a row's ⓘ and Space opens that profile.
    func testTabReachesAPictureAndSpaceOpensTheProfile() {
        let app = Fixture.launch("game-lobby", extra: ["-uiWindowSize", "1180x820", "-AppleKeyboardUIMode", "2"], env: env)
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby").waitForExistence(timeout: 20))
        let kim = any(app, "lobby.profile.kim")
        XCTAssertTrue(kim.waitForExistence(timeout: 5))
        func focused(_ e: XCUIElement) -> Bool { (e.value(forKey: "hasKeyboardFocus") as? Bool) == true }
        var tabs = 0
        while !focused(kim) && tabs < 30 {
            app.typeKey(.tab, modifierFlags: [])
            tabs += 1
        }
        XCTAssertTrue(focused(kim), "Tab reaches kim's ⓘ (\(tabs) tabs)")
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
        XCTAssertFalse(any(app, "lobby.profile.\u{1F916} Bot").exists, "no ⓘ on the bot")
        any(app, "lobby.profile.ora").click()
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
        let hal = any(app, "tournament.profile.hal")
        XCTAssertEqual(hal.elementType, .button)
        XCTAssertEqual(hal.label, "View profile for hal")
        hal.click()
        XCTAssertTrue(Fixture.hasProfile(app, "hal", within: 5), "hal's ⓘ opens hal's profile")
        keep(app, "tournament-profile-hal")
        closeProfile(app, "hal")
        any(app, "tournament.players").staticTexts["jon"].rightClick()
        let item = app.menuItems["View Profile"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3))
        item.click()
        XCTAssertTrue(Fixture.hasProfile(app, "jon", within: 5), "jon's context menu opens jon's profile")
        closeProfile(app, "jon")
    }
}
#endif
