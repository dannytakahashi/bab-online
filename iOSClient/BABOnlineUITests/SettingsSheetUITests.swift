import XCTest

/// The gear's sheet, "Settings" (owner 2026-12-18, the account settings pass): one short top
/// level in five groups (me, this device, the account, About, leaving), and four pushed pages
/// (Profile, Change Password, Blocked Users, Delete Account). Sign Out asks first. iOS only: the
/// Mac's gear opens the Settings window (MacSettingsWindowTests, MacAttentionSettingsUITests).
final class SettingsSheetUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.settingsSheet)
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func shot(_ name: String) {
        // the Duo open lights its inner display, the last screen (XCUIScreen.main is black then;
        // TEST_RUNNER_BAB_POSE as GameHistoryUITests)
        let pose = ProcessInfo.processInfo.environment["BAB_POSE"] ?? ""
        let screen = pose.isEmpty || pose == "closed" ? XCUIScreen.main : (XCUIScreen.screens.last ?? XCUIScreen.main)
        let screenshot = screen.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["BAB_SHOTS"] {
            let idiom = Fixture.isPad ? "ipad" : "iphone"
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(idiom)-\(name).png"))
        }
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func open(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        XCTAssertTrue(Fixture.openAccount(app), "the Settings sheet")
        return app
    }

    private func back(_ app: XCUIApplication) {
        // the navigation bar's, or the closed Duo's vertical bar's
        app.buttons.matching(Fixture.predicate("identifier == 'BackButton' OR label == 'Back'")).firstMatch.tap()
        XCTAssertTrue(Fixture.hasAccount(app, within: 5), "back on the sheet's top level")
    }

    private func reveal(_ app: XCUIApplication, _ e: XCUIElement) {
        for _ in 0..<6 where !(e.exists && e.isHittable) { Fixture.scroll(app, velocity: .slow, toward: e) }
    }

    /// The top level: the five groups top to bottom, each row in its group, the device group
    /// named for the device, no statistics and no Admin row. On a phone and an iPad in portrait
    /// every row is on the first screen.
    func testTheTopLevelIsFiveGroupsInOrder() {
        let app = open(["-uiAdmin", "ok", "-uiBlocked", "kim,lee"])
        XCTAssertTrue(app.navigationBars["Settings"].exists, "the sheet's title")
        let device = Fixture.isPad ? "This iPad" : "This iPhone"
        let heading = app.staticTexts.matching(Fixture.predicate("label ==[c] %@", device)).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "the device group's heading, \(device)")

        var ids = ["account.profile", "account.gameHistory", "settings.sound", "settings.soundVolume"]
        if Fixture.isPhone { ids.append("settings.vibrateOnTurn") }
        ids += ["settings.newGamePush", "account.changePassword", "account.blockedUsers", "account.signOut", "account.delete"]
        let sound = app.switches["settings.sound"]
        XCTAssertTrue(sound.waitForExistence(timeout: 5))
        if sound.valueText != "1" { sound.switches.firstMatch.exists ? sound.switches.firstMatch.tap() : sound.tap() }
        shot("settings-top")
        // each row says what it is (read before the list scrolls: a row scrolled out leaves the tree)
        let profile = element(app, "account.profile")
        XCTAssertTrue(profile.label.contains("ivy"), profile.label)
        XCTAssertTrue(profile.label.contains("Profile, statistics and badges"), profile.label)
        XCTAssertEqual(sound.shownText, "Table sounds")
        XCTAssertTrue(element(app, "settings.newGamePush").label.contains("Notify me when someone starts a game"))
        for gone in ["profile.hero", "profile.chooseAvatar", "profile.uploadPhoto", "profile.scope", "profile.stat.gamesPlayed",
                     "account.admin", "account.currentPassword"] {
            XCTAssertFalse(element(app, gone).exists, "\(gone) is not on the top level")
        }
        // top to bottom: each row below the one before it (read after any scroll that brought it up;
        // a row scrolled out of a List leaves the tree, and then it was above)
        var before: XCUIElement?
        for id in ids {
            let e = element(app, id)
            reveal(app, e)
            XCTAssertTrue(e.exists, id)
            if let before, before.exists {
                XCTAssertLessThan(before.frame.midY, e.frame.midY, "\(id) comes after \(before.identifier)")
            }
            before = e
        }
        XCTAssertFalse(app.switches["settings.vibrateOnTurn"].exists && !Fixture.isPhone, "no Vibrate on my turn off a phone")
        XCTAssertTrue(element(app, "account.blockedUsers").label.contains("2"), "the block list's count: \(element(app, "account.blockedUsers").label)")
        for words in ["Account", "About"] {
            XCTAssertTrue(app.staticTexts.matching(Fixture.predicate("label ==[c] %@", words)).firstMatch.exists, "the \(words) heading")
        }
        for link in ["Privacy Policy", "Terms of Use"] {
            XCTAssertTrue(app.descendants(matching: .any).matching(Fixture.predicate("label == %@", link)).firstMatch.exists, link)
        }
        XCTAssertFalse(element(app, "account.admin").exists, "no Admin row, at the list's end either")
        // an admin still has the shield in the main room, the one Admin entry
        XCTAssertTrue(Fixture.closeAccount(app))
        XCTAssertTrue(app.buttons["mainRoom.admin"].firstMatch.waitForExistence(timeout: 5), "the shield")
        app.terminate()
    }

    /// Each pushed page under its own title, with Back to the top level; the forms are pages of
    /// their own and the list never grows.
    func testThePushedPages() {
        let app = open(["-uiBlocked", "kim,lee"])

        // Profile: my picture, the picture's two buttons, then my record
        XCTAssertTrue(Fixture.pushSettingsPage(app, "account.profile", titled: "Profile"))
        XCTAssertTrue(element(app, "profile.hero").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "profile.hero").shownText.contains("Signed in as"))
        XCTAssertTrue(element(app, "profile.uploadPhoto").exists)
        XCTAssertTrue(element(app, "profile.chooseAvatar").exists)
        XCTAssertTrue(element(app, "profile.stat.gamesPlayed").waitForExistence(timeout: 6), "my statistics")
        XCTAssertFalse(element(app, "account.signOut").exists, "Sign Out is not under Choose Avatar any more")
        shot("settings-profile")
        back(app)

        // Change Password: the three fields and the button, nothing sent while they are empty
        XCTAssertTrue(Fixture.pushSettingsPage(app, "account.changePassword", titled: "Change Password"))
        for id in ["account.currentPassword", "account.newPassword", "account.newPasswordAgain"] {
            XCTAssertTrue(app.secureTextFields[id].waitForExistence(timeout: 5), id)
        }
        let submit = app.buttons["account.changePasswordSubmit"]
        XCTAssertTrue(submit.exists)
        XCTAssertFalse(submit.isEnabled, "nothing to send yet")
        XCTAssertTrue(app.staticTexts["Your other devices will be signed out."].exists)
        XCTAssertFalse(app.buttons["Cancel"].exists, "Back is the Cancel")
        shot("settings-change-password")
        // the rule's own words while typing, as before
        app.secureTextFields["account.currentPassword"].tap()
        app.typeText("oldpassword")
        app.secureTextFields["account.newPassword"].tap()
        app.typeText("short")
        XCTAssertTrue(app.staticTexts["Use at least 8 characters."].waitForExistence(timeout: 5), "the password rule's message")
        XCTAssertFalse(submit.isEnabled)
        back(app)
        // typed text is the page's own: a second visit starts empty
        XCTAssertTrue(Fixture.pushSettingsPage(app, "account.changePassword", titled: "Change Password"))
        XCTAssertFalse(app.staticTexts["Use at least 8 characters."].exists, "no stale message on the way back in")
        back(app)

        // Blocked Users: each name with Unblock, and what blocking does
        XCTAssertTrue(Fixture.pushSettingsPage(app, "account.blockedUsers", titled: "Blocked Users"))
        XCTAssertTrue(app.buttons["account.unblock.kim"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["account.unblock.lee"].exists)
        XCTAssertTrue(app.staticTexts["You don't see their chat, and they can't see yours."].exists)
        shot("settings-blocked-users")
        app.buttons["account.unblock.kim"].tap()
        // the answer shows over the page (the sheet's Safety alert)
        let safety = Fixture.alert(app, "Safety")
        XCTAssertTrue(safety.waitForExistence(timeout: 5), "the unblock's answer")
        safety.buttons["OK"].tap()
        XCTAssertTrue(safety.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["account.unblock.kim"].waitForNonExistence(timeout: 5), "kim is unblocked")
        XCTAssertTrue(app.buttons["account.unblock.lee"].exists)
        XCTAssertTrue(Fixture.hasSheet(app, "Blocked Users"), "the answer left the page where it was")
        XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains("unblockUser:kim"))
        back(app)
        XCTAssertTrue(element(app, "account.blockedUsers").label.contains("1"), "the row's count follows")

        // Delete Account: the warning, the password, and a button that waits for it
        XCTAssertTrue(Fixture.pushSettingsPage(app, "account.delete", titled: "Delete Account"))
        XCTAssertTrue(app.staticTexts.matching(Fixture.predicate("label BEGINSWITH %@", "Permanently deletes your account")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["account.deletePassword"].exists)
        XCTAssertFalse(app.buttons["account.deleteConfirm"].isEnabled, "Permanently Delete waits for the password")
        shot("settings-delete-account")
        back(app)
        XCTAssertTrue(Fixture.closeAccount(app))
        app.terminate()
    }

    /// "Send a test notification" (`-uiTestPush`: the switch on, a server that answers it): the
    /// row under the switch, progress, then the answer in one line under it; a refusal names
    /// Apple's reason.
    func testTheTestNotificationButton() {
        for (answer, words) in [("sent", "Sent. It should arrive in a few seconds."), ("rejected", "Apple refused it (BadDeviceToken).")] {
            let app = open(["-uiTestPush", answer])
            let toggle = element(app, "settings.newGamePush")
            let button = app.buttons["settings.testPush"]
            reveal(app, button)
            XCTAssertTrue(button.waitForExistence(timeout: 5), "the test button shows while the switch is on")
            XCTAssertTrue(button.label.contains("Send a test notification"), button.label)
            XCTAssertLessThan(toggle.frame.midY, button.frame.midY, "under the switch")
            XCTAssertFalse(element(app, "settings.testPushResult").exists, "no line before a press")
            button.tap()
            let result = element(app, "settings.testPushResult")
            XCTAssertTrue(result.waitForExistence(timeout: 5), "the answer")
            XCTAssertEqual(result.shownText, words)
            XCTAssertLessThan(button.frame.midY, result.frame.midY, "the answer under the button")
            XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains("testPush"))
            shot("settings-test-push-\(answer)")
            app.terminate()
        }
    }

    /// Sign Out asks first: Cancel changes nothing, Sign Out signs out.
    func testSignOutAsksFirst() {
        let app = open()
        let row = element(app, "account.signOut")
        reveal(app, row)
        row.tap()
        let alert = Fixture.alert(app, "Sign out?")
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the question")
        XCTAssertTrue(alert.buttons["Sign Out"].exists)
        XCTAssertTrue(alert.buttons["Cancel"].exists)
        shot("settings-sign-out-question")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(Fixture.hasAccount(app), "Cancel: still signed in, the sheet as it was")

        row.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Sign Out"].tap()
        XCTAssertTrue(Fixture.accountPanel(app).waitForNonExistence(timeout: 8), "the sheet closed")
        XCTAssertFalse(Fixture.accountGear(app).exists, "signed out: off the main room")
        XCTAssertTrue(app.buttons.matching(Fixture.predicate("label == %@", "Sign In")).firstMatch.waitForExistence(timeout: 8), "the sign-in screen")
        app.terminate()
    }
}
