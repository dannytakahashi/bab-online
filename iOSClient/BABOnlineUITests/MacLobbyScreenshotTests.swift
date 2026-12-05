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
        ("game-lobby-gyb", "gyb-lobby", []),
        ("game-lobby-voice-tip", "game-lobby", ["-uiVoice", "YES", "-uiVoiceTip", "YES", "-uiVoiceTipFresh", "YES"]),
        ("tournament-lobby", "tournament-lobby", []),
        ("tournament-lobby-voice", "tournament-lobby", ["-uiVoice", "YES", "-uiVoiceFull", "20"]),
        ("tournament-rounds-host", "tournament-rounds", []),
        ("tournament-host-canbegin", "tournament-rounds", ["-uiAllReady", "YES"]),
        ("tournament-between", "tournament-between", []),
        ("tournament-between-host", "tournament-between", ["-uiHost", "ivy", "-uiAllReady", "YES"]),
        ("tournament-deadline", "tournament-deadline", []),
        ("tournament-round", "tournament-round", ["-uiHost", "ivy"]),
        ("tournament-spectator", "tournament-pairings", ["-uiSpectator", "YES"]),
        ("tournament-cut", "tournament-cut", ["-uiCut", "6 drawing"]),
        ("tournament-results", "tournament-results", ["-uiPlainResults", "YES"]),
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

    /// One lobby and one size per test: the plan's 5-minute allowance per test cut a run of every
    /// state at both sizes short (the 2026-12-04 run lost the small window's tournament states).
    func testGameLobbiesAtTheDefaultWindow() { lobbyScreens(game: true, size: Self.sizes[0]) }
    func testGameLobbiesAtTheSmallestWindow() { lobbyScreens(game: true, size: Self.sizes[1]) }
    func testTournamentLobbiesAtTheDefaultWindow() { lobbyScreens(game: false, size: Self.sizes[0]) }
    func testTournamentLobbiesAtTheSmallestWindow() { lobbyScreens(game: false, size: Self.sizes[1]) }

    private func lobbyScreens(game: Bool, size: String) {
        executionTimeAllowance = 600
        for (name, fixture, extra) in Self.states where name.hasPrefix("game-") == game {
            let app = launch(fixture, extra, size: size)
            // Get Your Bid's lobby has no entry in the fixtures' ready table (its tests wait on the screen)
            let ready = fixture == "gyb-lobby" ? app.descendants(matching: .any)["screen.gameLobby"]
                : Fixture.readyElement(app, fixture)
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

    /// The tournament slot's button is never cut short: Begin Tournament has one width at the
    /// default window and the smallest one, where the scoreboard narrows the players' column (before
    /// the fix it read "Begin Tournam…" at 960 x 640, 111 pt against 135 pt).
    func testTheSlotButtonKeepsItsWidthInTheSmallestWindow() {
        var widths: [CGFloat] = []
        for size in Self.sizes {
            let app = launch("tournament-rounds", ["-uiAllReady", "YES"], size: size)
            defer { app.terminate() }
            guard Fixture.readyElement(app, "tournament-rounds").waitForExistence(timeout: 20) else {
                XCTFail("tournament-rounds at \(size) never came up"); return
            }
            fit(app, size)
            let begin = app.buttons["tournament.begin"]
            XCTAssertTrue(begin.waitForExistence(timeout: 5), "Begin at \(size)")
            sleep(1)
            let list = app.descendants(matching: .any)["tournament.players"].firstMatch
            XCTAssertLessThanOrEqual(begin.frame.maxX, list.frame.maxX + 1, "Begin inside the column at \(size)")
            widths.append(begin.frame.width)
        }
        XCTAssertEqual(widths.count, 2)
        if widths.count == 2 {
            XCTAssertEqual(widths[0], widths[1], accuracy: 1, "Begin's width at 1180 x 820 and 960 x 640: \(widths)")
        }
    }

    /// Every row's ready mark sits in one column: my own (the button for my flag,
    /// `tournament.myReady`) and the others' status marks (the native lobby's first run had mine
    /// about 10 pt left of theirs: a borderless button's inset around a wider frame).
    func testMyReadyMarkLinesUpWithTheOthers() {
        let app = launch("tournament-rounds", [], size: Self.sizes[0])
        defer { app.terminate() }
        guard Fixture.readyElement(app, "tournament-rounds").waitForExistence(timeout: 20) else {
            XCTFail("tournament-rounds never came up"); return
        }
        let list = app.descendants(matching: .any)["tournament.players"].firstMatch
        let mine = app.descendants(matching: .any)["tournament.myReady"].firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 5), "my own mark is a button")
        let others = list.images.matching(NSPredicate(format: "label IN %@", ["Ready", "Not ready"])).allElementsBoundByIndex
            .filter { $0.frame.midY < mine.frame.minY || $0.frame.midY > mine.frame.maxY }
        XCTAssertFalse(others.isEmpty, "the other members' marks")
        for other in others {
            XCTAssertEqual(other.frame.midX, mine.frame.midX, accuracy: 1,
                           "a mark at \(other.frame) beside mine at \(mine.frame)")
        }
    }

    /// States that take a click: the host ready (Ready clicked), and Rotate partners waiting for
    /// the server's answer (`-uiRotateHold YES`: the fixture never answers).
    func testClickedStates() {
        for size in Self.sizes {
            var app = launch("game-lobby-family", ["-uiMembers", "1", "-uiVoice", "YES"], size: size)
            if Fixture.readyElement(app, "game-lobby-family").waitForExistence(timeout: 20) {
                fit(app, size)
                let ready = app.buttons["lobby.ready"]
                XCTAssertTrue(ready.waitForExistence(timeout: 5))
                ready.click()
                XCTAssertTrue(app.buttons["Unready"].waitForExistence(timeout: 5), "the fixture echoes playerReady")
                sleep(1)
                shoot(app, "game-lobby-host-ready-\(size)")
            } else { XCTFail("host-ready at \(size)") }
            app.terminate()

            app = launch("game-lobby-family", ["-uiRotateHold", "YES"], size: size)
            if Fixture.readyElement(app, "game-lobby-family").waitForExistence(timeout: 20) {
                fit(app, size)
                let toggle = app.descendants(matching: .any)["lobby.rotatePartners"].firstMatch
                XCTAssertTrue(toggle.waitForExistence(timeout: 5))
                toggle.click()
                XCTAssertTrue(app.descendants(matching: .any)["lobby.rotateWaiting"].waitForExistence(timeout: 3), "the switch waits")
                shoot(app, "game-lobby-rotate-pending-\(size)")
            } else { XCTFail("rotate-pending at \(size)") }
            app.terminate()
        }
    }

    /// Play again as a member (kim hosts): "Expected" without Don't wait, the play-again line.
    func testPlayAgainAsAMember() {
        for size in Self.sizes {
            let app = launch("game-end", ["-uiLobbyReturn", "YES", "-uiHost", "kim"], size: size)
            let back = app.buttons["Return to Lobby"]
            guard back.waitForExistence(timeout: 20) else {
                XCTFail("no Return to Lobby at \(size)")
                app.terminate()
                continue
            }
            fit(app, size)
            back.click()
            XCTAssertTrue(app.descendants(matching: .any)["lobby.expected"].waitForExistence(timeout: 5))
            sleep(2)
            shoot(app, "game-lobby-member-expected-\(size)")
            app.terminate()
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
