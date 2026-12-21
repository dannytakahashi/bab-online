import Foundation

/// What the trick review shows (pure, from the store: TrickReview's words), for the Mac's popover
/// (TrickReviewCard+macOS.swift) and the iOS card over the pile (TrickReviewLayer+iOS.swift).
struct TrickReviewModel: Equatable {
    struct Played: Equatable {
        var card: Card
        var position: Int
        var name: String
        var led: Bool
        var won: Bool

        /// "hal: Jack of Diamonds, led" / "ivy: 9 of Diamonds, won the trick".
        var spoken: String {
            var words = "\(name): \(card.displayName)"
            if led { words += ", led" }
            if won { words += ", won the trick" }
            return words
        }
    }

    var key: TrickReview.Key
    var number: Int
    var winner: String
    var cards: [Played]
    /// "Trick 3, won by kim" (the spoken title, the icon's VoiceOver label).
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

extension TableLayout {
    /// A won-trick icon's rect in the scene (the history block: TrickHistoryNode's rows; `solo`:
    /// a three-seat table's three rows).
    func trickIconRect(_ key: TrickReview.Key, solo: Bool) -> CGRect {
        let icon = solo ? TrickHistoryNode.soloIcon : Self.historyIcon
        let x = historyOrigin.x + CGFloat(key.index) * historySpacing
        let y = historyOrigin.y + TrickHistoryNode.rowY(key.row.rawValue, solo: solo)
        return CGRect(x: x - icon.width / 2, y: y - icon.height / 2, width: icon.width, height: icon.height)
    }
}
