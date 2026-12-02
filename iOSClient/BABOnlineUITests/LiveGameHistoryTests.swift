import XCTest

/// Opt-in live check of Game History against a local server (never production) on which the
/// account has finished at least one four-human game: sign in, Account -> Game History -> the
/// newest game -> a hand, the server's own replies all the way. Run with a Debug build and
/// `TEST_RUNNER_BAB_LIVE_SERVER=http://localhost:<port>`, `TEST_RUNNER_BAB_LIVE_USER`,
/// `TEST_RUNNER_BAB_LIVE_PASS` (a throwaway account; keep the password out of logs and the repo).
/// `TEST_RUNNER_BAB_LIVE_HAND=<handNo>`: that hand (default 3), `TEST_RUNNER_BAB_LIVE_BOT=YES`: its tricks
/// must show a bot's card. `TEST_RUNNER_BAB_SHOTS=<folder>` (+ `TEST_RUNNER_BAB_DEVICE`) saves
/// PNGs, `TEST_RUNNER_BAB_POSE` as GameHistoryUITests, `TEST_RUNNER_BAB_LIVE_AX5=YES` the largest text size.
final class LiveGameHistoryTests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
    }

    override func setUp() { continueAfterFailure = false }

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ name: String) {
        let pose = env["BAB_POSE"] ?? ""
        let screen = pose.isEmpty || pose == "closed" ? XCUIScreen.main : (XCUIScreen.screens.last ?? XCUIScreen.main)
        let s = screen.screenshot()
        let a = XCTAttachment(screenshot: s)
        a.name = "live-\(name)"
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["BAB_SHOTS"] {
            try? s.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/live-\(env["BAB_DEVICE"] ?? "device")-\(name).png"))
        }
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func reveal(_ app: XCUIApplication, _ e: XCUIElement) {
        for _ in 0..<20 where !(e.exists && e.isHittable) { app.windows.firstMatch.swipeUp(velocity: .slow) }
    }

    func testGameHistoryWire() throws {
        guard let server = env["BAB_LIVE_SERVER"], let user = env["BAB_LIVE_USER"], let pass = env["BAB_LIVE_PASS"],
              server.hasPrefix("http://localhost:") || server.hasPrefix("http://127.0.0.1:") else {
            throw XCTSkip("opt-in: TEST_RUNNER_BAB_LIVE_SERVER (a localhost origin), _USER, _PASS")
        }
        let handNo = env["BAB_LIVE_HAND"] ?? "3"
        let app = XCUIApplication()
        app.launchArguments = ["-serverURL", server] + Fixture.macLaunchArguments
        if env["BAB_LIVE_AX5"] == "YES" { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()

        let newGame = app.buttons["New Game"]
        let name = app.textFields["Username"]
        for _ in 0..<30 where !newGame.exists && !name.exists { sleep(1) }
        if !newGame.exists {
            name.tap(); name.typeText(user)
            app.secureTextFields["Password"].tap(); app.secureTextFields["Password"].typeText(pass)
            for _ in 0..<3 where !newGame.exists {
                app.buttons.matching(NSPredicate(format: "label == %@", "Sign In")).firstMatch.tap()
                _ = newGame.waitForExistence(timeout: 8)
            }
        }
        XCTAssertTrue(newGame.waitForExistence(timeout: 20), "signed in")

        app.buttons.matching(NSPredicate(format: "label == %@", "Account settings")).firstMatch.tap()
        let row = any(app, "account.gameHistory")
        XCTAssertTrue(app.navigationBars["Account"].waitForExistence(timeout: 8))
        reveal(app, row)
        row.tap()
        let game = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'history.game.'")).firstMatch
        XCTAssertTrue(game.waitForExistence(timeout: 12), "getGameHistory answered")
        XCTAssertNotNil(game.label.range(of: #"(Won|Lost|Tied) .* to .*, with .* against .* and .*"#, options: .regularExpression), game.label)
        shot("1-list")
        game.tap()
        XCTAssertTrue(any(app, "scorecard").waitForExistence(timeout: 12), "getGameDetail answered")
        shot("2-game")
        for n in 1...13 { XCTAssertTrue(any(app, "scorecard.row.\(n)").exists, "hand \(n)") }
        let hand = any(app, "scorecard.row.\(handNo)")
        reveal(app, hand)
        hand.tap()
        XCTAssertTrue(any(app, "history.hand.header").waitForExistence(timeout: 5))
        shot("3-hand")
        let trick = any(app, "history.trick.1")
        XCTAssertTrue(trick.waitForExistence(timeout: 3))
        XCTAssertTrue(trick.label.hasPrefix("Trick 1. "), trick.label)
        if env["BAB_LIVE_BOT"] == "YES" { XCTAssertTrue(trick.label.contains("(a bot played it)"), trick.label) }
        reveal(app, any(app, "history.trick.5"))
        shot("4-tricks")
        any(app, "history.next").tap()
        XCTAssertTrue(app.navigationBars["Hand \((Int(handNo) ?? 3) + 1) of 13"].waitForExistence(timeout: 5))
        app.terminate()
    }
}
