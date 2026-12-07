import XCTest

/// A tap on the table puts the game log's chat keyboard away and does nothing else (owner
/// 2026-12-06, the open Duo: after typing in the docked log's chat "the keyboard can't be
/// dismissed without closing the side panel"; `FeltKeyboardDismiss`). The log stays open, the
/// first tap opens no profile, lifts no card and sends nothing; the next tap acts as before.
///
/// Docked where the pose docks the log (the open Duo in landscape, book pose), else the drawer
/// (phones, the iPad, the closed Duo). iOS only.
final class FeltKeyboardDismissUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        #if os(macOS)
        throw XCTSkip("iOS: a click on the Mac's felt already ends editing (AppKit's first responder)")
        #endif
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// The software keyboard is on screen (a simulator using the Mac's keyboard keeps the element,
    /// parked below the screen).
    private func keyboardUp(_ app: XCUIApplication) -> Bool {
        let k = app.keyboards.firstMatch
        return k.exists && k.frame.height > 0 && k.frame.minY < app.frame.maxY - 1
    }

    private func hasFocus(_ e: XCUIElement) -> Bool { (e.value(forKey: "hasKeyboardFocus") as? Bool) ?? false }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    /// My hand's legal card in trick-mid-lead3 (clubs led, I hold clubs): the lowest club on screen.
    private func myClub(_ app: XCUIApplication, logMinX: CGFloat) -> XCUIElement? {
        let clubs = app.descendants(matching: .any).matching(Fixture.predicate("label ENDSWITH %@", "of Clubs")).allElementsBoundByIndex
        return clubs.filter { $0.frame.width > 0 && $0.frame.minX < logMinX }.max { $0.frame.midY < $1.frame.midY }
    }

    func testATapOnTheFeltPutsTheChatKeyboardAwayAndDoesNothingElse() throws {
        let app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20))
        let pose = Fixture.probe(app, "ui.pose")
        if let expected = ProcessInfo.processInfo.environment["BAB_POSE"] {
            XCTAssertEqual(Fixture.poseName(pose), expected, "the run asked for \(expected): \(pose)")
        }
        try feltTapDismisses(app, pose: pose, tag: "")
    }

    /// The docked log away from a real Duo: a synthetic book fold (`-uiFold book`, FoldReader) in
    /// landscape docks the log on the right page wherever both pages are wide enough (the iPad;
    /// iPhones are portrait-only and skip), the code path of the open Duo's book pose.
    func testTheDockedLogInASimulatedBookPose() throws {
        defer { Fixture.setOrientation(.portrait) }
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiFold", "book"])
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20))
        Fixture.setOrientation(.landscapeLeft)
        _ = waitUntil(5) { app.frame.width > app.frame.height }
        _ = Fixture.settledState(app)
        guard element(app, "gameLog.docked").waitForExistence(timeout: 5) else {
            attach(app, "book-not-docked")
            app.terminate()
            throw XCTSkip("no docked log here (pages too narrow for the book dock): \(Fixture.probe(app, "ui.pose"))")
        }
        try feltTapDismisses(app, pose: Fixture.probe(app, "ui.pose"), tag: "book-")
    }

    private func feltTapDismisses(_ app: XCUIApplication, pose: String, tag: String) throws {
        let field = app.textFields["Chat..."]
        let docked = element(app, "gameLog.docked")
        let isDocked = docked.waitForExistence(timeout: 3)
        if !isDocked {
            app.buttons["log"].tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the log's chat field")
        let state = Fixture.settledState(app)
        XCTAssertTrue(state.hasPrefix("lifted=- hand=12 "), state)
        let sent = Fixture.probe(app, "fixture.sent")

        // focus the chat and type
        field.tap()
        XCTAssertTrue(waitUntil(5) { hasFocus(field) }, "the chat field has the keyboard")
        field.typeText("gl")
        XCTAssertEqual(field.value as? String, "gl")
        let keyboard = app.keyboards.firstMatch
        let softKeyboard = waitUntil(2) { keyboardUp(app) }
        attach(app, tag + "felt-dismiss-1-typing")

        // where the table shows: left of the log, above the keyboard
        let logMinX = isDocked ? docked.frame.minX : field.frame.minX - 20
        let keyboardTop = softKeyboard ? keyboard.frame.minY : app.frame.maxY
        let kim = app.descendants(matching: .any).matching(Fixture.predicate("label == %@", "kim")).firstMatch
        XCTAssertTrue(kim.waitForExistence(timeout: 5), "kim's seat")
        let zoom = Fixture.tableZoom(app) ?? 1
        // kim's avatar (36 scene units above the name): a tap there opens kim's profile
        let avatar = CGPoint(x: kim.frame.midX, y: kim.frame.midY - 30 * zoom)
        let target: CGPoint
        let tapsAvatar = avatar.x < logMinX - 10 && avatar.y < keyboardTop - 10 && avatar.y > 0
        if tapsAvatar {
            target = avatar
        } else {
            // a drawer over kim: bare felt beside it
            let ins = Fixture.insets(pose) ?? (0, 0, 0, 0)
            target = CGPoint(x: (ins.left + logMinX) / 2, y: min(app.frame.height * 0.35, keyboardTop - 20))
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: target.x, dy: target.y)).tap()

        XCTAssertTrue(waitUntil(5) { !hasFocus(field) }, "the felt tap ended editing")
        if softKeyboard {
            XCTAssertTrue(waitUntil(5) { !keyboardUp(app) }, "the keyboard went away")
        }
        XCTAssertTrue(field.exists && field.isHittable, "the log stays open")
        XCTAssertEqual(field.value as? String, "gl", "the draft stays")
        if isDocked { XCTAssertTrue(docked.exists, "the docked log stays") }
        XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 1.5), "no profile from that tap")
        XCTAssertEqual(Fixture.settledState(app), state, "nothing lifted or played")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), sent, "nothing sent")
        attach(app, tag + "felt-dismiss-2-dismissed")

        // the keyboard is down: taps act as before. The avatar opens the profile...
        if tapsAvatar {
            origin.withOffset(CGVector(dx: target.x, dy: target.y)).tap()
            XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "the next tap on kim opens the profile")
            element(app, "profile.close").tap()
            XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 2))
        }
        // ...and a card lifts (its low strip: under the drawer's bottom edge)
        // (a drawer ends above my hand: only the docked log sits beside it)
        guard let club = myClub(app, logMinX: isDocked ? logMinX : .greatestFiniteMagnitude) else { return XCTFail("no club in my hand") }
        club.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.85)).tap()
        XCTAssertTrue(waitUntil(5) { !Fixture.probe(app, "table.state").contains("lifted=-") },
                      "the next tap on a card lifts it: \(Fixture.probe(app, "table.state"))")
        XCTAssertFalse(hasFocus(field))
        attach(app, tag + "felt-dismiss-3-lifted")
        app.terminate()
    }

    /// Dragging the log's messages takes the keyboard down too (`scrollDismissesKeyboard`), and
    /// Return still sends the line.
    func testReturnSendsAndADragOnTheMessagesDismisses() throws {
        let app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20))
        let field = app.textFields["Chat..."]
        let docked = element(app, "gameLog.docked")
        if !docked.waitForExistence(timeout: 3) { app.buttons["log"].tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(waitUntil(5) { hasFocus(field) })
        field.typeText("hello table\n")
        XCTAssertTrue(waitUntil(5) { Fixture.probe(app, "fixture.sent").contains("hello table") },
                      "Return sends: \(Fixture.probe(app, "fixture.sent"))")
        field.tap()
        XCTAssertTrue(waitUntil(5) { hasFocus(field) })
        let keyboard = app.keyboards.firstMatch
        guard waitUntil(2, { keyboardUp(app) }) else {
            throw XCTSkip("no software keyboard (a hardware keyboard is connected): the drag has nothing to dismiss")
        }
        let list = app.scrollViews.containing(.staticText, identifier: nil).allElementsBoundByIndex
            .filter { $0.frame.minX >= field.frame.minX - 30 && $0.frame.maxY <= field.frame.minY + 1 }
            .max { $0.frame.height < $1.frame.height }
        guard let list else { return XCTFail("the log's messages") }
        attach(app, "drag-1-before")
        // from the messages' top down past the keyboard's top edge (the interactive dismissal follows the finger)
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: list.frame.midX, dy: keyboard.frame.minY + 120))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(waitUntil(5) { !keyboardUp(app) },
                      "a drag down the messages took the keyboard away (list \(list.frame), keyboard \(keyboard.frame))")
        XCTAssertTrue(field.exists)
        app.terminate()
    }
}
