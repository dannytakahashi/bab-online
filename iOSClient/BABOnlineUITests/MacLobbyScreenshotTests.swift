import XCTest

/// The Mac lobbies' screenshots (2026-12-04, the native lobby pass; owner: "I think this page could
/// also be given some native macOS design thought?"): each game lobby and tournament lobby fixture
/// at the plan's default window (1180 x 820) and the smallest one (`MacWindow.minSize`, 960 x 640),
/// the main window's own screenshot kept as an attachment named `<state>-<WxH>` (export with
/// `xcrun xcresulttool export attachments`). Looks only; the checks are the lobby classes'.
/// macOS only (iOS has its own FixtureScreenshotTests).
final class MacLobbyScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        try XCTSkipUnless(Fixture.isMac, "the Mac window's lobby screenshots")
    }

    override func setUp() {
        continueAfterFailure = true
    }

    /// (state name, fixture, extra launch arguments).
    private static let states: [(String, String, [String])] = [
        ("game-lobby-host-alone", "game-lobby-family", ["-uiMembers", "1", "-uiVoice", "YES"]),
        ("game-lobby", "game-lobby", []),
        ("game-lobby-bots", "game-lobby-bots", []),
        ("game-lobby-family-host", "game-lobby-family", ["-uiVoice", "YES"]),
        ("game-lobby-family-member", "game-lobby-family", ["-uiHost", "kim"]),
        ("game-lobby-family-full", "game-lobby-family-full", []),
        ("game-lobby-reconnecting", "game-lobby-reconnecting", []),
        ("game-lobby-rejoin-wait", "game-lobby-bots", ["-uiLobbyRejoin", "YES"]),
        ("tournament-lobby", "tournament-lobby", []),
        ("tournament-rounds-host", "tournament-rounds", []),
        ("tournament-between", "tournament-between", []),
        ("tournament-deadline", "tournament-deadline", []),
    ]

    private static let sizes = ["1180x820", "960x640"]

    private func shoot(_ app: XCUIApplication, _ name: String) {
        let shot = Fixture.mainWindow(app).screenshot()
        let a = XCTAttachment(screenshot: shot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// The window's frame at `size` ("WxH", at least the smallest frame): a restored window keeps
    /// its own size, so it is dragged.
    private func fit(_ app: XCUIApplication, _ size: String) {
        let wh = size.split(separator: "x").compactMap { Double($0) }
        guard wh.count == 2 else { return }
        let want = CGSize(width: wh[0], height: wh[1])
        let got = Fixture.resizeMainWindow(app, to: want)
        // the frame; the content's floor (640) puts the smallest frame at 692 with the toolbar
        XCTAssertEqual(got.width, want.width, accuracy: 5, "the window at \(size): \(got)")
        XCTAssertTrue(got.height >= want.height - 5 && got.height <= max(want.height, 692) + 5, "the window at \(size): \(got)")
    }

    private func launch(_ fixture: String, _ extra: [String], size: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiFixture", fixture] + extra + ["-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", size]
        app.launch()
        return app
    }

    func testLobbyScreens() {
        for size in Self.sizes {
            for (name, fixture, extra) in Self.states {
                let app = launch(fixture, extra, size: size)
                let ready = Fixture.readyElement(app, fixture)
                if !ready.waitForExistence(timeout: 20) {
                    XCTFail("\(name) at \(size) never came up")
                    app.terminate()
                    continue
                }
                fit(app, size)
                sleep(2)
                shoot(app, "\(name)-\(size)")
                app.terminate()
            }
        }
    }

    /// Play again: Return to Lobby from the results (a held place, someone still on the results,
    /// an expected older-app player and the host's Don't wait).
    func testPlayAgainLobby() {
        for size in Self.sizes {
            let app = launch("game-end", ["-uiLobbyReturn", "YES", "-uiOnResults", "YES"], size: size)
            let back = app.buttons["Return to Lobby"]
            guard back.waitForExistence(timeout: 20) else {
                XCTFail("no Return to Lobby at \(size)")
                app.terminate()
                continue
            }
            fit(app, size)
            back.click()
            XCTAssertTrue(app.descendants(matching: .any)["screen.gameLobby"].waitForExistence(timeout: 5))
            sleep(2)
            shoot(app, "game-lobby-play-again-\(size)")
            app.terminate()
        }
    }
}
