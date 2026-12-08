import CoreGraphics
import Foundation

/// The last few watcher clusters solved (TableLayout.watcherCluster), by layout and phase.
private final class WatcherClusterCache: @unchecked Sendable {
    static let shared = WatcherClusterCache()
    private let lock = NSLock()
    private var entries: [(layout: TableLayout, bidding: Bool, cluster: TableLayout.WatcherCluster)] = []

    func get(_ layout: TableLayout, _ bidding: Bool) -> TableLayout.WatcherCluster? {
        lock.lock(); defer { lock.unlock() }
        return entries.first { $0.bidding == bidding && $0.layout == layout }?.cluster
    }

    func put(_ layout: TableLayout, _ bidding: Bool, _ cluster: TableLayout.WatcherCluster) {
        lock.lock(); defer { lock.unlock() }
        entries.insert((layout, bidding, cluster), at: 0)
        if entries.count > 8 { entries.removeLast() }
    }
}

/// The spectator badge (eye + count, a 44 pt target) and its chat bubble
/// (V1_REMOVALS "iOS spectator badge" 5 and 7), placed from the solved
/// layout without changing it: the badge takes the first candidate spot that
/// keeps clear of the hand, my seat's row (pips, HSI, voice; by 8 pt), the trick cards, the
/// trick history, every seat (glow, name, bid bubble) and the corner buttons;
/// the bid band is exempt (the panel shows only on my bid turn and may cover
/// the badge then, as it does the accessory).
///
/// - Seated (a hand on screen): beside my seat's row (right of it, else above
///   it at the right edge), else the left edge above the history, else under
///   the Log button.
/// - Spectating (no hand): the bottom-right corner, above the pill.
/// Then the clear spot nearest the first candidate; on a packed table the
/// bid bubbles and history may be covered (never the always-on parts); where
/// even that fails (a degraded layout) the first candidate clamped into the
/// safe rect.
extension TableLayout {
    /// Wide enough for the badge's widest form ("99+" at its Dynamic Type cap, .large;
    /// SpectatorBadgeFitTests measures it) and no wider: 66 pt no longer keeps clear on an SE.
    static let spectatorBadgeSize = CGSize(width: 60, height: 44)

    /// The badge's rect in scene coordinates.
    func spectatorBadge(spectating: Bool) -> CGRect {
        let cands = spectatorBadgeCandidates(spectating: spectating)
        let all = spectatorKeeps(spectating: spectating)
        for c in cands where isClear(c, keeps: all) { return c }
        let first = cands.first ?? .zero
        if let r = nearestClear(to: first, keeps: all) { return r }
        // a packed table (an SE-size window at zero insets): clear of everything that is always on
        // screen, over a bid bubble or the trick history at worst
        let hard = spectatorKeeps(spectating: spectating, soft: false)
        for c in cands where isClear(c, keeps: hard) { return c }
        return nearestClear(to: first, keeps: hard) ?? clampIntoSafe(first)
    }

    /// The clear spot nearest `first`, along the right and left edges and `first`'s row
    /// (2 pt steps: a few hundred rects).
    private func nearestClear(to first: CGRect, keeps: [CGRect]) -> CGRect? {
        let w = Self.spectatorBadgeSize.width, h = Self.spectatorBadgeSize.height
        var best: CGRect?
        var bestD = CGFloat.infinity
        func consider(_ x: CGFloat, _ y: CGFloat) {
            let r = CGRect(x: x, y: y, width: w, height: h)
            let d = hypot(x - first.minX, y - first.minY)
            if d < bestD, isClear(r, keeps: keeps) { best = r; bestD = d }
        }
        let top = min(safeRect.maxY, topLimit) - h
        var y = safeRect.minY
        while y <= top {
            consider(safeRect.maxX - Self.margin - w, y)
            consider(safeRect.minX + Self.margin, y)
            y += 2
        }
        var x = safeRect.minX + Self.margin
        while x <= safeRect.maxX - Self.margin - w {
            consider(x, first.minY)
            x += 2
        }
        return best
    }

    /// What the badge (and its bubble) must not cover. `soft: false` leaves out what is on
    /// screen only part of the time (the bid bubbles: bidding and the first trick; the history).
    func spectatorKeeps(spectating: Bool, soft: Bool = true) -> [CGRect] {
        var keeps: [CGRect] = [Positions.RelativePosition.top, .left, .right, .bottom].map(trickRect)
        let seats: [Positions.RelativePosition] = spectating ? [.top, .left, .right, .bottom] : [.top, .left, .right]
        for r in seats {
            keeps.append(seatFootprint(r))
            if soft { keeps.append(bubbleRect(r)) }
        }
        if soft { keeps.append(historyRect) }
        keeps.append(contentsOf: cornerRects)
        if !spectating {
            keeps.append(CGRect(x: safeRect.minX, y: safeRect.minY, width: safeRect.width, height: max(0, liftTop - safeRect.minY)))
            // my seat's row (pips, HSI, voice) with its 8 pt clearance
            keeps.append(accessoryContent.insetBy(dx: -Self.seatRowGap, dy: -Self.seatRowGap))
            if soft { keeps.append(bubbleRect(.bottom)) }
        }
        return keeps
    }

    /// What my seat's row (my pips, HSI, voice) may cover: `seatRow.content`.
    var accessoryContent: CGRect { seatRow.content }

    /// The trick history's two rows (Q2: left of my trick slot).
    var historyRect: CGRect {
        let w = Self.historyIcon.width + 12 * historySpacing
        return CGRect(x: historyOrigin.x - Self.historyIcon.width / 2, y: historyOrigin.y + Self.historyIcon.height / 2 - Self.historyHeight,
                      width: w, height: Self.historyHeight)
    }

    private func spectatorBadgeCandidates(spectating: Bool) -> [CGRect] {
        let w = Self.spectatorBadgeSize.width, h = Self.spectatorBadgeSize.height
        let G = Self.gap, M = Self.margin
        let right = safeRect.maxX - M - w, left = safeRect.minX + M
        let underLog = (cornerRects.last?.minY ?? topLimit) - G - h
        if spectating {
            let floor = safeRect.minY + max(12, chrome.bottomBar + G)
            return [CGRect(x: right, y: floor, width: w, height: h),
                    CGRect(x: right, y: floor + h + G, width: w, height: h),
                    CGRect(x: right, y: underLog, width: w, height: h)]
        }
        let row = accessoryContent, RG = Self.seatRowGap
        return [CGRect(x: row.maxX + RG, y: row.minY, width: w, height: h),
                CGRect(x: right, y: row.maxY + RG, width: w, height: h),
                CGRect(x: right, y: accessory.maxY + G, width: w, height: h),
                CGRect(x: left, y: historyRect.maxY + G, width: w, height: h),
                CGRect(x: right, y: underLog, width: w, height: h)]
    }

    private func isClear(_ r: CGRect, keeps: [CGRect]) -> Bool {
        guard r.minX >= safeRect.minX - 0.01, r.maxX <= safeRect.maxX + 0.01, r.minY >= safeRect.minY - 0.01,
              r.maxY <= topLimit + 0.01 else { return false }
        if let f = chrome.fold, f.intersects(r) { return false }
        return !keeps.contains { k in Self.overlaps(k, r) }
    }

    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        min(a.maxX, b.maxX) - max(a.minX, b.minX) > 0.01 && min(a.maxY, b.maxY) - max(a.minY, b.minY) > 0.01
    }

    private func clampIntoSafe(_ r: CGRect) -> CGRect {
        func c(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo <= hi ? min(max(v, lo), hi) : lo }
        let top = min(safeRect.maxY, topLimit)
        return CGRect(x: c(r.minX, safeRect.minX, safeRect.maxX - r.width), y: c(r.minY, safeRect.minY, top - r.height),
                      width: r.width, height: r.height)
    }

    /// The bottom pill's strip (Spectating / Exit, the lazy pill): the bottom of the safe
    /// rect up to the measured bar; empty without one.
    var bottomBarRect: CGRect {
        CGRect(x: safeRect.minX, y: safeRect.minY, width: safeRect.width, height: max(0, chrome.bottomBar))
    }

    /// The spectator chat bubble's center (`size` measured): above the badge, right-aligned
    /// with it; else left of it; else below it; else up the badge's edge; else the clear
    /// spot nearest the first; clear of the same keeps where it can be, and always of the
    /// badge and the bottom pill, inside the safe rect below the top bar. The Mac tries the
    /// eye's own spots first (`badgeHugSpots`), clear of the card backs too.
    func spectatorBubbleCenter(badge: CGRect, bubbleSize size: CGSize, spectating: Bool, voice watcherVoice: CGRect? = nil) -> CGPoint {
        spectatorBubblePlacement(badge: badge, bubbleSize: size, spectating: spectating, voice: watcherVoice).center
    }

    /// Where `spectatorBubbleCenter` puts a `size` bubble, and how good that spot is: `rank` is
    /// the tier that found it (0 the best: right by the eye and clear of everything; higher ranks
    /// cover more, the last ones whatever is left), `clear` whether that tier keeps it off the
    /// keeps (the trick cards, the seats, ...; the Mac's may cover a seat's bid bubble). The
    /// spectator's bubble is a seat's width only where that spot is clear
    /// (SKChatBubbleManager.spectatorBubble; owner 2026-12-07: the narrow bubble wrapped and cut a
    /// line a seat's showed whole).
    func spectatorBubblePlacement(badge: CGRect, bubbleSize size: CGSize, spectating: Bool, voice watcherVoice: CGRect? = nil) -> (center: CGPoint, rank: Int, clear: Bool) {
        let G = Self.gap, M = Self.margin
        // a watcher's own voice button by the badge (watcherVoiceSpot) is never covered
        let voice: [CGRect] = spectating ? [] : watcherVoice.map { [$0] } ?? []
        // the bid panel covers the transient layer on my bid turn: keep the bubble off its band
        let keeps = spectatorKeeps(spectating: spectating) + (spectating ? [] : [bidBand]) + [badge, bottomBarRect] + voice
        let hard = spectatorBubbleHardKeeps(spectating: spectating) + [badge, bottomBarRect] + voice
        let minX = safeRect.minX + M, maxX = safeRect.maxX - M
        func fit(_ x: CGFloat) -> CGFloat { min(max(x, minX), max(minX, maxX - size.width)) }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: fit(x), y: y, width: size.width, height: size.height) }
        var spots = [
            at(badge.maxX - size.width, badge.maxY + G),
            at(badge.minX - G - size.width, badge.midY - size.height / 2),
            at(badge.maxX - size.width, badge.minY - G - size.height),
        ]
        // then higher up the badge's edge (past a trick card or a bid bubble), 4 pt steps
        var y = badge.maxY + G + 4
        while y + size.height <= topLimit {
            spots.append(at(badge.maxX - size.width, y))
            y += 4
        }
        // the tiers in order, each a spot or nil, and whether its spot is clear (of the keeps; the
        // Mac's also of the card backs, a seat's bid bubble aside): the first spot found wins
        var tiers: [(spot: () -> CGRect?, clear: Bool)] = []
        if spectatorBubbleHugsBadge {
            // the Mac (owner 2026-12-06: the bubble showed over the right seat): its seated eye sits
            // right of my seat's row, inside the bid band and under the right seat's bid bubble, so
            // the spot above it was never clear and the climb up its edge ended on that seat's card
            // backs. The eye's own spots come first; a plain seated eye is hidden under my bid
            // panel on my bid turn (GameContainerView), so its bubble may use the band too (a
            // watcher's eye stays up beside the read-only sheet: the band stays out for it)
            let fanRects = Array((self.fans(spectating: spectating) ?? [:]).values)
            let freeBand = !spectating && voice.isEmpty
            let soft = keeps.filter { !freeBand || $0 != bidBand } + fanRects
            let hardMac = hard.filter { !freeBand || $0 != bidBand } + fanRects
            let hug = badgeHugSpots(badge: badge, cluster: voice.reduce(badge) { $0.union($1) }, size: size, at: at)
            // then over a seat's bid bubble (up while bidding and the first trick), never a trick card
            let bids = [Positions.RelativePosition.top, .left, .right, .bottom].map { bubbleRect($0) }
            let overBids = soft.filter { !bids.contains($0) }
            tiers += [
                ({ hug.above.first { self.isClear($0, keeps: soft) } }, true), ({ hug.above.first { self.isClear($0, keeps: overBids) } }, true),
                ({ hug.beside.first { self.isClear($0, keeps: soft) } }, true), ({ hug.beside.first { self.isClear($0, keeps: overBids) } }, true),
                ({ hug.above.first { self.isClear($0, keeps: hardMac) } }, false), ({ hug.beside.first { self.isClear($0, keeps: hardMac) } }, false),
                ({ spots.first { self.isClear($0, keeps: keeps + fanRects) } }, true), ({ spots.first { self.isClear($0, keeps: hard + fanRects) } }, false),
            ]
        }
        // a phone has little room by the badge: like a seat's chat bubble, a 5 s spectator line may
        // then cover a trick slot, a bid bubble or the history, never a seat, the hand, HSI / voice,
        // the corner buttons or (seated) the bid band
        tiers += [
            ({ spots.first { self.isClear($0, keeps: keeps) } }, true),
            ({ spots.first { self.isClear($0, keeps: hard) } }, false),
            ({ self.nearestClearBubble(to: spots[0], size: size, keeps: hard) }, false),
        ]
        // On the Mac, whose bubble never covers the card backs (its own tiers keep it off them),
        // `clear` (a seat-wide bubble may go there) also needs the spot off them: the shared phone
        // tiers below the Mac's do not keep it off (review 2026-12-07), and there the narrow bubble
        // is used. iOS keeps the phone rule (a 5 s line may cover backs, as the narrow one does).
        // The spots themselves are unchanged.
        let cardBacks = spectatorBubbleHugsBadge ? Array((self.fans(spectating: spectating) ?? [:]).values) : []
        for (rank, tier) in tiers.enumerated() {
            if let r = tier.spot() {
                let clear = tier.clear && !cardBacks.contains { TableLayout.overlaps(r, $0) }
                return (CGPoint(x: r.midX, y: r.midY), rank, clear)
            }
        }
        let last = clampAboveBottomBar(spots[0])
        return (CGPoint(x: last.midX, y: last.midY), tiers.count, false)
    }

    /// The Mac's table places the spectator bubble by the eye's own spots first
    /// (`badgeHugSpots`). Keyed on the Mac table's chrome (the score in the window's toolbar,
    /// set only there), so every iOS layout, and the iOS digests run on a Mac, stay as they were.
    var spectatorBubbleHugsBadge: Bool { chrome.scoreBarInToolbar }

    /// The spots right by the eye, nearest first: above it (above a watcher's mic too), sliding
    /// across it (at least 16 pt over it) in 4 pt steps, at its top and up to 16 pt higher; then
    /// beside it (and the mic), left then right, from its middle out.
    func badgeHugSpots(badge: CGRect, cluster: CGRect, size: CGSize, at: (CGFloat, CGFloat) -> CGRect) -> (above: [CGRect], beside: [CGRect]) {
        let G = Self.gap, w = size.width, h = size.height
        let x0 = badge.maxX - w
        let xs = Array(stride(from: badge.minX + 16 - w, through: badge.maxX - 16, by: 4)).sorted { abs($0 - x0) < abs($1 - x0) }
        var above: [CGRect] = [], beside: [CGRect] = []
        for dy in stride(from: CGFloat(0), through: 16, by: 4) {
            for x in [x0] + xs { above.append(at(x, cluster.maxY + G + dy)) }
        }
        var dys: [CGFloat] = [0]
        var d: CGFloat = 4
        // at least 16 pt of the bubble beside the eye (or the mic)
        while d <= (cluster.height + h) / 2 - 16 { dys += [d, -d]; d += 4 }
        for dy in dys {
            let y = cluster.midY - h / 2 + dy
            beside.append(at(cluster.minX - G - w, y))
            beside.append(at(cluster.maxX + G, y))
        }
        return (above, beside)
    }

    /// The clear spot for a `size` bubble nearest `first`, on a 4 pt grid of the safe rect.
    private func nearestClearBubble(to first: CGRect, size: CGSize, keeps: [CGRect]) -> CGRect? {
        let M = Self.margin
        var best: CGRect?
        var bestD = CGFloat.infinity
        var y = safeRect.minY + chrome.bottomBar
        while y + size.height <= min(safeRect.maxY, topLimit) {
            var x = safeRect.minX + M
            while x + size.width <= safeRect.maxX - M {
                let r = CGRect(x: x, y: y, width: size.width, height: size.height)
                let d = hypot(x - first.minX, y - first.minY)
                if d < bestD, isClear(r, keeps: keeps) { best = r; bestD = d }
                x += 4
            }
            y += 4
        }
        return best
    }

    /// `r` clamped into the safe rect, above the bottom pill and below the top bar.
    private func clampAboveBottomBar(_ r: CGRect) -> CGRect {
        func c(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo <= hi ? min(max(v, lo), hi) : lo }
        let top = min(safeRect.maxY, topLimit)
        return CGRect(x: c(r.minX, safeRect.minX + Self.margin, safeRect.maxX - Self.margin - r.width),
                      y: c(r.minY, safeRect.minY + chrome.bottomBar, top - r.height), width: r.width, height: r.height)
    }

    /// The over-the-shoulder view's eye and the watcher's OWN voice button as one cluster (owner
    /// 2026-11-21: "when spectating your unmute controls should be above the eye", then "mic
    /// and eye as one cluster"): the mic directly above the eye badge, centred on it, `gap`
    /// between them, on every device and pose. The cluster sits where the badge of the seated
    /// layout sits when the mic's place above it is clear; else the two move TOGETHER to the
    /// clear spot nearest it (up and down the right and left edges, along the badge's row, then
    /// anywhere), never splitting. Clear of the hand, my seat's row (the watched seat's), the
    /// seats (with their bid bubbles and dealer buttons), the card backs, the trick cards, the
    /// piles, the corner buttons, the fold, and the bid band with the clock pill above it (the
    /// watched seat's read-only bid sheet), so neither ever hides under the sheet; the /help
    /// column keeps off the cluster (`AssistLayout.Keeps.cluster`). A watcher always has the
    /// mic's place, shown or not, so the eye never moves when voice starts. Scene coordinates.
    struct WatcherCluster: Equatable {
        var badge: CGRect
        var voice: CGRect
        var union: CGRect { badge.union(voice) }
    }

    /// The badge of `watcherCluster` for a watcher, else the usual spot.
    func spectatorBadge(spectating: Bool, watching: Bool, bidding: Bool) -> CGRect {
        watching && !spectating ? watcherCluster(bidding: bidding).badge : spectatorBadge(spectating: spectating)
    }

    /// The watcher's voice button (`watcherCluster(bidding:).voice`).
    func watcherVoiceSpot(bidding: Bool) -> CGRect { watcherCluster(bidding: bidding).voice }

    /// The bid clock's pill above the bid band's trailing top corner (BidOverlayView: its
    /// bottom on the panel's top edge, Theme.Space.s3 in from the trailing edge), at its largest
    /// (the pill's type stops at xLarge), scene units.
    static let bidClockPillBox = CGSize(width: 80, height: 32)

    /// The read-only bid sheet: its band (and a gap above it) and the clock's pill.
    var bidSheetKeeps: [CGRect] {
        let p = Self.bidClockPillBox
        return [CGRect(x: bidBand.minX, y: bidBand.minY, width: bidBand.width, height: bidBand.height + 2),
                CGRect(x: bidBand.maxX - 12 - p.width, y: bidBand.maxY, width: p.width + 12, height: p.height)]
    }

    /// The cluster: one spot for the whole hand where one keeps clear of the trick cards and
    /// the read-only bid sheet both; else (a small pane: an SE, the Duo closed) a spot for the
    /// bidding (`bidding`: the sheet may show, no trick cards on the table) and one for the play
    /// (trick cards, no sheet).
    func watcherCluster(bidding: Bool) -> WatcherCluster {
        // a few searches per layout, asked for by several views each render: kept per layout
        if let hit = WatcherClusterCache.shared.get(self, bidding) { return hit }
        let c = solveWatcherCluster(bidding: bidding)
        WatcherClusterCache.shared.put(self, bidding, c)
        return c
    }

    private func solveWatcherCluster(bidding: Bool) -> WatcherCluster {
        let s = Self.voiceButtonSize, G = Self.gap
        let w = Self.spectatorBadgeSize.width, h = Self.spectatorBadgeSize.height
        func cluster(_ x: CGFloat, _ y: CGFloat) -> WatcherCluster {
            let badge = CGRect(x: x, y: y, width: w, height: h)
            return WatcherCluster(badge: badge, voice: CGRect(x: badge.midX - s / 2, y: badge.maxY + G, width: s, height: s))
        }
        func clear(_ c: WatcherCluster, _ keeps: [CGRect]) -> Bool { isClear(c.badge, keeps: keeps) && isClear(c.voice, keeps: keeps) }
        let tricks = [Positions.RelativePosition.top, .left, .right, .bottom].map(trickRect)
        func phase(_ k: [CGRect]) -> [CGRect] { bidding ? k.filter { !tricks.contains($0) } + bidSheetKeeps : k }
        let extra = [Positions.RelativePosition.top, .left, .right].map(dealerChip) + Array((fans(spectating: false) ?? [:]).values)
        let base = spectatorBadge(spectating: false)
        let home = cluster(base.minX, base.minY)
        // the whole hand's spot (the eye and mic stay put from the deal to the last trick)
        let both = spectatorKeeps(spectating: false) + bidSheetKeeps + extra
        let keeps = phase(spectatorKeeps(spectating: false)) + extra
        if clear(home, both) && columnRoom(home, bidding: bidding) >= fullColumnRoom(bidding: bidding) { return home }
        if let c = bestCluster(base: base, keeps: keeps, both: both, bidding: bidding, make: cluster, clear: clear) { return c }
        // a packed table (an SE-size pane while the score bar shows a bore): over a seat's card
        // backs at worst, still clear of its avatar, name, bid bubble and dealer button
        let dealers = [Positions.RelativePosition.top, .left, .right].map(dealerChip)
        let noFans = phase(spectatorKeeps(spectating: false)) + dealers
        if let c = bestCluster(base: base, keeps: noFans, both: noFans, bidding: bidding, make: cluster, clear: clear) { return c }
        // then clear of what is always on screen (never the hand, a seat or the sheet)
        let hard = phase(spectatorKeeps(spectating: false, soft: false)) + extra
        if let c = bestCluster(base: base, keeps: hard, both: hard, bidding: bidding, make: cluster, clear: clear) { return c }
        let top = min(safeRect.maxY, topLimit)
        let y = min(max(base.minY, safeRect.minY), max(safeRect.minY, top - h - G - s))
        let x = min(max(base.minX, safeRect.minX), max(safeRect.minX, safeRect.maxX - w))
        return cluster(x, y)
    }

    /// What the watcher's cluster covers, by name ([] = clear; the probe "table.shoulder"
    /// cluster= and the tests): the hand, the watched seat's row, the seats' avatars, names, bid
    /// bubbles and dealer buttons, the card backs, the piles, the corner buttons, the fold, the
    /// safe area, and the trick cards (play) or the read-only bid sheet with its clock (bidding).
    func watcherClusterProblems(bidding: Bool) -> [String] {
        let c = watcherCluster(bidding: bidding)
        var keeps = watchKeeps(spectating: false).filter { k in
            k.0 != "spectators" && k.0 != "banner" && k.0 != "bidPanel" && !(bidding && k.0.hasPrefix("trick."))
        }
        if bidding { keeps += bidSheetKeeps.map { ("bidPanel", $0) } }
        var out: [String] = []
        for part in [c.badge, c.voice] {
            if part.minX < safeRect.minX - 0.01 || part.maxX > safeRect.maxX + 0.01 || part.minY < safeRect.minY + chrome.bottomBar - 0.01
                || part.maxY > topLimit + 0.01 { out.append("safeArea") }
            for (name, k) in keeps where Self.overlaps(k, part) { out.append(name) }
        }
        if TableLayout.overlaps(c.badge, c.voice) { out.append("eachOther") }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }


    /// The /help column's narrowest (AssistLayout.minWidth 240 and its 16 pt sides), pane points.
    static let watcherColumnMinWidth: CGFloat = 272

    /// The room the /help column has above the read-only sheet (bidding) or the watched seat's
    /// row and lifted hand (play), up to the score bar: what `columnRoom` is measured against.
    private func fullColumnRoom(bidding: Bool) -> CGFloat { max(0, topLimit - columnFloor(bidding: bidding)) }

    private func columnFloor(bidding: Bool) -> CGFloat {
        bidding ? bidBand.maxY + Self.bidClockPillBox.height : max(liftTop, seatRow.content.maxY)
    }

    /// The column's height left by the cluster `c`: all of it where the cluster is out of its
    /// band or leaves it its narrowest width beside it (AssistLayout narrows it), else the larger
    /// of the room above and below it (AssistLayout takes that one).
    private func columnRoom(_ c: WatcherCluster, bidding: Bool) -> CGFloat {
        let u = c.union, floor = columnFloor(bidding: bidding), full = fullColumnRoom(bidding: bidding)
        guard u.maxY > floor, u.minY < topLimit else { return full }
        let minW = Self.watcherColumnMinWidth / max(zoom, 0.01)
        if max(u.minX - Self.gap - safeRect.minX, safeRect.maxX - u.maxX - Self.gap) >= minW { return full }
        return max(0, max(topLimit - u.maxY - Self.gap, u.minY - Self.gap - floor))
    }

    /// The best clear cluster under `keeps` (a 4 pt grid and both pane edges): the most room it
    /// leaves the /help column (8 pt steps; a full column wherever one can), then one clear for
    /// the whole hand (`both`), then the nearest to `base`.
    private func bestCluster(base: CGRect, keeps: [CGRect], both: [CGRect], bidding: Bool,
                             make: (CGFloat, CGFloat) -> WatcherCluster,
                             clear: (WatcherCluster, [CGRect]) -> Bool) -> WatcherCluster? {
        let w = Self.spectatorBadgeSize.width, M = Self.margin
        let tall = Self.spectatorBadgeSize.height + Self.gap + Self.voiceButtonSize
        let top = min(safeRect.maxY, topLimit) - tall
        var best: (c: WatcherCluster, room: Int, both: Bool, d: CGFloat)?
        func consider(_ x: CGFloat, _ y: CGFloat) {
            let c = make(x, y)
            guard clear(c, keeps) else { return }
            let room = Int(columnRoom(c, bidding: bidding) / 8)
            let d = hypot(x - base.minX, y - base.minY)
            if let b = best {
                if room < b.room { return }
                if room == b.room {
                    let isBoth = clear(c, both)
                    if !isBoth && b.both { return }
                    if isBoth == b.both && d >= b.d { return }
                    best = (c, room, isBoth, d)
                    return
                }
            }
            best = (c, room, clear(c, both), d)
        }
        let lo = safeRect.minX + M, hi = safeRect.maxX - M - w
        var y = safeRect.minY
        while y <= top {
            var x = lo
            while x <= hi {
                consider(x, y)
                x += 4
            }
            consider(hi, y)
            y += 4
        }
        return best?.c
    }

    /// What a spectator chat bubble never covers.
    func spectatorBubbleHardKeeps(spectating: Bool) -> [CGRect] {
        var keeps = spectatorKeeps(spectating: spectating, soft: false).filter { k in
            ![Positions.RelativePosition.top, .left, .right, .bottom].contains { trickRect($0) == k }
        }
        if !spectating { keeps.append(bidBand) }
        return keeps
    }
}
