import CoreGraphics

/// The iOS trick review's decisions (pure; owner 2026-12-21): which trick a touch on the won-trick
/// piles means, the card's size, and where it goes. The icons are about 11 pt apart on a phone,
/// too small to pick one, so the whole block is one target: a tap opens the latest trick, a finger
/// sliding along it steps through the tricks under it, and the card has arrows. Rects are the
/// pane's points (`TableLayout.window`), y down.
enum TrickReviewTouch {
    /// A finger that moved this far is sliding along the pile, not tapping it.
    static let slideDistance: CGFloat = 8
    /// Between the pile and the card.
    static let gap: CGFloat = 6
    /// The card keeps this far inside the safe area's sides.
    static let sideInset: CGFloat = 6

    // MARK: - Which trick

    /// The whole history block with its borders, at least a touch target each way: it reserves
    /// room for 13 icons, so the table keeps everything else off it.
    static func hitRect(_ L: TableLayout) -> CGRect {
        let p = TrickHistoryNode.borderPad
        var r = L.window(L.historyRect.insetBy(dx: -p, dy: -p))
        let target: CGFloat = 44
        if r.width < target { r.size.width = target }
        if r.height < target { r = r.insetBy(dx: 0, dy: (r.height - target) / 2) }
        return r
    }

    /// The trick whose icon is nearest `p`: the nearest row the viewer may look at, then along it.
    static func key(at p: CGPoint, _ s: TableState, layout L: TableLayout) -> TrickReview.Key? {
        let solo = s.table.seats == 3
        let icons = TrickReview.reviewable(s).map { (key: $0.key, rect: L.window(L.trickIconRect($0.key, solo: solo))) }
        guard let dy = icons.map({ abs($0.rect.midY - p.y) }).min() else { return nil }
        return icons.filter { abs(abs($0.rect.midY - p.y) - dy) < 0.5 }
            .min { abs($0.rect.midX - p.x) < abs($1.rect.midX - p.x) }?.key
    }

    /// The latest trick of `row` the viewer may look at.
    static func latest(_ row: TrickReview.Row, _ s: TableState) -> TrickReview.Key? {
        TrickReview.reviewable(s).last { $0.key.row == row }?.key
    }

    /// The rows with a trick the viewer may look at, in TrickHistoryNode's order.
    static func rows(_ s: TableState) -> [TrickReview.Row] {
        let have = Set(TrickReview.reviewable(s).map(\.key.row))
        return TrickReview.Row.allCases.filter(have.contains)
    }

    /// The card's arrows: the trick won before / after `key` of those the viewer may look at.
    static func step(_ key: TrickReview.Key, by delta: Int, _ s: TableState) -> TrickReview.Key? {
        let items = TrickReview.reviewable(s)
        guard let i = items.firstIndex(where: { $0.key == key }), items.indices.contains(i + delta) else { return nil }
        return items[i + delta].key
    }

    // MARK: - The card's size

    struct Metrics: Equatable {
        var cardWidth: CGFloat
        var column: CGFloat
        var arrow: CGFloat

        /// Phones and the Duo; four columns and both arrows fit a 375 pt screen.
        static let compact = Metrics(cardWidth: 42, column: 57, arrow: 40)
        /// Where it fits (an iPad).
        static let regular = Metrics(cardWidth: 60, column: 80, arrow: 44)

        var cardHeight: CGFloat { cardWidth * TableLayout.cardSize.height / TableLayout.cardSize.width }
    }

    static let pad: CGFloat = 8
    static let titleGap: CGFloat = 6
    static let nameGap: CGFloat = 4

    /// `line`: a line of the card's type (it grows with Dynamic Type); `arrows`: more than one
    /// trick to step through.
    static func size(_ m: Metrics, cards: Int, line: CGFloat, arrows: Bool) -> CGSize {
        CGSize(width: CGFloat(cards) * m.column + (arrows ? 2 * m.arrow : 2 * pad),
               height: 2 * pad + 2 * line + titleGap + m.cardHeight + nameGap)
    }

    // MARK: - Where it goes

    struct Place: Equatable {
        var metrics: Metrics
        var frame: CGRect
    }

    /// Always next to the pile, never over it (the finger slides along it) nor over my hand: the
    /// first spot that covers nothing, at the regular size, then the compact one: above the pile
    /// (on its left edge, else its right), else left of it. Where none is clear (phones, the Duo),
    /// the compact card above the pile, on whichever edge covers less of `soft` (the trick's four
    /// places, occupied or not, so it never jumps as cards land; the seats; my seat's row).
    static func place(pile: CGRect, options: [(Metrics, CGSize)], hand: CGRect?, soft: [CGRect], bounds: CGRect) -> Place? {
        let inner = bounds.insetBy(dx: sideInset, dy: 0)
        var fallback: Place?
        for (m, size) in options where size.width <= inner.width + 0.01 {
            func x(_ v: CGFloat) -> CGFloat { min(max(v, inner.minX), inner.maxX - size.width) }
            let above = max(pile.minY - gap - size.height, inner.minY)
            let spots = [(CGPoint(x: x(pile.minX), y: above), true), (CGPoint(x: x(pile.maxX - size.width), y: above), true),
                         (CGPoint(x: x(pile.minX - gap - size.width), y: max(pile.maxY - size.height, inner.minY)), false)]
            var least: (cost: CGFloat, place: Place)?
            for (o, isAbove) in spots {
                let f = CGRect(origin: o, size: size)
                if covered(f, [pile]) > 0.5 || covered(f, hand.map { [$0] } ?? []) > 0.5 { continue }
                let cost = covered(f, soft)
                if cost <= 0.5 { return Place(metrics: m, frame: f) }
                if isAbove, cost < (least?.cost ?? .infinity) - 0.5 { least = (cost, Place(metrics: m, frame: f)) }
            }
            fallback = least?.place ?? fallback  // the last size that fits: the compact one
        }
        return fallback
    }

    static func covered(_ f: CGRect, _ keeps: [CGRect]) -> CGFloat {
        keeps.reduce(0) { sum, r in
            let i = f.intersection(r)
            return i.isNull ? sum : sum + i.width * i.height
        }
    }

    /// The card's place on this table.
    static func place(_ s: TableState, layout L: TableLayout, handCount: Int, line: CGFloat) -> Place? {
        let arrows = TrickReview.reviewable(s).count > 1
        let options = [Metrics.regular, .compact].map { ($0, size($0, cards: s.table.seats, line: line, arrows: arrows)) }
        let seats: [Positions.RelativePosition] = [.top, .left, .right] + (handCount > 0 ? [] : [.bottom])
        let soft = [Positions.RelativePosition.top, .left, .right, .bottom].map(L.trickRect)
            + seats.map(L.seatFootprint) + [L.seatRow.content]
        let safe = L.safeRect
        let bounds = L.window(CGRect(x: safe.minX, y: safe.minY, width: safe.width,
                                     height: max(0, min(safe.maxY, L.topLimit) - safe.minY)))
        return place(pile: hitRect(L), options: options, hand: handCount > 0 ? AssistLayout.handBox(L, count: handCount) : nil,
                     soft: soft.map(L.window), bounds: bounds)
    }
}

extension TrickReview {
    /// Whose pile `row` is, for VoiceOver: "Tricks won by ivy and hal".
    static func pileLabel(_ row: Row, _ s: TableState) -> String {
        let seats = s.table.seats, view = s.table.viewer.viewPosition
        let names = (0..<seats).map { (view - 1 + $0) % seats + 1 }
            .filter { self.row(winner: $0, view: view, seats: seats) == row }.map { name($0, s) }
        return "Tricks won by \(names.joined(separator: " and "))"
    }
}
