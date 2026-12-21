#if os(iOS)
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Looking back at the tricks won this hand on iPhone and iPad (owner 2026-12-21; the Mac's hover
/// popover is GameSKScene+TrickReview+macOS.swift). The won-trick piles are one touch target: a
/// tap shows the latest trick's cards in a small card by the pile, a finger sliding along the pile
/// steps through the tricks, and the card's arrows do too. Who may look is TrickReview's rule.
///
/// Nothing is modal: my hand stays playable under an open review. A touch anywhere else closes it
/// and still does its own job (`OutsideTouch`); so does a new trick, a new deal or a change of who
/// looks (TrickReview.Signature). Where it goes: TrickReviewTouch.place.
struct TrickReviewLayer: View {
    let state: TableState
    let layout: TableLayout
    /// The log drawer covers the table: an open review closes.
    let covered: Bool

    @State private var open: TrickReview.Key?
    @State private var sliding = false
    /// A line of the card's type; the layer's type size is capped where it is used.
    @ScaledMetric(relativeTo: .footnote) private var line: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var titleFocused: Bool

    private var solo: Bool { state.table.seats == 3 }

    var body: some View {
        let hit = TrickReviewTouch.hitRect(layout)
        let rows = TrickReviewTouch.rows(state)
        let item = open.flatMap { TrickReview.item(state, $0) }
        let place = item == nil ? nil : TrickReviewTouch.place(state, layout: layout, handCount: TableRenderModel(state).hand?.cards.count ?? 0, line: line)
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if !rows.isEmpty {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: hit.width, height: hit.height)
                    .gesture(pileGesture(hit))
                    .offset(x: hit.minX, y: hit.minY)
                    .accessibilityHidden(true)  // a pile's element is below
                ForEach(rows, id: \.self) { pileElement($0) }
            }
            if let item, let place {
                iconRing(item.key)
                OutsideTouch(keep: [hit, place.frame]) { open = nil }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                TrickReviewTouchCard(model: TrickReviewModel(item, state), metrics: place.metrics, line: line,
                                     arrows: TrickReview.reviewable(state).count > 1,
                                     previous: TrickReviewTouch.step(item.key, by: -1, state).map { key in { step(to: key) } },
                                     next: TrickReviewTouch.step(item.key, by: 1, state).map { key in { step(to: key) } },
                                     titleFocused: $titleFocused)
                    .frame(width: place.frame.width, height: place.frame.height)
                    .accessibilityAction(.escape) { open = nil }
                    .offset(x: place.frame.minX, y: place.frame.minY)
                    .transition(.motion(.scale(scale: 0.94).combined(with: .opacity), reduceMotion: reduceMotion))
            }
        }
        .animation(.easeOut(duration: 0.15), value: open == nil)
        .onChange(of: TrickReview.Signature(state)) { open = nil }
        .onChange(of: covered) { _, now in if now { open = nil } }
    }

    // MARK: - The pile

    private func pileGesture(_ hit: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if !sliding, hypot(v.translation.width, v.translation.height) < TrickReviewTouch.slideDistance { return }
                sliding = true
                let p = CGPoint(x: hit.minX + v.location.x, y: hit.minY + v.location.y)
                guard let key = TrickReviewTouch.key(at: p, state, layout: layout), key != open else { return }
                open = key
                HapticManager.selection()
            }
            .onEnded { v in
                defer { sliding = false }
                guard !sliding else { return }
                let p = CGPoint(x: hit.minX + v.startLocation.x, y: hit.minY + v.startLocation.y)
                if let row = TrickReviewTouch.key(at: p, state, layout: layout)?.row { tapped(row) }
            }
    }

    /// A tap on a pile: its latest trick, or closed when that pile's review is up.
    private func tapped(_ row: TrickReview.Row) {
        if open?.row == row {
            open = nil
        } else {
            open = TrickReviewTouch.latest(row, state)
            HapticManager.selection()
        }
    }

    private func step(to key: TrickReview.Key) {
        open = key
        HapticManager.selection()
        if let item = TrickReview.item(state, key) {
            A11y.announce("\(TrickReview.label(item.trick, state)). \(TrickReview.value(item.trick, state))")
        }
    }

    /// The icon of the trick on show.
    private func iconRing(_ key: TrickReview.Key) -> some View {
        let r = layout.window(layout.trickIconRect(key, solo: solo)).insetBy(dx: -1, dy: -1)
        return RoundedRectangle(cornerRadius: 2, style: .continuous)
            .strokeBorder(Theme.textPrimary, lineWidth: 2)
            .frame(width: r.width, height: r.height)
            .offset(x: r.minX, y: r.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// VoiceOver's pile (the icons are drawing only): "Tricks won by ivy and hal", how many, and
    /// a double tap shows the latest.
    private func pileElement(_ row: TrickReview.Row) -> some View {
        let tricks = TrickReview.reviewable(state).filter { $0.key.row == row }
        let icons = tricks.map { layout.window(layout.trickIconRect($0.key, solo: solo)) }
        let r = icons.dropFirst().reduce(icons.first ?? .zero) { $0.union($1) }
        return Color.clear
            .frame(width: r.width, height: r.height)
            .accessibilityElement()
            .accessibilityLabel(TrickReview.pileLabel(row, state))
            .accessibilityValue("\(tricks.count)")
            .accessibilityHint(open?.row == row ? "Closes the trick" : "Shows the latest trick's cards")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("history.pile.\(row.rawValue)")
            .accessibilityAction {
                tapped(row)
                if open != nil { titleFocused = true }
            }
            .allowsHitTesting(false)
            .offset(x: r.minX, y: r.minY)
    }
}

/// The review's card: "Trick 3 · Won by hal", then the cards in play order, each over its player's name; Game History's marks (the triangle led, gold won it).
private struct TrickReviewTouchCard: View {
    let model: TrickReviewModel
    let metrics: TrickReviewTouch.Metrics
    let line: CGFloat
    let arrows: Bool
    /// nil: no trick that way.
    let previous: (() -> Void)?
    let next: (() -> Void)?
    var titleFocused: AccessibilityFocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 0) {
            if arrows { arrow("chevron.left", "Earlier trick", "trickReview.previous", previous) }
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Trick \(model.number)")
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize()
                    Text("Won by \(model.winner)")
                        .foregroundStyle(Theme.textSecondary)
                        .truncationMode(.tail)
                }
                .font(.footnote)
                .lineLimit(1)
                .frame(height: line)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(model.label)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("trickReview.title")
                .accessibilityFocused(titleFocused)
                HStack(spacing: 0) {
                    ForEach(Array(model.cards.enumerated()), id: \.offset) { i, c in played(c, i) }
                }
                .padding(.top, TrickReviewTouch.titleGap)
            }
            .padding(.vertical, TrickReviewTouch.pad)
            .padding(.horizontal, arrows ? 0 : TrickReviewTouch.pad)
            if arrows { arrow("chevron.right", "Later trick", "trickReview.next", next) }
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.surface)  // solid: it may lie over a card in play
                .elevation(Theme.Elevation.e2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .strokeBorder(Theme.inputBorder, lineWidth: 1)
        )
        .contentShape(Rectangle())  // a touch on the card never reaches the felt under it
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trickReview")
    }

    private func played(_ c: TrickReviewModel.Played, _ i: Int) -> some View {
        VStack(spacing: TrickReviewTouch.nameGap) {
            TrickReviewFace(card: c.card, width: metrics.cardWidth)
                .frame(width: metrics.cardWidth, height: metrics.cardHeight)
                // the ring round the card, never over its rank
                .overlay {
                    if c.won {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Theme.gold, lineWidth: 2.5)
                            .padding(-3)
                    }
                }
            HStack(spacing: 2) {
                if c.led {
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.caption2)
                        .imageScale(.small)
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(c.name)
                    .font(.caption)
                    .fontWeight(c.won ? .semibold : .regular)
                    .foregroundStyle(c.won ? Theme.gold : Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: metrics.column - 4)
            .frame(height: line)
        }
        .frame(width: metrics.column)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(c.spoken)
        .accessibilityIdentifier("trickReview.card.\(i)")
    }

    private func arrow(_ symbol: String, _ label: String, _ id: String, _ action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.bold))
                .foregroundStyle(action == nil ? Theme.textDim.opacity(0.4) : Theme.textPrimary)
                .frame(width: metrics.arrow)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// A card small enough for four in a row on a phone: the table's art at this size has a 5 pt rank,
/// so this is the rank and the suit alone, as large as the card takes, in the deck's inks (the
/// jokers in their table corner words' red and black).
private struct TrickReviewFace: View {
    let card: Card
    let width: CGFloat

    var body: some View {
        let face = GameHistory.face(card)
        VStack(spacing: 0) {
            Text(face.rank)
                .font(.system(size: width * 0.52, weight: .bold, design: .rounded))
                .tracking(face.rank.count > 1 ? -1 : 0)  // "10", "HI"
            Image(systemName: Self.symbol(card.suit)).font(.system(size: width * 0.42))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(Self.ink(card).color)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Palette.Card.face.color, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    static func ink(_ card: Card) -> ThemeColor {
        card.isJoker ? (card.rank == .hi ? Theme.CardInk.red : Theme.CardInk.black) : Theme.CardInk.ink(card.suit)
    }

    static func symbol(_ suit: Suit) -> String {
        switch suit {
        case .spades: return "suit.spade.fill"
        case .hearts: return "suit.heart.fill"
        case .diamonds: return "suit.diamond.fill"
        case .clubs: return "suit.club.fill"
        case .joker: return "star.fill"
        }
    }
}

/// Reports a touch that goes down anywhere in the window outside `keep` (this view's coordinates)
/// and takes no part in it: the recognizer fails at once, so a hand card, a seat or a button gets
/// the touch as ever.
private struct OutsideTouch: UIViewRepresentable {
    let keep: [CGRect]
    let onTouch: () -> Void

    func makeUIView(context: Context) -> Watcher { Watcher() }

    func updateUIView(_ view: Watcher, context: Context) {
        view.keep = keep
        view.onTouch = onTouch
    }

    static func dismantleUIView(_ view: Watcher, coordinator: ()) { view.detach() }

    final class Watcher: UIView {
        var keep: [CGRect] = []
        var onTouch: () -> Void = {}
        private let recognizer = DownRecognizer(target: nil, action: nil)

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesBegan = false
            recognizer.delaysTouchesEnded = false
            recognizer.onDown = { [weak self] touch in
                guard let self else { return }
                let p = touch.location(in: self)
                if !self.keep.contains(where: { $0.contains(p) }) { self.onTouch() }
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(recognizer)
        }

        func detach() { recognizer.view?.removeGestureRecognizer(recognizer) }
    }

    final class DownRecognizer: UIGestureRecognizer {
        var onDown: (UITouch) -> Void = { _ in }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            touches.forEach(onDown)
            state = .failed
        }
    }
}
#endif
