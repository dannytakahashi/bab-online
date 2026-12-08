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

    /// A long spectator line keeps as much as a seat's (owner 2026-12-07: "on macOS the spectator
    /// bubble above [the eye] seems to truncate line length more aggressively"): the same
    /// 40-character line from seat 2 and from a spectator; where the table has room by the eye
    /// (the 1440 window with the inspector closed: SpectatorBubbleWidthTests) the spectator's
    /// bubble is one line, as tall as the seat's; everywhere still just above the eye. Screenshots kept.
    func testALongLineKeepsTheWholeLine() {
        let long = "that bore is still alive and so is ours!"
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiWatchers", "0:2", "-uiChat", "2|\(long);lou|\(long)",
                                                            "-ApplePersistenceIgnoreState", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20))
        let eye = app.descendants(matching: .any).matching(identifier: "table.spectators").firstMatch
        let bubble = app.descendants(matching: .any)["lou: \(long)"]
        XCTAssertTrue(eye.waitForExistence(timeout: 10), "the eye")
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), "the spectator's bubble")
        let seatLines = app.descendants(matching: .any).matching(Fixture.predicate("label == %@", long))
        var oneLine: [String] = []
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 1728, height: 1117)] {
            let got = Fixture.resizeMainWindow(app, to: size)
            for pass in 0..<2 {
                Thread.sleep(forTimeInterval: 1)
                let w = Fixture.mainWindow(app).frame
                let open = app.descendants(matching: .any)["inspector"].exists
                let tag = "\(Int(got.width))x\(Int(got.height)) inspector \(open ? "open" : "closed")"
                keep(app, "spectator-bubble long \(tag)")
                // the seat's bubble on the table, not its log row in the inspector
                let tableRight = open ? w.maxX - 300 : w.maxX
                let seat = seatLines.allElementsBoundByIndex.map(\.frame).first { $0.maxX <= tableRight && $0.height > 10 && $0.height < 80 }
                let e = eye.frame, b = bubble.frame
                let note = "\(tag): eye \(e) bubble \(b) seat \(seat.map { "\($0)" } ?? "-") window \(w)"
                print("[SpectatorBubbleLong] \(note)")
                XCTAssertNotNil(seat, "the seat's bubble: \(note)")
                XCTAssertLessThanOrEqual(b.maxY, e.minY + 1, "above the eye: \(note)")
                XCTAssertGreaterThan(min(b.maxX, e.maxX) - max(b.minX, e.minX), 8, "over the eye: \(note)")
                XCTAssertTrue(w.contains(b), "inside the window: \(note)")
                if let s = seat, abs(b.height - s.height) <= 1.5 { oneLine.append(tag) }
                // then the other inspector state at this size
                if pass == 0 { app.buttons["log"].firstMatch.tap() }
            }
            if !app.descendants(matching: .any)["inspector"].exists { app.buttons["log"].firstMatch.tap() }
        }
        print("[SpectatorBubbleLong] one line at: \(oneLine)")
        XCTAssertTrue(oneLine.contains { $0.hasPrefix("14") && $0.hasSuffix("closed") },
                      "one line, as the seat's, in the 1440 window with the inspector closed: \(oneLine)")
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
