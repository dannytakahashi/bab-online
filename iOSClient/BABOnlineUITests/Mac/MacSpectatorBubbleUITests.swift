#if os(macOS)
import XCTest

/// A spectator's chat bubble sits just above the spectator eye on the Mac (owner 2026-12-06:
/// "a spectator's chat bubble appears over the right-side player instead of above the spectator
/// eye icon"), as on iOS and the web (docs/claude/spectators.md): seated and as a spectator, at
/// the Mac table's window sizes (MacTableSizesTests.windows, the smallest the window allows).
/// Each window's table is kept as a screenshot. macOS only; in the macOS UI plan, in the tart guest.
final class MacSpectatorBubbleUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = true
    }

    static let line = "lou: watching from the rail"
    /// The Mac table sizes (MacTableSizesTests.windows) as far as the guest's screen allows:
    /// the window is dragged to each (the smallest frame is 960 x 692 with the toolbar).
    static let sizes = [CGSize(width: 960, height: 692), CGSize(width: 1180, height: 820),
                        CGSize(width: 1440, height: 900), CGSize(width: 1728, height: 1117)]

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func check(_ fixture: String) {
        let app = Fixture.launch(fixture, extra: ["-uiWatchers", "0:2", "-uiChat", "lou|watching from the rail",
                                                  "-ApplePersistenceIgnoreState", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), fixture)
        let eye = app.descendants(matching: .any).matching(identifier: "table.spectators").firstMatch
        let bubble = app.descendants(matching: .any)[Self.line]
        XCTAssertTrue(eye.waitForExistence(timeout: 10), "\(fixture): the eye")
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), "\(fixture): the spectator's bubble")
        var seen: Set<String> = []
        for size in Self.sizes {
            let got = Fixture.resizeMainWindow(app, to: size)
            let tag = "\(fixture) \(Int(got.width))x\(Int(got.height))"
            guard seen.insert(tag).inserted else { continue }  // the screen stopped the drag: already checked
            Thread.sleep(forTimeInterval: 1)
            keep(app, "spectator-bubble \(tag)")
            let e = eye.frame, b = bubble.frame, w = Fixture.mainWindow(app).frame
            let note = "\(tag): eye \(e) bubble \(b) window \(w)"
            print("[SpectatorBubble] \(note)")
            // just above the eye (screen y down): the bubble's bottom near the eye's top, the two overlapping across
            XCTAssertLessThanOrEqual(b.maxY, e.minY + 1, "above the eye: \(note)")
            XCTAssertGreaterThanOrEqual(b.maxY, e.minY - 30, "just above the eye: \(note)")
            XCTAssertGreaterThan(min(b.maxX, e.maxX) - max(b.minX, e.minX), 8, "over the eye: \(note)")
            XCTAssertTrue(w.contains(b), "inside the window: \(note)")
        }
        app.terminate()
    }

    func testTheBubbleSitsAboveTheEyeSeated() {
        check("trick-mid-lead3")
    }

    func testTheBubbleSitsAboveTheEyeSpectating() {
        check("spectator-mid-hand")
    }
}
#endif
