import XCTest

/// Opt-in live check of the profile wire against a local server (never production): register
/// a throwaway account with a space typed after the password (sent trimmed, as the web sends
/// it), open the Account sheet (getProfile), choose a stock avatar (updateProfilePic), upload
/// a photo (uploadProfilePic: the server's image pipeline takes the PNG this build makes), then
/// open another player's profile from their chat line (getPlayerProfile) and block / unblock
/// them. Account is read through the Fixture helpers (the iOS sheet, or on the Mac that sheet or
/// Settings > Account, PR4b), so the same steps run in the Mac VM. Run with a Debug build and `TEST_RUNNER_BAB_LIVE_SERVER=http://localhost:<port>`,
/// `TEST_RUNNER_BAB_LIVE_USER=<new name>`, `TEST_RUNNER_BAB_LIVE_PASS=<random>` and
/// `TEST_RUNNER_BAB_LIVE_PEER=<a signed-in player who keeps chatting in the main room>`
/// (keep the password out of logs and the repo). `TEST_RUNNER_BAB_SHOTS=<folder>` saves PNGs.
final class LiveProfileTests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func wait(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return condition()
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = "live-\(name)"
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["BAB_SHOTS"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("live-\(name).png"))
        }
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func stat(_ app: XCUIApplication, _ id: String) -> String {
        let e = element(app, "profile.stat.\(id)")
        return e.exists ? (e.value as? String ?? "<nil>") : "<none>"
    }

    func testProfileWire() throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["BAB_LIVE_SERVER"], let user = env["BAB_LIVE_USER"], let pass = env["BAB_LIVE_PASS"],
              let peer = env["BAB_LIVE_PEER"],
              server.hasPrefix("http://localhost:") || server.hasPrefix("http://127.0.0.1:") else {
            throw XCTSkip("opt-in: TEST_RUNNER_BAB_LIVE_SERVER (a localhost origin), _USER, _PASS, _PEER")
        }
        let app = XCUIApplication()
        #if os(macOS)
        // the Mac picks a real file in the real file panel (Choose Photo…)
        let photo = URL(fileURLWithPath: "/private/tmp/bab-live-photo-\(UUID().uuidString.prefix(8)).png")
        try ProfileUITests.samplePNG().write(to: photo)
        defer { try? FileManager.default.removeItem(at: photo) }
        app.launchArguments = ["-serverURL", server] + Fixture.macLaunchArguments
        #else
        app.launchArguments = ["-serverURL", server, "-uiPickPhoto", "YES"] + Fixture.macLaunchArguments
        #endif
        app.launch()

        // register, with a space after each password: it is not part of the password sent
        let toRegister = app.buttons.matching(NSPredicate(format: "label == %@", "Create Account")).firstMatch
        XCTAssertTrue(toRegister.waitForExistence(timeout: 30), "no Create Account on the sign-in screen")
        toRegister.tap()
        let name = app.textFields["Username"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap(); name.typeText(user)
        app.secureTextFields["Password"].tap(); app.secureTextFields["Password"].typeText(pass + " ")
        app.secureTextFields["Confirm Password"].tap(); app.secureTextFields["Confirm Password"].typeText(pass + " ")
        let newGame = Fixture.newGameButton(app)
        for _ in 0..<3 where !newGame.exists {
            sleep(1)
            app.buttons.matching(NSPredicate(format: "label == %@", "Register")).firstMatch.tap()
            _ = newGame.waitForExistence(timeout: 8)
        }
        XCTAssertTrue(newGame.waitForExistence(timeout: 20), "not in the main room after registering")

        // my own profile: the server's reply for a new account (the Account sheet; on the Mac
        // that sheet or Settings > Account, PR4b)
        XCTAssertTrue(Fixture.openAccount(app), "Account")
        XCTAssertTrue(wait(10) { self.stat(app, "gamesPlayed") == "0" }, "getProfile answered: \(stat(app, "gamesPlayed"))")
        XCTAssertEqual(stat(app, "winRate"), "0%")
        XCTAssertTrue(element(app, "profile.hero").shownText.contains(user))
        sleep(2)  // the sign-up's random stock picture loads over HTTP
        shot("1-own-profile")
        app.segmentedPickers["profile.scope"].segments["Bot games"].tap()
        XCTAssertTrue(element(app, "profile.botsEmpty").waitForExistence(timeout: 10), "getProfile {scope: bots} answered")
        app.segmentedPickers["profile.scope"].segments["Human games"].tap()

        // Choose Avatar
        element(app, "profile.chooseAvatar").tap()
        let pick = element(app, "avatarPicker.33")
        XCTAssertTrue(Fixture.hasSheet(app, ProfileUITests.avatarPickerTitle, within: 5))
        for _ in 0..<8 where !(pick.exists && pick.isHittable) { Fixture.scroll(app, velocity: .slow, toward: pick, swiping: app) }
        for _ in 0..<8 where !(pick.exists && pick.isHittable) { Fixture.scroll(app, up: false, velocity: .slow, toward: pick, swiping: app) }
        sleep(2)
        shot("2-avatar-picker")
        pick.tap()
        #if os(macOS)
        // the Mac's sheet: a click selects, Choose sends
        element(app, "avatarPicker.choose").tap()
        #endif
        let notice = element(app, "profile.pictureNotice")
        XCTAssertTrue(wait(10) { notice.exists && notice.shownText == "Profile picture updated!" }, "profilePicUpdateResponse")
        sleep(2)
        shot("3-avatar-updated")

        // Upload Photo (iOS: the sample photo, through the same crop and encoding as a picked one;
        // the Mac: Choose Photo… and a PNG picked in the file panel)
        element(app, "profile.uploadPhoto").tap()
        #if os(macOS)
        XCTAssertTrue(ProfileUITests.pickInOpenPanel(app, photo) { shot("4a-file-panel") }, "Choose Photo opened a file panel")
        #endif
        XCTAssertTrue(wait(15) { notice.exists && notice.shownText == "Profile picture uploaded!" },
                      "profilePicUploadResponse: \(notice.exists ? notice.shownText : "-")")
        shot("4-photo-uploaded")
        // closed before the main room's chat (the Mac's Settings window can cover it)
        Fixture.accountClose(app).tap()
        XCTAssertTrue(Fixture.accountPanel(app).waitForNonExistence(timeout: 5), "Account closed")

        // the peer's chat line -> View Profile
        let line = app.staticTexts.matching(Fixture.predicate("label == %@", peer)).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 30), "no chat line from \(peer)")
        Fixture.openContextMenu(line)
        let view = Fixture.menuItem(app, "View Profile")
        XCTAssertTrue(view.waitForExistence(timeout: 5))
        view.tap()
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5))
        XCTAssertTrue(wait(10) { self.stat(app, "gamesPlayed") == "0" }, "getPlayerProfile answered")
        XCTAssertEqual(element(app, "profile.name").shownText, peer)
        sleep(2)
        shot("5-player-profile")

        // Block (confirmed), then Unblock: the server's block list drives the button
        let block = element(app, "profile.block")
        block.tap()
        XCTAssertTrue(Fixture.alert(app, "Block \(peer)?").waitForExistence(timeout: 5))
        Fixture.alert(app, "Block \(peer)?").buttons["Block"].tap()
        XCTAssertTrue(Fixture.alert(app, "Safety").staticTexts["Block list updated."].waitForExistence(timeout: 10), "blockListUpdated")
        Fixture.alert(app, "Safety").buttons["OK"].tap()
        XCTAssertTrue(wait(5) { block.shownText == "Unblock" })
        shot("6-blocked")
        block.tap()
        XCTAssertTrue(Fixture.alert(app, "Safety").waitForExistence(timeout: 10))
        Fixture.alert(app, "Safety").buttons["OK"].tap()
        XCTAssertTrue(wait(5) { block.shownText == "Block" })
        element(app, "profile.close").tap()

        // my new picture is the one the Stats and profile caches load next (a new version's URL)
        XCTAssertTrue(Fixture.openAccount(app), "Account, reopened")
        XCTAssertTrue(wait(10) { self.stat(app, "gamesPlayed") == "0" })
        sleep(3)
        shot("7-own-profile-reopened")
        app.terminate()
    }
}
