#if os(macOS)
import XCTest

/// The game window's toolbar from the draw into the game (owner 2026-12-05: "the header jumps
/// around when going from draw for deal to the game, specifically the pill with the chat, help,
/// and tutorial moves from the top left to the top right. Ideally they're in the correct
/// position at the start and don't move"). macOS puts `.primaryAction` items on the toolbar's
/// leading side until something takes the middle; at the table the score's principal item does,
/// so the chat, /help and tutorial items sat beside Exit during the draw and jumped to the
/// trailing edge at the deal. `draw-deal` shows the draw and, 6 s after launch, the bidding
/// table: Exit stays leading, and the trailing items stay at the trailing edge throughout, in
/// the same place before and after the deal. macOS only (the whole file); in the macOS UI plan,
/// in the tart guest.
final class MacGameToolbarUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTheToolbarItemsKeepTheirPlacesFromTheDrawIntoTheGame() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiFixture", "draw-deal", "-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", "1180x820"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Draw for Deal"].waitForExistence(timeout: 20), "the draw did not come up")
        let leave = any(app, "leave"), log = any(app, "log"), ask = any(app, "assist.ask"), tutorial = any(app, "tutorial.chip")
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "Exit in the toolbar")
        XCTAssertTrue(log.waitForExistence(timeout: 5), "the chat (game log) in the toolbar")
        let score = any(app, "scoreBar.teamScore")
        XCTAssertFalse(score.exists, "the deal came before the test could watch it")
        let window = Fixture.mainWindow(app).frame
        let items: [(String, XCUIElement)] = [("leave", leave), ("log", log), ("ask", ask), ("tutorial", tutorial)]
        func read() -> [String: CGRect] {
            var out: [String: CGRect] = [:]
            for (name, e) in items where e.exists { out[name] = e.frame }
            return out
        }
        let draw = read()
        keep(app, "mac-toolbar-draw")
        var samples: [(t: TimeInterval, table: Bool, frames: [String: CGRect])] = []
        let t0 = Date()
        var tableAt: Date?
        while Date().timeIntervalSince(t0) < 14 {
            let table = score.exists
            samples.append((Date().timeIntervalSince(t0), table, read()))
            if table, tableAt == nil { tableAt = Date() }
            if let s = tableAt, Date().timeIntervalSince(s) > 1.5 { break }
        }
        XCTAssertNotNil(tableAt, "the table never came")
        let game = read()
        keep(app, "mac-toolbar-game")
        let text = samples.map { s in
            String(format: "%.2fs%@ ", s.t, s.table ? " table" : "")
                + s.frames.sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value.minX))" }.joined(separator: " ")
        }.joined(separator: "; ")
        let a = XCTAttachment(string: "window \(window)\ndraw \(draw)\ngame \(game)\n\(text)")
        a.name = "toolbar-frames"
        a.lifetime = .keepAlways
        add(a)
        print("[toolbar] window \(window) draw \(draw) game \(game)\n\(text)")

        // Exit leads, the chat / help / tutorial trail: in the window's trailing half from the
        // draw on (never beside Exit), and at one place before and after the deal
        guard let leaveDraw = draw["leave"], let logDraw = draw["log"], let logGame = game["log"] else {
            return XCTFail("missing items: draw \(draw.keys.sorted()), game \(game.keys.sorted())")
        }
        XCTAssertLessThan(leaveDraw.midX, window.midX, "Exit leads")
        for (name, f) in draw where name != "leave" {
            XCTAssertGreaterThan(f.minX, window.midX, "during the draw \(name) trails (\(f), window \(window))")
        }
        for (name, f) in game where name != "leave" {
            XCTAssertGreaterThan(f.minX, window.midX, "at the table \(name) trails (\(f), window \(window))")
        }
        XCTAssertEqual(logDraw.minX, logGame.minX, accuracy: 2, "the chat stays put through the deal (\(logDraw) -> \(logGame))")
        if let d = draw["leave"], let g = game["leave"] {
            XCTAssertEqual(d.minX, g.minX, accuracy: 2, "Exit stays put through the deal")
        }
        for name in ["ask", "tutorial"] {
            if let d = draw[name], let g = game[name] {
                XCTAssertEqual(d.minX, g.minX, accuracy: 2, "\(name) stays put through the deal (\(d) -> \(g))")
            }
        }
        // no sample in between: every reading of the chat is the draw's place or the game's
        for s in samples {
            guard let f = s.frames["log"] else { continue }
            XCTAssertEqual(f.minX, logGame.minX, accuracy: 2, "at \(String(format: "%.2f", s.t)) s the chat was at \(f.minX)")
        }
        app.terminate()
    }
}
#endif
