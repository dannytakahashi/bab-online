#if os(macOS)
import XCTest
import AppKit
import SpriteKit
import SwiftUI
import Metal
@testable import BAB_Online

/// The Mac table at the window sizes the owner looks at (Mac PR4, plan §3.6): the toolbar's
/// score fitting the toolbar in every window, and a contact sheet of the table at 960 x 640,
/// 1180 x 820, 1728 x 1117 and 2560 x 1440 with the game log inspector closed and open. The
/// sheet is drawn here, offscreen (no window on a screen, no screen capture): each table is
/// the app's GameSKScene for the `trick-mid-lead3` fixture rendered through SKRenderer at the
/// pane's size with the Mac's chrome (the cap, the score in the toolbar), under a drawing of
/// the toolbar (the window controls, Exit, the title, the real `ScoreToolbarContent` in the
/// principal slot, the trailing items) and of the inspector; the table's part of the pane
/// (`TableLayout.tableRect`) is outlined where the cap applies. The SwiftUI over the felt (my
/// seat's row, the bid panel) is not drawn. The PNG goes to `BAB_TABLE_SHEET` (a path, through
/// the runner's `TEST_RUNNER_BAB_TABLE_SHEET`), else to the temporary folder.
@MainActor
final class MacTableSizesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        OpponentHandNode.avatarLoader = StubAvatarLoader()
    }

    static let windows: [CGSize] = [CGSize(width: 960, height: 640), CGSize(width: 1180, height: 820),
                                    CGSize(width: 1728, height: 1117), CGSize(width: 2560, height: 1440)]

    // MARK: - The toolbar's score fits

    /// The longest of each part: a 4-digit negative score, the top bore level and the bids it
    /// comes with (the level is the bid's own word: "4B/13"), two-digit tricks, and names cut
    /// to their column.
    static func worstSide(team: Int) -> ScoreToolbarModel.Side {
        ScoreToolbarModel.Side(names: ScoreBarView.SideNames(first: "Bartholomew_Higgins_the_Third", second: "Christopher_Columbus"),
                               score: -1240, team: team, level: "4B", bids: "4B/13", tricks: ScoreBarView.tricksText(13, of: 13))
    }

    /// No bore, the longest bids.
    static func worstPlainSide(team: Int) -> ScoreToolbarModel.Side {
        ScoreToolbarModel.Side(names: ScoreBarView.SideNames(first: "Bartholomew_Higgins_the_Third", second: "Christopher_Columbus"),
                               score: -1240, team: team, level: nil, bids: "13/13", tricks: ScoreBarView.tricksText(13, of: 13))
    }

    private func fitting<V: View>(_ view: V) -> CGSize {
        let host = NSHostingView(rootView: view.fixedSize())
        return host.fittingSize
    }

    func testTheToolbarScoreFitsEveryWindow() {
        for window in Self.windows + [CGSize(width: 1024, height: 700), CGSize(width: 1440, height: 900)] {
            let width = ScoreToolbarContent.width(windowWidth: window.width)
            let tag = "\(Int(window.width)) wide window"
            XCTAssertLessThanOrEqual(width + ScoreToolbarContent.othersWidth, max(window.width, ScoreToolbarContent.minWidth + ScoreToolbarContent.othersWidth), tag)
            // a team game: each side's second line fits its lines whole, in the item's one type size
            let model = ScoreToolbarModel(mine: Self.worstSide(team: 1), theirs: Self.worstPlainSide(team: 2), solo: nil,
                                          trump: Card.from(["suit": "joker", "rank": "HI"]), hand: 13, hasScorecard: true)
            let l = ScoreToolbarContent.teamLayout(model, width: width)
            XCTAssertGreaterThan(l.slot, 40, "\(tag): a 4-digit score's slot")
            XCTAssertGreaterThanOrEqual(l.scale.size, ScoreToolbarContent.minSize, tag)
            for side in [model.mine, model.theirs] {
                let line = ScoreToolbarContent.detailsWidth(side, form: l.form, scale: l.scale)
                XCTAssertLessThanOrEqual(line, l.lines, "\(tag): the second line (\(line) pt, \(l.form), \(l.scale.size) pt) in \(l.lines) pt")
            }
            // the names keep both names and the "/" in the column, at the item's size
            for names in [l.namesMine, l.namesTheirs] {
                XCTAssertTrue(names.contains("/"), "\(tag): \(names)")
                XCTAssertLessThanOrEqual(l.scale.measure(names), l.lines, "\(tag): \(names)")
            }
            // Get Your Bid: three players
            let solo = [1, 2, 3].map { ScoreBarView.SoloColumn(position: $0, name: "Bartholomew", score: -128, bid: "13", won: 13, mine: $0 == 1) }
            let sl = ScoreToolbarContent.soloLayout(solo, trump: model.trump, width: width)
            XCTAssertTrue(sl.linesFit, "\(tag): Get Your Bid's lines at \(sl.scale.size) pt in \(sl.lines) pt")
            for c in solo {
                XCTAssertLessThanOrEqual(ScoreToolbarContent.soloLineWidth(c, compact: sl.compact, icon: sl.icon, scale: sl.scale), sl.lines, tag)
            }
            for (c, name) in zip(solo, sl.names) {
                XCTAssertLessThanOrEqual(sl.scale.measure(name, strong: c.mine), sl.lines, "\(tag): \(name)")
            }
            // the whole item: its width, two lines in the toolbar's height
            let item = fitting(ScoreToolbarContent(model: model, width: width))
            XCTAssertEqual(item.width, width, accuracy: 0.5, tag)
            XCTAssertLessThanOrEqual(item.height, ScoreToolbarContent.maxHeight, tag)
            let largest = ScoreToolbarContent.TypeScale(size: ScoreToolbarContent.sizes[0])
            let twoLines = fitting(VStack(spacing: ScoreToolbarContent.lineGap) {
                Text("ann/cat").font(Font(largest.text))
                ScoreToolbarContent.details(Self.worstSide(team: 1), form: .full, mine: true, scale: largest)
            })
            XCTAssertLessThanOrEqual(twoLines.height, ScoreToolbarContent.maxHeight, "\(tag): the two lines are \(twoLines.height) pt")
            print("[MacTable] \(tag): score item \(Int(width)) pt at \(l.scale.size) pt, lines \(Int(l.lines)) pt (\(l.form)), Get Your Bid \(Int(sl.lines)) pt at \(sl.scale.size) pt, two lines \(twoLines.height) pt")
        }
    }

    /// `detailsWidth` (which picks the size and the line's form) is the drawn line's width.
    func testTheMeasuredSecondLineIsTheDrawnOne() {
        var sides = [Self.worstSide(team: 1), Self.worstPlainSide(team: 2), ScoreToolbarRenderTests.cases[0].model.mine,
                     ScoreToolbarRenderTests.cases[1].model.theirs, ScoreToolbarRenderTests.cases[4].model.mine]
        var separate = Self.worstPlainSide(team: 1)
        separate.level = "B"
        separate.bids = nil
        sides.append(separate)
        for side in sides {
            for size in ScoreToolbarContent.sizes + [ScoreToolbarContent.minSize] {
                let t = ScoreToolbarContent.TypeScale(size: size)
                for form in [ScoreToolbarContent.DetailsForm.full, .compact] {
                    for mine in [true, false] {
                        let drawn = fitting(ScoreToolbarContent.details(side, form: form, mine: mine, scale: t)).width
                        XCTAssertEqual(drawn, ScoreToolbarContent.detailsWidth(side, form: form, scale: t), accuracy: 2,
                                       "\(side.bids ?? "-") \(side.tricks) \(form) at \(size) pt")
                    }
                }
            }
        }
    }

    func testTheScoreModelReadsTheStore() throws {
        let h = ReplayHarness()
        h.store.apply(.snapshot(try T.snapshot("trick-mid-lead3"), .rejoin, hints: nil))
        let m = ScoreToolbarModel.from(h.store)
        XCTAssertNil(m.solo)
        XCTAssertEqual(m.mine.score, h.store.teamScore)
        XCTAssertEqual(m.theirs.score, h.store.oppScore)
        XCTAssertEqual(m.mine.team, Positions.getTeamNumber(h.store.viewPosition))
        XCTAssertEqual(m.theirs.team, 3 - m.mine.team)
        XCTAssertEqual(m.mine.bids, h.store.teamBids)
        XCTAssertEqual(m.hand, h.store.currentHand)
        XCTAssertEqual(m.trump, h.store.trump)
        XCTAssertNotNil(m.mine.names, "the fixture's names")
        XCTAssertTrue(MacScoreBar.inToolbar, "the Mac's score is a toolbar item (MacScoreBar.enabled)")
    }

    // MARK: - The contact sheet

    /// The Mac's chrome at the table: no corner buttons (toolbar items), the score in the
    /// toolbar (or the score bar's usual 75.5 pt over the felt), the cap.
    static var macChrome: TableChrome {
        var c = TableChrome(topBar: MacScoreBar.inToolbar ? 0 : 75.5)
        c.maxTablePane = TableLayout.platformMaxTablePane
        c.scoreBarInToolbar = MacScoreBar.inToolbar
        return c
    }

    /// The scene for `pane`, the fixture applied, rendered at 2x through SKRenderer (the camera's
    /// zoom applied, as the SKView draws it).
    private func renderTable(pane: CGSize, chrome: TableChrome) throws -> (CGImage, TableLayout, ScoreToolbarModel) {
        let h = ReplayHarness()
        let scene = GameSKScene(size: pane)
        scene.animator = InstantAnimator()
        scene.chrome = chrome
        scene.configure(gameState: h.store, actions: h.actions)
        let view = SKView(frame: CGRect(origin: .zero, size: pane))
        scene.didMove(to: view)
        h.store.apply(.snapshot(try T.snapshot("trick-mid-lead3"), .rejoin, hints: nil))
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let k: CGFloat = 2
        let pw = Int(pane.width * k), ph = Int(pane.height * k)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pw, height: ph, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: desc))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        let renderer = SKRenderer(device: device)
        renderer.scene = scene
        // `.resizeFill` would resize the scene to the pixel viewport: `.fill` scales it to 2x
        let mode = scene.scaleMode
        scene.scaleMode = .fill
        defer { scene.scaleMode = mode }
        let queue = try XCTUnwrap(device.makeCommandQueue())
        for _ in 0..<2 {
            let buffer = try XCTUnwrap(queue.makeCommandBuffer())
            renderer.update(atTime: CACurrentMediaTime())
            renderer.render(withViewport: CGRect(x: 0, y: 0, width: pw, height: ph), commandBuffer: buffer, renderPassDescriptor: pass)
            buffer.commit()
            buffer.waitUntilCompleted()
        }
        var bytes = [UInt8](repeating: 0, count: pw * ph * 4)
        texture.getBytes(&bytes, bytesPerRow: pw * 4, from: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0)
        let ctx = try XCTUnwrap(CGContext(data: &bytes, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        let image = try XCTUnwrap(ctx.makeImage())
        XCTAssertEqual(scene.layout, TableLayout(size: pane, chrome: chrome))
        return (image, scene.layout, .from(h.store))
    }

    /// The window's toolbar as drawn on the sheet: the window controls, Exit, the title, the
    /// score item in the middle, the trailing items.
    private struct ToolbarDrawing: View {
        let width: CGFloat
        let model: ScoreToolbarModel
        /// The score's width and place (over the table pane's centre with the inspector open).
        let placement: MacScorePlacement

        var body: some View {
            ZStack {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Circle().fill(Color(red: 1, green: 0.37, blue: 0.34))
                        Circle().fill(Color(red: 1, green: 0.74, blue: 0.18))
                        Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25))
                    }
                    .frame(width: 52, height: 12)
                    Label("Exit", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.callout)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                    Text("BAB Online").font(.headline)
                    Spacer()
                    HStack(spacing: 14) {
                        Image(systemName: "mic.slash.fill")
                        Image(systemName: "sidebar.right")
                        Image(systemName: "lightbulb")
                        Image(systemName: "graduationcap")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .padding(.horizontal, 14)
                .foregroundStyle(.white)
                if MacScoreBar.inToolbar {
                    ScoreToolbarContent(model: model, width: placement.width)
                        .padding(.trailing, placement.trailingPad)
                }
            }
            .frame(width: width, height: MacWindowLayoutTests.toolbar)
            .background(Color(white: 0.17))
        }
    }

    /// The inspector as drawn on the sheet: the game log's header (one stream) over a few rows.
    private struct InspectorDrawing: View {
        let height: CGFloat

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 0) {
                    Text("Game Log").font(.headline)
                    Spacer()
                    Image(systemName: "speaker.wave.2.fill")
                }
                ForEach(0..<6, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.08)).frame(height: i % 2 == 0 ? 18 : 30)
                }
                Spacer()
            }
            .foregroundStyle(.white)
            .padding(12)
            .frame(width: MacInspectorState.width, height: height)
            .background(Theme.surface)
        }
    }

    private func image<V: View>(_ view: V) throws -> CGImage {
        let r = ImageRenderer(content: view)
        r.scale = 2
        return try XCTUnwrap(r.cgImage)
    }

    func testTheTableSizesContactSheet() throws {
        let scale: CGFloat = 0.6, gap: CGFloat = 40, label: CGFloat = 44
        struct Tile { let window: CGSize; let open: Bool; let pane: CGSize; let table: CGImage; let layout: TableLayout
                      let toolbar: CGImage; let inspector: CGImage?; let title: String }
        var tiles: [[Tile]] = []
        for window in Self.windows {
            let content = CGSize(width: window.width, height: window.height - MacWindowLayoutTests.toolbar)
            var row: [Tile] = []
            for open in [false, true] {
                var state = MacInspectorState(closedByPlayer: !open)
                if open && !state.isOpen(in: content) { state.toggle(in: content) }
                XCTAssertEqual(state.isOpen(in: content), open)
                let pane = state.tablePane(in: content)
                let (table, layout, model) = try renderTable(pane: pane, chrome: Self.macChrome)
                XCTAssertFalse(layout.isDegraded)
                XCTAssertTrue(layout.seatRow.fits)
                let ruleOpens = MacInspectorState().isOpen(in: content)
                let how = open ? (ruleOpens ? "inspector open (the rule opens it)" : "inspector opened by the player (the rule keeps it collapsed)")
                    : (ruleOpens ? "inspector closed by the player" : "inspector collapsed (the default here)")
                let capped = layout.tablePane != pane ? ", table capped at \(Int(layout.tablePane.width)) x \(Int(layout.tablePane.height))" : ""
                let title = "\(Int(window.width)) x \(Int(window.height)) window, \(how): pane \(Int(pane.width)) x \(Int(pane.height)), zoom \(String(format: "%.2f", layout.zoom)), hand card \(Int(145 * layout.handScale * layout.zoom)) pt\(capped)"
                row.append(Tile(window: window, open: open, pane: pane, table: table, layout: layout,
                                toolbar: try image(ToolbarDrawing(width: window.width, model: model,
                                                                   placement: .of(windowWidth: window.width, tablePaneWidth: pane.width))),
                                inspector: open ? try image(InspectorDrawing(height: content.height)) : nil, title: title))
                print("[MacTable] \(title)")
            }
            tiles.append(row)
        }
        let columnWidth = Self.windows.map(\.width).max()! * scale
        let width = gap + 2 * (columnWidth + gap)
        let height = gap + tiles.map { label + $0[0].window.height * scale + gap }.reduce(0, +)
        let px = 1.0 as CGFloat  // the sheet's pixels are points x scale
        let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(width * px), height: Int(height * px), bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(srgbRed: 0.93, green: 0.93, blue: 0.92, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var top = gap
        for row in tiles {
            for (c, tile) in row.enumerated() {
                let x0 = gap + CGFloat(c) * (columnWidth + gap)
                let w = tile.window.width * scale, h = tile.window.height * scale
                // labels above the tile (CoreGraphics' y runs up)
                let text = try image(Text(tile.title).font(.system(size: 13)).foregroundStyle(.black)
                    .frame(width: columnWidth, alignment: .leading).fixedSize(horizontal: false, vertical: true))
                let th = CGFloat(text.height) / 2
                ctx.draw(text, in: CGRect(x: x0, y: height - top - th, width: CGFloat(text.width) / 2, height: th))
                let winTop = height - top - label
                // the window: toolbar, the table pane, the inspector
                ctx.draw(tile.toolbar, in: CGRect(x: x0, y: winTop - MacWindowLayoutTests.toolbar * scale, width: w,
                                                  height: MacWindowLayoutTests.toolbar * scale))
                let paneRect = CGRect(x: x0, y: winTop - h, width: tile.pane.width * scale, height: tile.pane.height * scale)
                ctx.draw(tile.table, in: paneRect)
                if let inspector = tile.inspector {
                    ctx.setFillColor(CGColor(gray: 0.3, alpha: 1))
                    ctx.fill(CGRect(x: paneRect.maxX, y: paneRect.minY, width: MacInspectorState.separator * scale, height: paneRect.height))
                    ctx.draw(inspector, in: CGRect(x: paneRect.maxX + MacInspectorState.separator * scale, y: paneRect.minY,
                                                   width: MacInspectorState.width * scale, height: paneRect.height))
                }
                // the capped table's part of the pane
                if tile.layout.tablePane != tile.pane {
                    let t = tile.layout.tableRect
                    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.85, blue: 0.3, alpha: 0.9))
                    ctx.setLineWidth(2)
                    ctx.setLineDash(phase: 0, lengths: [8, 6])
                    ctx.stroke(CGRect(x: paneRect.minX + t.minX * scale, y: paneRect.maxY - t.maxY * scale,
                                      width: t.width * scale, height: t.height * scale))
                    ctx.setLineDash(phase: 0, lengths: [])
                }
                ctx.setStrokeColor(CGColor(gray: 0.2, alpha: 1))
                ctx.setLineWidth(1)
                ctx.stroke(CGRect(x: x0, y: winTop - h, width: w, height: h))
            }
            top += label + row[0].window.height * scale + gap
        }
        let sheet = try XCTUnwrap(ctx.makeImage())
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: sheet).representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 100_000)
        let env = ProcessInfo.processInfo.environment["BAB_TABLE_SHEET"]
        let url = URL(fileURLWithPath: env ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("mac-table-sizes.png"))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
        print("[MacTable] sheet \(Int(width)) x \(Int(height)) px -> \(url.path)")

        // the toolbars at full size (2x), one per window width, beside the sheet: the score item
        // is too small to read at the sheet's scale
        let bars = tiles.map { $0[0].toolbar }
        let bw = bars.map(\.width).max()!, bh = bars.map(\.height).reduce(0, +) + 16 * (bars.count + 1)
        let bctx = try XCTUnwrap(CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bctx.setFillColor(CGColor(srgbRed: 0.93, green: 0.93, blue: 0.92, alpha: 1))
        bctx.fill(CGRect(x: 0, y: 0, width: bw, height: bh))
        var y = bh
        for bar in bars {
            y -= 16 + bar.height
            bctx.draw(bar, in: CGRect(x: 0, y: y, width: bar.width, height: bar.height))
        }
        let barsURL = url.deletingPathExtension().appendingPathExtension("toolbars.png")
        try XCTUnwrap(NSBitmapImageRep(cgImage: try XCTUnwrap(bctx.makeImage())).representation(using: .png, properties: [:]))
            .write(to: barsURL)
        print("[MacTable] toolbars -> \(barsURL.path)")
    }
}
#endif
