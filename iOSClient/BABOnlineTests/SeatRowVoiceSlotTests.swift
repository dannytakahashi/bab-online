import XCTest
@testable import BAB_Online

/// Owner 2026-12-02, on the open iPhone Duo: my mic is a vertical bar item there (MicSpot.bar),
/// yet my seat's row kept the 44 pt voice slot, so my pips and HSI sat ~20 pt above my lifted
/// cards instead of 8. With `TableChrome.seatRowVoice` false (the pose puts my mic in the bar:
/// `MicSpot.barHoldsMic`) the row reserves no voice slot and hugs my hand at `seatRowGap`; with
/// it true (every other device and pose, and the Duo at the accessibility text sizes) nothing
/// changes (SeatRowTests, LayoutDigest).
@MainActor
final class SeatRowVoiceSlotTests: XCTestCase {
    typealias Mode = TableLayout.SeatRow.Mode

    private static func noVoice(_ c: TableChrome) -> TableChrome {
        var c = c
        c.seatRowVoice = false
        return c
    }

    /// The iPhone Duo's panes as the vertical bar leaves them (no corner buttons: Exit and the log are bar items).
    private static var duoBarPanes: [(String, CGSize, TableChrome)] {
        let i = TableLayoutTests.insets
        func bar(_ ins: TableInsets) -> TableChrome { TableChrome(safeArea: ins, topBar: 75.5) }
        return [
            ("Duo closed, bar", CGSize(width: 466, height: 678), bar(i(0, 0, 34, 84))),
            ("Duo open landscape, bar", CGSize(width: 867, height: 669), bar(i(0, 0, 21, 0))),
            ("Duo open landscape, log docked, bar", CGSize(width: 546, height: 669), bar(i(0, 0, 34, 0))),
            ("Duo book, table page, bar", CGSize(width: 455.5, height: 669), bar(i(0, 0, 34, 0))),
        ]
    }

    private static var panes: [(String, CGSize, TableChrome)] {
        SeatRowFixtures.devices.map { ($0.0, $0.1, $0.2) } + duoBarPanes
    }

    // MARK: sizes and parts

    func testEachFormDropsTheVoiceItemAndItsSpacing() {
        // pips 56 x 20, HSI 74 x 20; `.row` spacing 6, the column's 4
        XCTAssertEqual(TableLayout.seatRowSize(.row, voice: false), CGSize(width: 56 + 6 + 74, height: 20))
        for mode in [Mode.compact, .narrow, .stacked] {
            XCTAssertEqual(TableLayout.seatRowSize(mode, voice: false), CGSize(width: 74, height: 20 + 4 + 20), "\(mode)")
        }
        // with the slot: exactly as before
        XCTAssertEqual(TableLayout.seatRowSize(.row, voice: true), CGSize(width: 186, height: 44))
        XCTAssertEqual(TableLayout.seatRowSize(.compact, voice: true), CGSize(width: 122, height: 44))
        XCTAssertEqual(TableLayout.seatRowSize(.narrow, voice: true), CGSize(width: 104, height: 68))
        XCTAssertEqual(TableLayout.seatRowSize(.stacked, voice: true), CGSize(width: 74, height: 92))
        for mode in Mode.allCases {
            XCTAssertEqual(TableLayout.seatRowSize(mode), TableLayout.seatRowSize(mode, voice: true), "the default keeps the slot")
            let with = TableLayout.seatRowSize(mode), without = TableLayout.seatRowSize(mode, voice: false)
            XCTAssertLessThanOrEqual(without.width, with.width, "\(mode)")
            XCTAssertLessThanOrEqual(without.height, with.height, "\(mode)")
        }
    }

    /// Pips and HSI at their sizes, apart, inside the row; the voice rect empty, on HSI's
    /// trailing edge, never overlapping anything.
    static func checkNoVoiceParts(_ R: TableLayout.SeatRow, _ tag: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(R.hasVoice, tag, file: file, line: line)
        XCTAssertEqual(R.voice.size, .zero, tag, file: file, line: line)
        XCTAssertEqual(R.voice.minX, R.hsi.maxX, accuracy: 0.001, tag, file: file, line: line)
        XCTAssertEqual(R.voice.minY, R.hsi.midY, accuracy: 0.001, tag, file: file, line: line)
        XCTAssertEqual(R.hsi.union(R.voice), R.hsi, "HSI's slot is what SwiftUI frames (hsi ∪ voice)", file: file, line: line)
        XCTAssertNotEqual(R.voice.origin, .zero, "\(tag): no stray rect at the scene's origin", file: file, line: line)
        let everything = CGRect(x: -5000, y: -5000, width: 10000, height: 10000)
        XCTAssertFalse(TableLayout.overlaps(R.voice, everything), "\(tag): an empty voice rect is never a keep-out", file: file, line: line)
        XCTAssertEqual(R.pips.size, TableLayout.myPipsSize, tag, file: file, line: line)
        XCTAssertEqual(R.hsi.size, TableLayout.hsiSize, tag, file: file, line: line)
        for (n, r) in [("pips", R.pips), ("hsi", R.hsi), ("voice", R.voice)] {
            XCTAssertTrue(R.content.insetBy(dx: -0.01, dy: -0.01).contains(r), "\(tag): \(n) \(r) outside \(R.content)", file: file, line: line)
        }
        XCTAssertFalse(TableLayout.overlaps(R.pips, R.hsi), tag, file: file, line: line)
        // the parts fill the row: no empty slot left in it
        XCTAssertEqual(R.pips.union(R.hsi), R.content, "\(tag): the row hugs pips and HSI", file: file, line: line)
        switch R.mode {
        case .row:
            XCTAssertLessThanOrEqual(R.pips.maxX, R.hsi.minX, tag, file: file, line: line)
            XCTAssertEqual(R.pips.midY, R.hsi.midY, accuracy: 0.01, tag, file: file, line: line)
        case .narrow:
            XCTAssertGreaterThanOrEqual(R.hsi.minY, R.pips.maxY, "HSI above my pips", file: file, line: line)
        case .compact, .stacked:
            XCTAssertGreaterThanOrEqual(R.pips.minY, R.hsi.maxY, "my pips over HSI", file: file, line: line)
            XCTAssertEqual(R.pips.minX, R.hsi.minX, accuracy: 0.01, tag, file: file, line: line)
        }
    }

    func testEveryFormsPartsWithoutTheVoiceSlot() {
        for mode in Mode.allCases {
            let s = TableLayout.seatRowSize(mode, voice: false)
            let R = TableLayout.seatRow(mode, CGRect(x: 10, y: -200, width: s.width, height: s.height), fits: true, voice: false)
            Self.checkNoVoiceParts(R, "\(mode)")
            let full = TableLayout.seatRowSize(mode)
            XCTAssertTrue(TableLayout.seatRow(mode, CGRect(x: 10, y: -200, width: full.width, height: full.height), fits: true).hasVoice)
        }
    }

    // MARK: the table

    /// Every pane: without the slot the row still starts `seatRowGap` above my lifted hand and
    /// right of my trick slot, at the same spot as with it, no taller, and keeps 8 pt from
    /// everything; the rest of the table is the same layout.
    func testTheRowHugsMyHandWithoutTheVoiceSlot() {
        for (name, size, chrome) in Self.panes {
            let W = TableLayout(size: size, chrome: chrome), L = TableLayout(size: size, chrome: Self.noVoice(chrome))
            let R = L.seatRow
            XCTAssertTrue(W.seatRow.hasVoice, name)
            guard !L.isDegraded else { XCTFail("\(name): degraded"); continue }
            XCTAssertTrue(R.fits, name)
            Self.checkNoVoiceParts(R, name)
            // the content rect sits seatRowGap above liftTop, where the slot's row started
            XCTAssertEqual(R.content.minY, L.liftTop + TableLayout.seatRowGap, accuracy: 0.01, name)
            XCTAssertEqual(R.content.minX, L.trickRect(.bottom).maxX + TableLayout.seatRowGap, accuracy: 0.01, name)
            XCTAssertEqual(R.content.minY, W.seatRow.content.minY, accuracy: 0.01, name)
            XCTAssertLessThanOrEqual(R.content.height, W.seatRow.content.height, name)
            XCTAssertLessThanOrEqual(R.content.width, W.seatRow.content.width + 14.01, "\(name): \(R.mode) vs \(W.seatRow.mode)")
            // my pips and HSI: their lowest part 8 pt above the lifted cards
            XCTAssertEqual(min(R.pips.minY, R.hsi.minY), L.liftTop + TableLayout.seatRowGap, accuracy: 0.01, name)
            XCTAssertEqual(SeatRowTests.clearanceProblems(L), [], name)
            // nothing else moves: the solve does not read the flag
            XCTAssertEqual(L.handScale, W.handScale, name)
            XCTAssertEqual(L.trickScale, W.trickScale, name)
            XCTAssertEqual(L.liftTop, W.liftTop, name)
            XCTAssertEqual(L.bidBand, W.bidBand, name)
            XCTAssertEqual(L.accessory, W.accessory, name)
            XCTAssertEqual(L.zoom, W.zoom, name)
            XCTAssertEqual(L.myPips, R.pips, name)
            // my pips' pill (every count) inside its box
            for slots in [1, 5, 7, 13] {
                let pill = TableLayout.rect(L.myPipsCenter(slots: slots), TableLayout.myPipsPill(slots))
                XCTAssertTrue(R.pips.insetBy(dx: -0.01, dy: -0.01).contains(pill), "\(name) \(slots): \(pill) in \(R.pips)")
            }
        }
    }

    /// The owner's case: the open Duo in landscape takes the `.row` form; with the slot pips and
    /// HSI were centred on the 44 pt button's line, 12 pt up; now they sit at the 8 pt gap.
    func testOnTheOpenDuoPipsAndHSIDropTwelvePoints() {
        for (name, size, chrome) in Self.duoBarPanes where name.hasPrefix("Duo open") {
            let W = TableLayout(size: size, chrome: chrome), L = TableLayout(size: size, chrome: Self.noVoice(chrome))
            XCTAssertEqual(W.seatRow.mode, .row, name)
            XCTAssertEqual(L.seatRow.mode, .row, name)
            XCTAssertEqual(W.seatRow.pips.minY - W.liftTop, TableLayout.seatRowGap + 12, accuracy: 0.01, name)
            XCTAssertEqual(L.seatRow.pips.minY - L.liftTop, TableLayout.seatRowGap, accuracy: 0.01, name)
            XCTAssertEqual(L.seatRow.hsi.minY - L.liftTop, TableLayout.seatRowGap, accuracy: 0.01, name)
            XCTAssertEqual(L.seatRow.content.height, 20, name)
        }
    }

    /// Fuzz (coarser than SeatRowTests'): every window not degraded fits the slotless row with
    /// its clearances, 8 pt above my hand.
    func testTheSlotlessRowFitsEveryWindow() {
        var checked = 0
        for w in stride(from: CGFloat(320), through: 1400, by: 29) {
            for h in stride(from: CGFloat(480), through: 1400, by: 31) {
                for corner in [CGSize.zero, CGSize(width: 80, height: 50.5)] {
                    var c = TableLayoutTests.chrome(topBar: 75.5, corner: corner, bottomBar: 0)
                    c.seatRowVoice = false
                    let L = TableLayout(size: CGSize(width: w, height: h), chrome: c)
                    guard !L.isDegraded else { continue }
                    checked += 1
                    let p = SeatRowTests.clearanceProblems(L)
                    if !p.isEmpty { return XCTFail("\(w)x\(h) \(corner): \(p)") }
                    XCTAssertFalse(L.seatRow.hasVoice)
                    XCTAssertEqual(L.seatRow.content.minY, L.liftTop + TableLayout.seatRowGap, accuracy: 0.01, "\(w)x\(h)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 500)
    }

    // MARK: the consumers

    /// What reads the row (the spectator badge, my chat bubble and rainbow, the watched seat's
    /// chat, the lightbulb's keeps) is clear of it and never of an empty voice rect at the origin.
    func testTheRowsConsumersWithoutTheVoiceSlot() {
        for (name, size, chrome) in Self.panes {
            let L = TableLayout(size: size, chrome: Self.noVoice(chrome))
            guard !L.isDegraded else { continue }
            let row = L.seatRow.content
            XCTAssertEqual(L.accessoryContent, row, name)
            // the spectator badge keeps seatRowGap from the row
            let badge = L.spectatorBadge(spectating: false)
            XCTAssertGreaterThanOrEqual(SeatRowTests.gap(badge, row), TableLayout.seatRowGap - 0.01, name)
            // my chat bubble moved off the row
            let bubble = CGSize(width: 150, height: 48)
            let chat = TableLayout.rect(L.chatPosition(.bottom, bubbleSize: bubble), bubble)
            XCTAssertGreaterThanOrEqual(SeatRowTests.gap(chat, row), TableLayout.seatRowGap - 0.01, name)
            // the lightbulb never keeps off a voice button the row does not draw
            let keeps = AssistLayout.askKeeps(L, handCount: 2, pipSlots: 3, hsi: true, voice: false)
            XCTAssertNil(keeps.taps["voice"], name)
            // the window maps the empty rect to an empty rect (never a keep-out in pane points either)
            XCTAssertEqual(L.window(L.seatRow.voice).size, .zero, name)
        }
    }

    // MARK: the input

    /// The cache keys on the flag: the same pane with and without it are two layouts.
    func testTheLayoutCacheKeysOnTheFlag() {
        let (_, size, chrome) = Self.duoBarPanes[1]
        XCTAssertNotEqual(LayoutKey(size: size, chrome: chrome), LayoutKey(size: size, chrome: Self.noVoice(chrome)))
        let a = TableLayout(size: size, chrome: chrome), b = TableLayout(size: size, chrome: Self.noVoice(chrome))
        let c = TableLayout(size: size, chrome: chrome)
        XCTAssertTrue(a.seatRow.hasVoice)
        XCTAssertFalse(b.seatRow.hasVoice)
        XCTAssertEqual(a, c)
    }

    /// A zoomed table carries the flag through its scaled chrome (no real pane zooms with the bar,
    /// but the solve path must not drop it), and the tutorial's placement solve too.
    func testTheFlagSurvivesTheZoomAndTheTutorialsPlacement() {
        var c = TableLayoutTests.chrome(TableLayoutTests.insets(24, 0, 20, 0), topBar: 75.5)
        c.seatRowVoice = false
        XCTAssertFalse(c.scaled(by: 0.7).seatRowVoice)
        let iPad = TableLayout(size: CGSize(width: 1032, height: 1376), chrome: c)
        XCTAssertGreaterThan(iPad.zoom, 1)
        XCTAssertFalse(iPad.seatRow.hasVoice)
        c.tutorialButton = CGSize(width: 44, height: 44)
        XCTAssertFalse(TableLayout(size: CGSize(width: 1032, height: 1376), chrome: c).seatRow.hasVoice)
    }

    /// The flag is the bar's rule, read without the voice state: wherever MicSpot puts my mic in my
    /// seat's row the row has the slot, and wherever the slot is gone the mic is never drawn there.
    func testTheSlotFollowsTheBarsRuleNotTheVoiceState() {
        XCTAssertTrue(MicSpot.barHoldsMic(barControls: true, accessibilityText: false))
        XCTAssertFalse(MicSpot.barHoldsMic(barControls: true, accessibilityText: true))
        XCTAssertFalse(MicSpot.barHoldsMic(barControls: false, accessibilityText: false))
        XCTAssertFalse(MicSpot.barHoldsMic(barControls: false, accessibilityText: true))
        let flags = [false, true]
        for bar in flags {
            for ax in flags {
                let reserves = !MicSpot.barHoldsMic(barControls: bar, accessibilityText: ax)
                for seat in flags {
                    for spectator in flags {
                        for spectatorVoice in flags {
                            for watching in flags {
                                let spot = MicSpot.of(barControls: bar, seatVoice: seat, pureSpectator: spectator,
                                                      spectatorVoice: spectatorVoice, watching: watching, accessibilityText: ax)
                                if spot == .seatRow { XCTAssertTrue(reserves, "bar \(bar) ax \(ax)") }
                                if !reserves { XCTAssertNotEqual(spot, .seatRow) }
                                // with the bar's rule on, every mic there is is in the bar
                                if !reserves && spot != .none { XCTAssertEqual(spot, .bar) }
                            }
                        }
                    }
                }
            }
        }
    }
}
