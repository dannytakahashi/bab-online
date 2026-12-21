import Foundation

/// One trick won this deal (`ScoreSlice.wonTricks`): its number in the hand (1 for the first),
/// the seat that won it and its cards in play order (the lead first).
struct WonTrick: Equatable {
    var number: Int
    var winner: Int
    var cards: [PlayedCard]
}

/// Looking back at the tricks won this hand (the Mac's trick review, owner 2026-12-05; iOS's,
/// TrickReviewTouch, 2026-12-21; the web's TrickManager hover fan). Pure: which pile each won trick sits on (TrickHistoryNode's rows,
/// in the order they were won), which piles a viewer may look at, and the words VoiceOver and the
/// popover use. The rule is the web's (`TrickManager.completeTrick` / `restoreTrickHistory`:
/// `faceUp = mine || this._isSpectatorMode`): a seat (a lazy owner too) looks only at its own
/// team's pile, at a Get Your Bid table only its own; a pure spectator at every pile; a watcher
/// over the shoulder (the web's `spectator` is false for it) at the watched seat's team's pile,
/// as that seat would.
enum TrickReview {
    /// TrickHistoryNode's rows: my team's (my own pile at three seats), the opponents' (the next
    /// in turn's at three seats) and the one after's (three seats only).
    enum Row: String, CaseIterable, Equatable {
        case team, opp, opp2
    }

    /// An icon of a row: its row and its place in that row (0 for the first won).
    struct Key: Hashable {
        var row: Row
        var index: Int
    }

    /// A trick the viewer may look at, with its icon.
    struct Item: Equatable {
        var key: Key
        var trick: WonTrick
    }

    /// The row a trick won by `winner` sits on, as the table is drawn from `view`.
    static func row(winner: Int, view: Int, seats: Int) -> Row {
        if seats == 3 {
            if winner == view { return .team }
            return winner == Positions.around(view, seats: 3).opp1 ? .opp : .opp2
        }
        return Positions.getTeamNumber(winner) == Positions.getTeamNumber(view) ? .team : .opp
    }

    /// Each row's tricks in the order they were won (nothing when the deal's tricks are not
    /// known: an older snapshot whose history does not match its counts).
    static func rows(_ s: TableState) -> [Row: [WonTrick]] {
        guard !s.scores.wonTricksUnknown else { return [:] }
        let view = s.table.viewer.viewPosition
        var out: [Row: [WonTrick]] = [:]
        for t in s.scores.wonTricks {
            out[row(winner: t.winner, view: view, seats: s.table.seats), default: []].append(t)
        }
        return out
    }

    /// A pure spectator (never a watcher over the shoulder) looks at every pile.
    static func seesEveryPile(_ s: TableState) -> Bool {
        s.table.viewer.role == .spectator && s.table.viewer.watchedSeat == nil
    }

    /// Whether the viewer may look at `row`'s tricks: their own team's (own pile) always, the
    /// others only as a pure spectator. Nobody before seating (an entrant, no table).
    static func mayReview(_ row: Row, _ s: TableState) -> Bool {
        guard s.table.phase.showsTable else { return false }
        switch s.table.viewer.role {
        case .seat, .lazyWatcher: return row == .team
        case .spectator: return seesEveryPile(s) || row == .team
        case .entrant, .none: return false
        }
    }

    /// The trick under icon `key`, when the viewer may look at it and all its cards are known.
    static func item(_ s: TableState, _ key: Key) -> Item? {
        guard mayReview(key.row, s), let list = rows(s)[key.row], list.indices.contains(key.index) else { return nil }
        let t = list[key.index]
        guard t.cards.count == s.table.seats else { return nil }
        return Item(key: key, trick: t)
    }

    /// Every trick the viewer may look at, in the order they were won.
    static func reviewable(_ s: TableState) -> [Item] {
        var out: [Item] = []
        for (row, list) in rows(s) where mayReview(row, s) {
            for (i, t) in list.enumerated() where t.cards.count == s.table.seats {
                out.append(Item(key: Key(row: row, index: i), trick: t))
            }
        }
        return out.sorted { $0.trick.number < $1.trick.number }
    }

    /// What closes an open review when it changes: the game, the deal, the tricks won, who looks
    /// and from where, and whether the table shows.
    struct Signature: Equatable {
        var gameId: String?
        var dealSeq: Int
        var won: Int
        var unknown: Bool
        var role: ViewerRole
        var view: Int
        var watched: Int?
        var showsTable: Bool

        init(_ s: TableState) {
            gameId = s.table.gameId
            dealSeq = s.table.deal?.dealSeq ?? 0
            won = s.scores.wonTricks.count
            unknown = s.scores.wonTricksUnknown
            role = s.table.viewer.role
            view = s.table.viewer.viewPosition
            watched = s.table.viewer.watchedSeat
            showsTable = s.table.phase.showsTable
        }
    }

    // MARK: - Words

    /// A seat's name (the owner rule: a lazy or resigned seat by its owner, never "Team 1").
    static func name(_ pos: Int, _ s: TableState) -> String { s.players.ownerName(pos) }

    /// "Trick 3, won by kim" (VoiceOver's label for the icon and the popover's title).
    static func label(_ t: WonTrick, _ s: TableState) -> String {
        "Trick \(t.number), won by \(name(t.winner, s))"
    }

    /// The cards in play order, who played each: "hal: 4 of Clubs, jon: 6 of Clubs, ivy: Queen of
    /// Clubs, kim: Ace of Clubs" (VoiceOver's value).
    static func value(_ t: WonTrick, _ s: TableState) -> String {
        t.cards.map { "\(name($0.position, s)): \($0.card.displayName)" }.joined(separator: ", ")
    }
}

// MARK: - The store's part (TableReducer)

extension TableReducer {
    /// A trick collected live (trickComplete): kept with its cards in play order, whatever the
    /// cards known (a trick always counts, so each pile's icons stay in step with the counts).
    /// Numbered by the tricks kept (a snapshot numbers its history 1…n, and a snapshot's trick
    /// number may disagree with that history's length: never two tricks under one number); by
    /// the table's trick number only when the deal's tricks are not known (nothing shows then).
    static func keepWonTrick(_ s: inout TableState, winner: Int, cards: [PlayedCard], number: Int) {
        let n = s.scores.wonTricksUnknown ? number : s.scores.wonTricks.count + 1
        s.scores.wonTricks.append(WonTrick(number: n, winner: winner, cards: cards))
    }

    /// A snapshot's won tricks (its trickHistory, or a Get Your Bid carrier's gyb.trickHistory):
    /// each trick's cards are in play order from its lead. `expected`: each pile's count as the
    /// piles show it (by team at four seats, by seat at three: `pile` maps a winner to its key).
    /// Unknown (nothing shown this deal, `ScoreSlice.wonTricksUnknown`) when the history does not
    /// add up to those counts or names a seat the table does not have.
    static func wonTricks(history: [(winner: Int, lead: Int, cards: [Card])], seats: Int,
                          expected: [Int: Int], pile: (Int) -> Int) -> (tricks: [WonTrick], unknown: Bool) {
        let seatRange = 1...seats
        var tricks: [WonTrick] = []
        var byPile: [Int: Int] = [:]
        for (i, h) in history.enumerated() {
            guard seatRange.contains(h.winner), seatRange.contains(h.lead), h.cards.count <= seats else { return ([], true) }
            var pos = h.lead
            var played: [PlayedCard] = []
            for card in h.cards {
                played.append(PlayedCard(card: card, position: pos))
                pos = Positions.rotate(pos, seats: seats)
            }
            tricks.append(WonTrick(number: i + 1, winner: h.winner, cards: played))
            byPile[pile(h.winner), default: 0] += 1
        }
        let matches = expected.allSatisfy { byPile[$0.key, default: 0] == $0.value } && byPile.keys.allSatisfy { expected[$0] != nil }
        return matches ? (tricks, false) : ([], true)
    }
}
