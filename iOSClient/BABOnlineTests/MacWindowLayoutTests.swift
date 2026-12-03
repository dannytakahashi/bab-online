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

    // MARK: - Mac PR4: maxTablePane and the zoom ceiling (plan §3.6)

    /// The chrome `TableLayout.macMaxTablePane` is given for: no insets, no pill, the zoom's top
    /// bar (any measured score bar up to `zoomTopBar` zooms the same).
    static let capChrome = TableLayoutTests.chrome(topBar: 75.5, corner: .zero)

    /// The pane of the default window's shape (`MacWindow.standardSize` less the toolbar) at
    /// which the table reaches `maxZoom`: the least height (1 pt steps, the width in proportion)
    /// past the last one still under it. A cap of that shape keeps the landscape table the Mac
    /// opens with (a cap from each side's least size alone, 700 x 919, would draw an iPad
    /// portrait table in the middle of a wide window).
    static func findMaxTablePane(chrome: TableChrome = capChrome) -> CGSize {
        let aspect = MacWindow.standardSize.width / (MacWindow.standardSize.height - toolbar)
        func pane(_ h: Int) -> CGSize { CGSize(width: (CGFloat(h) * aspect).rounded(), height: CGFloat(h)) }
        let last = (600...2000).last { TableLayout(size: pane($0), chrome: chrome).zoom < TableLayout.maxZoom } ?? 599
        return pane(last + 1)
    }

    func testTheMacsMaxTablePaneIsWhereTheZoomReachesTheCap() {
        let found = Self.findMaxTablePane()
        print("[MacWindow] maxTablePane found \(found), set \(TableLayout.macMaxTablePane)")
        XCTAssertEqual(found, TableLayout.macMaxTablePane, "re-measure TableLayout.macMaxTablePane")
        let cap = TableLayout.macMaxTablePane
        XCTAssertEqual(TableLayout(size: cap, chrome: Self.capChrome).zoom, TableLayout.maxZoom, "the cap itself reaches the zoom cap")
        XCTAssertEqual(TableLayout.platformMaxTablePane, cap, "the Mac's table is capped")
        // the cap with this chrome is the cap itself
        var c = Self.capChrome
        c.maxTablePane = cap
        XCTAssertEqual(TableLayout.tablePane(for: CGSize(width: 5000, height: 5000), chrome: c), cap)
    }

    /// The inspector's three states: closed by the player, PR3's auto-collapse rule, and opened
    /// by the player where the rule would not (300 pt with its separator).
    static func inspectorStates(_ content: CGSize) -> [(String, CGSize)] {
        var opened = MacInspectorState()
        if !opened.isOpen(in: content) { opened.toggle(in: content) }
        let rule = MacInspectorState()
        return [("inspector closed", MacInspectorState.tablePane(content: content, open: false)),
                ("inspector \(rule.isOpen(in: content) ? "open" : "collapsed") by the rule", rule.tablePane(in: content)),
                ("inspector opened", opened.tablePane(in: content))]
    }

    /// The Mac's chromes with the cap (and `ceiling`): the score bar at its usual and tallest,
    /// the pill, a disconnect banner taller than the reserve.
    static func cappedChromes(ceiling: CGFloat?) -> [(String, TableChrome)] {
        var banner = TableLayoutTests.chrome(topBar: 75.5, corner: .zero)
        banner.banner = 94
        return (macChromes + [("toolbar, banner 94", banner)]).map { name, chrome in
            var c = chrome
            c.maxTablePane = TableLayout.macMaxTablePane
            c.zoomCeiling = ceiling
            return (name, c)
        }
    }

    /// Every window size, the inspector closed, by the rule and opened, every ceiling and the cap:
    /// never a degraded table, my seat's row fitting, every fan (but the known 640 pill case), the
    /// zoom never above the ceiling and the cap's, the cap never shrinking the table (the zoom
    /// as the whole pane's, under the same ceiling), the table's part of the pane inside the
    /// pane and centred, and everything the table draws inside it.
    func testTheCappedTableWithEveryCeilingIsWholeInEveryWindow() {
        var problems: [String] = []
        var checked = 0, capped = 0, belowAuto = 0
        var zoomsByCeiling: [String: (CGFloat, CGFloat)] = [:]
        for w in widths {
            for h in heights {
                let content = CGSize(width: w, height: h - Self.toolbar)
                for (state, pane) in Self.inspectorStates(content) {
                    for ceiling in [nil, 1.0, 1.2, 1.4] as [CGFloat?] {
                        for (name, chrome) in Self.cappedChromes(ceiling: ceiling) {
                            let L = TableLayout(size: pane, chrome: chrome)
                            var whole = chrome
                            whole.maxTablePane = nil
                            let W = TableLayout(size: pane, chrome: whole)
                            var auto = whole
                            auto.zoomCeiling = nil
                            let A = TableLayout(size: pane, chrome: auto)
                            checked += 1
                            if L.tablePane != pane { capped += 1 }
                            let key = ceiling.map { "\($0)" } ?? "auto"
                            let r = zoomsByCeiling[key] ?? (9, 0)
                            zoomsByCeiling[key] = (min(r.0, L.zoom), max(r.1, L.zoom))
                            let tag = "\(Int(w)) x \(Int(h)) window, \(state), ceiling \(key) (\(name)): pane \(pane), table \(L.tablePane), zoom \(L.zoom)"
                            if L.isDegraded { problems.append("\(tag): degraded") }
                            if !L.seatRow.fits { problems.append("\(tag): my seat's row does not fit (\(L.seatRow.mode))") }
                            if L.zoom > TableLayout.maxZoom + 1e-9 { problems.append("\(tag): zoom above \(TableLayout.maxZoom)") }
                            if let c = ceiling, L.zoom > c + 1e-9 { problems.append("\(tag): zoom above the ceiling") }
                            if L.zoom > A.zoom + 1e-9 { problems.append("\(tag): zoom above the automatic \(A.zoom)") }
                            if L.zoom < W.zoom - 1e-9 { problems.append("\(tag): the cap shrank the table (whole pane \(W.zoom))") }
                            if L.zoom < A.zoom - 1e-9 { belowAuto += 1 }
                            // every fan, but the known 640 pill case and while a disconnect banner shows
                            // (the fans keep off it, `bannerRect`: there no fewer than the whole pane's)
                            let fans = L.fans(spectating: false)?.count ?? 0
                            let knownNoFans = h == 640 && name.hasSuffix("pill")
                            if name.hasSuffix("banner 94") {
                                if fans < W.fans(spectating: false)?.count ?? 0 { problems.append("\(tag): fewer fans than the whole pane's") }
                            } else if !knownNoFans, fans != 3 {
                                problems.append("\(tag): not every fan")
                            }
                            let t = L.tableRect
                            if t.minX < -0.01 || t.minY < -0.01 || t.maxX > pane.width + 0.01 || t.maxY > pane.height + 0.01 {
                                problems.append("\(tag): table rect \(t) outside the pane")
                            }
                            if abs(t.midX - pane.width / 2) > 0.01 || abs(t.midY - pane.height / 2) > 0.01 {
                                problems.append("\(tag): table rect \(t) not centred")
                            }
                            // what the table draws: the safe rect, every seat, my hand's top, the fans
                            var drawn = [L.window(L.safeRect)]
                            for rel in [Positions.RelativePosition.top, .left, .right, .bottom] {
                                drawn.append(L.window(L.seatFootprint(rel)))
                                drawn.append(L.window(L.trickRect(rel)))
                            }
                            drawn += (L.fans(spectating: false) ?? [:]).values.map(L.window)
                            for d in drawn where !t.insetBy(dx: -0.5, dy: -0.5).contains(d) {
                                problems.append("\(tag): \(d) outside the table rect \(t)")
                                break
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(capped, 0, "the cap never applied")
        let kinds = Dictionary(grouping: problems) { $0.components(separatedBy: "): ").last?.components(separatedBy: " (").first ?? "" }
        XCTAssertTrue(problems.isEmpty, "\(problems.count) of \(checked) layouts (\(kinds.mapValues(\.count))):\n"
                      + kinds.values.flatMap { $0.prefix(8) }.joined(separator: "\n"))
        print("[MacWindow] capped sweep: \(checked) layouts, \(capped) capped, \(belowAuto) under the automatic zoom by the ceiling; zoom by ceiling \(zoomsByCeiling.sorted { $0.key < $1.key })")
    }

    /// The ceiling is the player's: at each step from 1.0 to 1.4 the zoom is at most the step and
    /// the automatic zoom, and it is exactly min(auto, ceiling) wherever the table keeps its
    /// shape there (the default window and a large one).
    func testTheZoomCeilingIsMinOfAutoAndTheCeiling() {
        for (w, h) in [(1180, 820), (1728, 1117), (2560, 1440), (960, 640)] as [(CGFloat, CGFloat)] {
            let pane = CGSize(width: w, height: h - Self.toolbar)
            var chrome = Self.capChrome
            chrome.maxTablePane = TableLayout.macMaxTablePane
            let auto = TableLayout(size: pane, chrome: chrome).zoom
            var steps: [String] = []
            for i in 0...8 {
                let ceiling = 1 + TableLayout.zoomStep * CGFloat(i)
                chrome.zoomCeiling = ceiling
                let z = TableLayout(size: pane, chrome: chrome).zoom
                XCTAssertEqual(z, min(auto, ceiling), accuracy: 1e-9, "\(Int(w)) x \(Int(h)) window, ceiling \(ceiling)")
                steps.append(String(format: "%.2f", z))
            }
            print("[MacWindow] \(Int(w)) x \(Int(h)): auto \(auto), ceilings 1.00...1.40 -> \(steps.joined(separator: " "))")
        }
        // a ceiling off the grid or out of range is clamped down to a step
        XCTAssertEqual(TableLayout.zoomStart(TableChrome(zoomCeiling: 1.23)), 1.2, accuracy: 1e-9)
        XCTAssertEqual(TableLayout.zoomStart(TableChrome(zoomCeiling: 0.5)), 1)
        XCTAssertEqual(TableLayout.zoomStart(TableChrome(zoomCeiling: 3)), TableLayout.maxZoom)
        XCTAssertEqual(TableLayout.zoomStart(TableChrome(zoomCeiling: 1.4)), TableLayout.maxZoom)
        XCTAssertEqual(TableLayout.zoomStart(TableChrome()), TableLayout.maxZoom)
    }

    /// The View menu's table-size commands reach the table (PR4 integration): the store the menu
    /// drives (TableZoomCeilingStore: Cmd-− from the zoom shown, Cmd-+, Cmd-0) gives the ceiling
    /// GameContainerView puts in its chrome, and the layout's zoom follows it step by step.
    @MainActor
    func testTheTableSizeCommandsDriveTheEffectiveZoom() throws {
        let suite = "MacWindowLayoutTests.tableSize.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TableZoomCeilingStore(defaults: defaults)
        let pane = CGSize(width: 1728, height: 1117 - Self.toolbar)
        func zoom() -> CGFloat {
            var chrome = Self.capChrome
            chrome.maxTablePane = TableLayout.macMaxTablePane
            chrome.zoomCeiling = store.ceiling.value
            return TableLayout(size: pane, chrome: chrome).zoom
        }
        XCTAssertEqual(zoom(), TableLayout.maxZoom, accuracy: 1e-9, "automatic: the cap at 1728 x 1117")
        store.smaller(shown: zoom())
        XCTAssertEqual(zoom(), 1.35, accuracy: 1e-9, "Cmd-− steps down from the zoom shown")
        store.smaller(shown: zoom())
        store.smaller(shown: zoom())
        XCTAssertEqual(zoom(), 1.25, accuracy: 1e-9)
        XCTAssertEqual(TableZoomCeiling.load(from: defaults).value ?? 0, 1.25, accuracy: 1e-9, "the ceiling is saved")
        store.larger()
        XCTAssertEqual(zoom(), 1.3, accuracy: 1e-9, "Cmd-+ one step up")
        store.actualSize()
        XCTAssertTrue(store.ceiling.isAutomatic)
        XCTAssertEqual(zoom(), TableLayout.maxZoom, accuracy: 1e-9, "Cmd-0: automatic again")
        // down to 1.0, where Smaller has nothing left to do
        for _ in 0..<12 { store.smaller(shown: zoom()) }
        XCTAssertEqual(zoom(), 1, accuracy: 1e-9)
        XCTAssertFalse(store.ceiling.canShrink(shown: zoom()))
    }

    /// In a window past the cap the table keeps the cap's layout, centred: the same zoom, hand,
    /// trick cards and seat mode, every seat at the same distance from the centre.
    func testALargeWindowKeepsTheCapsTableCentred() {
        var chrome = Self.capChrome
        chrome.maxTablePane = TableLayout.macMaxTablePane
        let cap = TableLayout(size: TableLayout.macMaxTablePane, chrome: chrome)
        for (w, h) in [(2560, 1600), (2560, 1440), (3008, 1692), (2200, 1600)] as [(CGFloat, CGFloat)] {
            let pane = CGSize(width: w, height: h - Self.toolbar)
            let L = TableLayout(size: pane, chrome: chrome)
            let tag = "\(Int(w)) x \(Int(h))"
            XCTAssertEqual(L.tablePane, TableLayout.macMaxTablePane, tag)
            XCTAssertEqual(L.paneSize, pane, tag)
            XCTAssertEqual(L.size.width, pane.width / L.zoom, accuracy: 1e-9, tag)
            XCTAssertEqual(L.zoom, cap.zoom, tag)
            XCTAssertEqual(L.handScale, cap.handScale, tag)
            XCTAssertEqual(L.trickScale, cap.trickScale, tag)
            XCTAssertEqual(L.mode, cap.mode, tag)
            for rel in [Positions.RelativePosition.top, .left, .right, .bottom] {
                XCTAssertEqual(L.seatAnchor(rel), cap.seatAnchor(rel), "\(tag) \(rel)")
            }
            // the felt runs to the pane: a card flies in from off the pane, not off the table
            XCTAssertGreaterThan(L.trickEntry(.left).x.magnitude, pane.width / L.zoom / 2, tag)
            // and in the pane's points the table sits in the middle
            XCTAssertEqual(L.window(L.safeRect).midX, pane.width / 2, accuracy: 0.01, tag)
        }
    }

    // MARK: - The score bar in the toolbar's principal slot (Mac PR4, kept only if the sweep allows)

    /// The score bar over the felt (its usual and tallest heights, the pill) against the score bar
    /// as a toolbar item (no top bar), each with the cap: in every window size and inspector
    /// state, the toolbar's table never smaller, never degraded, my seat's row fitting, every fan
    /// (but the known 640 pill case); and how much it gains.
    static func scoreBarComparison() -> (problems: [String], checked: Int, grew: Int, zoomGain: CGFloat, cardGain: CGFloat,
                                         feltGain: CGFloat, examples: [String]) {
        var problems: [String] = [], examples: [String] = []
        var checked = 0, grew = 0
        var zoomGain: CGFloat = 0, cardGain: CGFloat = 0, feltGain: CGFloat = 0
        let pairs: [(String, CGFloat, CGFloat)] = [("score bar 75.5", 75.5, 0), ("score bar 109", 109, 0), ("pill", 75.5, 56)]
        for w in Self.widths {
            for h in Self.heights {
                let content = CGSize(width: w, height: h - toolbar)
                for (state, pane) in inspectorStates(content) {
                    for (name, bar, pill) in pairs {
                        var a = TableLayoutTests.chrome(topBar: bar, corner: .zero, bottomBar: pill)
                        a.maxTablePane = TableLayout.macMaxTablePane
                        var b = TableLayoutTests.chrome(topBar: 0, corner: .zero, bottomBar: pill)
                        b.maxTablePane = TableLayout.macMaxTablePane
                        b.scoreBarInToolbar = true
                        let A = TableLayout(size: pane, chrome: a), B = TableLayout(size: pane, chrome: b)
                        checked += 1
                        let tag = "\(Int(w)) x \(Int(h)) window, \(state) (\(name)): pane \(pane), zoom \(A.zoom) -> \(B.zoom)"
                        if B.isDegraded { problems.append("\(tag): degraded") }
                        if !B.seatRow.fits { problems.append("\(tag): my seat's row does not fit") }
                        if B.zoom < A.zoom - 1e-9 { problems.append("\(tag): smaller table") }
                        if B.handScale < A.handScale - 1e-9 || B.trickScale < A.trickScale - 1e-9 { problems.append("\(tag): smaller cards") }
                        let knownNoFans = h == 640 && pill > 0
                        if !knownNoFans, B.fans(spectating: false)?.count != 3 { problems.append("\(tag): not every fan") }
                        let card = { (L: TableLayout) in TableLayout.cardSize.height * L.handScale * L.zoom }
                        if B.zoom > A.zoom + 1e-9 { grew += 1 }
                        zoomGain += B.zoom - A.zoom
                        cardGain += card(B) - card(A)
                        feltGain += bar
                        if [(1180, 820), (1440, 900), (1728, 1117), (2560, 1440), (960, 640)].contains(where: { $0.0 == Int(w) && $0.1 == Int(h) }),
                           name == "score bar 75.5", !state.hasSuffix("opened") {
                            examples.append("\(Int(w)) x \(Int(h)), \(state): zoom \(A.zoom) -> \(B.zoom), hand card \(Int(card(A))) -> \(Int(card(B))) pt, felt \(Int(pane.height - bar)) -> \(Int(pane.height)) pt")
                        }
                    }
                }
            }
        }
        return (problems, checked, grew, zoomGain / CGFloat(checked), cardGain / CGFloat(checked), feltGain / CGFloat(checked), examples)
    }

    func testTheScoreBarInTheToolbarSweep() {
        let r = Self.scoreBarComparison()
        print("[MacWindow] score bar in the toolbar: \(r.checked) layouts, \(r.problems.count) problems, larger table in \(r.grew); mean zoom +\(String(format: "%.3f", r.zoomGain)), mean hand card +\(String(format: "%.1f", r.cardGain)) pt, mean felt +\(String(format: "%.1f", r.feltGain)) pt")
        for e in r.examples { print("[MacWindow]   \(e)") }
        // the owner's sizes, the inspector as the rule leaves it, the usual score bar
        for (w, h) in [(960, 640), (1180, 820), (1440, 900), (1728, 1117), (2560, 1440)] as [(CGFloat, CGFloat)] {
            let content = CGSize(width: w, height: h - Self.toolbar)
            let pane = MacInspectorState().tablePane(in: content)
            var a = TableLayoutTests.chrome(topBar: 75.5, corner: .zero)
            a.maxTablePane = TableLayout.macMaxTablePane
            var b = TableLayoutTests.chrome(topBar: 0, corner: .zero)
            b.maxTablePane = TableLayout.macMaxTablePane
            b.scoreBarInToolbar = true
            let A = TableLayout(size: pane, chrome: a), B = TableLayout(size: pane, chrome: b)
            print("[MacWindow]   \(Int(w)) x \(Int(h)) (pane \(Int(pane.width)) x \(Int(pane.height))): zoom \(A.zoom) -> \(B.zoom), hand card \(Int(145 * A.handScale * A.zoom)) -> \(Int(145 * B.handScale * B.zoom)) pt, felt \(Int(pane.height - 75.5)) -> \(Int(pane.height)) pt")
        }
        let kinds = Dictionary(grouping: r.problems) { $0.components(separatedBy: "): ").last ?? "" }
        print("[MacWindow] score bar in the toolbar problems: \(kinds.mapValues(\.count))")
        for p in kinds.values.flatMap({ $0.prefix(5) }) { print("[MacWindow]   \(p)") }
        // the switch stays on only while the sweep allows it (plan §3.3): no degraded table, no
        // smaller one, and a larger one somewhere
        if MacScoreBar.enabled {
            XCTAssertTrue(r.problems.isEmpty, "the toolbar's score bar degrades \(r.problems.count) layouts: turn MacScoreBar.enabled off\n"
                          + r.problems.prefix(20).joined(separator: "\n"))
            XCTAssertGreaterThan(r.grew, 0, "the table gains nothing from the score in the toolbar")
        }
    }
}
#endif
