#if os(macOS)
import XCTest
@testable import BAB_Online

/// The toolbar score follows the table pane (owner 2026-12-04, the inspector open: "the table and
/// players shift left to center (correct), but the top score bar does not"): `MacScorePlacement`,
/// the pure rule GameContainerView hands `ScoreToolbarItem`. AppKit centres the principal item
/// (score + `trailingPad`) in the window, so the score's centre is the window's centre less
/// `shift`. The window sizes from the smallest (960) up, every 10 pt, the inspector closed and open.
final class MacScorePlacementTests: XCTestCase {
    private let windows = stride(from: MacWindow.minSize.width, through: 2560, by: 10).map { $0 }
    private let lead = MacScorePlacement.leadingRoom
    private let inspector = MacInspectorState.width + MacInspectorState.separator

    /// Where AppKit puts the score: the item centred in the window, the score at its leading end.
    private func scoreSpan(_ p: MacScorePlacement, window: CGFloat) -> (minX: CGFloat, mid: CGFloat, maxX: CGFloat) {
        let itemMinX = window / 2 - (p.width + p.trailingPad) / 2
        return (itemMinX, itemMinX + p.width / 2, itemMinX + p.width)
    }

    func testClosedItIsCentredInTheWindowByTheWindowRule() {
        for w in windows {
            let p = MacScorePlacement.of(windowWidth: w, tablePaneWidth: w)
            XCTAssertEqual(p.shift, 0, "\(w): centred in the window")
            XCTAssertEqual(p.trailingPad, 0, "\(w)")
            XCTAssertEqual(p.width, ScoreToolbarContent.width(windowWidth: w), "\(w): the window rule")
            XCTAssertEqual(p, MacScorePlacement.of(content: CGSize(width: w, height: 700), inspectorOpen: false))
        }
    }

    func testOpenItIsCentredOverThePaneWhereTheLeadingItemsLeaveRoom() {
        var centred = 0
        for w in windows {
            let pane = w - inspector
            let p = MacScorePlacement.of(windowWidth: w, tablePaneWidth: pane)
            XCTAssertEqual(p, MacScorePlacement.of(content: CGSize(width: w, height: 700), inspectorOpen: true), "\(w)")
            let s = scoreSpan(p, window: w)
            // never right of the window's centre, never left of the pane's
            XCTAssertLessThanOrEqual(s.mid, w / 2 + 0.001, "\(w)")
            XCTAssertGreaterThanOrEqual(s.mid, pane / 2 - 0.001, "\(w)")
            if p.shift > 0 {
                // moved: clear of the leading items, and the item's trailing end (the room after
                // the score) as far from the window's edge as the score's start, past the trailing items
                XCTAssertGreaterThanOrEqual(s.minX, lead - 0.001, "\(w): clear of the leading items")
                XCTAssertEqual(w - (s.maxX + p.trailingPad), s.minX, accuracy: 0.001, "\(w)")
            } else {
                // not moved: the smallest windows, centred in the window as before (AppKit's to fit)
                XCTAssertEqual(p.width, ScoreToolbarContent.minWidth, "\(w)")
                XCTAssertLessThanOrEqual(s.minX, lead + 0.001, "\(w)")
            }
            XCTAssertGreaterThanOrEqual(p.width, ScoreToolbarContent.minWidth, "\(w)")
            XCTAssertLessThanOrEqual(p.width, ScoreToolbarContent.maxWidth, "\(w)")
            if abs(s.mid - pane / 2) < 0.001 {
                centred += 1
                XCTAssertLessThanOrEqual(s.maxX, pane + 0.001, "\(w): the score inside the pane")
            } else {
                // off the pane's centre only where the leading items stop it (pressed against them,
                // or in the smallest windows centred in the window), at the narrowest score
                if p.shift > 0 { XCTAssertEqual(s.minX, lead, accuracy: 0.001, "\(w): pressed against the leading items") }
                XCTAssertEqual(p.width, ScoreToolbarContent.minWidth, "\(w)")
            }
        }
        XCTAssertGreaterThan(centred, windows.count / 2, "centred over the pane in most windows")
    }

    /// The owner's sizes: the default window with the chat opened by hand, the narrowest window
    /// whose inspector opens by itself, and wider ones.
    func testTheSizesTheOwnerUses() {
        func open(_ w: CGFloat) -> MacScorePlacement { .of(windowWidth: w, tablePaneWidth: w - inspector) }
        // 1180 (MacWindow.standardSize): the pane's centre is 439.5; the narrowest score (400)
        // keeps 300 from the edge, so its centre stops at 500, 90 pt left of the window's
        XCTAssertEqual(open(1180), MacScorePlacement(width: 400, shift: 90))
        // 1201: the inspector's room by the rule (a 900 pt pane)
        XCTAssertEqual(open(1201).width, 400)
        XCTAssertEqual(scoreSpan(open(1201), window: 1201).mid, 500, accuracy: 0.001, "1201: 50 pt right of the pane's centre")
        // 1301: the first window where it is over the pane's centre (a 1000 pt pane)
        XCTAssertEqual(scoreSpan(open(1301), window: 1301).mid, 500, accuracy: 0.001, "1301: over the pane's centre")
        XCTAssertEqual(scoreSpan(open(1300), window: 1300).mid, 500, accuracy: 0.001, "1300: 0.5 pt right of it")
        XCTAssertEqual(open(1400), MacScorePlacement(width: 499, shift: 150.5), "1400: half the inspector and its separator")
        XCTAssertEqual(open(1728), MacScorePlacement(width: 560, shift: 150.5))
        // the smallest window with the chat opened by hand: no room left of the window's centre
        XCTAssertEqual(open(960), MacScorePlacement(width: 400, shift: 0))
        XCTAssertEqual(open(1080), MacScorePlacement(width: 400, shift: 40))
    }

    /// It moves continuously with the window's width (a resize never jumps it).
    func testItMovesSmoothlyWithTheWindow() {
        var last: (mid: CGFloat, width: CGFloat)?
        for w in stride(from: CGFloat(960), through: 1800, by: 1) {
            let p = MacScorePlacement.of(windowWidth: w, tablePaneWidth: w - inspector)
            let mid = scoreSpan(p, window: w).mid
            if let l = last {
                XCTAssertLessThanOrEqual(abs(mid - l.mid), 1.001, "\(w)")
                XCTAssertLessThanOrEqual(abs(p.width - l.width), 2.001, "\(w)")
            }
            last = (mid, p.width)
        }
    }

    func testDegenerateSizes() {
        XCTAssertEqual(MacScorePlacement.of(windowWidth: 0, tablePaneWidth: 0).shift, 0)
        // a pane wider than the window is the window
        XCTAssertEqual(MacScorePlacement.of(windowWidth: 1200, tablePaneWidth: 5000), MacScorePlacement.of(windowWidth: 1200, tablePaneWidth: 1200))
        XCTAssertEqual(MacScorePlacement.of(windowWidth: 1200, tablePaneWidth: -10), MacScorePlacement.of(windowWidth: 1200, tablePaneWidth: 0))
    }
}
#endif
