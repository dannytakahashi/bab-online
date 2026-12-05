#if os(macOS)
import XCTest
@testable import BAB_Online

/// The toolbar score follows the table pane (owner 2026-12-04, the inspector open: "the table and
/// players shift left to center (correct), but the top score bar does not"): `MacScorePlacement`,
/// the pure rule GameContainerView hands `ScoreToolbarItem`. AppKit centres the principal item
/// (score + `trailingPad`) in the window, so the score's centre is the window's centre less
/// `shift`. The table's toolbar shows no title (2026-12-05), so the score keeps only `sideRoom`
/// (the larger of the leading items' and the trailing items' measured widths) from either edge.
/// The window sizes from the smallest (960) up, every 10 pt, the inspector closed and open.
final class MacScorePlacementTests: XCTestCase {
    private let windows = stride(from: MacWindow.minSize.width, through: 2560, by: 10).map { $0 }
    private let side = MacScorePlacement.sideRoom
    private let inspector = MacInspectorState.width + MacInspectorState.separator

    /// Where AppKit puts the score: the item centred in the window, the score at its leading end.
    private func scoreSpan(_ p: MacScorePlacement, window: CGFloat) -> (minX: CGFloat, mid: CGFloat, maxX: CGFloat, itemMaxX: CGFloat) {
        let itemMinX = window / 2 - (p.width + p.trailingPad) / 2
        return (itemMinX, itemMinX + p.width / 2, itemMinX + p.width, itemMinX + p.width + p.trailingPad)
    }

    /// The reserve is the larger of the two sides' (the item is centred, so its room after the
    /// score reaches as far into the trailing side as the score starts from the leading edge).
    func testTheReserveCoversBothSides() {
        XCTAssertEqual(side, max(MacScorePlacement.leadingItems, MacScorePlacement.trailingItems))
        XCTAssertEqual(ScoreToolbarContent.othersWidth, 2 * side)
        // the smallest window still centres the narrowest score clear of both sides
        XCTAssertGreaterThanOrEqual(MacWindow.minSize.width - 2 * side, ScoreToolbarContent.minWidth)
    }

    func testClosedItIsCentredInTheWindowByTheWindowRule() {
        for w in windows {
            let p = MacScorePlacement.of(windowWidth: w, tablePaneWidth: w)
            XCTAssertEqual(p.shift, 0, "\(w): centred in the window")
            XCTAssertEqual(p.trailingPad, 0, "\(w)")
            XCTAssertEqual(p.width, ScoreToolbarContent.width(windowWidth: w), "\(w): the window rule")
            XCTAssertEqual(p, MacScorePlacement.of(content: CGSize(width: w, height: 700), inspectorOpen: false))
            let s = scoreSpan(p, window: w)
            XCTAssertGreaterThanOrEqual(s.minX, side - 0.001, "\(w): clear of the leading items")
            XCTAssertLessThanOrEqual(s.maxX, w - side + 0.001, "\(w): clear of the trailing items")
        }
        // the room the title gave back: the widest score from the smallest window up (it was
        // 400 up to 1000 pt and 440 to 560 pt in 1040...1160 while the title showed)
        for w: CGFloat in [960, 1000, 1100, 1160, 1180] {
            XCTAssertEqual(ScoreToolbarContent.width(windowWidth: w), min(ScoreToolbarContent.maxWidth, w - 2 * side), "\(w)")
        }
        XCTAssertEqual(ScoreToolbarContent.width(windowWidth: 1100), ScoreToolbarContent.maxWidth)
    }

    func testOpenItIsCentredOverThePaneWhereTheToolbarLeavesRoom() {
        var centred = 0
        for w in windows {
            let pane = w - inspector
            let p = MacScorePlacement.of(windowWidth: w, tablePaneWidth: pane)
            XCTAssertEqual(p, MacScorePlacement.of(content: CGSize(width: w, height: 700), inspectorOpen: true), "\(w)")
            let s = scoreSpan(p, window: w)
            // never right of the window's centre, never left of the pane's
            XCTAssertLessThanOrEqual(s.mid, w / 2 + 0.001, "\(w)")
            XCTAssertGreaterThanOrEqual(s.mid, pane / 2 - 0.001, "\(w)")
            // clear of the leading items, and the item's trailing end (the room after the score)
            // as far from the window's edge as the score's start: clear of the trailing items
            XCTAssertGreaterThanOrEqual(s.minX, side - 0.001, "\(w): clear of the leading items")
            XCTAssertEqual(w - s.itemMaxX, s.minX, accuracy: 0.001, "\(w): the trailing pad symmetric")
            XCTAssertLessThanOrEqual(s.itemMaxX, w - side + 0.001, "\(w): clear of the trailing items")
            XCTAssertGreaterThanOrEqual(p.width, ScoreToolbarContent.minWidth, "\(w)")
            XCTAssertLessThanOrEqual(p.width, ScoreToolbarContent.maxWidth, "\(w)")
            if abs(s.mid - pane / 2) < 0.001 {
                centred += 1
                XCTAssertLessThanOrEqual(s.maxX, pane + 0.001, "\(w): the score inside the pane")
            } else {
                // off the pane's centre only where the reserve stops it, at the narrowest score
                XCTAssertEqual(s.minX, side, accuracy: 0.001, "\(w): pressed against the leading reserve")
                XCTAssertEqual(p.width, ScoreToolbarContent.minWidth, "\(w)")
                XCTAssertLessThan(pane, 2 * side + ScoreToolbarContent.minWidth, "\(w): only a small pane")
            }
        }
        // centred in every window whose pane holds the narrowest score clear of the reserve
        // (1121 pt and up with the measured 210: the default 1180 included)
        let roomy = windows.filter { $0 - inspector >= 2 * side + ScoreToolbarContent.minWidth }
        XCTAssertEqual(centred, roomy.count, "centred over the pane wherever the pane has the room")
        XCTAssertTrue(roomy.contains(MacWindow.standardSize.width), "the default window among them")
    }

    /// The owner's sizes: the default window with the chat opened by hand, the narrowest window
    /// whose inspector opens by itself, a wide one, and the smallest.
    func testTheSizesTheOwnerUses() {
        func open(_ w: CGFloat) -> MacScorePlacement { .of(windowWidth: w, tablePaneWidth: w - inspector) }
        // over the pane's centre: half the inspector and its separator left of the window's
        for w: CGFloat in [1180, 1201, 1300, 1301, 1400, 1728] {
            XCTAssertEqual(open(w).shift, inspector / 2, "\(w): over the pane's centre")
            XCTAssertEqual(scoreSpan(open(w), window: w).mid, (w - inspector) / 2, accuracy: 0.001, "\(w)")
        }
        // 1180 (MacWindow.standardSize): the pane's centre is 439.5; it was 500 (60.5 pt right of
        // it, the narrowest score) while the title showed
        XCTAssertEqual(open(1180).width, min(ScoreToolbarContent.maxWidth, 2 * (439.5 - side)))
        XCTAssertEqual(open(1400).width, ScoreToolbarContent.maxWidth)
        XCTAssertEqual(open(1300).width, ScoreToolbarContent.maxWidth)
        // the smallest window with the chat opened by hand: the narrowest score, sideRoom from
        // the edge (the pane's centre is 329.5); it stayed at the window's centre before
        XCTAssertEqual(open(960).width, ScoreToolbarContent.minWidth)
        XCTAssertEqual(scoreSpan(open(960), window: 960).mid, side + ScoreToolbarContent.minWidth / 2, accuracy: 0.001)
        XCTAssertGreaterThan(open(960).shift, 0)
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
