import XCTest

/// Rotate partners (owner 2026-11-28): the game lobby's host switch (`game-lobby-family`, me the
/// host unless `-uiHost <name>`; `-uiRotate YES` on), answered as the server does in fixture mode
/// ("fixture.sent" `setRotatePartners:<on>`); a member sees no switch, only "Partners rotate each
/// game." while it is on (owner 2026-12-06); and the draw's words when
/// the lobby rotated the partners (`-uiDrawTeams YES -uiDrawRotate YES`). The rules are
/// RotatePartnersTests.
final class RotatePartnersUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func reveal(_ app: XCUIApplication, _ e: XCUIElement) {
        for _ in 0..<8 where !(e.exists && e.isHittable) { Fixture.scroll(app, velocity: .slow, toward: e, swiping: app) }
    }

    private func launchLobby(_ extra: [String]) -> XCUIApplication {
        let app = Fixture.launch("game-lobby-family", extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby-family").waitForExistence(timeout: 20), "the lobby never came up")
        return app
    }

    /// The switch is a SwiftUI Toggle: its value is "0" / "1".
    private func isOn(_ e: XCUIElement) -> Bool { e.valueText == "1" }

    func testTheHostTurnsRotatePartnersOnAndOff() {
        let app = launchLobby([])
        let toggle = any(app, "lobby.rotatePartners")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "no Rotate partners switch")
        reveal(app, toggle)
        XCTAssertTrue(toggle.isEnabled, "the host's switch")
        XCTAssertFalse(isOn(toggle), "off by default")
        // the label alone (owner 2026-12-02): no line under the switch
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'least recently'")).firstMatch.exists)
        keep("rotate-lobby-host-off")
        // a tap on the switch itself (its trailing edge)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let sent = Fixture.probe(app, "fixture.sent")
        XCTAssertTrue(sent.contains("setRotatePartners:true"), sent)
        // the server's list (0.3 s later) shows it on and lets the switch work again
        let on = NSPredicate { _, _ in self.isOn(toggle) && toggle.isEnabled }
        expectation(for: on, evaluatedWith: nil)
        waitForExpectations(timeout: 5)
        keep("rotate-lobby-host-on")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let off = NSPredicate { _, _ in !self.isOn(toggle) && toggle.isEnabled }
        expectation(for: off, evaluatedWith: nil)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains("setRotatePartners:false"))
        XCTAssertFalse(app.staticTexts.matching(Fixture.predicate("label MATCHES %@", ".*(Team [12]|Your Team|Opponents).*")).firstMatch.exists)
        app.terminate()
    }

    /// A member has no switch (owner 2026-12-06: a read-only one did nothing and confused a
    /// player), only the line while the host has it on.
    func testAMemberSeesOnlyTheNoteWhileItIsOn() {
        let app = launchLobby(["-uiHost", "kim", "-uiRotate", "YES"])
        let note = any(app, "lobby.rotateNote")
        XCTAssertTrue(note.waitForExistence(timeout: 5), "the member's note")
        reveal(app, note)
        XCTAssertEqual(note.shownText, "Partners rotate each game.", "the words (a Mac StaticText's are its value)")
        XCTAssertFalse(any(app, "lobby.rotatePartners").exists, "no switch for a member")
        XCTAssertFalse(app.switches.firstMatch.exists, "no switch at all in a member's lobby")
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("setRotatePartners"))
        keep("rotate-lobby-member")
        app.terminate()
    }

    func testAMemberSeesNothingWhileItIsOff() {
        let app = launchLobby(["-uiHost", "kim"])
        XCTAssertTrue(any(app, "lobby.players").waitForExistence(timeout: 5))
        Fixture.scroll(app, velocity: .slow, toward: any(app, "lobby.rotate"), swiping: app)
        XCTAssertFalse(any(app, "lobby.rotate").exists, "no section while it is off")
        XCTAssertFalse(any(app, "lobby.rotateNote").exists)
        XCTAssertFalse(any(app, "lobby.rotatePartners").exists)
        app.terminate()
    }

    func testTheRotatedDrawSaysPartnersRotate() {
        for extra in [[], DrawPhaseUITests.ax5] {
            for state in ["draw-start", "draw-in-progress", "draw-long"] {
                let app = Fixture.launch(state, extra: ["-uiDrawTeams", "YES", "-uiDrawRotate", "YES"] + extra)
                XCTAssertTrue(app.staticTexts["Draw for First Deal"].waitForExistence(timeout: 20), "\(state) \(extra)")
                XCTAssertTrue(app.staticTexts["Partners rotate each game. The highest card deals first."].exists, state)
                XCTAssertFalse(app.staticTexts["Partners are set for this round. The highest card deals first."].exists, state)
                let line = app.descendants(matching: .any)["draw.plannedTeams"]
                XCTAssertTrue(line.waitForExistence(timeout: 5), state)
                XCTAssertTrue(line.shownText.hasPrefix("Partners: you and "), line.shownText)
                sleep(2)
                XCTAssertEqual(Fixture.probe(app, "draw.layoutCheck"), "ok", "\(state) \(extra)")
                keep("rotate-draw-\(state)\(extra.isEmpty ? "" : "-ax5")")
                app.terminate()
            }
        }
    }
}
