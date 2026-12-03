import XCTest

/// Every table element VoiceOver can reach has a frame on screen (2026-11-22: chat bubbles and bid
/// bubbles were plain SKNode containers, whose VoiceOver frame is empty, so the focus was a point),
/// and a bubble is ONE element reading its whole line (its SKLabelNode's text was listed too).
/// Where the game log is docked beside the table (the open iPhone Duo: GameContainerView's `.side`
/// and `.book` docks, "gameLog.docked"), its rows legitimately repeat each chat line as their own
/// text ("P3:" then "hmm", as ShoulderViewUITests notes): the one-element and stray-text counts
/// are about the bubble's own nodes, so they leave out what lies in the docked log.
final class TableAccessibilityFramesUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.table)
    }

    override func setUp() { continueAfterFailure = true }

    private func labelled(_ app: XCUIApplication) -> [(label: String, frame: CGRect)] {
        app.descendants(matching: .any).allElementsBoundByIndex
            .compactMap { e in e.label.isEmpty ? nil : (e.label, e.frame) }
    }

    private func check(_ fixture: String, _ extra: [String], bubbles: [String], bids: [String] = []) {
        let app = Fixture.launch(fixture, extra: extra)
        XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 2)  // the bubbles' pop-in
        let all = labelled(app)
        let window = app.windows.firstMatch.frame
        for (label, f) in all where f.width < 1 || f.height < 1 {
            XCTFail("\(fixture): \"\(label)\" has an empty frame \(f)")
        }
        // only the table's elements from here: not the docked log's rows (2026-12-02, open Duo)
        let dock = app.descendants(matching: .any)["gameLog.docked"]
        let logFrame = dock.exists ? dock.frame : .null
        let table = all.filter { logFrame.isNull || !logFrame.intersects($0.frame) }
        for line in bubbles + bids {
            let hits = table.filter { $0.label == line }
            XCTAssertEqual(hits.count, 1, "\(fixture): one element reads \"\(line)\": \(hits)")
            if let f = hits.first?.frame {
                XCTAssertTrue(window.contains(f), "\(fixture): \"\(line)\" on screen \(f)")
                XCTAssertGreaterThanOrEqual(f.height, 20, "\(fixture): \"\(line)\" is the bubble's frame, not a point \(f)")
            }
        }
        // the bubble's drawn text is not listed apart from it
        for line in bubbles {
            let words = line.split(separator: " ").prefix(2).joined(separator: " ")
            let partial = table.filter { $0.label != line && $0.label.hasPrefix(words) && !$0.label.contains(": ") }
            XCTAssertTrue(partial.isEmpty, "\(fixture): stray text for \"\(line)\": \(partial)")
        }
        app.terminate()
    }

    func testChatBubblesAreOneElementWithTheirFrame() {
        check("trick-mid-lead3", ["-uiChat", "2|good luck all;zach|nice one"], bubbles: ["good luck all", "zach: nice one"])
    }

    func testBidBubblesAndChatWhileBidding() {
        check("bidding-mid", ["-uiChat", "3|hmm"], bubbles: ["hmm"], bids: ["Bid 1", "Bid B"])
    }

    func testTheWatchedPlayersLongLine() {
        // cut to two lines on a narrow bubble; the element still reads the whole line
        check("spectator-mid-hand", ["-uiShoulder", "auto", "-uiChat", "1|a forty character line that wraps around"],
              bubbles: ["a forty character line that wraps around"])
    }
}
