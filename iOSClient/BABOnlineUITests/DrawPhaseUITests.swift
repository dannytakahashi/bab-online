import XCTest

/// The draw for deal (DrawPhaseView) in its fixture states (UIFixture.drawStates
/// plus the contract's draw-in-progress): before anyone draws, 2 of 4 drawn, all
/// drawn, the teams, all drawn with two long names, and 2 of 4 seen by a spectator. Screenshots are kept attachments named
/// `draw-<device>-<state>[-landscape]` (export with iOSClient/scripts/ios-screenshots.sh);
/// the layout itself is checked through the view's "draw.layoutCheck" probe.
final class DrawPhaseUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.table)
    }

    static let states = ["draw-start", "draw-in-progress", "draw-all", "draw-teams", "draw-long", "draw-spectator"]
    /// The largest Dynamic Type size (the view caps what it uses itself).
    static let ax5 = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    override func setUp() {
        continueAfterFailure = true
    }

    override func tearDown() {
        Fixture.setOrientation(.portrait)
    }

    private var device: String {
        (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "device")
            .replacingOccurrences(of: " ", with: "_")
    }

    /// Launches `state`, waits for it to settle (the flips end 1.4 s after the last
    /// card; the teams fade in 0.8 + 0.5 s after the event, which the fixture sends
    /// 3 s in and keeps up: UIFixture.holdsTeams).
    private func open(_ state: String, extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch(state, extra: extra)
        XCTAssertTrue(app.staticTexts["Draw for Deal"].waitForExistence(timeout: 20), "\(state) did not come up")
        if state == "draw-teams" {
            // the teams by name (no "Team 1" heading since owner 2026-11-17): fay and gus, seats 1 and 3
            let team = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "fay and gus")).firstMatch
            XCTAssertTrue(team.waitForExistence(timeout: 8), "no teams")
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "🤖 Mike and eve")).firstMatch.exists, "team 2 by name")
            XCTAssertFalse(app.staticTexts["Team 1"].exists || app.staticTexts["Team 2"].exists, "a team number heading")
            sleep(1)
        } else {
            sleep(2)
        }
        return app
    }

    private func shoot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "draw-\(device)-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    func testScreenshots() {
        for state in Self.states {
            let app = open(state)
            shoot(state)
            if Fixture.isPad {
                Fixture.setOrientation(.landscapeLeft)
                sleep(2)
                shoot("\(state)-landscape")
                Fixture.setOrientation(.portrait)
            }
            app.terminate()
        }
    }

    /// Every state at the default and at the largest Dynamic Type size: each name
    /// sits at least Theme.Space.s3 above its card and nothing leaves the screen
    /// or overlaps (DrawPhaseView's DEBUG layout check, see DrawLayoutProbe).
    func testLayoutAtEveryTextSize() {
        for extra in [[], Self.ax5] {
            for state in Self.states {
                let app = open(state, extra: extra)
                XCTAssertEqual(Fixture.probe(app, "draw.layoutCheck"), "ok", "\(state) \(extra)")
                if extra.isEmpty == false { shoot("\(state)-ax5") }
                app.terminate()
            }
        }
    }

    /// A tournament table's draw for first deal (`-uiDrawTeams YES`: snapshot draw.teams, owner
    /// 2026-11-25): the title and rule say the draw is for first deal, the teams line under the
    /// title names my team first ("You & gus vs 🤖 Mike & eve"; a spectator's in plan order) and
    /// is read as "Partners: ...", and the layout probe (with the line) is ok at the default and
    /// the largest text size; the casual words are gone.
    func testTheFirstDealDrawShowsTheTeamsBeforeTheDraw() {
        let spoken = ["draw-spectator": "Partners: fay and gus versus 🤖 Mike and eve",
                      "draw-long": "Partners: you and Christopher Johnson1 versus 🤖 Mike and JoAnn Jameson"]
        for extra in [[], Self.ax5] {
            for state in ["draw-start", "draw-in-progress", "draw-all", "draw-teams", "draw-long", "draw-spectator", "draw-deal"] {
                let app = Fixture.launch(state, extra: ["-uiDrawTeams", "YES"] + extra)
                XCTAssertTrue(app.staticTexts["Draw for First Deal"].waitForExistence(timeout: 20), "\(state) \(extra)")
                XCTAssertFalse(app.staticTexts["Draw for Deal"].exists, state)
                XCTAssertTrue(app.staticTexts["Partners are set for this round. The highest card deals first."].exists, state)
                XCTAssertFalse(app.staticTexts["The two highest cards are partners; the highest deals."].exists, state)
                let line = app.descendants(matching: .any)["draw.plannedTeams"]
                XCTAssertTrue(line.waitForExistence(timeout: 5), state)
                XCTAssertEqual(line.label, spoken[state] ?? "Partners: you and gus versus 🤖 Mike and eve", state)
                sleep(state == "draw-teams" ? 5 : 2)
                if state != "draw-deal" {
                    XCTAssertEqual(Fixture.probe(app, "draw.layoutCheck"), "ok", "\(state) \(extra)")
                }
                shoot("firstdeal-\(state)\(extra.isEmpty ? "" : "-ax5")")
                if Fixture.isPad, extra.isEmpty, state == "draw-long" {
                    Fixture.setOrientation(.landscapeLeft)
                    sleep(2)
                    XCTAssertEqual(Fixture.probe(app, "draw.layoutCheck"), "ok", "\(state) landscape")
                    shoot("firstdeal-\(state)-landscape")
                    Fixture.setOrientation(.portrait)
                }
                app.terminate()
            }
        }
    }

    /// On a regular width (the iPad) the teams line is not held to the title's 480 pt: at AX3 (the
    /// draw's cap) the long names of `draw-long` show whole, in both orientations; a phone keeps
    /// the 480 pt column and cuts them.
    func testTheTeamsLineTakesTheWideWidthOnTheIPad() {
        let ax3 = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        let app = Fixture.launch("draw-long", extra: ["-uiDrawTeams", "YES"] + ax3)
        let line = app.descendants(matching: .any)["draw.plannedTeams"]
        XCTAssertTrue(line.waitForExistence(timeout: 20))
        sleep(2)
        let shown = (line.value as? String) ?? ""
        XCTAssertFalse(shown.isEmpty, "the fixture's drawn line")
        if Fixture.isPad {
            XCTAssertGreaterThan(line.frame.width, 480.5, "the line's width \(line.frame)")
            XCTAssertFalse(shown.contains("…"), "a name cut on the iPad at AX3: \(shown)")
            XCTAssertEqual(Fixture.probe(app, "draw.layoutCheck"), "ok")
            shoot("firstdeal-draw-long-ax3")
            Fixture.setOrientation(.landscapeLeft)
            sleep(2)
            XCTAssertFalse(((line.value as? String) ?? "").contains("…"), "landscape: \(line.value ?? "")")
            XCTAssertEqual(Fixture.probe(app, "draw.layoutCheck"), "ok", "landscape")
            shoot("firstdeal-draw-long-ax3-landscape")
            Fixture.setOrientation(.portrait)
        } else if (ProcessInfo.processInfo.environment["BAB_POSE"] ?? "").hasPrefix("open") {
            // the open Duo is a regular width too: the line takes the width (DrawPhaseView.header)
            XCTAssertGreaterThan(line.frame.width, 480.5, "the line's width on the open Duo \(line.frame)")
            XCTAssertFalse(shown.contains("…"), "a name cut on the open Duo at AX3: \(shown)")
        } else {
            XCTAssertLessThanOrEqual(line.frame.width, 480.5)
        }
        app.terminate()
    }

    /// VoiceOver reads each drawn card with its player, and the deck as a button.
    func testAccessibilityLabels() {
        var app = open("draw-start")
        XCTAssertTrue(app.buttons["Draw a card"].exists, "the deck is a labeled button")
        app.terminate()
        app = open("draw-all")
        let fay = app.descendants(matching: .any)["draw.slot.0"]
        XCTAssertTrue(fay.waitForExistence(timeout: 5))
        XCTAssertEqual(fay.label, "fay, you")
        XCTAssertEqual(fay.value as? String, "Jack of Clubs")
        let gus = app.descendants(matching: .any)["draw.slot.3"]
        XCTAssertEqual(gus.label, "gus")
        XCTAssertEqual(gus.value as? String, "High Joker")
        app.terminate()
        app = open("draw-in-progress")
        let waiting = app.descendants(matching: .any)["draw.slot.3"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 5))
        XCTAssertEqual(waiting.label, "Waiting for a player to draw")
        app.terminate()
        app = open("draw-spectator")
        XCTAssertTrue(app.descendants(matching: .any)["draw.slot.0"].waitForExistence(timeout: 5), "a spectator sees the draws")
        XCTAssertFalse(app.buttons["Draw a card"].exists, "a spectator has no deck to draw from")
        XCTAssertEqual(app.descendants(matching: .any)["draw.slot.0"].label, "fay", "nobody's slot is the spectator's")
        app.terminate()
    }
}
