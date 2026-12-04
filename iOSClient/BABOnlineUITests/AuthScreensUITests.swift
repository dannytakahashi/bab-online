import XCTest

/// Build 13: the boot splash and the web-styled sign-in / register (fixture mode: no socket).
/// `TEST_RUNNER_BAB_SHOTS=<folder>` also saves each screenshot there as a PNG named
/// `<device>-<name>.png` (the device is `TEST_RUNNER_BAB_DEVICE`, else "device").
final class AuthScreensUITests: XCTestCase {
    override func setUpWithError() throws {
        // testLargestTextSize runs on the Mac too: its size argument changes nothing there (no
        // Dynamic Type), and what it checks (every field and button reachable; 44 pt buttons on
        // iOS) holds at any size
        try MacUIGuard.require()
    }

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        Fixture.setOrientation(.portrait)
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(Fixture.predicate("label == %@", label)).firstMatch
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        let env = ProcessInfo.processInfo.environment
        if let dir = env["BAB_SHOTS"] {
            let device = env["BAB_DEVICE"] ?? "device"
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)-\(name).png"))
        }
    }

    /// Scrolls the auth page until `e` is hittable (short screens, large type).
    private func reveal(_ app: XCUIApplication, _ e: XCUIElement) {
        for _ in 0..<6 where !e.isHittable { Fixture.scroll(app, toward: e) }
        if !e.isHittable { attachTree(app, "not-hittable") }
    }

    /// The app's accessibility tree, kept with the result (what a failed lookup or focus saw).
    private func attachTree(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(string: app.debugDescription)
        a.name = "tree-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    /// The sign-in has the web's parts, the fields the live tests find by name, and its
    /// buttons go where they did.
    func testSignInAndRegister() {
        let app = Fixture.launch("sign-in", extra: ["-uiPhrase", "13"])
        XCTAssertTrue(element(app, "screen.signIn").waitForExistence(timeout: 20))
        XCTAssertFalse(element(app, "splash").exists, "fixture mode skips the splash")
        let logo = app.images["auth.logo"]
        XCTAssertTrue(logo.exists, "the logo")
        XCTAssertEqual(logo.shownText, "BAB Online")
        XCTAssertFalse(app.staticTexts["you should be dealing already!"].exists, "the phrase is decorative")
        let name = app.textFields["Username"], pass = app.secureTextFields["Password"]
        XCTAssertTrue(name.exists)
        XCTAssertTrue(pass.exists)
        // VoiceOver names each field (the identifier alone would let the queries above pass)
        XCTAssertEqual(name.shownText, "Username")
        XCTAssertEqual(pass.shownText, "Password")
        XCTAssertEqual(name.value as? String, "ivy", "the saved username is pre-filled")
        checkPlaque(app, above: name)
        XCTAssertTrue(app.staticTexts["New user?"].exists)
        let signIn = button(app, "Sign In")
        XCTAssertTrue(signIn.exists)
        XCTAssertFalse(signIn.isEnabled, "no password yet")
        #if os(macOS)
        // the system's push button (Sign In at the extra large size); 44 pt is iOS's target
        XCTAssertGreaterThanOrEqual(signIn.frame.height, 24)
        // a remembered username puts the cursor in Password (audit 2026-12-04, item 5)
        if !hasFocus(pass) { attachTree(app, "focus") }
        XCTAssertTrue(hasFocus(pass), "the cursor starts in Password")
        #else
        XCTAssertGreaterThanOrEqual(signIn.frame.height, 44)
        #endif
        XCTAssertFalse(Fixture.words(app, "Connecting to server...").exists)
        shot("signin")
        pass.tap()
        pass.typeText("12345678")
        XCTAssertTrue(signIn.isEnabled)
        #if os(macOS)
        // the Mac: Return in Username with a whole form signs in (the default button's), and
        // the cursor stays (macReturnSignsInFromEitherField covers the rest)
        name.tap()
        name.typeText("\n")
        XCTAssertTrue(waitForSent(app, "signIn:ivy"), Fixture.probe(app, "fixture.sent"))
        XCTAssertTrue((name.value(forKey: "hasKeyboardFocus") as? Bool) ?? false, "the cursor stays in Username")
        #else
        // the keyboard's return goes from Username to Password
        name.tap()
        // a simulator with a hardware keyboard connected (an iPad's, often) shows no
        // on-screen keyboard, so its return key is typed instead; the iOS 27 runtime still lists
        // that hidden keyboard, below the window (its Next key at y 1087 on a 874 pt iPhone 18
        // Pro), so the key is tapped only when it is on screen
        let nextKey = app.keyboards.buttons.matching(Fixture.predicate("label ==[c] %@", "next")).firstMatch
        if nextKey.waitForExistence(timeout: 2) && nextKey.isHittable { nextKey.tap() } else { name.typeText("\n") }
        XCTAssertTrue((pass.value(forKey: "hasKeyboardFocus") as? Bool) ?? false, "Next moves to Password")
        #endif

        // iOS AutoFill: leaving a filled password field asks "Save Password?" over the next
        // screen, and a new-password field's "Use Strong Password?" sheet covers the bottom of
        // the screen (fresh iPhone simulators, review 2026-11-17), so the password is cleared
        // before leaving and the register's Back is tried before any password is typed there
        pass.tap()
        pass.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        dismissAutoFill(app)

        let create = button(app, "Create Account")
        reveal(app, create)
        create.tap()
        dismissAutoFill(app)
        XCTAssertTrue(element(app, "screen.register").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Create Account"].exists, "the card's title")
        XCTAssertTrue(app.textFields["Username"].exists)
        XCTAssertTrue(app.secureTextFields["Password"].exists)
        XCTAssertTrue(app.secureTextFields["Confirm Password"].exists)
        XCTAssertEqual(app.textFields["Username"].shownText, "Username")
        XCTAssertEqual(app.secureTextFields["Password"].shownText, "Password")
        XCTAssertEqual(app.secureTextFields["Confirm Password"].shownText, "Confirm Password")
        XCTAssertFalse(button(app, "Register").isEnabled)
        checkPlaque(app, above: app.textFields["Username"])
        shot("register")
        let back = button(app, "Back to Sign In")
        reveal(app, back)
        back.tap()
        dismissAutoFill(app)
        XCTAssertTrue(element(app, "screen.signIn").waitForExistence(timeout: 5))

        // the password rule, last (its field brings up the strong-password sheet)
        let again = button(app, "Create Account")
        reveal(app, again)
        again.tap()
        XCTAssertTrue(element(app, "screen.register").waitForExistence(timeout: 5))
        let reg = app.secureTextFields["Password"]
        reg.tap()
        dismissAutoFill(app, wait: 2)  // the strong-password suggestion comes up after the focus
        reg.typeText("short")
        XCTAssertTrue(element(app, "register.passwordRule").waitForExistence(timeout: 3))
    }

    /// "fixture.sent" (the fixture's record of what the app sent) comes to hold `entry`.
    private func waitForSent(_ app: XCUIApplication, _ entry: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if Fixture.probe(app, "fixture.sent").split(separator: "|").contains(Substring(entry)) { return true }
            usleep(200_000)
        } while Date() < deadline
        return false
    }

    private func hasFocus(_ e: XCUIElement) -> Bool { (e.value(forKey: "hasKeyboardFocus") as? Bool) ?? false }

    /// The Mac's sign-in keys (Mac native-design audit 2026-12-04, item 5: "Return should sign in
    /// from either field, with Sign In as the blue default button ... Put the cursor in the
    /// password field when the username is already filled in"): the cursor starts in Password
    /// under the remembered "ivy", typing goes there, Return signs in (fixture.sent
    /// `signIn:ivy`); then Username's Return with an empty password moves on to Password
    /// (Sign In disabled takes no key), and with a whole form signs in from Username. iOS: the
    /// keyboard's Next / Go (testSignInAndRegister).
    func testMacReturnSignsInFromEitherField() throws {
        #if os(macOS)
        let app = Fixture.launch("sign-in", extra: ["-uiPhrase", "13"])
        XCTAssertTrue(element(app, "screen.signIn").waitForExistence(timeout: 20))
        let name = app.textFields["Username"], pass = app.secureTextFields["Password"]
        XCTAssertTrue(name.exists)
        XCTAssertEqual(name.value as? String, "ivy")
        if !hasFocus(pass) { attachTree(app, "focus-return") }
        XCTAssertTrue(hasFocus(pass), "the cursor starts in Password under a remembered username")
        // typed with no click: the keys go where the cursor is
        app.typeText("12345678")
        XCTAssertEqual((pass.value as? String)?.count, 8, "the typing went into Password")
        XCTAssertTrue(button(app, "Sign In").isEnabled)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForSent(app, "signIn:ivy"), Fixture.probe(app, "fixture.sent"))
        app.terminate()

        // Username's Return: an empty password moves on, a whole form signs in from there
        let again = Fixture.launch("sign-in", extra: ["-uiPhrase", "13"])
        XCTAssertTrue(element(again, "screen.signIn").waitForExistence(timeout: 20))
        let name2 = again.textFields["Username"], pass2 = again.secureTextFields["Password"]
        name2.tap()
        name2.typeKey("a", modifierFlags: .command)
        name2.typeText("kim")
        again.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(hasFocus(pass2), "Return moved on to the empty Password")
        XCTAssertFalse(Fixture.probe(again, "fixture.sent").contains("signIn"), "nothing sent without a password")
        pass2.typeText("12345678")
        name2.tap()
        again.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForSent(again, "signIn:kim"), Fixture.probe(again, "fixture.sent"))
        XCTAssertTrue(hasFocus(name2), "the cursor stays in Username")
        #else
        throw XCTSkip("macOS only: the iOS keyboard's Next / Go are testSignInAndRegister's")
        #endif
    }

    /// The Mac's register keys: the cursor starts in Username, Return moves on through the
    /// fields while the form cannot go and registers from any of them once it can (fixture.sent
    /// `signUp:<name>`), and Esc in a field goes back to the sign-in (the field's own Esc and
    /// Back to Sign In's cancel action; Esc with no field: MacSignInKeysTests).
    func testMacRegisterReturnAndEsc() throws {
        #if os(macOS)
        let app = Fixture.launch("register")
        XCTAssertTrue(element(app, "screen.register").waitForExistence(timeout: 20))
        let name = app.textFields["Username"], pass = app.secureTextFields["Password"],
            confirm = app.secureTextFields["Confirm Password"]
        XCTAssertTrue(hasFocus(name), "the cursor starts in Username")
        app.typeText("newbie")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(hasFocus(pass), "on to Password")
        dismissAutoFill(app, wait: 2)  // a strong-password suggestion, if the system offers one
        pass.typeText("longpassword")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(hasFocus(confirm), "on to Confirm Password")
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("signUp"), "nothing sent while the form cannot go")
        confirm.typeText("longpassword")
        XCTAssertTrue(button(app, "Register").isEnabled)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForSent(app, "signUp:newbie"), Fixture.probe(app, "fixture.sent"))
        // Esc in a field: back to the sign-in
        name.tap()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element(app, "screen.signIn").waitForExistence(timeout: 5), "Esc went back")
        #else
        throw XCTSkip("macOS only: no Esc or Return keys on the iOS register")
        #endif
    }

    /// The plaque is inside the window and above the form, and takes a third of a short height at most.
    private func checkPlaque(_ app: XCUIApplication, above field: XCUIElement) {
        let plaque = app.images["auth.logo"].frame, window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(plaque.minX, window.minX + 16 - 0.5)
        XCTAssertLessThanOrEqual(plaque.maxX, window.maxX - 16 + 0.5)
        XCTAssertGreaterThanOrEqual(plaque.minY, window.minY)
        XCTAssertLessThanOrEqual(plaque.maxY, field.frame.minY)
        XCTAssertLessThanOrEqual(plaque.height, window.height / 3)
        XCTAssertLessThanOrEqual(plaque.width, 440.5)
    }

    /// Closes the system's AutoFill prompts when they show ("Save Password?" -> Not Now, the
    /// strong-password suggestion -> its own-password choice); does nothing otherwise.
    private func dismissAutoFill(_ app: XCUIApplication, wait: TimeInterval = 0) {
        #if os(macOS)
        // no SpringBoard on the Mac: a prompt there would be the app's own sheet
        let roots = [app]
        #else
        let roots = [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")]
        #endif
        let labels = ["Not Now", "Choose My Own Password", "Don’t Use"]
        let deadline = Date().addingTimeInterval(wait)
        repeat {
            for root in roots {
                for label in labels {
                    let b = root.buttons[label]
                    if b.exists && b.isHittable { b.tap(); return }
                }
            }
            if Date() < deadline { usleep(200_000) }
        } while Date() < deadline
    }

    /// The Mac (owner 2026-12-04, Mac App Store 1.2.12 (69): 1Password's popup was right but
    /// "when I click it to fill it doesn't fill"): a login filled the way AppKit's AutoFill
    /// writes one (`-uiAutoFill`, MacAutoFillProbe: Password being edited, so the username goes
    /// into the Username field with its change notification and the password into Password's
    /// FIELD EDITOR with `setString:`, which posts nothing) reaches the screen's state: both
    /// fields show it and Sign In turns on. With SwiftUI's own fields the password showed and
    /// Sign In stayed off (the binding never heard of it). Then typing still reaches the
    /// binding (Password cleared turns Sign In off, typed again on, before anything is sent),
    /// and Return in Username signs in with the whole form (audit item 5: Return through
    /// `returnKey(in:)` / MacAuthKeys). iOS: AutoFill is UIKit's there (not this path).
    func testAutoFillReachesTheSignIn() throws {
        #if os(macOS)
        let app = Fixture.launch("sign-in", extra: ["-uiAutoFill", "ivy-autofill:autofill-test-pass"])
        XCTAssertTrue(element(app, "screen.signIn").waitForExistence(timeout: 20))
        let name = app.textFields["Username"], pass = app.secureTextFields["Password"]
        let signIn = button(app, "Sign In")
        XCTAssertTrue(name.exists)
        XCTAssertTrue(pass.exists)
        XCTAssertFalse(signIn.isEnabled, "no password before the fill")
        let filled = expectation(for: NSPredicate(format: "value == %@", "ivy-autofill"), evaluatedWith: name)
        wait(for: [filled], timeout: 10)
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: signIn)
        wait(for: [enabled], timeout: 5)
        XCTAssertEqual((pass.value as? String)?.count, "autofill-test-pass".count, "the password's dots")
        shot("signin-autofilled")
        // the fields still take typing after a fill, checked BEFORE anything is sent (a sent
        // request holds Sign In off for 5 s, which would pass an off-check on its own): the
        // filled password cleared turns Sign In off, typed again turns it back on
        pass.tap()
        pass.typeKey("a", modifierFlags: .command)
        pass.typeText(XCUIKeyboardKey.delete.rawValue)
        let off = expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: signIn)
        wait(for: [off], timeout: 5)
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("signIn"), "nothing sent yet")
        pass.typeText("autofill-test-pass")
        let on = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: signIn)
        wait(for: [on], timeout: 5)
        // and Return: with a whole form, Return in Username signs in (audit 2026-12-04, item 5)
        name.tap()
        name.typeKey("a", modifierFlags: .command)
        name.typeText("ivy\n")
        XCTAssertEqual(name.value as? String, "ivy")
        XCTAssertTrue(waitForSent(app, "signIn:ivy"), Fixture.probe(app, "fixture.sent"))
        #else
        throw XCTSkip("macOS only: AppKit's AutoFill write paths (iOS AutoFill is UIKit's)")
        #endif
    }

    /// Not connected: both forms say so and keep their buttons off.
    func testConnecting() {
        let app = Fixture.launch("sign-in", extra: ["-uiOffline", "YES"])
        XCTAssertTrue(element(app, "screen.signIn").waitForExistence(timeout: 20))
        XCTAssertTrue(Fixture.words(app, "Connecting to server...").exists)
        let pass = app.secureTextFields["Password"]
        pass.tap()
        pass.typeText("12345678")
        XCTAssertFalse(button(app, "Sign In").isEnabled)
        app.terminate()
        let reg = Fixture.launch("register", extra: ["-uiOffline", "YES"])
        XCTAssertTrue(element(reg, "screen.register").waitForExistence(timeout: 20))
        XCTAssertTrue(Fixture.words(reg, "Connecting to server...").exists)
    }

    /// The largest text size: every field and button can be reached and keeps a 44 pt target.
    func testLargestTextSize() {
        for fixture in ["sign-in", "register"] {
            let app = Fixture.launch(fixture, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
                                                      "-uiPhrase", "14"])
            let screen = fixture == "sign-in" ? "screen.signIn" : "screen.register"
            XCTAssertTrue(element(app, screen).waitForExistence(timeout: 20))
            shot("\(fixture)-ax5")
            let labels = fixture == "sign-in" ? ["Sign In", "Create Account"] : ["Register", "Back to Sign In"]
            for field in [app.textFields["Username"], app.secureTextFields["Password"]] {
                reveal(app, field)
                XCTAssertTrue(field.isHittable)
            }
            for label in labels {
                let b = button(app, label)
                reveal(app, b)
                XCTAssertTrue(b.isHittable, "\(fixture): \(label)")
                #if !os(macOS)
                // iOS's 44 pt target; the Mac's are the system's push button and links
                XCTAssertGreaterThanOrEqual(b.frame.height, 44)
                #endif
            }
            app.terminate()
        }
    }

    /// Landscape: the form scrolls to every control. Only the iPad and the open Duo turn (phones are
    /// portrait-locked here); a short page's smaller plaque is AuthSplashTests.testPlaqueOnShortPages.
    func testLandscape() {
        let app = Fixture.launch("sign-in", extra: ["-uiPhrase", "14"])
        XCTAssertTrue(element(app, "screen.signIn").waitForExistence(timeout: 20))
        Fixture.setOrientation(.landscapeLeft)
        sleep(2)
        shot("signin-landscape")
        checkPlaque(app, above: app.textFields["Username"])
        let create = button(app, "Create Account")
        reveal(app, create)
        XCTAssertTrue(create.isHittable)
        create.tap()
        XCTAssertTrue(element(app, "screen.register").waitForExistence(timeout: 5))
        sleep(1)
        shot("register-landscape")
        let back = button(app, "Back to Sign In")
        reveal(app, back)
        XCTAssertTrue(back.isHittable)
    }

    /// A real launch's splash ends by itself on the sign-in, and VoiceOver can read it.
    func testSplashHandsOff() {
        let app = Fixture.launch("sign-in", extra: ["-uiSplash", "YES"])
        // the sign-in is laid out under the splash but hidden: its fields get their names
        // (and identifiers) only at the hand-off
        XCTAssertTrue(app.textFields["Username"].waitForExistence(timeout: 10), "the splash handed off")
        XCTAssertTrue(button(app, "Sign In").exists)
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element(app, "splash"))
        wait(for: [gone], timeout: 3)
        app.terminate()

        let held = Fixture.launch("sign-in", extra: ["-uiSplashFrame", "0.6"])
        let splash = element(held, "splash")
        XCTAssertTrue(splash.waitForExistence(timeout: 10))
        XCTAssertEqual(splash.shownText, "BAB Online")
        sleep(2)
        XCTAssertFalse(held.textFields["Username"].exists, "a held frame never hands off")
        XCTAssertFalse(button(held, "Sign In").exists, "nothing under the splash is named")
        XCTAssertFalse(button(held, "Create Account").exists)
    }

    /// The splash's last frame puts its logo exactly where the sign-in's logo stands (so the
    /// hand-off cross-fades one logo, not two), full motion and Reduce Motion; on the iPad in
    /// landscape too.
    func testSplashLogoIsTheSignInsLogo() {
        let pad = Fixture.isPad
        for orientation in pad ? [Fixture.Orientation.portrait, .landscapeLeft] : [.portrait] {
            Fixture.setOrientation(orientation)
            checkSplashLogo(landscape: orientation.isLandscape)
        }
    }

    private func checkSplashLogo(landscape: Bool) {
        let signIn = Fixture.launch("sign-in", extra: ["-uiPhrase", "13"])
        XCTAssertTrue(element(signIn, "screen.signIn").waitForExistence(timeout: 20))
        let logo = signIn.images["auth.logo"]
        XCTAssertTrue(logo.waitForExistence(timeout: 5))
        sleep(1)
        // in the window's points, as the splash.logo probe
        let target = logo.windowFrame
        signIn.terminate()
        for (t, extra) in [(1.32, []), (0.9, ["-uiReduceMotion", "YES"])] as [(Double, [String])] {
            let held = Fixture.launch("sign-in", extra: ["-uiPhrase", "13", "-uiSplashFrame", "\(t)"] + extra)
            XCTAssertTrue(element(held, "splash").waitForExistence(timeout: 10))
            sleep(1)
            if landscape && extra.isEmpty { shot("splash-final-landscape") }
            // the sign-in under the splash is hidden: nothing there has a name
            XCTAssertFalse(held.textFields["Username"].exists, "the sign-in is hidden under the splash")
            XCTAssertFalse(held.secureTextFields["Password"].exists)
            let parts = Fixture.probe(held, "splash.logo").split(separator: " ").compactMap { Double($0) }
            XCTAssertEqual(parts.count, 4, "splash.logo probe")
            guard parts.count == 4 else { return }
            let f = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
            for (a, b, what) in [(f.minX, target.minX, "x"), (f.minY, target.minY, "y"),
                                 (f.width, target.width, "width"), (f.height, target.height, "height")] {
                XCTAssertEqual(a, b, accuracy: 1, "splash logo \(what) at \(t) s: \(f) vs the sign-in's \(target)")
            }
            held.terminate()
        }
    }

    /// The sign-in's logo and card stand on the screen's centre, under the lamp (the open
    /// Duo keeps its status bar on one edge: centred in the safe area, they stood 41 pt off),
    /// and the splash's hand is under the logo.
    func testTheSignInAndTheSplashHandAreOnTheScreensCentre() {
        let signIn = Fixture.launch("sign-in", extra: ["-uiPhrase", "13"])
        XCTAssertTrue(element(signIn, "screen.signIn").waitForExistence(timeout: 20))
        let logo = signIn.images["auth.logo"]
        XCTAssertTrue(logo.waitForExistence(timeout: 5))
        sleep(1)
        let window = signIn.windows.firstMatch.frame
        XCTAssertEqual(logo.frame.midX, window.midX, accuracy: 1, "the logo \(logo.frame) on the window's centre \(window)")
        let signInButton = button(signIn, "Sign In")
        XCTAssertEqual(signInButton.frame.midX, window.midX, accuracy: 1, "the card on the window's centre")
        signIn.terminate()

        let held = Fixture.launch("sign-in", extra: ["-uiPhrase", "13", "-uiSplashFrame", "0.8"])
        XCTAssertTrue(element(held, "splash").waitForExistence(timeout: 10))
        sleep(1)
        let parts = Fixture.probe(held, "splash.logo").split(separator: " ").compactMap { Double($0) }
        XCTAssertEqual(parts.count, 4, "splash.logo probe")
        guard parts.count == 4 else { return }
        XCTAssertEqual(parts[0] + parts[2] / 2, held.windows.firstMatch.windowFrame.midX, accuracy: 1,
                       "the splash's logo on the window's centre")
        let hand = Fixture.probe(held, "splash.hand").split(separator: " ").compactMap { Double($0) }
        XCTAssertEqual(hand.count, 1, "splash.hand probe")
        if let x = hand.first {
            XCTAssertEqual(x, parts[0] + parts[2] / 2, accuracy: 1, "the hand under the logo")
        }
        shot("splash-centre")
    }

    /// The splash's frames (held by `-uiSplashFrame`), full motion and Reduce Motion.
    func testSplashFrames() {
        for (tag, t, extra) in [("0.00", 0.0, []), ("0.15", 0.15, []), ("0.30", 0.3, []), ("0.45", 0.45, []),
                                ("0.60", 0.6, []), ("0.80", 0.8, []), ("1.10", 1.1, []), ("1.20", 1.2, []),
                                ("final", 1.32, []),
                                ("reduced-0.15", 0.15, ["-uiReduceMotion", "YES"]), ("reduced-final", 0.9, ["-uiReduceMotion", "YES"])]
                as [(String, Double, [String])] {
            let app = Fixture.launch("sign-in", extra: ["-uiSplashFrame", "\(t)"] + extra)
            XCTAssertTrue(element(app, "splash").waitForExistence(timeout: 10), tag)
            sleep(1)
            shot("splash-\(tag)")
            app.terminate()
        }
    }
}
