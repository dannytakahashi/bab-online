#if os(macOS)
import SwiftUI
import AppKit

/// What the trick review's popover shows (pure, from the store: TrickReview's words).
struct TrickReviewModel: Equatable {
    struct Played: Equatable {
        var card: Card
        var position: Int
        var name: String
        var led: Bool
        var won: Bool
    }

    var key: TrickReview.Key
    var number: Int
    var winner: String
    var cards: [Played]
    /// "Trick 3, won by kim" (the popover's spoken title, the icon's VoiceOver label).
    var label: String
    /// The cards in play order with who played each (VoiceOver's value).
    var value: String

    init(_ item: TrickReview.Item, _ s: TableState) {
        let t = item.trick
        key = item.key
        number = t.number
        winner = TrickReview.name(t.winner, s)
        cards = t.cards.enumerated().map { i, c in
            Played(card: c.card, position: c.position, name: TrickReview.name(c.position, s), led: i == 0, won: c.position == t.winner)
        }
        label = TrickReview.label(t, s)
        value = TrickReview.value(t, s)
    }
}

/// The popover's content (macOS): the trick's number and winner, then its cards as the table
/// draws them, in play order, each over the name of who played it, the lead marked by Game
/// History's triangle and the winning card by the accent colour's ring and a checkmark (the
/// Mac's Game History page uses the same two symbols: GameHistoryMacPages.Symbol).
///
/// `compact`: smaller cards and type, for a table too small for the regular size on any side of
/// the icon (TrickReviewPlacement tries the regular size first).
struct TrickReviewCard: View {
    let model: TrickReviewModel
    var compact = false

    static let cardWidth: CGFloat = 46
    static let column: CGFloat = 70
    static let compactCardWidth: CGFloat = 34
    static let compactColumn: CGFloat = 52

    private var cardWidth: CGFloat { compact ? Self.compactCardWidth : Self.cardWidth }
    private var column: CGFloat { compact ? Self.compactColumn : Self.column }
    /// The cards' row: the title line takes this width (a long winner's name is cut there, never
    /// widening the popover past the cards).
    private var rowWidth: CGFloat {
        let n = CGFloat(model.cards.count)
        return n * column + max(0, n - 1) * (compact ? 2 : 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Trick \(model.number)")
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                    .fixedSize()
                Text("Won by \(model.winner)")
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: rowWidth, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.label)
            .accessibilityIdentifier("trickReview.title")
            HStack(alignment: .top, spacing: compact ? 2 : 4) {
                ForEach(Array(model.cards.enumerated()), id: \.offset) { i, c in
                    played(c, i)
                }
            }
        }
        .padding(.horizontal, compact ? 8 : 12)
        .padding(.vertical, compact ? 7 : 10)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trickReview")
    }

    private func played(_ c: TrickReviewModel.Played, _ i: Int) -> some View {
        VStack(spacing: compact ? 3 : 5) {
            Image(nsImage: CardTextureGenerator.image(for: c.card))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: cardWidth)
                .overlay {
                    if c.won {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if c.won {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .font(.system(size: compact ? 12 : 15, weight: .semibold))
                            .offset(x: compact ? 5 : 6, y: compact ? -5 : -6)
                    }
                }
                .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
            HStack(spacing: 2) {
                if c.led {
                    Image(systemName: GameHistoryMacPages.Symbol.led)
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                }
                // a long name wraps to a second line before it is cut (the full name: the AX label)
                Text(c.name)
                    .font(compact ? .caption2 : .caption)
                    .fontWeight(c.won ? .semibold : .regular)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: column - 4)
        }
        .frame(width: column)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(c))
        .accessibilityIdentifier("trickReview.card.\(i)")
    }

    /// "hal: Jack of Diamonds, led" / "ivy: 9 of Diamonds, won the trick".
    static func spoken(_ c: TrickReviewModel.Played) -> String {
        var words = "\(c.name): \(c.card.displayName)"
        if c.led { words += ", led" }
        if c.won { words += ", won the trick" }
        return words
    }
}
#endif

#if os(macOS)
/// VoiceOver's way to the trick review (macOS): one element per won trick the viewer may look at,
/// over its icon (the icons themselves are drawing only: TrickHistoryNode), labelled "Trick 3, won
/// by kim", its value the cards in play order with who played each, and its action opening the
/// popover on that trick (Left / Right then step, Esc closes: the keys' mode). Opponents' tricks
/// have none for a seat; a pure spectator has one per trick.
struct TrickReviewAccessibility: View {
    let state: TableState
    let layout: TableLayout
    let open: (TrickReview.Key) -> Void

    var body: some View {
        let solo = state.table.seats == 3
        ForEach(TrickReview.reviewable(state), id: \.key) { item in
            let rect = layout.window(Self.iconRect(item.key, layout: layout, solo: solo))
            Color.clear
                .frame(width: rect.width, height: rect.height)
                .accessibilityElement()
                .exposesValueOnMac()
                .accessibilityLabel(TrickReview.label(item.trick, state))
                .accessibilityValue(TrickReview.value(item.trick, state))
                .accessibilityHint("Shows the trick's cards. Left and Right step through your tricks, Escape closes.")
                .accessibilityIdentifier("history.review.\(item.key.row.rawValue).\(item.key.index)")
                .accessibilityAction(named: "Show Cards") { open(item.key) }
                .accessibilityAction { open(item.key) }
                .allowsHitTesting(false)
                .offset(x: rect.minX, y: rect.minY)
        }
    }

    /// An icon's rect in the scene (the layout's history block: TrickHistoryNode's rows).
    static func iconRect(_ key: TrickReview.Key, layout: TableLayout, solo: Bool) -> CGRect {
        let icon = solo ? TrickHistoryNode.soloIcon : TableLayout.historyIcon
        let x = layout.historyOrigin.x + CGFloat(key.index) * layout.historySpacing
        let y = layout.historyOrigin.y + TrickHistoryNode.rowY(key.row.rawValue, solo: solo)
        return CGRect(x: x - icon.width / 2, y: y - icon.height / 2, width: icon.width, height: icon.height)
    }
}
#endif
