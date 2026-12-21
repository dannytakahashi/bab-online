import XCTest
@testable import BAB_Online

/// The iOS trick review's decisions (TrickReviewTouch): which trick a touch on the piles means,
/// the arrows' steps, VoiceOver's words, and where the card goes on every listed pane. The table:
/// trick-mid-lead3 as `-uiTrickReview YES` makes it (ivy, me, and hal won tricks 1 and 3, jon
/// trick 2). The layer itself: TrickReviewTouchUITests.
@MainActor
final class TrickReviewTouchTests: XCTestCase {
    private typealias Key = TrickReview.Key
    private let phone = TableLayout(size: CGSize(width: 393, height: 852), chrome: TableLayoutTests.chrome(TableLayoutTests.insets(59, 0, 34, 0)))

    private func table(spectator: Bool = false) throws -> TableState {
        var raw = try FixtureLoader.v2Snapshot("trick-mid-lead3")
        UIFixture.trickReviewSnapshot(&raw)
        if spectator {
            var v = raw["viewer"] as? [String: Any] ?? [:]
            v["role"] = "spectator"; v["position"] = NSNull(); v["canAct"] = false; v["ownerView"] = NSNull()
            v.removeValue(forKey: "assist")
            raw["viewer"] = v
            raw["hand"] = NSNull()
            raw["hsi"] = NSNull()
        }
        return TableReducer.state(from: try TableSnapshot.decode(raw, strict: true), hints: nil, previous: nil, source: .requested("t"))
    }

    private func icon(_ row: TrickReview.Row, _ i: Int, _ L: TableLayout) -> CGPoint {
        let r = L.window(L.trickIconRect(Key(row: row, index: i), solo: false))
        return CGPoint(x: r.midX, y: r.midY)
    }

    // MARK: - Which trick

    func testATouchTakesTheNearestTrickIMayLookAt() throws {
        let s = try table()
        XCTAssertEqual(TrickReviewTouch.rows(s), [.team])
        XCTAssertEqual(TrickReviewTouch.key(at: icon(.team, 0, phone), s, layout: phone), Key(row: .team, index: 0))
        XCTAssertEqual(TrickReviewTouch.key(at: icon(.team, 1, phone), s, layout: phone), Key(row: .team, index: 1))
        // past the last won trick (an empty slot): the last one
        XCTAssertEqual(TrickReviewTouch.key(at: icon(.team, 9, phone), s, layout: phone), Key(row: .team, index: 1))
        // on the opponents' row a seat still means its own pile, never theirs
        XCTAssertEqual(TrickReviewTouch.key(at: icon(.opp, 0, phone), s, layout: phone), Key(row: .team, index: 0))
        XCTAssertEqual(TrickReviewTouch.latest(.team, s), Key(row: .team, index: 1))
        XCTAssertNil(TrickReviewTouch.latest(.opp, s))
    }

    func testASpectatorsTouchTakesTheRowUnderIt() throws {
        let s = try table(spectator: true)
        XCTAssertEqual(TrickReviewTouch.rows(s), [.team, .opp])
        XCTAssertEqual(TrickReviewTouch.key(at: icon(.opp, 0, phone), s, layout: phone), Key(row: .opp, index: 0))
        XCTAssertEqual(TrickReviewTouch.key(at: icon(.team, 1, phone), s, layout: phone), Key(row: .team, index: 1))
        // the arrows go through every pile in the order the tricks were won
        XCTAssertEqual(TrickReviewTouch.step(Key(row: .team, index: 0), by: 1, s), Key(row: .opp, index: 0))
        XCTAssertEqual(TrickReviewTouch.step(Key(row: .opp, index: 0), by: 1, s), Key(row: .team, index: 1))
    }

    func testTheArrowsStopAtTheEnds() throws {
        let s = try table()
        XCTAssertNil(TrickReviewTouch.step(Key(row: .team, index: 0), by: -1, s))
        XCTAssertEqual(TrickReviewTouch.step(Key(row: .team, index: 0), by: 1, s), Key(row: .team, index: 1), "jon's trick is skipped")
        XCTAssertNil(TrickReviewTouch.step(Key(row: .team, index: 1), by: 1, s))
        XCTAssertEqual(TrickReviewTouch.step(Key(row: .team, index: 1), by: -1, s), Key(row: .team, index: 0))
    }

    func testThePilesAreNamedByTheirPlayers() throws {
        XCTAssertEqual(TrickReview.pileLabel(.team, try table()), "Tricks won by ivy and hal")
        XCTAssertEqual(TrickReview.pileLabel(.opp, try table(spectator: true)), "Tricks won by kim and jon")
    }

    // MARK: - Where the card goes

    /// Every listed pane, at a seat (each hand size, my lifted cards included) and as a spectator,
    /// at the default type size and near the layer's cap: the card fits the pane and covers
    /// neither my hand nor the pile; the pile is at least a touch target and clear of my hand.
    func testTheCardFitsEveryPaneClearOfMyHandAndThePile() throws {
        let seat = try table(), watching = try table(spectator: true)
        for (size, ins) in TableLayoutTests.listedSizes {
            let L = TableLayout(size: size, chrome: TableLayoutTests.chrome(ins))
            let pile = TrickReviewTouch.hitRect(L)
            XCTAssertGreaterThanOrEqual(pile.width, 44, "\(size)")
            XCTAssertGreaterThanOrEqual(pile.height, 44, "\(size)")
            for (s, counts) in [(seat, Array(1...12)), (watching, [0])] {
                for n in counts {
                    for line: CGFloat in [18, 23] {
                        let tag = "\(size) \(ins) hand \(n) line \(line)"
                        guard let p = TrickReviewTouch.place(s, layout: L, handCount: n, line: line) else { XCTFail("no place: \(tag)"); continue }
                        let bounds = CGRect(x: ins.left, y: ins.top, width: size.width - ins.left - ins.right, height: size.height - ins.top - ins.bottom)
                        XCTAssertTrue(bounds.contains(p.frame), "\(tag): \(p.frame) in \(bounds)")
                        XCTAssertFalse(TableLayout.overlaps(p.frame, pile), "\(tag): over the pile")
                        if n > 0 {
                            let hand = AssistLayout.handBox(L, count: n)
                            XCTAssertFalse(TableLayout.overlaps(p.frame, hand), "\(tag): \(p.frame) over my hand \(hand)")
                            XCTAssertFalse(TableLayout.overlaps(pile, hand), "\(tag): the pile's target over my hand")
                        }
                        // always next to the pile
                        let g = TrickReviewTouch.gap + 0.5
                        XCTAssertTrue(TableLayout.overlaps(p.frame, pile.insetBy(dx: -g, dy: -g)), "\(tag): \(p.frame) away from the pile \(pile)")
                        // where it covers something it is above the pile, never over a seat to its side
                        XCTAssertTrue(p.frame.maxY <= pile.minY || p.frame.maxX <= pile.minX, "\(tag): \(p.frame) neither above nor left of \(pile)")
                    }
                }
            }
        }
    }

    func testTheCardStaysPutAsCardsLand() throws {
        let s = try table()
        var landed = s
        let a = TrickReviewTouch.place(s, layout: phone, handCount: 9, line: 18)
        TableReducer.reduce(&landed, T.ev("cardPlayed", ["card": T.card("clubs", "10"), "position": 1, "trump": false,
                                                         "seq": (s.sync.lastSeq ?? 0) + 1]))
        XCTAssertNotEqual(landed.table.phase.trick.count, s.table.phase.trick.count)
        XCTAssertEqual(TrickReviewTouch.place(landed, layout: phone, handCount: 9, line: 18), a)
    }
}
