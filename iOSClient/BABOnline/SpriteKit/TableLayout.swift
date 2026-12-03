import CoreGraphics
import Foundation

/// Safe-area insets of the table pane, in points.
struct TableInsets: Equatable {
    var top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat
    static let zero = TableInsets(top: 0, left: 0, bottom: 0, right: 0)
}

/// Every non-size input of the table layout, measured by GameContainerView
/// (zero in tests unless a test sets it).
struct TableChrome: Equatable {
    /// Insets of the SpriteView's pane.
    var safeArea: TableInsets = .zero
    /// Measured ScoreBar height (0 when hidden).
    var topBar: CGFloat = 0
    /// max(Leave, Log) measured size: an obstacle at both top corners, below the top bar.
    var cornerButton: CGSize = .zero
    /// The tutorial's round button in the trailing corner (owner 2026-11-21), as measured (zero:
    /// not shown). TableLayout.init places it under the log's button, or beside it where that
    /// keeps a bigger table (`tutorialPlacement`), and solves with `cornerTrailingExtra` for it.
    var tutorialButton: CGSize = .zero
    /// The trailing corner's extra room the solve keeps (set by TableLayout.init from
    /// `tutorialButton`): its height under the log's button, or its width beside it. Only that
    /// corner grows.
    var cornerTrailingExtra: CGSize = .zero
    /// Lazy / spectator pill height + 12 padding; 0 when hidden.
    var bottomBar: CGFloat = 0
    /// The active fold (division) region in scene coordinates (item 27); nil when none.
    var fold: CGRect? = nil
    /// System occlusions in scene coordinates (empty unless measured on a device).
    var occlusions: [CGRect] = []
    /// The disconnect banner's measured height while it shows (0 when hidden). Only the zoom
    /// reads it (a banner taller than `TableLayout.zoomBannerReserve` steps the zoom down while
    /// it shows); the solve never does.
    var banner: CGFloat = 0
    /// The largest pane the table is laid out in, in points (Mac PR4, plan §3.6): nil, the whole
    /// pane (iOS, so every iOS layout is exactly as before: `LayoutDigest`). On the Mac it is
    /// `TableLayout.macMaxTablePane`, the pane at which the zoom reaches `maxZoom`: a larger
    /// window keeps that table, centred in the felt (`TableLayout.tablePane(for:chrome:)`),
    /// instead of spreading the seats to its corners. Given for the pane with no insets, no
    /// bottom pill and the zoom's top bar (`zoomTopBar`); the layout adds what this chrome has
    /// beyond that.
    var maxTablePane: CGSize? = nil
    /// The player's ceiling on the automatic zoom (Mac PR4, plan §3.6, View > Table Size: 1.0 to
    /// `TableLayout.maxZoom` in `zoomStep`s; nil: none, the automatic zoom). The zoom is the
    /// largest that keeps the table's shape at or under it, so never above min(auto, ceiling).
    var zoomCeiling: CGFloat? = nil
    /// The score bar is a window toolbar item, not over the felt (Mac PR4's switch,
    /// `MacScoreBar.inToolbar`): the zoom is chosen with the measured top bar (0), not
    /// `zoomTopBar`, since no score bar can grow over the table mid-game.
    var scoreBarInToolbar: Bool = false
    /// My seat's row reserves the 44 pt voice button's slot (TableLayout+SeatRow.swift). False
    /// only where my mic goes to the iPhone Duo's vertical bar in this pose (owner 2026-12-02:
    /// `MicSpot.barHoldsMic`, the bar showing the table's controls below the accessibility text
    /// sizes), so the row hugs my hand at `seatRowGap` instead of sitting ~20 pt up beside an
    /// empty slot. Decided from the pose, never from whether voice is running, so the row never
    /// moves when voice connects or stops. Only the seat row reads it, and through it the zoom
    /// search's `keepsShape` and `tutorialPlacement` (both read `seatRow.fits` / `mode`); no pane
    /// with the bar zooms (under `zoomMinSide`) or has the corner tutorial button (a bar item).
    var seatRowVoice: Bool = true

    /// Every length times `k` (the pane's chrome in a zoomed table's scene units: k = 1 / zoom).
    func scaled(by k: CGFloat) -> TableChrome {
        func r(_ r: CGRect) -> CGRect { CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k) }
        let i = safeArea
        return TableChrome(safeArea: TableInsets(top: i.top * k, left: i.left * k, bottom: i.bottom * k, right: i.right * k),
                           topBar: topBar * k, cornerButton: CGSize(width: cornerButton.width * k, height: cornerButton.height * k),
                           tutorialButton: CGSize(width: tutorialButton.width * k, height: tutorialButton.height * k),
                           cornerTrailingExtra: CGSize(width: cornerTrailingExtra.width * k, height: cornerTrailingExtra.height * k),
                           bottomBar: bottomBar * k, fold: fold.map(r), occlusions: occlusions.map(r), banner: banner * k,
                           // pane-level inputs, never scaled (only TableLayout.init reads them)
                           maxTablePane: maxTablePane, zoomCeiling: zoomCeiling, scoreBarInToolbar: scoreBarInToolbar,
                           seatRowVoice: seatRowVoice)
    }
}

/// The table's layout: a pure function of the scene size and the chrome
/// (safe area, ScoreBar height, corner buttons, bottom pill, fold) that
/// places every seat, trick card, the hand, the history, the bid band and the
/// SwiftUI accessories so none of them intersect (roadmap item 25).
///
/// Scene coordinates: origin at the center, y up. The algorithm was first the
/// reference model `layout_ref.py` (see docs/ios-table-store.md, "Table
/// layout"); this file is the source of truth now. It searches the hand scale
/// s (1.0 ... 0.80) and the trick scale k (1.0 ... 0.70; 0.60 in a tabletop
/// split) for the first pair that fits; the bottom pill is honoured first and
/// dropped only when nothing fits with it.
///
/// Zoom (owner, 2026-11-12: "on the web client and iPad the default may be a
/// little small", "grow to fit"): on a pane whose short side is at least
/// `zoomMinSide` (an iPad, a large Stage Manager window; never a phone or the
/// Duo) the whole table grows by `zoom` (1.4 ... 1.05, the largest first) when
/// the same solve, run on the pane shrunk by it (size and chrome / zoom), still
/// gives today's table there: a full-size hand (s = 1), the same trick scale,
/// seat mode, seat-row form, bottom pill and fold handling, and the disconnect
/// banner keeps a clear spot wherever zoom 1 has one (`zoomBannerReserve` always,
/// a taller banner while it shows: `TableChrome.banner`). Nothing else gives
/// way, so a narrow window (Slide Over, a split, a small Stage Manager window)
/// keeps zoom 1, which is the layout of before, value for value.
/// The zoom is chosen for the pane with the chrome that changes during a game at
/// its tallest (`zoomChrome`: the score bar, 71 / 81 / 90 pt, and the corner
/// buttons), so it stays put through a game; only a role change (the bottom pill
/// of a spectator or a lazy player) or a banner taller than the reserve moves it.
/// Every output is in SCENE units (the shrunk pane, origin at the center): the
/// scene draws it through a camera at 1 / zoom (GameSKScene), so cards, seats,
/// names, bubbles, pips, history and every 8 pt gap grow together; `window(_:)`
/// maps scene rects to the pane's points for SwiftUI.
struct TableLayout: Equatable {
    enum SeatMode: Equatable { case row, raised }

    // MARK: constants (points)
    static let gap: CGFloat = 6                // G
    static let margin: CGFloat = 8             // M
    static let cardSize = CGSize(width: 100, height: 145)
    /// The largest hand scale the search tries (s = 1.0, 0.95 ... 0.80). Trick sprites
    /// are trickBase * k <= 0.8, so no card is ever drawn larger than `maxCardPoints`.
    static let maxHandScale: CGFloat = 1.0
    /// The largest card in scene units (a hand card at s = 1).
    static var maxCardPoints: CGSize { CGSize(width: cardSize.width * maxHandScale, height: cardSize.height * maxHandScale) }
    /// The largest table zoom (a hand card 140 x 203 pt on screen).
    static let maxZoom: CGFloat = 1.4
    /// The zoom search's step (1.4, 1.35 ... 1.05).
    static let zoomStep: CGFloat = 0.05
    /// The pane's short side from which the table may grow: every iPad full screen (the mini's
    /// 744), never a phone (440 at most) or the Duo (466 closed, 669 open).
    static let zoomMinSide: CGFloat = 700
    /// The largest on-screen card at `zoom`, in points: what CardTextureGenerator renders for
    /// (zoom 1 on a phone, which never zooms; `maxZoom` elsewhere).
    static func maxScreenCardPoints(zoom: CGFloat) -> CGSize {
        CGSize(width: maxCardPoints.width * zoom, height: maxCardPoints.height * zoom)
    }
    static let lift: CGFloat = 20
    static let trickBase: CGFloat = 0.8
    static let bidBandSize = CGSize(width: 340, height: 140)
    static let glowRadius: CGFloat = 30
    static let nameMaxWidth: CGFloat = 96
    static let nameLo: CGFloat = -39, nameHi: CGFloat = -26   // name label band below the seat anchor
    static let bubbleSize = CGSize(width: 60, height: 36)
    static let sideBubbleDY: CGFloat = -66
    static let topBubbleDX: CGFloat = 70
    static let historyHeight: CGFloat = 46
    static let historyIcon = CGSize(width: 12, height: 16)
    static let rainbowSize = CGSize(width: 128, height: 118)
    static let overTrumpSize: CGFloat = 120
    static let accessoryRow = CGSize(width: 124, height: 48)      // the room the solve keeps for my seat's row (wide)
    static let accessoryStack = CGSize(width: 84, height: 76)     // ... or (narrow); the row is TableLayout+SeatRow

    // MARK: outputs
    /// The scene's size in scene units: the pane / zoom.
    private(set) var size: CGSize
    /// The chrome in scene units (the measured chrome / zoom).
    let chrome: TableChrome
    /// The table's zoom (1 ... `maxZoom`): one scene unit is `zoom` points of the pane.
    let zoom: CGFloat
    /// The pane, in points (the scene view's size).
    private(set) var paneSize: CGSize
    /// The part of the pane the table is laid out in, in points: the pane, or at most
    /// `TableChrome.maxTablePane` (plus this chrome's extras), centred (`tableRect`).
    private(set) var tablePane: CGSize
    /// Hand scale s in {1.0, 0.95 ... 0.80}, never above 1.
    let handScale: CGFloat
    /// Trick scale k in {1.0 ... 0.70} (down to 0.60 in a tabletop split): a trick card is 80k x 116k.
    let trickScale: CGFloat
    let mode: SeatMode
    /// Nothing fit: s = 0.8, k = 0.7, positions clamped into the safe rect.
    let isDegraded: Bool
    /// The bottom bar the solve honoured (0 when the pill had to overlay the hand).
    let usedBottomBar: CGFloat
    /// The fold left no room and was ignored (the layout is the unfolded one).
    let foldIgnored: Bool
    let safeRect: CGRect
    /// Nothing but the corner buttons may reach above this line.
    let topLimit: CGFloat
    /// Leave (left) and Log (right) obstacles, occlusions merged in.
    let cornerRects: [CGRect]
    /// Extra left / right inset from a full-height system occlusion on that edge
    /// (e.g. the iPad's 32 pt strip in landscape): the corner buttons move in by it too.
    let occludedLeft: CGFloat, occludedRight: CGFloat
    let handBaseline: CGPoint
    let handTop: CGFloat
    let liftTop: CGFloat
    let trickCardSize: CGSize
    let historyOrigin: CGPoint
    let historySpacing: CGFloat
    let boreBadgeCenter: CGPoint
    let overTrumpCenter: CGPoint
    /// Where the SwiftUI bid panel goes (reserved even while it is hidden).
    let bidBand: CGRect
    /// The room the solve keeps right of my trick slot for my seat's row (Q3); the row
    /// itself, with its 8 pt clearances, is `seatRow`.
    let accessory: CGRect
    /// My seat's row: my pips, HSI, voice (TableLayout+SeatRow.swift), derived from the rest.
    /// The tutorial's corner button sits beside the log's (left of it), not under it
    /// (`tutorialPlacement`; false without the button).
    private(set) var tutorialBeside = false
    private(set) var seatRow = SeatRow(mode: .compact, content: .zero, pips: .zero, hsi: .zero, voice: .zero, fits: false)

    private let tcx: CGFloat, cc: CGFloat, ox: CGFloat, oy: CGFloat
    private let yP: CGFloat, yS: CGFloat, lx: CGFloat, rx: CGFloat, yLo: CGFloat

    var trickSpriteScale: CGFloat { Self.trickBase * trickScale }
    /// The bid panel's bottom inset in the pane (points).
    var bidPanelBottomInset: CGFloat { (bidBand.minY + size.height / 2) * zoom }
    var chatMaxWidth: CGFloat { min(260, safeRect.width - 16) }
    /// `occludedLeft` / `occludedRight` in the pane's points (the corner buttons' padding).
    var paneOccludedLeft: CGFloat { occludedLeft * zoom }
    var paneOccludedRight: CGFloat { occludedRight * zoom }
    /// The table's part of the pane (`tablePane`), centred, in the pane's points (y down).
    var tableRect: CGRect {
        CGRect(x: (paneSize.width - tablePane.width) / 2, y: (paneSize.height - tablePane.height) / 2,
               width: tablePane.width, height: tablePane.height)
    }

    // MARK: init

    /// The layout of a pane of `size` points with the measured `chrome` (points): zoom 1
    /// (the solve as before), or the largest zoom that keeps its shape (see the type's doc).
    init(size: CGSize, chrome: TableChrome = .init()) {
        // memoized: SwiftUI lays the table out on every pass, and the zoom's banner checks walk the felt
        let key = LayoutKey(size: size, chrome: chrome)
        if let L = Self.layoutCache.value(key) {
            self = L
            return
        }
        if chrome.maxTablePane != nil, let L = Self.capped(size: size, chrome: chrome) {
            self = L
        } else if chrome.tutorialButton != .zero {
            let place = Self.tutorialPlacement(size: size, chrome: chrome)
            var c = chrome
            c.tutorialButton = .zero
            c.cornerTrailingExtra = place.extra
            var L = TableLayout(size: size, chrome: c)
            L.tutorialBeside = place.beside
            self = L
        } else {
            self = Self.zoomed(size: size, chrome: chrome)
        }
        Self.layoutCache.store(key, self)
    }

    /// The pane the table is laid out in (points): `size`, capped at the chrome's `maxTablePane`
    /// plus what this chrome takes beyond the cap's own (insets, a bottom pill, a disconnect
    /// banner taller than the reserve, a top bar other than `zoomTopBar`), so the capped table
    /// zooms as the whole pane would (MacWindowLayoutTests).
    static func tablePane(for size: CGSize, chrome: TableChrome) -> CGSize {
        guard let cap = chrome.maxTablePane else { return size }
        let z = zoomChrome(chrome), i = chrome.safeArea
        let w = cap.width + i.left + i.right
        let h = cap.height + i.top + i.bottom + (z.topBar - zoomTopBar) + z.bottomBar + (bannerNeed(chrome) - zoomBannerReserve)
        return CGSize(width: min(size.width, w), height: min(size.height, h))
    }

    /// A pane past the cap: the capped pane's table (the same in scene units) on the whole pane.
    /// Every position is from the centre and the chrome takes the same room from both, so the
    /// capped table's felt is centred in the pane's felt. The cap is a corner of a curve (a
    /// narrower pane reaches the zoom when taller), so it is taken only where it keeps the whole
    /// pane's zoom: both sides capped, else the height alone, else the width alone, else none
    /// (nil: the whole pane's table, e.g. a tall window narrower than the cap).
    private static func capped(size: CGSize, chrome: TableChrome) -> TableLayout? {
        let cap = tablePane(for: size, chrome: chrome)
        guard cap != size else { return nil }
        var c = chrome
        c.maxTablePane = nil
        let whole = TableLayout(size: size, chrome: c)
        let tries = [cap, CGSize(width: size.width, height: cap.height), CGSize(width: cap.width, height: size.height)]
        for (i, inner) in tries.enumerated() where inner != size && !tries[..<i].contains(inner) {
            var L = TableLayout(size: inner, chrome: c)
            guard L.zoom >= whole.zoom, !L.isDegraded || whole.isDegraded else { continue }
            L.size = CGSize(width: size.width / L.zoom, height: size.height / L.zoom)
            L.paneSize = size
            L.tablePane = inner
            return L
        }
        return nil
    }

    /// The Mac's `maxTablePane` (points): the smallest pane, with no insets, no pill and the
    /// zoom's top bar, whose table is at `maxZoom` (MacWindowLayoutTests finds it again).
    static let macMaxTablePane = CGSize(width: 1412, height: 919)
    /// The cap this platform's table uses: the Mac's, none on iOS (every iOS layout unchanged).
    static var platformMaxTablePane: CGSize? {
        #if os(macOS)
        return macMaxTablePane
        #else
        return nil
        #endif
    }

    /// The gap between the log's button and the tutorial's (GameContainerView's corner stack).
    static let tutorialGap: CGFloat = 8
    /// The score bar's tallest in a game (71, 81, 90 pt measured: two lines of names and the
    /// bid row), what `tutorialPlacement` decides with.
    static let placementTopBar: CGFloat = 90

    /// Where the tutorial's corner button goes: under the log's button (the trailing corner
    /// `button.height + tutorialGap` taller), unless beside it (left of it: the corner wider by
    /// what the pair needs past the corner's width, the log's button taken as the same size)
    /// keeps a better table: not degraded, the fold kept (a tabletop pose), my seat's row
    /// fitting, then a larger hand, larger trick cards, a larger zoom. Under costs nothing on a phone in portrait or an iPad; beside keeps a full-size hand
    /// on a short pane (an iPhone SE, the iPhone Duo without its bar), where under shrank it.
    /// Decided with the score bar at its tallest in a game (`placementTopBar`), so a score bar
    /// that grows mid-game never moves the button.
    static func tutorialPlacement(size: CGSize, chrome: TableChrome) -> (extra: CGSize, beside: Bool) {
        let b = chrome.tutorialButton
        let under = CGSize(width: 0, height: b.height + tutorialGap)
        let beside = CGSize(width: max(0, 2 * b.width + tutorialGap - chrome.cornerButton.width),
                            height: max(0, b.height - chrome.cornerButton.height))
        var cu = chrome
        cu.topBar = max(chrome.topBar, placementTopBar)
        cu.banner = 0  // a disconnect banner comes and goes: it never moves the button
        cu.tutorialButton = .zero
        cu.cornerTrailingExtra = under
        var cb = cu
        cb.cornerTrailingExtra = beside
        let lu = TableLayout(size: size, chrome: cu), lb = TableLayout(size: size, chrome: cb)
        // the table's shape first (not degraded, a fold kept, my seat's row fitting), then sizes
        func score(_ l: TableLayout) -> (Int, Int, Int, CGFloat, CGFloat, CGFloat) {
            (l.isDegraded ? 0 : 1, l.foldIgnored ? 0 : 1, l.seatRow.fits ? 1 : 0, l.handScale, l.trickScale, l.zoom)
        }
        return score(lb) > score(lu) ? (beside, true) : (under, false)
    }

    /// The zoom search. The zoom is chosen for the pane's `zoomChrome` (the parts of the chrome
    /// that change during a game at their tallest), so the score bar growing or shrinking (71,
    /// 81, 90 pt) never resizes the table mid-game; the measured chrome is then solved at it.
    private static func zoomed(size: CGSize, chrome: TableChrome) -> TableLayout {
        let base = unzoomed(size: size, chrome: chrome)
        guard mayZoom(size), base.handScale == maxHandScale, !base.isDegraded else { return base }
        var z = zoom(for: size, chrome: zoomChrome(chrome))
        guard z > 1 else { return base }
        // the measured chrome is at most the worst case, so its solve keeps the shape and the
        // banner's room too; should it not (the sweeps find it only with a banner up), the zoom
        // steps down rather than draw a changed table
        let need = bannerNeed(chrome)
        let room = (seated: base.bannerRoom(spectating: false, upTo: need), spectating: base.bannerRoom(spectating: true, upTo: need))
        while z > 1 {
            let c = solved(size: size, chrome: chrome, zoom: z)
            if c.keepsShape(of: base), c.fitsBanner(room.seated, spectating: false), c.fitsBanner(room.spectating, spectating: true) {
                return c
            }
            z = stepDown(z)
        }
        return base
    }

    /// The chrome a pane's zoom is chosen for: the measured one with the score bar and the corner
    /// buttons at least `zoomTopBar` / `zoomCornerButton` (hidden ones included: the draw has no
    /// score bar). The bottom pill counts only while it shows (a spectator's, a lazy player's):
    /// it comes with a change of role, not with the game's score.
    static func zoomChrome(_ chrome: TableChrome) -> TableChrome {
        var c = chrome
        c.topBar = chrome.scoreBarInToolbar ? chrome.topBar : max(chrome.topBar, zoomTopBar)
        c.cornerButton = CGSize(width: max(chrome.cornerButton.width, zoomCornerButton.width),
                                height: max(chrome.cornerButton.height, zoomCornerButton.height))
        if chrome.bottomBar > 0 { c.bottomBar = max(chrome.bottomBar, zoomBottomBar) }
        return c
    }

    /// The largest zoom (1 ... `maxZoom`, in `zoomStep`s) whose solve of the pane with `chrome`
    /// keeps zoom 1's shape (`keepsShape`) and the disconnect banner's room: wherever zoom 1 has
    /// a clear spot for a banner of `bannerNeed(chrome)` points, the zoomed table has one too.
    static func zoom(for size: CGSize, chrome: TableChrome) -> CGFloat {
        guard mayZoom(size) else { return 1 }
        let base = unzoomed(size: size, chrome: chrome)
        guard base.handScale == maxHandScale, !base.isDegraded else { return 1 }
        let need = bannerNeed(chrome)
        let room = (seated: base.bannerRoom(spectating: false, upTo: need), spectating: base.bannerRoom(spectating: true, upTo: need))
        var z = zoomStart(chrome)
        while z > 1 {
            let c = solved(size: size, chrome: chrome, zoom: z)
            if c.keepsShape(of: base), c.fitsBanner(room.seated, spectating: false), c.fitsBanner(room.spectating, spectating: true) {
                return z
            }
            z = stepDown(z)
        }
        return 1
    }

    /// Where the zoom search starts: `maxZoom`, or the chrome's `zoomCeiling` (clamped to
    /// 1 ... `maxZoom`, down to a `zoomStep`), so the zoom is never above the player's ceiling.
    static func zoomStart(_ chrome: TableChrome) -> CGFloat {
        guard let ceiling = chrome.zoomCeiling else { return maxZoom }
        let top = Int(((maxZoom - 1) / zoomStep).rounded())
        let i = min(top, max(0, Int(((ceiling - 1) / zoomStep + 1e-6).rounded(.down))))
        return i == top ? maxZoom : 1 + zoomStep * CGFloat(i)
    }

    /// The banner height (points) a zoomed table keeps room for: `zoomBannerReserve` always,
    /// the banner itself while a taller one shows.
    static func bannerNeed(_ chrome: TableChrome) -> CGFloat { max(zoomBannerReserve, chrome.banner) }

    private static func stepDown(_ z: CGFloat) -> CGFloat {
        let i = Int(((z - 1) / zoomStep).rounded()) - 1
        return i > 0 ? 1 + zoomStep * CGFloat(i) : 1
    }

    /// The pane's solve at zoom `z` (scene units: the pane and chrome / z).
    static func solved(size: CGSize, chrome: TableChrome, zoom z: CGFloat) -> TableLayout {
        TableLayout(solving: CGSize(width: size.width / z, height: size.height / z), chrome: chrome.scaled(by: 1 / z), zoom: z, pane: size)
    }

    /// The zoom-1 solve of the pane (what `init` compares a zoomed solve with; tests).
    static func unzoomed(size: CGSize, chrome: TableChrome = .init()) -> TableLayout {
        TableLayout(solving: size, chrome: chrome, zoom: 1, pane: size)
    }

    /// Only a pane at least `zoomMinSide` on its short side grows (a phone never does).
    static func mayZoom(_ pane: CGSize) -> Bool { min(pane.width, pane.height) >= zoomMinSide }

    /// The score bar's height a zoom is chosen for (points): at least the tallest it measures on
    /// a pane that may zoom (71 most of a game, 81 with the bids line, 90 at its xLarge type cap;
    /// TableZoomTests.testTheScoreBarFitsTheZoomsTopBar), with room for a multiplier line. The
    /// 109 pt the fixtures reported on cc2bb72 was the bar's first, wrapped measurement left in
    /// the scene (GameSKScene.takeChrome).
    static let zoomTopBar: CGFloat = 110
    /// The Leave / Log buttons a zoom is chosen for (points; 80 x 50.5 measured on an iPad).
    static let zoomCornerButton = CGSize(width: 80, height: 51)
    /// The bottom pill (+ 12) a zoom is chosen for while one shows (points).
    static let zoomBottomBar: CGFloat = 56

    /// The disconnect banner height (points) every zoomed table keeps a clear spot for where
    /// zoom 1 has one, banner or not, so the zoom stays put through a game. DisconnectBannerView
    /// at the default type size: 31 pt a disconnected player's row, 47 pt the timeout row with
    /// "Replace with Bot", 8 pt apart. One player's row fits with room to spare; a taller banner
    /// (two players, or the timeout row 60 s after a drop) steps the zoom down while it shows
    /// (`TableChrome.banner`), so it too sits clear wherever zoom 1 has room for it.
    static let zoomBannerReserve: CGFloat = 60

    /// The tallest banner (points, 2 pt steps, up to `limit`) this layout finds a clear spot for
    /// (`disconnectBanner`).
    func bannerRoom(spectating: Bool, upTo limit: CGFloat) -> CGFloat {
        if fitsBanner(limit, spectating: spectating) { return limit }
        var lo: CGFloat = 0, hi = limit  // lo fits (0: trivially), hi does not
        while hi - lo > 2 {
            let mid = ((lo + hi) / 4).rounded(.down) * 2
            if mid <= lo { break }
            if fitsBanner(mid, spectating: spectating) { lo = mid } else { hi = mid }
        }
        return lo
    }

    /// A banner `points` tall has a clear spot (always true for 0).
    func fitsBanner(_ points: CGFloat, spectating: Bool) -> Bool {
        points <= 0 || disconnectBanner(height: points / zoom, spectating: spectating) != nil
    }

    /// A zoomed solve that is still today's table: nothing shrank, folded away or changed form.
    func keepsShape(of base: TableLayout) -> Bool {
        !isDegraded && handScale == Self.maxHandScale && trickScale == base.trickScale && mode == base.mode
            && (usedBottomBar > 0) == (base.usedBottomBar > 0) && foldIgnored == base.foldIgnored
            && seatRow.fits && seatRow.mode == base.seatRow.mode
    }

    /// The solve at one zoom: `size` and `chrome` in scene units.
    private init(solving size: CGSize, chrome: TableChrome, zoom: CGFloat, pane: CGSize) {
        self.size = size
        self.chrome = chrome
        self.zoom = zoom
        self.paneSize = pane
        self.tablePane = pane
        let bars: [CGFloat] = chrome.bottomBar > 0 ? [chrome.bottomBar, 0] : [chrome.bottomBar]
        var found: Solution?
        search: for bar in bars {
            for si in 0..<5 {
                let s = Self.maxHandScale - 0.05 * CGFloat(si)
                if let sol = Self.solve(size: size, chrome: chrome, s: s, bottomBar: bar, strict: true) {
                    found = sol
                    break search
                }
            }
        }
        // an undocked book fold squeezed onto one page must still keep the seats apart
        if let f = chrome.fold, f.height > f.width, let sol = found, !Self.seatsClear(sol) { found = nil }
        // a fold that leaves no room (tabletop on a short window) is ignored rather than degrading
        if found == nil, chrome.fold != nil {
            var unfolded = chrome
            unfolded.fold = nil
            search: for bar in bars {
                for si in 0..<5 {
                    if let sol = Self.solve(size: size, chrome: unfolded, s: Self.maxHandScale - 0.05 * CGFloat(si), bottomBar: bar, strict: true) {
                        found = sol
                        break search
                    }
                }
            }
            foldIgnored = found != nil
        } else {
            foldIgnored = false
        }
        let degraded = found == nil
        let sol = found ?? Self.solve(size: size, chrome: chrome, s: 0.8, bottomBar: 0, strict: false)!
        self.isDegraded = degraded
        handScale = sol.s; trickScale = sol.k; mode = sol.mode; usedBottomBar = sol.bottomBar
        safeRect = sol.safe; topLimit = sol.topLimit; cornerRects = sol.corners
        (occludedLeft, occludedRight) = Self.edgeOcclusions(size: size, chrome: chrome)
        handBaseline = sol.handBaseline; handTop = sol.handTop; liftTop = sol.liftTop
        trickCardSize = CGSize(width: 80 * sol.k, height: 116 * sol.k)
        tcx = sol.tcx; cc = sol.cc; ox = sol.ox; oy = sol.oy
        yP = sol.yP; yS = sol.yS; lx = sol.lx; rx = sol.rx; yLo = sol.yLo
        bidBand = sol.bid
        accessory = sol.accessory
        historyOrigin = sol.historyOrigin
        historySpacing = sol.historySpacing
        boreBadgeCenter = CGPoint(x: sol.tcx, y: sol.cc)
        let half = Self.overTrumpSize / 2
        overTrumpCenter = Self.clamp(CGPoint(x: sol.tcx - 40 * sol.k - Self.gap - half, y: sol.cc + 58 * sol.k + Self.gap + half),
                                     size: CGSize(width: Self.overTrumpSize, height: Self.overTrumpSize), into: sol.safe, top: sol.topLimit)
        seatRow = computeSeatRow()
    }

    // MARK: hand

    /// Scene-units step between hand cards: min(35s, (safe.width - 16 - 100s) / (n - 1)).
    func handOverlap(count n: Int) -> CGFloat {
        guard n > 1 else { return 0 }
        let s = handScale
        return min(35 * s, (safeRect.width - 2 * Self.margin - Self.cardSize.width * s) / CGFloat(n - 1))
    }

    /// Card centers in the hand node's LOCAL (unscaled) units, left to right, y == 0.
    func handSlots(count: Int) -> [CGPoint] {
        guard count > 0 else { return [] }
        let step = handOverlap(count: count) / handScale
        let total = Self.cardSize.width + step * CGFloat(count - 1)
        let startX = -total / 2 + Self.cardSize.width / 2
        return (0..<count).map { CGPoint(x: startX + CGFloat($0) * step, y: 0) }
    }

    // MARK: trick

    /// Resting place of a seat's trick card (scene coordinates; the trick layer stays at the origin).
    func trickSlot(_ r: Positions.RelativePosition) -> CGPoint {
        switch r {
        case .bottom: return CGPoint(x: tcx, y: cc - oy)
        case .top: return CGPoint(x: tcx, y: cc + oy)
        case .left: return CGPoint(x: tcx - ox, y: cc)
        case .right: return CGPoint(x: tcx + ox, y: cc)
        }
    }

    func trickRect(_ r: Positions.RelativePosition) -> CGRect { Self.rect(trickSlot(r), trickCardSize) }

    /// Where a live deal comes from (GameSKScene.dealIn): the trick cluster's centre, empty
    /// while a hand is dealt. The web deals from its trump card on the felt; the iOS trump is
    /// in the score bar, off the scene.
    var dealOrigin: CGPoint { CGPoint(x: tcx, y: cc) }

    /// Where a played card flies in from: off-screen on the seat's side.
    func trickEntry(_ r: Positions.RelativePosition) -> CGPoint {
        let tw = trickCardSize.width, th = trickCardSize.height
        switch r {
        case .top: return CGPoint(x: tcx, y: size.height / 2 + th)
        case .left: return CGPoint(x: -size.width / 2 - tw, y: yS)
        case .right: return CGPoint(x: size.width / 2 + tw, y: yS)
        case .bottom: return CGPoint(x: tcx, y: -size.height / 2 - th)
        }
    }

    /// Where a collected trick goes: the winner's seat.
    func collectPoint(_ r: Positions.RelativePosition) -> CGPoint { seatAnchor(r) }

    // MARK: seats

    /// Avatar center of a seat (the bottom seat, a spectator's view of seat 1..4, sits on the hand baseline).
    func seatAnchor(_ r: Positions.RelativePosition) -> CGPoint {
        switch r {
        case .top: return CGPoint(x: tcx, y: yP)
        case .left: return CGPoint(x: lx, y: yS)
        case .right: return CGPoint(x: rx, y: yS)
        case .bottom:
            // a spectator's seat 1..4 sits on the hand baseline, its name kept clear of the bottom pill;
            // below the cluster (tcx: the window center, or the cluster's page in an undocked book fold)
            return CGPoint(x: tcx, y: max(handBaseline.y, safeRect.minY + chrome.bottomBar - Self.nameLo + 1))
        }
    }

    /// Glow (60x60) plus the name band (96 wide, 13 tall, 26...39 below the anchor).
    func seatFootprint(_ r: Positions.RelativePosition) -> CGRect {
        let a = seatAnchor(r)
        return Self.glowRect(a).union(Self.nameRect(a))
    }

    /// Bid bubble center: beside the top seat, below the side seats' names, mine left of my trick slot (Q2).
    func bubbleAnchor(_ r: Positions.RelativePosition) -> CGPoint {
        let a = seatAnchor(r)
        switch r {
        case .top: return CGPoint(x: a.x + Self.topBubbleDX, y: a.y)
        case .left, .right: return CGPoint(x: a.x, y: a.y + Self.sideBubbleDY)
        case .bottom:
            let slot = trickRect(.bottom)
            return CGPoint(x: slot.minX - Self.gap - Self.bubbleSize.width / 2, y: slot.minY + Self.bubbleSize.height / 2)
        }
    }

    func bubbleRect(_ r: Positions.RelativePosition) -> CGRect { Self.rect(bubbleAnchor(r), Self.bubbleSize) }

    // MARK: chat

    /// Chat bubble center: above the seat, else below it (side seats: below the bid bubble), clamped into the safe rect.
    /// My own bubble then keeps `seatRowGap` from my seat's row (`clearOfSeatRow`).
    func chatPosition(_ r: Positions.RelativePosition, bubbleSize: CGSize) -> CGPoint {
        let c = seatChatPosition(r, bubbleSize: bubbleSize)
        return r == .bottom ? clearOfSeatRow(c, size: bubbleSize, xRange: chatXRange(bubbleSize.width), bottom: safeRect.minY + chrome.bottomBar) : c
    }

    /// The centres a chat bubble `w` wide may take (8 pt inside the safe rect).
    private func chatXRange(_ w: CGFloat) -> ClosedRange<CGFloat> {
        let lo = safeRect.minX + Self.margin + w / 2, hi = safeRect.maxX - Self.margin - w / 2
        return lo <= hi ? lo...hi : safeRect.midX...safeRect.midX
    }

    /// `c` (a `size` box of mine: my chat bubble, my rainbow) moved the least way that keeps
    /// `seatRowGap` from my seat's row: down (over my hand, never below `bottom`), else left
    /// (its centre within `xRange`), else up (below topLimit, clear of the corner buttons);
    /// unchanged when it is clear already or nothing works.
    func clearOfSeatRow(_ c: CGPoint, size s: CGSize, xRange: ClosedRange<CGFloat>, bottom: CGFloat) -> CGPoint {
        let G = Self.seatRowGap, row = seatRow.content
        let keep = row.insetBy(dx: -G, dy: -G)
        guard row.width > 0, Self.overlaps(keep, Self.rect(c, s)) else { return c }
        var options: [CGPoint] = []
        let down = CGPoint(x: c.x, y: keep.minY - s.height / 2)
        if down.y - s.height / 2 >= bottom - 0.01 { options.append(down) }
        options.append(CGPoint(x: keep.minX - s.width / 2, y: c.y))
        let up = CGPoint(x: c.x, y: keep.maxY + s.height / 2)
        if up.y + s.height / 2 <= topLimit + 0.01, !cornerRects.contains(where: { $0.intersects(Self.rect(up, s)) }) { options.append(up) }
        let fits = options.filter { $0.x >= xRange.lowerBound - 0.01 && $0.x <= xRange.upperBound + 0.01 }
        return fits.min { hypot($0.x - c.x, $0.y - c.y) < hypot($1.x - c.x, $1.y - c.y) } ?? c
    }

    private func seatChatPosition(_ r: Positions.RelativePosition, bubbleSize: CGSize) -> CGPoint {
        let w = bubbleSize.width, h = bubbleSize.height
        let a = seatAnchor(r)
        let foot = seatFootprint(r)
        let belowTop: CGFloat
        switch r {
        case .left, .right: belowTop = bubbleRect(r).minY - Self.gap
        default: belowTop = foot.minY - Self.gap
        }
        let lo = safeRect.minX + Self.margin + w / 2, hi = safeRect.maxX - Self.margin - w / 2
        let x = lo <= hi ? min(max(a.x, lo), hi) : safeRect.midX
        let above = CGPoint(x: x, y: foot.maxY + Self.gap + h / 2)
        let below = CGPoint(x: x, y: belowTop - h / 2)
        for c in [above, below] {
            let rr = Self.rect(c, bubbleSize)
            if rr.maxY <= topLimit + 0.01, rr.minY >= liftTop + Self.gap - 0.01, rr.minY >= safeRect.minY + chrome.bottomBar - 0.01,
               !cornerRects.contains(where: { $0.intersects(rr) }) {
                return c
            }
        }
        // never under the bottom pill (Spectating / Exit)
        let ylo = safeRect.minY + chrome.bottomBar + h / 2, yhi = topLimit - h / 2
        return CGPoint(x: x, y: ylo <= yhi ? min(max(above.y, ylo), yhi) : (ylo + yhi) / 2)
    }

    // MARK: effects

    /// Rainbow center: the seat, clamped into the safe rect below topLimit (mine above my lifted hand).
    func rainbowCenter(_ r: Positions.RelativePosition) -> CGPoint {
        let p = r == .bottom ? CGPoint(x: tcx, y: liftTop + Self.gap + Self.rainbowSize.height / 2) : seatAnchor(r)
        let c = Self.clamp(p, size: Self.rainbowSize, into: safeRect, top: topLimit)
        guard r == .bottom else { return c }
        // mine plays as the play phase starts, with my seat's row showing: it keeps 8 pt from the row
        let w = Self.rainbowSize.width
        let xs = (safeRect.minX + w / 2)...max(safeRect.minX + w / 2, safeRect.maxX - w / 2)
        return clearOfSeatRow(c, size: Self.rainbowSize, xRange: xs, bottom: safeRect.minY)
    }

    // MARK: SwiftUI

    /// A scene rect in the full pane's top-left coordinates, in points (SwiftUI).
    func window(_ r: CGRect) -> CGRect {
        CGRect(x: (r.minX + size.width / 2) * zoom, y: (size.height / 2 - r.maxY) * zoom, width: r.width * zoom, height: r.height * zoom)
    }

    // MARK: - geometry helpers

    static func rect(_ c: CGPoint, _ s: CGSize) -> CGRect {
        CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height)
    }
    static func glowRect(_ a: CGPoint) -> CGRect { rect(a, CGSize(width: 2 * glowRadius, height: 2 * glowRadius)) }
    static func nameRect(_ a: CGPoint) -> CGRect {
        CGRect(x: a.x - nameMaxWidth / 2, y: a.y + nameLo, width: nameMaxWidth, height: nameHi - nameLo)
    }

    private static func clamp(_ p: CGPoint, size s: CGSize, into safe: CGRect, top: CGFloat) -> CGPoint {
        func c(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo <= hi ? min(max(v, lo), hi) : (lo + hi) / 2 }
        return CGPoint(x: c(p.x, safe.minX + s.width / 2, safe.maxX - s.width / 2),
                       y: c(p.y, safe.minY + s.height / 2, min(safe.maxY, top) - s.height / 2))
    }

    /// x-overlap (the reference model's `xover`).
    private static func xover(_ a: CGRect, _ b: CGRect) -> Bool { min(a.maxX, b.maxX) - max(a.minX, b.minX) > 0.01 }

    // MARK: - solve (layout_ref.py `layout_s`, one s, every k)

    private struct Solution {
        var s: CGFloat, k: CGFloat, mode: SeatMode, bottomBar: CGFloat
        var safe: CGRect, topLimit: CGFloat, corners: [CGRect]
        var handBaseline: CGPoint, handTop: CGFloat, liftTop: CGFloat
        var tcx: CGFloat, cc: CGFloat, ox: CGFloat, oy: CGFloat
        var yP: CGFloat, yS: CGFloat, lx: CGFloat, rx: CGFloat, yLo: CGFloat
        var bid: CGRect, accessory: CGRect, historyOrigin: CGPoint, historySpacing: CGFloat
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func solve(size: CGSize, chrome: TableChrome, s: CGFloat, bottomBar P: CGFloat, strict: Bool) -> Solution? {
        let G = gap, M = margin
        var ins = chrome.safeArea
        let (occL, occR) = edgeOcclusions(size: size, chrome: chrome)
        ins.left += occL
        ins.right += occR
        let x0 = -size.width / 2 + ins.left, x1 = size.width / 2 - ins.right
        let y0 = -size.height / 2 + ins.bottom, y1 = size.height / 2 - ins.top
        let safe = CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
        let safeW = x1 - x0
        let cx = (x0 + x1) / 2
        let S = chrome.topBar
        let topLimit = y1 - S - G
        let bw = chrome.cornerButton.width, bh = chrome.cornerButton.height
        let cornerBottom = y1 - S - 8 - bh - G
        var cornerL = CGRect(x: x0, y: cornerBottom, width: 12 + bw + G, height: (y1 - S) - cornerBottom)
        let cornerBottomR = cornerBottom - chrome.cornerTrailingExtra.height
        let bwR = bw + chrome.cornerTrailingExtra.width
        var cornerR = CGRect(x: x1 - 12 - bwR - G, y: cornerBottomR, width: 12 + bwR + G, height: (y1 - S) - cornerBottomR)
        // occlusions in the top quarter join the corner obstacle on their side (only their
        // part inside the quarter; a full-height edge strip is an inset instead, above)
        let topQuarter = CGRect(x: x0, y: y1 - safe.height / 4, width: safe.width, height: safe.height / 4)
        for o in chrome.occlusions where !isEdgeStrip(o, size: size) && o.intersects(topQuarter) {
            let part = o.intersection(topQuarter)
            if part.midX < cx { cornerL = cornerL.union(part) } else { cornerR = cornerR.union(part) }
        }
        let corners = [cornerL, cornerR]

        // a 13-card hand keeps an 18 s step (narrow windows take a smaller s first)
        if strict && (safeW - 2 * M - cardSize.width * s) / 12 < 18 * s - 0.01 { return nil }
        // hand
        let yHB = y0 + max(12, P + G)
        let handTop = yHB + cardSize.height * s
        let liftTop = handTop + lift * s
        // bid band
        let bidW = min(safeW - 16, bidBandSize.width)
        let bid = CGRect(x: cx - bidW / 2, y: liftTop + 4, width: bidW, height: bidBandSize.height)
        var yLo = liftTop + G
        let fold = chrome.fold.flatMap { f -> CGRect? in
            let scene = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            return f.intersects(scene) ? f : nil
        }
        let tabletop = fold.map { $0.width > $0.height } ?? false
        let book = fold.map { $0.height > $0.width } ?? false
        if let f = fold, tabletop {
            yLo = max(yLo, f.maxY + G)
            if strict && bid.maxY > f.minY - G { return nil }
        }

        func parts(_ x: CGFloat, _ y: CGFloat, bubble: CGRect) -> [CGRect] { [glowRect(CGPoint(x: x, y: y)), nameRect(CGPoint(x: x, y: y)), bubble] }

        // a tabletop split on a short window (the open Duo in landscape: ~260 pt above the fold
        // for the partner and the cluster) may take the trick cards down to k = 0.6
        let ks: [Int] = strict ? Array(0..<(tabletop ? 9 : 7)) : [6]
        for ki in ks {
            let k = 1.0 - 0.05 * CGFloat(ki)
            let tw = 80 * k, th = 116 * k
            let ox = tw + G, oy = th / 2 + G / 2
            let hc = th + G / 2
            let chw = 1.5 * tw + G
            var tcx = cx
            if let f = fold, book {
                let left = (x0, f.minX - G), right = (f.maxX + G, x1)
                let side = right.1 - right.0 >= left.1 - left.0 ? right : left
                tcx = (side.0 + side.1) / 2
                // the cluster must fit its page (else a smaller k, else the fold is ignored)
                if strict && (tcx - ox - tw / 2 < side.0 - 0.01 || tcx + ox + tw / 2 > side.1 + 0.01) { continue }
            }
            if strict && (tcx - ox - tw / 2 < x0 - 0.01 || tcx + ox + tw / 2 > x1 + 0.01) { continue }
            // partner
            var yP = topLimit - glowRadius
            let pbub: (CGFloat) -> CGRect = { y in rect(CGPoint(x: tcx + topBubbleDX, y: y), bubbleSize) }
            for c in corners {
                let ps = parts(tcx, yP, bubble: pbub(yP))   // evaluated once per corner, as in the reference
                for p in ps where xover(p, c) {
                    yP = min(yP, c.minY - G - (p.maxY - yP))
                }
            }
            // side seat x: table radius, capped by the safe edge
            let radius = chw + G + nameMaxWidth / 2 + 60
            var lx = max(x0 + 52, tcx - radius)
            var rx = min(x1 - 52, tcx + radius)
            if let f = fold, book {
                // a side seat that would straddle the hinge moves to the far side of it
                if lx + nameMaxWidth / 2 > f.minX - G && lx - nameMaxWidth / 2 < f.maxX + G {
                    lx = f.minX - G - nameMaxWidth / 2
                }
                if rx + nameMaxWidth / 2 > f.minX - G && rx - nameMaxWidth / 2 < f.maxX + G {
                    rx = f.maxX + G + nameMaxWidth / 2
                }
            }
            let row = (tcx - lx) - nameMaxWidth / 2 >= chw + G && (rx - tcx) - nameMaxWidth / 2 >= chw + G
            let ccMin = yLo + hc
            let ccMax = yP - 45 - hc
            if strict && ccMax < ccMin { continue }
            func sideRects(_ y: CGFloat) -> [CGRect] {
                [lx, rx].flatMap { x in parts(x, y, bubble: rect(CGPoint(x: x, y: y + sideBubbleDY), bubbleSize)) }
            }
            var ySHi = topLimit - glowRadius
            var ySLo = yLo + 84 - G
            let probe = sideRects(0)
            for c in corners where probe.contains(where: { xover($0, c) }) {
                ySHi = min(ySHi, c.minY - G - glowRadius)
            }
            if probe.contains(where: { xover($0, bid) }) {
                ySLo = max(ySLo, bid.maxY + G + 84)
            }
            let pb = pbub(0)
            let partnerBubbleOverSides = probe.contains(where: { xover(pb, $0) })
            if partnerBubbleOverSides {
                ySHi = min(ySHi, yP - bubbleSize.height / 2 - G - (-nameLo) + 13)
                ySHi = min(ySHi, yP - 18 - G + 26)
            }
            var cc: CGFloat, yS: CGFloat
            // tabletop: the cluster rises (up to its cap) until the history fits below the left
            // card and the HSI / voice row below the right one
            let histMin = yLo + max(historyHeight, accessoryRow.height) + G + th / 2
            if row {
                cc = (ccMin + ccMax) / 2
                if tabletop { cc = min(max(cc, histMin), ccMax) }
                yP = min(yP, cc + hc + 45 + 60)
                if partnerBubbleOverSides { ySHi = min(ySHi, yP - 18 - G + 26) }
                yS = min(max(cc, ySLo), ySHi)
                if strict && yS < ySLo - 0.01 { continue }
            } else {
                let raisedCap = ySHi - 84 - G - th / 2
                cc = min((ccMin + ccMax) / 2, raisedCap)
                if tabletop { cc = min(max(cc, histMin), min(ccMax, raisedCap)) }
                if strict && cc < ccMin - 0.01 { continue }
                yS = max(ySLo, cc + th / 2 + G + 84)
                if strict && yS > ySHi + 0.01 { continue }
            }
            // history (Q2: left of my slot, below the left card) and accessory (Q3) must fit
            let bottomSlot = rect(CGPoint(x: tcx, y: cc - oy), CGSize(width: tw, height: th))
            let leftCardBottom = cc - th / 2, rightCardBottom = cc - th / 2
            let regRight = bottomSlot.minX - G
            let hw = min(historyIcon.width + 14 * 12, regRight - (x0 + M))
            if strict && (yLo + historyHeight > leftCardBottom - G + 0.01 || hw < historyIcon.width) { continue }
            let ax0 = bottomSlot.maxX + G
            var aw = min(140, x1 - M - ax0)
            let ah = min(accessoryStack.height, rightCardBottom - G - yLo)
            // the right seat's bid bubble shows beside HSI / voice (other seats' bid turns): stop short of it
            let rBubble = rect(CGPoint(x: rx, y: yS + sideBubbleDY), bubbleSize)
            if rBubble.intersects(CGRect(x: ax0, y: yLo, width: max(0, aw), height: max(0, ah)).insetBy(dx: 0.01, dy: 0.01)) {
                aw = min(aw, rBubble.minX - G - ax0)
            }
            if aw < accessoryRow.width - 0.01 { aw = min(aw, accessoryStack.width) }
            let fits = (aw >= accessoryRow.width - 0.01 && ah >= accessoryRow.height - 0.01)
                || (aw >= accessoryStack.width - 0.01 && ah >= accessoryStack.height - 0.01)
            if strict && !fits { continue }
            // the side seats' bid bubbles show beside HSI / voice (other seats' bid turns)
            let accRect = CGRect(x: ax0, y: yLo, width: max(0, aw), height: max(0, ah))
            if strict && [lx, rx].contains(where: { rect(CGPoint(x: $0, y: yS + sideBubbleDY), bubbleSize).intersects(accRect.insetBy(dx: 0.01, dy: 0.01)) }) { continue }

            var sol = Solution(
                s: s, k: k, mode: row ? .row : .raised, bottomBar: P,
                safe: safe, topLimit: topLimit, corners: corners,
                handBaseline: CGPoint(x: cx, y: yHB + cardSize.height * s / 2), handTop: handTop, liftTop: liftTop,
                tcx: tcx, cc: cc, ox: ox, oy: oy, yP: yP, yS: yS, lx: lx, rx: rx, yLo: yLo,
                bid: bid, accessory: accRect,
                historyOrigin: CGPoint(x: regRight - max(0, hw) + historyIcon.width / 2, y: yLo + historyHeight - historyIcon.height / 2),
                historySpacing: max(0, min(14, (hw - historyIcon.width) / 12)))
            if !strict { clampDegraded(&sol, tw: tw, th: th) }
            return sol
        }
        return nil
    }

    /// A system occlusion along a whole side edge (at least half the height, touching the edge).
    private static func isEdgeStrip(_ o: CGRect, size: CGSize) -> Bool {
        o.height >= size.height / 2 && o.width < size.width / 4 && (o.minX <= -size.width / 2 + 1 || o.maxX >= size.width / 2 - 1)
    }

    /// How far full-height edge occlusions reach past the safe area on the left and right.
    static func edgeOcclusions(size: CGSize, chrome: TableChrome) -> (CGFloat, CGFloat) {
        var l: CGFloat = 0, r: CGFloat = 0
        for o in chrome.occlusions where isEdgeStrip(o, size: size) {
            if o.midX < 0 {
                l = max(l, o.maxX + size.width / 2 - chrome.safeArea.left)
            } else {
                r = max(r, size.width / 2 - o.minX - chrome.safeArea.right)
            }
        }
        return (max(0, l), max(0, r))
    }

    /// Seats (glow + name) clear of each other and of the four trick cards.
    private static func seatsClear(_ s: Solution) -> Bool {
        let tw = 80 * s.k, th = 116 * s.k
        let seats = [CGPoint(x: s.tcx, y: s.yP), CGPoint(x: s.lx, y: s.yS), CGPoint(x: s.rx, y: s.yS)].map { [glowRect($0), nameRect($0)] }
        let cards = [CGPoint(x: s.tcx, y: s.cc - s.oy), CGPoint(x: s.tcx, y: s.cc + s.oy), CGPoint(x: s.tcx - s.ox, y: s.cc),
                     CGPoint(x: s.tcx + s.ox, y: s.cc)].map { rect($0, CGSize(width: tw, height: th)) }
        func hit(_ a: CGRect, _ b: CGRect) -> Bool {
            min(a.maxX, b.maxX) - max(a.minX, b.minX) > 0.01 && min(a.maxY, b.maxY) - max(a.minY, b.minY) > 0.01
        }
        for i in seats.indices {
            for p in seats[i] {
                if cards.contains(where: { hit(p, $0) }) { return false }
                for j in seats.indices where j > i && seats[j].contains(where: { hit(p, $0) }) { return false }
            }
        }
        return true
    }

    /// Degraded fallback: keep every anchor inside the safe rect (overlaps are possible).
    private static func clampDegraded(_ sol: inout Solution, tw: CGFloat, th: CGFloat) {
        let safe = sol.safe
        func c(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            guard v.isFinite else { return (lo + hi) / 2 }
            return lo <= hi ? min(max(v, lo), hi) : (lo + hi) / 2
        }
        let top = min(safe.maxY, sol.topLimit)
        sol.tcx = c(sol.tcx, safe.minX + sol.ox + tw / 2, safe.maxX - sol.ox - tw / 2)
        sol.cc = c(sol.cc, safe.minY + sol.oy + th / 2, top - sol.oy - th / 2)
        sol.yP = c(sol.yP, safe.minY + glowRadius, top - glowRadius)
        sol.yS = c(sol.yS, safe.minY - nameLo, top - glowRadius)
        sol.lx = c(sol.lx, safe.minX + nameMaxWidth / 2, safe.maxX - nameMaxWidth / 2)
        sol.rx = c(sol.rx, safe.minX + nameMaxWidth / 2, safe.maxX - nameMaxWidth / 2)
        sol.yLo = c(sol.yLo, safe.minY, top)
        sol.bid = sol.bid.intersection(safe).isNull ? CGRect(x: safe.midX, y: safe.midY, width: 0, height: 0) : sol.bid
        let a = sol.accessory
        sol.accessory = CGRect(x: c(a.minX, safe.minX, safe.maxX - a.width), y: c(a.minY, safe.minY, top - a.height),
                               width: min(a.width, safe.width), height: min(a.height, max(0, top - safe.minY)))
        sol.historyOrigin = CGPoint(x: c(sol.historyOrigin.x, safe.minX + historyIcon.width / 2, safe.maxX - historyIcon.width / 2),
                                    y: c(sol.historyOrigin.y, safe.minY + 30 + historyIcon.height / 2, top - historyIcon.height / 2))
        sol.handBaseline.y = c(sol.handBaseline.y, safe.minY, safe.maxY)
    }
}

/// `TableLayout.init`'s memo key: the pane and its measured chrome.
struct LayoutKey: Hashable {
    let w: CGFloat, h: CGFloat
    let insets: [CGFloat], topBar: CGFloat, corner: [CGFloat], bottomBar: CGFloat, banner: CGFloat
    let fold: [CGFloat]?, occlusions: [[CGFloat]]
    let cap: [CGFloat]?, ceiling: CGFloat?, scoreBarInToolbar: Bool
    let seatRowVoice: Bool

    init(size: CGSize, chrome c: TableChrome) {
        func r(_ r: CGRect) -> [CGFloat] { [r.minX, r.minY, r.width, r.height] }
        w = size.width; h = size.height
        insets = [c.safeArea.top, c.safeArea.left, c.safeArea.bottom, c.safeArea.right]
        topBar = c.topBar; corner = [c.cornerButton.width, c.cornerButton.height, c.cornerTrailingExtra.width, c.cornerTrailingExtra.height,
                  c.tutorialButton.width, c.tutorialButton.height]; bottomBar = c.bottomBar; banner = c.banner
        fold = c.fold.map(r); occlusions = c.occlusions.map(r)
        cap = c.maxTablePane.map { [$0.width, $0.height] }; ceiling = c.zoomCeiling; scoreBarInToolbar = c.scoreBarInToolbar
        seatRowVoice = c.seatRowVoice
    }
}

/// A small thread-safe memo of laid-out tables (emptied when full: a pane has a few chromes
/// in a game, a resize drag makes many).
final class LayoutCache: @unchecked Sendable {
    private var values: [LayoutKey: TableLayout] = [:]
    private let lock = NSLock()
    private let limit = 128

    func value(_ k: LayoutKey) -> TableLayout? {
        lock.lock(); defer { lock.unlock() }
        return values[k]
    }

    func store(_ k: LayoutKey, _ v: TableLayout) {
        lock.lock(); defer { lock.unlock() }
        if values.count >= limit { values.removeAll(keepingCapacity: true) }
        values[k] = v
    }
}

extension TableLayout {
    static let layoutCache = LayoutCache()
}
