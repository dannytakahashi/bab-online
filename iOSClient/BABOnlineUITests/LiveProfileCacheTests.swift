import XCTest

/// Opt-in live check of instant profiles (owner 2026-12-06: profile details "should feel instant:
/// preloaded or cached, loading only when something has changed") against a local server (never
/// production) that answers getPlayerProfile late (the preload's `BAB_LIVE_PROFILE_DELAY_MS`,
/// e.g. 1500): sign in, open the Players list (iOS: the sheet; the Mac: the Players window and
/// its profile inspector), open an online peer's profile, then another's, then the first again.
/// The second open of the same player shows its statistics at once and never the spinner, though
/// the server takes 1.5 s to answer the check sent behind it.
///
/// Run with a Debug build and `TEST_RUNNER_BAB_LIVE_SERVER=http://localhost:<port>`,
/// `TEST_RUNNER_BAB_LIVE_USER` / `_PASS` (an existing account), `TEST_RUNNER_BAB_LIVE_PEERS=<a>,<b>`
/// (two accounts signed in and in the main room). `TEST_RUNNER_BAB_LIVE_BEFORE=YES` only reports
/// (a build without the cache, for the before / after recording). `TEST_RUNNER_BAB_SHOTS=<folder>`.
final class LiveProfileCacheTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = "live-cache-\(name)"
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["BAB_SHOTS"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("live-cache-\(name).png"))
        }
    }

    /// Opens `name`'s profile from the Players list and watches it for `watch` seconds: whether
    /// the spinner showed, and how long until the statistics were on screen.
    private func open(_ app: XCUIApplication, _ name: String, watch: TimeInterval) -> (spinner: Bool, statsAfter: TimeInterval?) {
        let row = any(app, "online.\(name)")
        XCTAssertTrue(row.waitForExistence(timeout: 15), "\(name) is online")
        // timed from the tap's return: XCUITest's own tap takes about a second (it waits for the
        // app to settle), which is the harness, not the profile
        Fixture.openPlayerRow(row)
        let t0 = Date()
        var spinner = false
        var statsAfter: TimeInterval?
        let games = any(app, "profile.stat.gamesPlayed"), loading = any(app, "profile.loading")
        while Date().timeIntervalSince(t0) < watch {
            if loading.exists { spinner = true }
            if statsAfter == nil, games.exists, !loading.exists { statsAfter = Date().timeIntervalSince(t0) }
            if spinner, statsAfter != nil { break }
        }
        return (spinner, statsAfter)
    }

    private func closeProfile(_ app: XCUIApplication) {
        #if os(iOS)
        let close = any(app, "profile.close")
        if close.exists { close.tap() }
        XCTAssertTrue(any(app, "playerProfile").waitForNonExistence(timeout: 5), "profile closed")
        #endif
        // the Mac's inspector stays: the next row's profile replaces it
    }

    func testASecondOpenIsInstant() throws {
        guard let server = env["BAB_LIVE_SERVER"], let user = env["BAB_LIVE_USER"], let pass = env["BAB_LIVE_PASS"],
              let peers = env["BAB_LIVE_PEERS"]?.split(separator: ",").map(String.init), peers.count == 2,
              server.hasPrefix("http://localhost:") || server.hasPrefix("http://127.0.0.1:") else {
            throw XCTSkip("opt-in: TEST_RUNNER_BAB_LIVE_SERVER (a localhost origin), _USER, _PASS, _PEERS=a,b")
        }
        let before = env["BAB_LIVE_BEFORE"] == "YES"
        let app = XCUIApplication()
        app.launchArguments = ["-serverURL", server] + Fixture.macLaunchArguments
        app.launch()

        let newGame = Fixture.newGameButton(app)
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

        // the header's (or the vertical bar's) "N online"
        let online = app.buttons.matching(Fixture.predicate("identifier == %@ OR label ENDSWITH %@", "mainRoom.online", " online")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 10), "the online count")
        online.tap()
        XCTAssertTrue(Fixture.hasPlayers(app, within: 8), "the Players list")
        sleep(3)  // the list's prefetch has been answered (the server takes 1.5 s)

        let first = open(app, peers[0], watch: 6)
        XCTAssertNotNil(first.statsAfter, "\(peers[0])'s statistics")
        shot("1-first-open")
        closeProfile(app)
        let other = open(app, peers[1], watch: 6)
        XCTAssertNotNil(other.statsAfter, "\(peers[1])'s statistics")
        closeProfile(app)

        let second = open(app, peers[0], watch: 2.5)
        shot("2-second-open")
        let report = "first open: spinner \(first.spinner), stats after \(first.statsAfter.map { String(format: "%.2f s", $0) } ?? "-"); "
            + "second open: spinner \(second.spinner), stats after \(second.statsAfter.map { String(format: "%.2f s", $0) } ?? "-")"
        let a = XCTAttachment(string: report)
        a.name = "timings"
        a.lifetime = .keepAlways
        add(a)
        print("[LiveProfileCache] \(report)")
        if !before {
            XCTAssertFalse(second.spinner, "a profile seen before never spins: \(report)")
            XCTAssertLessThan(second.statsAfter ?? 99, 1.0, "shown at once, not after the server's 1.5 s: \(report)")
        }
        app.terminate()
    }
}
