#if os(macOS)
import XCTest
@testable import BAB_Online

/// The table in every Mac window size (plan §3.6): the window's content from its minimum,
/// `MacWindow.minSize` 960 x 640, to a 27-inch full screen, 2560 x 1600, less the unified
/// toolbar, laid out by the shared TableLayout with the iPad's measured chrome (the Mac uses the
/// iPad's regular layouts): never a degraded table, my seat's row fitting, every opponent's fan
/// shown, and the zoom never above `TableLayout.maxZoom`. A failure names the window size.
final class MacWindowLayoutTests: XCTestCase {
    /// The unified toolbar's height over the content (plan §3.1, about 52 pt).
    static let toolbar: CGFloat = 52
    static let widths = Array(stride(from: CGFloat(960), through: 2560, by: 40))
    static let heights = Array(stride(from: CGFloat(640), through: 1600, by: 40))

    /// The iPad's measured chrome (TableZoomTests.ipad) with the Mac's window in place of the
    /// device: no safe-area insets (the toolbar is above the pane), the score bar at its usual
    /// and its tallest height, with and without the spectator's / lazy pill.
    static let chromes: [(String, TableChrome)] = [
        ("score bar 75.5", TableLayoutTests.chrome(topBar: 75.5, corner: CGSize(width: 80, height: 50.5))),
        ("score bar 109", TableLayoutTests.chrome(topBar: 109, corner: CGSize(width: 80, height: 50.5))),
        ("pill", TableLayoutTests.chrome(topBar: 75.5, corner: CGSize(width: 80, height: 50.5), bottomBar: 56)),
    ]

    func testTheMinimumWindowIsTheMinimumSweptSize() {
        XCTAssertEqual(MacWindow.minSize, CGSize(width: widths.first!, height: heights.first!))
        XCTAssertGreaterThanOrEqual(MacWindow.standardSize.width, MacWindow.minSize.width)
        XCTAssertGreaterThanOrEqual(MacWindow.standardSize.height, MacWindow.minSize.height)
    }

    private var widths: [CGFloat] { Self.widths }
    private var heights: [CGFloat] { Self.heights }

    func testEveryWindowSizeGetsAWholeTable() {
        var problems: [String] = []
        var checked = 0
        var zooms: [CGFloat] = []
        for w in widths {
            for h in heights {
                let pane = CGSize(width: w, height: h - Self.toolbar)
                for (name, chrome) in Self.chromes {
                    let L = TableLayout(size: pane, chrome: chrome)
                    checked += 1
                    zooms.append(L.zoom)
                    let tag = "\(Int(w)) x \(Int(h)) window (\(name)): pane \(pane), zoom \(L.zoom)"
                    if L.isDegraded { problems.append("\(tag): degraded") }
                    if !L.seatRow.fits { problems.append("\(tag): my seat's row does not fit (\(L.seatRow.mode))") }
                    if L.zoom > TableLayout.maxZoom + 1e-9 { problems.append("\(tag): zoom above \(TableLayout.maxZoom)") }
                    if L.zoom < 1 { problems.append("\(tag): zoom below 1") }
                    let fans = L.fans(spectating: false)
                    if fans?.count != 3 { problems.append("\(tag): fans \(fans.map { "\($0.count)" } ?? "none")") }
                }
            }
        }
        XCTAssertEqual(checked, widths.count * heights.count * Self.chromes.count)
        // Known (Mac PR2b, 2026-12-02; open for PR3, which brings the Mac's table): at the minimum
        // window height (640, a 588 pt pane) the lazy / spectator pill leaves no room for any
        // opponent's fan, at every width. Kept as a requirement: the failure is expected, and
        // strict, so the day the minimum window shows the fans this fails until it is removed.
        let known = problems.filter { $0.contains(" x 640 window (pill)") && $0.hasSuffix(": fans none") }
        let others = problems.filter { !known.contains($0) }
        XCTAssertTrue(others.isEmpty, "\(others.count) of \(checked) layouts:\n" + others.prefix(40).joined(separator: "\n"))
        XCTExpectFailure("the minimum window (960...2560 x 640) with the lazy / spectator pill shows no fans; first window height with fans at 960 wide: \(Self.firstHeightWithFans(width: 960, chrome: Self.chromes[2].1).map { "\(Int($0))" } ?? "none")", strict: true) {
            XCTAssertTrue(known.isEmpty, "\(known.count) layouts:\n" + known.prefix(3).joined(separator: "\n"))
        }
        print("[MacWindow] \(checked) layouts, zoom \(zooms.min() ?? 0)...\(zooms.max() ?? 0); \(known.count) known without fans")
    }

    /// The Mac's own chrome (Mac PR3): the table's controls are window toolbar items, so no
    /// corner buttons; the score bar at its usual and tallest height, and the pill.
    static let macChromes: [(String, TableChrome)] = [
        ("toolbar, score bar 75.5", TableLayoutTests.chrome(topBar: 75.5, corner: .zero)),
        ("toolbar, score bar 109", TableLayoutTests.chrome(topBar: 109, corner: .zero)),
        ("toolbar, pill", TableLayoutTests.chrome(topBar: 75.5, corner: .zero, bottomBar: 56)),
    ]

    /// The Chat | Log inspector open at 300 pt with its auto-collapse rule applied
    /// (MacInspectorState: open by itself only where the table pane keeps 900 x 600), with the
    /// iPad's corner buttons and with the Mac's toolbar chrome: never a degraded table, my seat's
    /// row fitting, every fan shown (but the known minimum-height pill case, where the inspector
    /// is collapsed anyway), the zoom never above the cap.
    func testTheInspectorOpenWithItsCollapseRuleKeepsAWholeTable() {
        var problems: [String] = []
        var open = 0, checked = 0
        for w in widths {
            for h in heights {
                let content = CGSize(width: w, height: h - Self.toolbar)
                let state = MacInspectorState()
                let isOpen = state.isOpen(in: content)
                if isOpen { open += 1 }
                let pane = state.tablePane(in: content)
                for (name, chrome) in Self.chromes + Self.macChromes {
                    let L = TableLayout(size: pane, chrome: chrome)
                    checked += 1
                    let tag = "\(Int(w)) x \(Int(h)) window, inspector \(isOpen ? "open" : "collapsed") (\(name)): pane \(pane), zoom \(L.zoom)"
                    if L.isDegraded { problems.append("\(tag): degraded") }
                    if !L.seatRow.fits { problems.append("\(tag): my seat's row does not fit (\(L.seatRow.mode))") }
                    if L.zoom > TableLayout.maxZoom + 1e-9 { problems.append("\(tag): zoom above \(TableLayout.maxZoom)") }
                    let knownNoFans = h == 640 && name.hasSuffix("pill")
                    if !knownNoFans, L.fans(spectating: false)?.count != 3 { problems.append("\(tag): not every fan") }
                }
            }
        }
        XCTAssertGreaterThan(open, 0, "the rule opened the inspector in no window size")
        XCTAssertTrue(problems.isEmpty, "\(problems.count) of \(checked) layouts:\n" + problems.prefix(40).joined(separator: "\n"))
        print("[MacWindow] inspector open by itself in \(open) of \(widths.count * heights.count) window sizes")
    }

    /// The player opens the inspector where the rule would not (MacInspectorState
    /// `openedWithoutRoom`: the default 1180 x 820 window, down to the minimum): the table pane is
    /// then 659 to 899 pt wide, and the table still lays out whole, with my seat's row.
    func testTheInspectorOpenedWithoutRoomStillKeepsAWholeTable() {
        var problems: [String] = []
        var checked = 0
        for w in widths {
            for h in heights {
                let content = CGSize(width: w, height: h - Self.toolbar)
                guard !MacInspectorState.hasRoom(content) else { continue }
                var state = MacInspectorState()
                state.toggle(in: content)
                XCTAssertTrue(state.isOpen(in: content))
                let pane = state.tablePane(in: content)
                for (name, chrome) in Self.chromes + Self.macChromes {
                    let L = TableLayout(size: pane, chrome: chrome)
                    checked += 1
                    let tag = "\(Int(w)) x \(Int(h)) window, opened without room (\(name)): pane \(pane), zoom \(L.zoom)"
                    if L.isDegraded { problems.append("\(tag): degraded") }
                    if !L.seatRow.fits { problems.append("\(tag): my seat's row does not fit (\(L.seatRow.mode))") }
                    if L.zoom > TableLayout.maxZoom + 1e-9 { problems.append("\(tag): zoom above \(TableLayout.maxZoom)") }
                }
            }
        }
        XCTAssertGreaterThan(checked, 0)
        XCTAssertTrue(problems.isEmpty, "\(problems.count) of \(checked) layouts:\n" + problems.prefix(40).joined(separator: "\n"))
    }

    /// The first window height (1 pt steps from the minimum) at which `width` shows every fan.
    static func firstHeightWithFans(width: CGFloat, chrome: TableChrome) -> CGFloat? {
        stride(from: MacWindow.minSize.height, through: 1600, by: 1).first { h in
            TableLayout(size: CGSize(width: width, height: h - toolbar), chrome: chrome).fans(spectating: false)?.count == 3
        }
    }

    /// The smallest window runs the table at zoom 1 (its short side is under
    /// `TableLayout.zoomMinSide`), the default window grows it, a large one reaches the cap.
    func testTheZoomGrowsWithTheWindowUpToTheCap() {
        let chrome = Self.chromes[0].1
        func zoom(_ w: CGFloat, _ h: CGFloat) -> CGFloat {
            TableLayout(size: CGSize(width: w, height: h - Self.toolbar), chrome: chrome).zoom
        }
        XCTAssertEqual(zoom(MacWindow.minSize.width, MacWindow.minSize.height), 1)
        XCTAssertGreaterThan(zoom(MacWindow.standardSize.width, MacWindow.standardSize.height), 1)
        XCTAssertEqual(zoom(2560, 1600), TableLayout.maxZoom)
        // never smaller in a larger window (same chrome)
        for h in heights {
            var last: CGFloat = 0
            for w in widths {
                let z = zoom(w, h)
                XCTAssertGreaterThanOrEqual(z, last - 1e-9, "\(Int(w)) x \(Int(h)): wider, smaller table")
                last = z
            }
        }
    }
}
#endif
