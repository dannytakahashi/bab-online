import Foundation

// Game History (owner 2026-11-28): a player reads their own finished games back, down to which
// card each seat played in each trick. The server sends everything (server/socket/
// historyHandlers.js): gameHistoryResponse.games (the list's rows) and gameDetailResponse.game
// (the scorecard's rows plus every hand's tricks); the app computes no score. The web's twin is
// client/src/state/gameHistory.js; the rules and the words below are its (GameHistoryTests runs
// its fixture, client/src/testing/historyGame.js). Three levels, drawn by Views/Profile/GameHistory*:
//
//   listRow   one game of the list: date, result, score, partner, opponents
//   sheet     one game: our scorecard (Scorecard.model) plus the deals thrown away
//   hand      one hand: the four dealt hands, the bids, and a row per trick, a column per seat
//
// Every model is seen from the viewer's own seat (`position`; seat 1 when the record no longer
// names it): me, my partner, then the next seat in turn and its partner, as the scorecard.

enum GameHistory {
    // MARK: - The wire, read leniently (a row that cannot be drawn is dropped)

    /// A finished game (contract $defs.historyGame). Seat arrays by position - 1.
    struct Game: Equatable, Identifiable {
        let gameId: String
        /// ms since 1970; 0 for none.
        let completedAt: Int
        let names: [String]
        /// My seat, or nil when the record no longer names it.
        let position: Int?
        /// [seats 1 and 3, seats 2 and 4]
        let scores: [Int]
        var id: String { gameId }

        static func from(_ any: Any?) -> Game? {
            guard let d = any as? [String: Any], let id = StatsWire.string(d["gameId"]),
                  let names = d["names"] as? [Any], names.count == 4,
                  let raw = d["scores"] as? [Any], raw.count == 2 else { return nil }
            let scores = raw.compactMap(GameHistory.int)
            guard scores.count == 2 else { return nil }
            return Game(gameId: id, completedAt: max(0, GameHistory.int(d["completedAt"]) ?? 0),
                        names: names.map { $0 as? String ?? "" }, position: GameHistory.position(d["position"]), scores: scores)
        }
    }

    struct Trick: Equatable {
        let lead: Int
        let winner: Int
        /// By position - 1.
        let cards: [Card]
        /// The positions whose card the seat's human did not play (a lazy, AFK or resign bot).
        let auto: [Int]
    }

    /// Who made a bid: the seat's player, a bot playing for it, or the bid clock.
    enum By: Equatable { case player, bot, timeout }

    struct Redeal: Equatable { let bids: [String]; let botBids: [Int]; let timeoutBids: [Int] }

    struct Hand: Equatable {
        let row: ScorecardRow
        let tricks: [Trick]
        let botBids: [Int]
        let timeoutBids: [Int]
        let redeals: [Redeal]

        func by(_ position: Int) -> By { GameHistory.by(botBids, timeoutBids, position) }
    }

    /// One of my own costliest moves (contract $defs.coachMove) and what the Mary bot does there;
    /// mine is in the hand's row or trick.
    struct CoachMove: Equatable {
        enum Choice: Equatable {
            case bid(String)
            /// Tricks from 1.
            case card(Card, trick: Int)
        }
        /// The hand's place in `Detail.hands`.
        let hand: Int
        /// How much it lowered my team's chance to win the game, in percentage points.
        let cost: Int
        let mary: Choice

        /// 0 for the bid: play order within a hand.
        var trick: Int { if case .card(_, let trick) = mary { return trick } else { return 0 } }
    }

    /// A whole game (contract $defs.historyGameDetail), only the hands that can be drawn.
    struct Detail: Equatable {
        let game: Game
        let hands: [Hand]
        /// The costliest first; empty when none cost much; nil (show nothing) when not sent or
        /// when none of those sent can be drawn.
        let coach: [CoachMove]?

        /// nil when there is nothing to draw (the list row's fields and one whole hand at least).
        static func from(_ any: Any?) -> Detail? {
            guard let game = Game.from(any), let d = any as? [String: Any] else { return nil }
            let rows = Scorecard.rows(fromJSON: d["scorecard"]) ?? []
            let hands = (d["hands"] as? [Any] ?? []).compactMap { hand($0, rows) }
            return hands.isEmpty ? nil : Detail(game: game, hands: hands, coach: coach(d["coach"], game, hands))
        }

        private static func coach(_ any: Any?, _ game: Game, _ hands: [Hand]) -> [CoachMove]? {
            guard let sent = any as? [Any] else { return nil }
            let moves = game.position == nil ? [] : sent.compactMap { coachMove($0, hands) }
            return moves.isEmpty && !sent.isEmpty ? nil : moves
        }

        private static func coachMove(_ any: Any, _ hands: [Hand]) -> CoachMove? {
            guard let d = any as? [String: Any], let no = GameHistory.int(d["handNo"]),
                  let hand = hands.firstIndex(where: { $0.row.handNo == no }),
                  let cost = GameHistory.int(d["cost"]), (1...100).contains(cost) else { return nil }
            if let bid = d["bid"] as? String {
                return ScorecardRow.isBid(bid) ? CoachMove(hand: hand, cost: cost, mary: .bid(bid)) : nil
            }
            guard let trick = GameHistory.int(d["trick"]), hands[hand].tricks.indices.contains(trick - 1),
                  let card = (d["card"] as? [String: Any]).flatMap(Card.from), isCard(card) else { return nil }
            return CoachMove(hand: hand, cost: cost, mary: .card(card, trick: trick))
        }

        private static func hand(_ any: Any, _ rows: [ScorecardRow]) -> Hand? {
            guard let d = any as? [String: Any], let no = GameHistory.int(d["handNo"]), let row = rows.first(where: { $0.handNo == no }),
                  row.bids.count == 4, row.points.count == 2,
                  let raw = d["tricks"] as? [Any], raw.count == row.handSize else { return nil }
            let tricks = raw.compactMap(trick)
            guard tricks.count == raw.count else { return nil }
            let redeals = (d["redeals"] as? [Any] ?? []).compactMap { r -> Redeal? in
                guard let r = r as? [String: Any], let bids = r["bids"] as? [Any], bids.count == 4 else { return nil }
                return Redeal(bids: bids.map { $0 as? String ?? "\u{2013}" }, botBids: positions(r["botBids"]), timeoutBids: positions(r["timeoutBids"]))
            }
            return Hand(row: row, tricks: tricks, botBids: positions(d["botBids"]), timeoutBids: positions(d["timeoutBids"]), redeals: redeals)
        }

        private static func trick(_ any: Any) -> Trick? {
            guard let d = any as? [String: Any], let lead = position(d["lead"]), let winner = position(d["winner"]),
                  let raw = d["cards"] as? [Any], raw.count == 4 else { return nil }
            let cards = raw.compactMap { ($0 as? [String: Any]).flatMap(Card.from) }.filter(isCard)
            guard cards.count == 4 else { return nil }
            return Trick(lead: lead, winner: winner, cards: cards, auto: positions(d["auto"]))
        }
    }

    /// A whole number of the wire (never a JSON boolean or a string).
    static func int(_ any: Any?) -> Int? { any is String ? nil : StatsWire.int(any) }
    static func position(_ any: Any?) -> Int? { int(any).flatMap { (1...4).contains($0) ? $0 : nil } }
    private static func positions(_ any: Any?) -> [Int] { (any as? [Any] ?? []).compactMap(position) }
    /// The joker has no rank but HI and LO, and no other suit has them.
    static func isCard(_ c: Card) -> Bool { c.isJoker == (c.rank == .hi || c.rank == .lo) }

    static func by(_ botBids: [Int], _ timeoutBids: [Int], _ position: Int) -> By {
        botBids.contains(position) ? .bot : timeoutBids.contains(position) ? .timeout : .player
    }

    // MARK: - Cards

    /// A card as the page draws it: its index, its suit mark (★ for a joker) and its words.
    struct Face: Equatable {
        let rank: String
        let symbol: String
        let suit: Suit
        let spoken: String
        var joker: Bool { suit == .joker }
        /// "10♥", "HI★"
        var text: String { rank + symbol }
    }

    static func face(_ card: Card) -> Face {
        let mark: String
        switch card.suit {
        case .joker:
            let hi = card.rank == .hi
            return Face(rank: hi ? "HI" : "LO", symbol: "\u{2605}", suit: .joker, spoken: hi ? "high joker" : "low joker")
        case .spades: mark = "\u{2660}"
        case .hearts: mark = "\u{2665}"
        case .diamonds: mark = "\u{2666}"
        case .clubs: mark = "\u{2663}"
        }
        let word: String
        switch card.rank {
        case .ace: word = "ace"
        case .king: word = "king"
        case .queen: word = "queen"
        case .jack: word = "jack"
        default: word = card.rank.rawValue
        }
        return Face(rank: card.rank.rawValue, symbol: mark, suit: card.suit, spoken: "\(word) of \(card.suit.rawValue)")
    }

    private static let rankOrder: [Rank] = [.two, .three, .four, .five, .six, .seven, .eight, .nine, .ten, .jack, .queen, .king, .ace]
    private static let suitOrder: [Suit] = [.spades, .hearts, .clubs, .diamonds]

    /// The trump suit, or nil (a turned joker: no trump).
    private static func trumpSuit(_ trump: Card?) -> Suit? { trump.flatMap { $0.isJoker ? nil : $0.suit } }

    /// A dealt hand in reading order: jokers, then the trump suit, then the other suits, high to low.
    static func sorted(_ cards: [Card], trump: Card?) -> [Card] {
        let suits = trumpSuit(trump).map { t in [t] + suitOrder.filter { $0 != t } } ?? suitOrder
        func key(_ c: Card) -> Int {
            if c.isJoker { return c.rank == .hi ? 0 : 1 }
            return 2 + (suits.firstIndex(of: c.suit) ?? 0) * 13 + (12 - (rankOrder.firstIndex(of: c.rank) ?? 0))
        }
        return cards.sorted { key($0) < key($1) }
    }

    // MARK: - The list

    enum Result: String, Equatable {
        case won = "Won", lost = "Lost", tied = "Tied"
    }

    struct ListRow: Equatable {
        let gameId: String
        let date: String
        let result: Result
        let mine: Int
        let theirs: Int
        /// The pairs' colours, mine first, by seat as on the scorecard (Theme.team).
        let colours: [Int]
        let partner: String
        let opponents: [String]
        let spoken: String

        /// "with Ann · vs Bo & Cy"
        var who: String { "with \(partner) \u{00B7} vs \(opponents.joined(separator: " & "))" }
    }

    /// Me, my partner, then the next seat in turn and its partner.
    static func seatOrder(_ position: Int?) -> [Int] {
        let me = position ?? 1
        let r = Positions.getRelativePositions(myPos: me)
        return [me, r.partner, r.opp1, r.opp2]
    }

    /// A seat's name ("You" is never used: names read the same on every screen).
    static func name(_ game: Game, _ position: Int) -> String {
        let i = position - 1
        let n = game.names.indices.contains(i) ? game.names[i] : ""
        return n.isEmpty ? "Player \(position)" : n
    }

    /// "312", "−40" (a true minus, as the points column).
    static func scoreText(_ n: Int) -> String { n < 0 ? "\u{2212}\(-n)" : "\(n)" }

    /// "Nov 27, 2026" in the reader's locale; "" for no date.
    static func dateLabel(_ ms: Int, locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        guard ms > 0 else { return "" }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone)
        style.calendar = locale.calendar
        return Date(timeIntervalSince1970: Double(ms) / 1000).formatted(style)
    }

    static func listRow(_ game: Game, locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) -> ListRow {
        let order = seatOrder(game.position)
        let colours = [Positions.getTeamNumber(order[0]), Positions.getTeamNumber(order[2])]
        let mine = game.scores[colours[0] - 1], theirs = game.scores[colours[1] - 1]
        let result: Result = mine > theirs ? .won : mine < theirs ? .lost : .tied
        let names = order.map { name(game, $0) }
        let plain = names.map(Scorecard.plainName)
        let date = dateLabel(game.completedAt, locale: locale, timeZone: timeZone)
        return ListRow(gameId: game.gameId, date: date, result: result, mine: mine, theirs: theirs, colours: colours,
                       partner: names[1], opponents: [names[2], names[3]],
                       spoken: "\(date.isEmpty ? "" : "\(date). ")\(result.rawValue) \(Scorecard.spokenNumber(mine)) to "
                           + "\(Scorecard.spokenNumber(theirs)), with \(plain[1]) against \(plain[2]) and \(plain[3])")
    }

    // MARK: - A game's scorecard

    struct Sheet: Equatable {
        let model: Scorecard.Model
        /// The all-zero deals thrown away before a hand, by its handNo, bids in the columns' order.
        let redeals: [Int: [Scorecard.Redeal]]
        /// A row's hand (`hand(_:index:)`), by its handNo.
        let index: [Int: Int]
    }

    /// One game's scorecard, as the results screen's for the same rows (no bot labels there,
    /// owner; the hand's page has them).
    static func sheet(_ detail: Detail) -> Sheet {
        let game = detail.game
        let card = Scorecard.model(rows: detail.hands.map(\.row), solo: false, me: game.position, name: { name(game, $0) })
        var redeals: [Int: [Scorecard.Redeal]] = [:], index: [Int: Int] = [:]
        let rows = zip(card.rows, detail.hands).enumerated().map { i, pair -> Scorecard.Row in
            let (r, hand) = pair
            index[r.handNo] = i
            if !hand.redeals.isEmpty {
                redeals[r.handNo] = hand.redeals.map { d in
                    Scorecard.Redeal(handSize: r.hand.size, bids: card.players.map { d.bids[$0.position - 1] })
                }
            }
            let n = hand.redeals.count
            let first = n == 0 ? "" : " Redealt \(n == 1 ? "once" : "\(n) times") first."
            return Scorecard.Row(handNo: r.handNo, hand: r.hand, dealer: r.dealer, cells: r.cells, scores: r.scores,
                                 current: r.current, spoken: r.spoken + first)
        }
        return Sheet(model: Scorecard.Model(solo: card.solo, players: card.players, pairs: card.pairs, scoreColumns: card.scoreColumns, rows: rows),
                     redeals: redeals, index: index)
    }

    // MARK: - A hand, trick by trick

    struct HandPlayer: Equatable, Identifiable {
        let position: Int
        let name: String
        /// Theme.team
        let colour: Int
        let cell: Scorecard.Cell
        let by: By
        /// Sorted; every dealt card is played, so it is the seat's cards in the tricks.
        let dealt: [Face]
        let spoken: String
        var id: Int { position }

        var bid: String { cell.bid ?? "\u{2013}" }
        var took: Int { cell.took ?? 0 }
        /// The server's fault list has the seat (a set bore's too).
        let fault: Bool
    }

    struct TrickCell: Equatable, Identifiable {
        let position: Int
        let face: Face
        let led: Bool
        let won: Bool
        /// A bot played it for the seat.
        let auto: Bool
        var id: Int { position }
    }

    struct TrickRow: Equatable, Identifiable {
        let no: Int
        let cells: [TrickCell]
        /// "Trump broken" at the first trick with a trump or a joker.
        let note: String
        let spoken: String
        var id: Int { no }
    }

    struct HandModel: Equatable {
        let index: Int
        let count: Int
        let handNo: Int
        let size: Int
        let trump: Face?
        let dealer: String
        let players: [HandPlayer]
        let tricks: [TrickRow]
        /// The game log's own words for a set hand's faults.
        let faults: [String]
        /// My costliest moves in this hand, in play order.
        let coach: [CoachRow]

        /// "Hand 3 of 13"
        var place: String { "Hand \(index + 1) of \(count)" }
        /// Between the Previous and Next buttons.
        var placeShort: String { "\(index + 1) of \(count)" }
    }

    private static func byWords(_ by: By) -> String {
        switch by {
        case .player: return ""
        case .bot: return " (a bot bid for them)"
        case .timeout: return " (out of time)"
        }
    }

    static func hand(_ detail: Detail, index: Int) -> HandModel? {
        guard detail.hands.indices.contains(index) else { return nil }
        let game = detail.game, hand = detail.hands[index], row = hand.row
        let order = seatOrder(game.position)
        func plain(_ p: Int) -> String { Scorecard.plainName(name(game, p)) }
        let trump = trumpSuit(row.trump)
        var broken = false
        let tricks = hand.tricks.enumerated().map { i, t -> TrickRow in
            var note = ""
            if !broken, t.cards.contains(where: { $0.isJoker || $0.suit == trump }) {
                broken = true
                note = "Trump broken"
            }
            let cells = order.map { p in
                TrickCell(position: p, face: face(t.cards[p - 1]), led: t.lead == p, won: t.winner == p, auto: t.auto.contains(p))
            }
            let said = cells.map { "\(plain($0.position)) \($0.led ? "led" : "played") the \($0.face.spoken)\($0.auto ? " (a bot played it)" : "")" }
            return TrickRow(no: i + 1, cells: cells, note: note,
                            spoken: "Trick \(i + 1). \(said.joined(separator: ", ")). \(plain(t.winner)) won.\(note.isEmpty ? "" : " \(note).")")
        }
        let players = order.map { p -> HandPlayer in
            let cell = Scorecard.cell(row, p)
            let by = hand.by(p)
            let dealt = sorted(hand.tricks.map { $0.cards[p - 1] }, trump: row.trump).map(face)
            let bid = cell.bid ?? "\u{2013}", bore = bid.contains("B")
            let fault = row.faults.contains(p)
            let end = cell.role == .boreSet ? ", set" : fault ? ", at fault" : ""
            return HandPlayer(position: p, name: name(game, p), colour: Positions.getTeamNumber(p), cell: cell, by: by, dealt: dealt,
                              spoken: "\(plain(p)): bid \(bore ? Scorecard.boreWords(bid) : bid)\(byWords(by)), took \(cell.took ?? 0)\(end). "
                                  + "Dealt \(dealt.map(\.spoken).joined(separator: ", ")).",
                              fault: fault)
        }
        return HandModel(index: index, count: detail.hands.count, handNo: row.handNo, size: row.handSize, trump: row.trump.map(face),
                         dealer: (1...4).contains(row.dealer) ? plain(row.dealer) : "", players: players, tricks: tricks,
                         faults: players.filter(\.fault).map { "Fault: \(Scorecard.plainName($0.name)) (bid \($0.bid), took \($0.took))" },
                         coach: (coach(detail) ?? []).filter { $0.hand == index }.sorted { $0.trick < $1.trick })
    }

    // MARK: - The coach

    static let coachTitle = "Coach"
    static let coachIntro = "Your costliest choices, and what the Mary bot would do. The percentage is how much each one lowered "
        + "your team's chance to win."
    static let coachNone = "None of your choices cost much in this game."
    static let coachPrivate = "Only you can see this."

    /// A stretch of a coach row's line: plain words, or a bid or card to make stand out.
    enum CoachPiece: Equatable {
        case words(String), bid(String), card(Face)

        var text: String {
            switch self {
            case .words(let s), .bid(let s): return s
            case .card(let face): return face.text
            }
        }
    }

    struct CoachRow: Equatable, Identifiable {
        /// The hand page this row opens (`hand(_:index:)`).
        let hand: Int
        /// 0 for the bid.
        let trick: Int
        /// "Hand of 12 · Trick 8", "Hand of 13 · Bid"
        let place: String
        /// "You led J♥. The Mary bot leads 2♠."
        let line: [CoachPiece]
        /// "−23%" (a true minus)
        let cost: String
        let spoken: String
        var id: String { "\(hand).\(trick)" }
    }

    /// The game's coach rows in the order sent; nil shows nothing.
    static func coach(_ detail: Detail) -> [CoachRow]? {
        guard let moves = detail.coach, let me = detail.game.position else { return nil }
        return moves.map { coachRow($0, detail.hands[$0.hand], me) }
    }

    private static func coachRow(_ move: CoachMove, _ hand: Hand, _ me: Int) -> CoachRow {
        let did: String, does: String, when: String
        let mine: CoachPiece, marys: CoachPiece
        switch move.mary {
        case .bid(let bid):
            (did, does, when) = ("bid", "bids", "Bid")
            (mine, marys) = (.bid(hand.row.bids[me - 1]), .bid(bid))
        case .card(let card, let no):
            let trick = hand.tricks[no - 1]
            (did, does) = trick.lead == me ? ("led", "leads") : ("played", "plays")
            when = "Trick \(no)"
            (mine, marys) = (.card(face(trick.cards[me - 1])), .card(face(card)))
        }
        func said(_ piece: CoachPiece) -> String {
            switch piece {
            case .words(let s): return s
            case .bid(let bid): return bid.contains("B") ? Scorecard.boreWords(bid) : bid
            case .card(let face): return "the \(face.spoken)"
            }
        }
        let size = hand.row.handSize
        return CoachRow(hand: move.hand, trick: move.trick, place: "Hand of \(size) \u{00B7} \(when)",
                        line: [.words("You \(did) "), mine, .words(". The Mary bot \(does) "), marys, .words(".")],
                        cost: "\u{2212}\(move.cost)%",
                        spoken: "Hand of \(size), \(when.lowercased()). You \(did) \(said(mine)). The Mary bot \(does) \(said(marys)). "
                            + "It lowered your team's chance to win by \(move.cost) percent.")
    }
}
