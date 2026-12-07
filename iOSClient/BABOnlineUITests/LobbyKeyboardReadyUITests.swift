import XCTest

/// Ready with the chat keyboard up on the iPad (a player's report 2026-12-06: "Ready didn't work"
/// on an iPad). At regular width the lobbies split into a players column and a chat column; the
/// players column used to ignore the keyboard (only the chat column made room for it), so with the
/// chat field focused the keyboard covered Ready, and a tap on it landed on the keyboard. Now both
/// columns end at the keyboard's top (the keyboard safe area), so Ready, and the tournament lobby's
/// slot button, ride above it as the iPhone's whole lobby does.
///
/// Each case focuses the chat field, waits for the software keyboard, and checks that the button is
/// inside the window, hittable and above the keyboard's frame, then taps it and reads what went
/// out ("fixture.sent"). Portrait and landscape, at the default size and AX5. Regular width only
/// (the iPad; the open Duo splits too): a phone's lobby is one column that already moves up for
/// the keyboard (there a long lobby can put Ready below the fold, to be scrolled to).
final class LobbyKeyboardReadyUITests: XCTestCase {
    override func setUpWithError() throws {
        // the Mac: no rotation and no software keyboard (its chat is the window's inspector)
        try MacUIGuard.require(.device)
        continueAfterFailure = false
        #if os(iOS)
        try XCTSkipUnless(Fixture.isPad, "the split lobby (regular width): the iPad")
        #endif
    }

    #if os(iOS)
    override func tearDown() {
        Fixture.setOrientation(.portrait)
        super.tearDown()
    }

    private static let ax5 = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    private struct Case {
        let fixture: String
        let field: String
        let button: String
        let sent: String
    }

    /// The game lobby: `game-lobby-family` (7 members, me not ready): Ready sends playerReady.
    private static let gameLobby = Case(fixture: "game-lobby-family", field: "lobbyChatField",
                                         button: "Ready", sent: "playerReady")
    /// The tournament lobby: `tournament-lobby` (6 members, me not ready): the slot's Ready
    /// (`tournament.ready`).
    private static let tournamentLobby = Case(fixture: "tournament-lobby", field: "tournamentChatField",
                                              button: "tournament.ready", sent: "tournamentReady")

    func testReadyIsAboveTheChatKeyboardInTheGameLobby() throws {
        try runAll(Self.gameLobby)
    }

    func testTheSlotButtonIsAboveTheChatKeyboardInTheTournamentLobby() throws {
        try runAll(Self.tournamentLobby)
    }

    private func runAll(_ c: Case) throws {
        for orientation in [Fixture.Orientation.portrait, .landscapeLeft] {
            for (tag, size) in [("default", [String]()), ("ax5", Self.ax5)] {
                try check(c, orientation, size, "\(c.fixture) \(orientation.isLandscape ? "landscape" : "portrait") \(tag)")
            }
        }
    }

    private func check(_ c: Case, _ orientation: Fixture.Orientation, _ size: [String], _ tag: String) throws {
        Fixture.setOrientation(orientation)
        let app = Fixture.launch(c.fixture, extra: size)
        XCTAssertTrue(Fixture.readyElement(app, c.fixture).waitForExistence(timeout: 20), "\(tag): the lobby never came up")
        let window = app.windows.firstMatch.frame
        let field = app.textFields[c.field]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "\(tag): no \(c.field)")
        field.tap()
        field.typeText("gl")

        // the software keyboard (a hardware keyboard parks it below the window: not this case)
        let kb = app.keyboards.firstMatch
        func keyboardUp() -> Bool { kb.exists && !kb.frame.isEmpty && kb.frame.minY < window.maxY - 1 }
        let shown = Date().addingTimeInterval(15)  // the first keyboard after a cold boot is slow
        while !keyboardUp() && Date() < shown { Thread.sleep(forTimeInterval: 0.2) }
        guard keyboardUp() else {
            app.terminate()
            throw XCTSkip("\(tag): no software keyboard on screen (a hardware keyboard is connected to the simulator)")
        }
        // the layout follows the keyboard's animation: wait until it has settled
        // the game lobby's Ready by its label (it has no identifier; the live tests find it so)
        let button = app.buttons[c.button].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(tag): no \(c.button)")
        var last = CGRect.null
        let settle = Date().addingTimeInterval(4)
        repeat {
            Thread.sleep(forTimeInterval: 0.4)
            let now = button.frame
            if now == last { break }
            last = now
        } while Date() < settle
        let b = button.frame, k = kb.frame
        shot("\(tag) keyboard up")

        XCTAssertTrue(window.insetBy(dx: -0.5, dy: -0.5).contains(b), "\(tag): \(c.button) \(b) leaves the window \(window)")
        XCTAssertLessThanOrEqual(b.maxY, k.minY + 0.5, "\(tag): the keyboard \(k) covers \(c.button) \(b)")
        XCTAssertTrue(button.isHittable, "\(tag): \(c.button) \(b) is not hittable")
        // the chat field it was typed into is still above the keyboard too
        let f = app.textFields[c.field].frame
        XCTAssertLessThanOrEqual(f.maxY, k.minY + 0.5, "\(tag): the keyboard \(k) covers the chat field \(f)")

        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains(c.sent), "\(tag): \(c.sent) went out before the tap")
        button.tap()
        let sentBy = Date().addingTimeInterval(3)
        while !Fixture.probe(app, "fixture.sent").contains(c.sent) && Date() < sentBy { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains(c.sent),
                      "\(tag): a tap on \(c.button) sent no \(c.sent): \(Fixture.probe(app, "fixture.sent"))")
        app.terminate()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
    #endif
}

/// A refused Ready shows the truth again (ReadyRefusal): the button flips to Unready at the tap,
/// before the server answers; `-uiReadyRefused "Not in a lobby"` refuses it as the server does
/// (`serverError` with handler playerReady, no list), and the button reads Ready again, with the
/// toast. Before the fix it kept saying Unready for a player the server never marked ready. Every
/// iOS device (the button may need a scroll on a phone); not the Mac (its own lobby form).
final class LobbyReadyRefusedUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
        #if os(macOS)
        throw XCTSkip("macOS: the Mac's lobby form (MacGameLobbyUITests) is not checked with this fixture yet")
        #endif
    }

    func testARefusedReadyReadsReadyAgain() {
        let app = Fixture.launch("game-lobby-family", extra: ["-uiReadyRefused", "Not in a lobby"])
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby-family").waitForExistence(timeout: 20), "the lobby never came up")
        let ready = app.buttons["Ready"].firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 5), "me not ready: Ready")
        for _ in 0..<8 where !ready.isHittable { Fixture.scroll(app, velocity: .slow, toward: ready) }
        ready.tap()

        let sentBy = Date().addingTimeInterval(3)
        while !Fixture.probe(app, "fixture.sent").contains("playerReady") && Date() < sentBy { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains("playerReady"), Fixture.probe(app, "fixture.sent"))
        // the refusal's toast, and the button back to Ready (it said Unready from the tap)
        XCTAssertTrue(app.descendants(matching: .any)["serverErrorToast"].waitForExistence(timeout: 3), "the refusal's toast")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["Ready"].exists, "after the refusal the button reads Ready")
        XCTAssertFalse(app.buttons["Unready"].exists, "never Unready for a player the server did not mark ready")
        app.terminate()
    }
}
