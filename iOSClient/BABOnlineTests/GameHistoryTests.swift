import XCTest
@testable import BAB_Online

/// Game History (owner 2026-11-28): the models over the web's fixture (client/src/testing/
/// historyGame.js, with the expectations of client/src/state/gameHistory.test.js, so both
/// clients read a game the same way), the requests and what is done with each reply, and the
/// recorded game the UI fixture uses.
final class GameHistoryTests: XCTestCase {
    private func card(_ rank: String, _ suit: String) -> [String: Any] { ["rank": rank, "suit": suit] }
    private func c(_ rank: Rank, _ suit: Suit) -> Card { Card(suit: suit, rank: rank) }
    private let en = Locale(identifier: "en_US")
    private let utc = TimeZone(identifier: "UTC")!
    /// Date.UTC(2026, 10, 27, 20, 0)
    private let at = 1_795_809_600_000

    /// client/src/testing/historyGame.js historyGame(): two hands seen from seat 2 (bo), partner
    /// dee, opponents cy (seat 3, next in turn) and al (seat 1).
    private func historyGame(_ over: [String: Any] = [:]) -> [String: Any] {
        var g: [String: Any] = [
            "gameId": "g-1", "completedAt": at, "names": ["al", "bo", "cy", "dee"], "position": 2, "scores": [-30, 31],
            "scorecard": [
                ["handNo": 6, "handSize": 2, "trump": card("7", "spades"), "dealer": 1, "bids": ["1", "1", "1", "0"], "took": [1, 1, 0, 0],
                 "points": [-20, 11], "scores": [-20, 11], "faults": [3], "set": [true, false]],
                ["handNo": 7, "handSize": 1, "trump": card("HI", "joker"), "dealer": 2, "bids": ["B", "0", "0", "0"], "took": [1, 0, 0, 0],
                 "points": [20, 0], "scores": [0, 11], "faults": [Int](), "set": [false, false]],
            ] as [[String: Any]],
            "hands": [
                ["handNo": 6,
                 "tricks": [
                    ["lead": 2, "winner": 2, "cards": [card("2", "hearts"), card("A", "hearts"), card("10", "hearts"), card("K", "hearts")], "auto": [Int]()],
                    ["lead": 2, "winner": 1, "cards": [card("LO", "joker"), card("3", "clubs"), card("4", "clubs"), card("5", "clubs")], "auto": [3]],
                 ] as [[String: Any]],
                 "botBids": [Int](), "timeoutBids": [Int](),
                 "redeals": [["bids": ["0", "0", "0", "0"], "botBids": [Int](), "timeoutBids": [4]]] as [[String: Any]]],
                ["handNo": 7,
                 "tricks": [["lead": 1, "winner": 1, "cards": [card("A", "spades"), card("2", "spades"), card("3", "diamonds"), card("4", "spades")],
                             "auto": [Int]()]] as [[String: Any]],
                 "botBids": [3], "timeoutBids": [Int](), "redeals": [[String: Any]]()],
            ] as [[String: Any]],
        ]
        for (k, v) in over { g[k] = v }
        return g
    }

    private func row(_ over: [String: Any] = [:]) -> [String: Any] {
        var g = historyGame(over)
        g["scorecard"] = nil
        g["hands"] = nil
        return g
    }

    private func detail(_ over: [String: Any] = [:]) throws -> GameHistory.Detail {
        try XCTUnwrap(GameHistory.Detail.from(historyGame(over)))
    }

    private func game(_ over: [String: Any] = [:]) throws -> GameHistory.Game { try XCTUnwrap(GameHistory.Game.from(row(over))) }

    /// What a socket delivers: the same JSON as Foundation numbers and NSNull.
    private func json(_ o: [String: Any]) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: o)) as? [String: Any])
    }

    // MARK: - Cards (the web's "cards")

    func testACardIsItsIndexItsSuitMarkAndItsWords() {
        let ten = GameHistory.face(c(.ten, .hearts))
        XCTAssertEqual(ten, GameHistory.Face(rank: "10", symbol: "\u{2665}", suit: .hearts, spoken: "10 of hearts"))
        XCTAssertEqual([Suit.spades, .hearts, .diamonds, .clubs].map { GameHistory.face(c(.five, $0)).text },
                       ["5\u{2660}", "5\u{2665}", "5\u{2666}", "5\u{2663}"])
        XCTAssertEqual(GameHistory.face(c(.king, .spades)).spoken, "king of spades")
        XCTAssertEqual(GameHistory.face(c(.ace, .clubs)).spoken, "ace of clubs")
        XCTAssertEqual(GameHistory.face(c(.hi, .joker)), GameHistory.Face(rank: "HI", symbol: "\u{2605}", suit: .joker, spoken: "high joker"))
        XCTAssertEqual(GameHistory.face(c(.lo, .joker)).spoken, "low joker")
        // a joker's rank on a suit, or a suit's on the joker, is no card
        XCTAssertFalse(GameHistory.isCard(c(.hi, .spades)))
        XCTAssertFalse(GameHistory.isCard(c(.two, .joker)))
        XCTAssertTrue(GameHistory.isCard(c(.lo, .joker)))
    }

    func testADealtHandSortsJokersTrumpThenTheOtherSuitsHighToLow() {
        let hand = [c(.two, .clubs), c(.king, .hearts), c(.lo, .joker), c(.three, .diamonds), c(.ace, .hearts), c(.nine, .spades), c(.hi, .joker)]
        func sorted(_ trump: Card) -> [String] { GameHistory.sorted(hand, trump: trump).map { "\($0.rank.rawValue)\($0.suit.rawValue.prefix(1))" } }
        XCTAssertEqual(sorted(c(.seven, .hearts)), ["HIj", "LOj", "Ah", "Kh", "9s", "2c", "3d"])
        XCTAssertEqual(sorted(c(.hi, .joker)), ["HIj", "LOj", "9s", "Ah", "Kh", "2c", "3d"])
    }

    // MARK: - Seats and the list row

    func testTheSeatsAreMineMyPartnersThenTheNextInTurnAndItsPartner() {
        XCTAssertEqual(GameHistory.seatOrder(1), [1, 3, 2, 4])
        XCTAssertEqual(GameHistory.seatOrder(2), [2, 4, 3, 1])
        XCTAssertEqual(GameHistory.seatOrder(4), [4, 2, 1, 3])
        XCTAssertEqual(GameHistory.seatOrder(nil), [1, 3, 2, 4], "a record that no longer names my seat is read from seat 1")
    }

    func testTheListRowReadsTheResultFromMySide() throws {
        let r = GameHistory.listRow(try game(), locale: en, timeZone: utc)
        XCTAssertEqual(r.result, .won)
        XCTAssertEqual(r.colours, [2, 1], "by seat, as on the scorecard")
        XCTAssertEqual([r.mine, r.theirs], [31, -30])
        XCTAssertEqual(r.partner, "dee")
        XCTAssertEqual(r.opponents, ["cy", "al"])
        XCTAssertEqual(r.who, "with dee \u{00B7} vs cy & al")
        XCTAssertEqual(r.date, "Nov 27, 2026")
        XCTAssertEqual(r.spoken, "Nov 27, 2026. Won 31 to minus 30, with dee against cy and al")
        let lost = GameHistory.listRow(try game(["position": 1]), locale: en, timeZone: utc)
        XCTAssertEqual(lost.result, .lost)
        XCTAssertEqual(lost.colours, [1, 2])
        XCTAssertEqual([lost.mine, lost.theirs], [-30, 31])
        XCTAssertEqual(lost.partner, "cy")
        XCTAssertEqual(lost.opponents, ["bo", "dee"])
        XCTAssertEqual(GameHistory.listRow(try game(["scores": [40, 40]])).result, .tied)
        XCTAssertEqual(GameHistory.scoreText(-40), "\u{2212}40")
        XCTAssertEqual(GameHistory.scoreText(40), "40")
        // no date, no seat, an unnamed seat
        let bare = GameHistory.listRow(try game(["completedAt": 0, "position": NSNull(), "names": ["al", "", "cy", "dee"]]))
        XCTAssertEqual(bare.date, "")
        XCTAssertEqual(bare.spoken, "Lost minus 30 to 31, with cy against Player 2 and dee")
    }

    func testARowThatCannotBeDrawnIsRefused() throws {
        XCTAssertNotNil(GameHistory.Game.from(row()))
        XCTAssertNotNil(GameHistory.Game.from(try json(row(["position": NSNull()]))))
        for bad in [row(["gameId": ""]), row(["gameId": 5]), row(["names": ["a"]]), row(["scores": [1]]), row(["scores": ["1", "2"]]),
                    row(["scores": [true, 2]]), [:]] {
            XCTAssertNil(GameHistory.Game.from(bad), "\(bad)")
        }
        XCTAssertNil(GameHistory.Game.from(nil))
        XCTAssertNil(GameHistory.Game.from("g"))
        XCTAssertNil(GameHistory.Game.from(row(["position": 7]))?.position, "no such seat")
    }

    // MARK: - The scorecard

    func testTheSheetIsTheResultsScreensCardFromMySeat() throws {
        let d = try detail(), sheet = GameHistory.sheet(d)
        let names = ["al", "bo", "cy", "dee"]
        let card = Scorecard.model(rows: try XCTUnwrap(Scorecard.rows(fromJSON: historyGame()["scorecard"])), solo: false, me: 2, name: { names[$0 - 1] })
        XCTAssertEqual(sheet.model.players, card.players)
        XCTAssertEqual(sheet.model.pairs, card.pairs)
        XCTAssertEqual(sheet.model.scoreColumns, card.scoreColumns)
        XCTAssertEqual(sheet.model.rows.map(\.cells), card.rows.map(\.cells))
        XCTAssertEqual(sheet.model.rows.map(\.scores), card.rows.map(\.scores))
        XCTAssertEqual(sheet.model.rows.map { "\($0.handNo) \($0.hand.size) \($0.dealer)" }, ["6 2 al", "7 1 bo"])
        XCTAssertEqual(sheet.index, [6: 0, 7: 1])
    }

    func testEachPairKeepsItsNamesAndColourFromEverySeat() throws {
        let seen = try [1, 2, 3, 4, nil].map { seat in
            GameHistory.sheet(try detail(["position": seat.map { $0 as Any } ?? NSNull()])).model.pairs.map { "\($0.label) \($0.colour)" }
        }
        XCTAssertEqual(seen, [["al & cy 1", "bo & dee 2"], ["bo & dee 2", "cy & al 1"], ["cy & al 1", "dee & bo 2"],
                              ["dee & bo 2", "al & cy 1"], ["al & cy 1", "bo & dee 2"]])
    }

    func testTheRedealsAreRowsOfTheirOwnAndTheScorecardNamesNoBot() throws {
        let sheet = GameHistory.sheet(try detail())
        XCTAssertEqual(sheet.redeals, [6: [Scorecard.Redeal(handSize: 2, bids: ["0", "0", "0", "0"])]])
        XCTAssertEqual(sheet.model.rows[0].spoken, "Hand 2, spades. Dealer al. bo bid 1, took 1. dee bid 0, took 0. cy bid 1, took 0, at fault. "
            + "al bid 1, took 1. bo and dee 11, plus 11. cy and al minus 20, minus 20. Redealt once first.")
        // the web's scorecard says "(a bot bid for them)" here; the iOS one has no bot labels (owner)
        XCTAssertTrue(sheet.model.rows[1].spoken.contains("cy bid 0, took 0."), sheet.model.rows[1].spoken)
        XCTAssertEqual(sheet.model.rows[1].cells.map(\.role), [.plain, .plain, .plain, .bore])

        var hands = historyGame()["hands"] as! [[String: Any]]
        hands[0]["redeals"] = [["bids": ["0", "0", "0", "0"]], ["bids": ["0", "0", "0", "0"], "botBids": [1]], ["bids": ["0"]]]
        let twice = GameHistory.sheet(try detail(["hands": hands]))
        XCTAssertTrue(twice.model.rows[0].spoken.hasSuffix(" Redealt 2 times first."), twice.model.rows[0].spoken)
        XCTAssertEqual(twice.redeals[6]?.count, 2, "a malformed one is left out")
        // the bids follow the columns, not the seats
        hands[0]["redeals"] = [["bids": ["1", "2", "3", "4"]]]
        XCTAssertEqual(GameHistory.sheet(try detail(["hands": hands])).redeals[6]?.first?.bids, ["2", "4", "3", "1"])
    }

    func testAHandWithoutItsRowOrWithATrickMissingIsLeftOut() throws {
        let rows = historyGame()["scorecard"] as! [[String: Any]]
        XCTAssertEqual(GameHistory.sheet(try detail(["scorecard": [rows[1]]])).model.rows.map(\.handNo), [7])
        var hands = historyGame()["hands"] as! [[String: Any]]
        var tricks = hands[0]["tricks"] as! [[String: Any]]
        tricks.removeLast()
        hands[0]["tricks"] = tricks
        XCTAssertEqual(GameHistory.sheet(try detail(["hands": hands])).model.rows.map(\.handNo), [7])
        // a card that is none, a lead that is no seat: the hand is left out, never a crash
        tricks = historyGame()["hands"].map { ($0 as! [[String: Any]])[0]["tricks"] as! [[String: Any]] }!
        tricks[0]["cards"] = [card("HI", "spades"), card("A", "hearts"), card("10", "hearts"), card("K", "hearts")]
        hands[0]["tricks"] = tricks
        XCTAssertEqual(try detail(["hands": hands]).hands.map(\.row.handNo), [7])
        tricks[0]["cards"] = [card("2", "hearts"), card("A", "hearts"), card("10", "hearts"), card("K", "hearts")]
        tricks[0]["lead"] = 5
        hands[0]["tricks"] = tricks
        XCTAssertEqual(try detail(["hands": hands]).hands.map(\.row.handNo), [7])
        // nothing left to draw
        XCTAssertNil(GameHistory.Detail.from(historyGame(["hands": [[String: Any]]()])))
        XCTAssertNil(GameHistory.Detail.from(historyGame(["names": ["al"]])))
        XCTAssertNil(GameHistory.Detail.from(historyGame(["scorecard": NSNull()])))
        XCTAssertNil(GameHistory.Detail.from(nil))
    }

    // MARK: - A hand

    func testAHandShowsWhoLedWhoWonAndABotsCardAColumnPerSeat() throws {
        let m = try XCTUnwrap(GameHistory.hand(try detail(), index: 0))
        XCTAssertEqual([m.index, m.count, m.handNo, m.size], [0, 2, 6, 2])
        XCTAssertEqual(m.dealer, "al")
        XCTAssertEqual(m.trump?.text, "7\u{2660}")
        XCTAssertEqual(m.place, "Hand 1 of 2")
        XCTAssertEqual(m.placeShort, "1 of 2")
        func cells(_ t: GameHistory.TrickRow) -> [String] {
            t.cells.map { "\($0.position) \($0.face.text)\($0.led ? " led" : "")\($0.won ? " won" : "")\($0.auto ? " bot" : "")" }
        }
        XCTAssertEqual(cells(m.tricks[0]), ["2 A\u{2665} led won", "4 K\u{2665}", "3 10\u{2665}", "1 2\u{2665}"])
        XCTAssertEqual(m.tricks[0].note, "")
        XCTAssertEqual(cells(m.tricks[1]), ["2 3\u{2663} led", "4 5\u{2663}", "3 4\u{2663} bot", "1 LO\u{2605} won"])
        XCTAssertEqual(m.tricks[1].note, "Trump broken", "al's joker is the first trump of the hand")
        XCTAssertEqual(m.tricks[1].spoken, "Trick 2. bo led the 3 of clubs, dee played the 5 of clubs, cy played the 4 of clubs "
            + "(a bot played it), al played the low joker. al won. Trump broken.")
    }

    func testAHandRebuildsEachDealtHandWithItsBidTricksAndFault() throws {
        let m = try XCTUnwrap(GameHistory.hand(try detail(), index: 0))
        XCTAssertEqual(m.players.map { "\($0.name) \($0.bid) \($0.took) \($0.fault) \($0.dealt.map(\.text).joined(separator: ","))" },
                       ["bo 1 1 false A\u{2665},3\u{2663}", "dee 0 0 false K\u{2665},5\u{2663}", "cy 1 0 true 10\u{2665},4\u{2663}",
                        "al 1 1 false LO\u{2605},2\u{2665}"])
        XCTAssertEqual(m.players.map(\.colour), [2, 2, 1, 1])
        XCTAssertEqual(m.faults, ["Fault: cy (bid 1, took 0)"])
        XCTAssertEqual(m.players[2].spoken, "cy: bid 1, took 0, at fault. Dealt 10 of hearts, 4 of clubs.")
    }

    func testAHandSaysWhoReallyBidAndABoreInWords() throws {
        let m = try XCTUnwrap(GameHistory.hand(try detail(), index: 1))
        XCTAssertEqual(m.players[2].by, .bot)
        XCTAssertTrue(m.players[2].spoken.hasPrefix("cy: bid 0 (a bot bid for them), took 0."), m.players[2].spoken)
        XCTAssertTrue(m.players[3].spoken.hasPrefix("al: bid a bore, took 1."), m.players[3].spoken)
        XCTAssertEqual(m.players[3].cell.role, .bore)
        XCTAssertEqual(m.tricks.map(\.note), [""], "a no-trump hand never says trump broken")
        XCTAssertEqual(m.trump?.text, "HI\u{2605}")
        var hands = historyGame()["hands"] as! [[String: Any]]
        hands[1]["timeoutBids"] = [2]
        let timed = try XCTUnwrap(GameHistory.hand(try detail(["hands": hands]), index: 1))
        XCTAssertEqual(timed.players[0].by, .timeout)
        XCTAssertTrue(timed.players[0].spoken.hasPrefix("bo: bid 0 (out of time), took 0."), timed.players[0].spoken)
        XCTAssertNil(GameHistory.hand(try detail(), index: 2))
        XCTAssertNil(GameHistory.hand(try detail(), index: -1))
    }

    // MARK: - The coach

    /// Hand 6: I (bo, seat 2) bid 1, led the ace of hearts, then the 3 of clubs; hand 7: I bid 0
    /// and played the 2 of spades to al's lead.
    private func coached(_ coach: Any, _ over: [String: Any] = [:]) throws -> GameHistory.Detail {
        try XCTUnwrap(GameHistory.Detail.from(json(historyGame(over.merging(["coach": coach]) { $1 }))))
    }

    func testTheCoachSaysWhatIDidAndWhatMaryDoes() throws {
        let d = try coached([
            ["handNo": 6, "cost": 23, "trick": 2, "card": card("LO", "joker")],
            ["handNo": 7, "cost": 11, "trick": 1, "card": card("10", "diamonds")],
            ["handNo": 6, "cost": 6, "bid": "2B"],
        ])
        let rows = try XCTUnwrap(GameHistory.coach(d))
        XCTAssertEqual(rows.map(\.place), ["Hand of 2 \u{00B7} Trick 2", "Hand of 1 \u{00B7} Trick 1", "Hand of 2 \u{00B7} Bid"])
        XCTAssertEqual(rows.map { $0.line.map(\.text).joined() }, ["You led 3\u{2663}. The Mary bot leads LO\u{2605}.",
                                                                 "You played 2\u{2660}. The Mary bot plays 10\u{2666}.",
                                                                 "You bid 1. The Mary bot bids 2B."])
        XCTAssertEqual(rows.map(\.cost), ["\u{2212}23%", "\u{2212}11%", "\u{2212}6%"])
        XCTAssertEqual(rows.map(\.hand), [0, 1, 0], "the hand each row opens")
        XCTAssertEqual(rows.map(\.spoken), [
            "Hand of 2, trick 2. You led the 3 of clubs. The Mary bot leads the low joker. It lowered your team's chance to win by 23 percent.",
            "Hand of 1, trick 1. You played the 2 of spades. The Mary bot plays the 10 of diamonds. It lowered your team's chance to win by 11 percent.",
            "Hand of 2, bid. You bid 1. The Mary bot bids a double bore. It lowered your team's chance to win by 6 percent.",
        ])
        // a hand's own, in play order
        XCTAssertEqual(GameHistory.hand(d, index: 0)?.coach.map(\.trick), [0, 2])
        XCTAssertEqual(GameHistory.hand(d, index: 1)?.coach.map(\.trick), [1])
    }

    func testTheCoachReadsMyOwnMoveFromEverySeat() throws {
        let coach: [[String: Any]] = [["handNo": 6, "cost": 9, "trick": 1, "card": card("3", "spades")], ["handNo": 7, "cost": 4, "bid": "1"]]
        let mine = ["You played 2\u{2665}. The Mary bot plays 3\u{2660}.", "You led A\u{2665}. The Mary bot leads 3\u{2660}.",
                    "You played 10\u{2665}. The Mary bot plays 3\u{2660}.", "You played K\u{2665}. The Mary bot plays 3\u{2660}."]
        for seat in 1...4 {
            let rows = try XCTUnwrap(GameHistory.coach(try coached(coach, ["position": seat])))
            XCTAssertEqual(rows.map { $0.line.map(\.text).joined() }, [mine[seat - 1], "You bid \(seat == 1 ? "B" : "0"). The Mary bot bids 1."], "seat \(seat)")
        }
    }

    func testNoCostlyMoveIsNotTheSameAsNoCoach() throws {
        XCTAssertEqual(GameHistory.coach(try coached([Any]())), [])
        XCTAssertNil(GameHistory.coach(try detail()), "an older server, or not graded yet")
        XCTAssertNil(GameHistory.coach(try coached(NSNull())))
        XCTAssertEqual(GameHistory.hand(try detail(), index: 0)?.coach, [])
    }

    func testACoachMoveThatCannotBeDrawnIsLeftOut() throws {
        let good: [String: Any] = ["handNo": 6, "cost": 5, "bid": "0"]
        let bad: [Any] = [
            "x", ["cost": 5, "bid": "1"], ["handNo": 5, "cost": 5, "bid": "1"], ["handNo": 6, "bid": "1"], ["handNo": 6, "cost": "5", "bid": "1"],
            ["handNo": 6, "cost": 0, "bid": "1"], ["handNo": 6, "cost": 5, "bid": "5B"], ["handNo": 6, "cost": 5], ["handNo": 6, "cost": 5, "trick": 1],
            ["handNo": 6, "cost": 5, "trick": 0, "card": card("2", "clubs")], ["handNo": 6, "cost": 5, "trick": 3, "card": card("2", "clubs")],
            ["handNo": 6, "cost": 5, "trick": 1, "card": card("HI", "clubs")],
        ]
        for b in bad {
            XCTAssertNil(GameHistory.coach(try coached([b])), "\(b)")
            XCTAssertEqual(GameHistory.coach(try coached([b, good]))?.map(\.trick), [0], "\(b)")
        }
        XCTAssertNil(GameHistory.coach(try coached([good], ["position": NSNull()])), "no seat of mine to read my move from")
    }

    func testNoWordNamesATeam() throws {
        for seat in 1...4 {
            let d = try detail(["position": seat]), sheet = GameHistory.sheet(d)
            var said = [GameHistory.listRow(d.game).spoken, GameHistory.listRow(d.game).who] + sheet.model.rows.map(\.spoken) + sheet.model.pairs.map(\.label)
            for i in 0..<2 {
                let m = try XCTUnwrap(GameHistory.hand(d, index: i))
                said += m.players.map(\.spoken) + m.tricks.map(\.spoken) + m.faults
            }
            for s in said { XCTAssertNil(s.range(of: #"(?i)your team|my team|opponents?\b|team [12]\b|\bT[12]\b"#, options: .regularExpression), s) }
        }
    }

    // MARK: - The recorded game (the UI fixture), as the socket delivers it

    func testTheRecordedGameReadsWhole() throws {
        let reply = try json(UIFixture.gameDetailFixture("fx-1"))
        let d = try XCTUnwrap(GameHistory.Detail.from(reply))
        XCTAssertEqual(d.hands.map(\.row.handSize), [12, 10, 8, 6, 4, 2, 1, 3, 5, 7, 9, 11, 13])
        XCTAssertEqual(d.hands.last?.row.scores, d.game.scores)
        for (i, h) in d.hands.enumerated() {
            // each seat's tricks are the row's, every winner leads next, no card twice
            XCTAssertEqual((1...4).map { p in h.tricks.filter { $0.winner == p }.count }, h.row.took, "hand \(i + 1)")
            for (a, b) in zip(h.tricks, h.tricks.dropFirst()) { XCTAssertEqual(a.winner, b.lead) }
            XCTAssertEqual(Set(h.tricks.flatMap(\.cards)).count, h.row.handSize * 4)
            let m = try XCTUnwrap(GameHistory.hand(d, index: i))
            XCTAssertEqual(m.players.map { $0.dealt.count }, Array(repeating: h.row.handSize, count: 4))
        }
        XCTAssertEqual(GameHistory.sheet(d).redeals.keys.sorted(), [3])
        XCTAssertEqual(d.hands[4].tricks.map(\.auto), Array(repeating: [2], count: 4))
        // the coach's cards were in my hand at that trick
        let moves = try XCTUnwrap(d.coach)
        XCTAssertEqual(GameHistory.coach(d)?.map { $0.line[0] }, [.words("You led "), .words("You played "), .words("You bid ")])
        for case .card(let card, let trick) in moves.map(\.mary) {
            let hand = try XCTUnwrap(moves.first { $0.mary == .card(card, trick: trick) }).hand
            XCTAssertTrue(d.hands[hand].tricks.dropFirst(trick).contains { $0.cards[0] == card }, "\(card)")
        }
    }

    // MARK: - Requests and replies

    private final class Wire {
        let state = GameHistoryState()
        var lists: [Int?] = []
        var details: [String] = []
        var ready = true
        /// (delay, work), in order; a cancelled one is nil.
        var timers: [(() -> Void)?] = []

        init() {
            state.sendList = { [unowned self] in self.lists.append($0) }
            state.sendDetail = { [unowned self] in self.details.append($0) }
            state.isReady = { [unowned self] in self.ready }
            state.schedule = { [unowned self] _, work in
                let i = self.timers.count
                self.timers.append(work)
                return { [weak self] in self?.timers[i] = nil }
            }
        }

        /// Every timer still running fires.
        func fire() {
            let due = timers
            timers = timers.map { _ in nil }
            due.forEach { $0?() }
        }
    }

    private func page(_ n: Int, from: Int = 0, more: Bool, before: Int? = nil) -> [String: Any] {
        var d: [String: Any] = ["success": true, "more": more,
                                "games": (0..<n).map { row(["gameId": "g\(from + $0)", "completedAt": 2_000_000 - (from + $0) * 1000]) }]
        if let before { d["before"] = before }
        return d
    }

    func testOpeningAsksForTheFirstGamesAndShowMoreForTheOnesBefore() {
        let w = Wire()
        XCTAssertFalse(w.state.applyList(response: page(1, more: false)), "nothing is taken while closed")
        w.state.open()
        XCTAssertEqual(w.lists, [nil])
        XCTAssertEqual(w.state.phase, .loading)
        XCTAssertTrue(w.state.applyList(response: page(20, more: true)))
        XCTAssertEqual(w.state.games.count, 20)
        XCTAssertTrue(w.state.more)
        let before = 2_000_000 - 19 * 1000
        w.state.requestMore(retry: false)
        w.state.requestMore()
        XCTAssertEqual(w.lists, [nil, before], "once while it loads")
        XCTAssertTrue(w.state.loadingMore)
        // a page for another place in the list, and a late first page: dropped
        XCTAssertFalse(w.state.applyList(response: page(3, from: 50, more: true, before: 123)))
        XCTAssertFalse(w.state.applyList(response: page(2, more: false)))
        XCTAssertEqual(w.state.games.count, 20)
        // a game already listed is not listed twice
        var next = page(5, from: 20, more: false, before: before)
        next["games"] = [row(["gameId": "g19", "completedAt": before])] + (next["games"] as! [[String: Any]]) + [["gameId": ""]]
        XCTAssertTrue(w.state.applyList(response: next))
        XCTAssertEqual(w.state.games.map(\.gameId), (0..<25).map { "g\($0)" })
        XCTAssertFalse(w.state.more)
        XCTAssertFalse(w.state.loadingMore)
        w.state.requestMore()
        XCTAssertEqual(w.lists.count, 2, "nothing older to ask for")
        // a second answer to the same page changes nothing
        XCTAssertFalse(w.state.applyList(response: next))
        XCTAssertEqual(w.state.games.count, 25)
    }

    func testAPageThatAddsNothingEndsTheList() {
        let w = Wire()
        w.state.open()
        w.state.applyList(response: page(20, more: true))
        w.state.requestMore()
        w.state.applyList(response: page(0, more: true, before: 2_000_000 - 19 * 1000))
        XCTAssertFalse(w.state.more, "the next `before` would be the same: never a loop")
    }

    func testEveryFailureOfTheListOffersTryAgain() {
        let w = Wire()
        w.state.open()
        w.state.applyList(response: ["success": false, "message": "Database error"])
        XCTAssertEqual(w.state.phase, .failed(GameHistoryState.listFailed))
        w.state.requestList()
        XCTAssertEqual(w.state.phase, .loading)
        XCTAssertTrue(w.state.applyServerError(["code": "rateLimit", "handler": "getGameHistory"]), "the rate limit")
        XCTAssertEqual(w.state.phase, .failed(GameHistoryState.listFailed))
        w.state.requestList()
        w.fire()
        XCTAssertEqual(w.state.phase, .failed(GameHistoryState.listFailed), "no answer in 10 s")
        XCTAssertFalse(w.state.applyServerError(["code": "rateLimit", "handler": "getGameHistory"]), "nothing waits")
        // a late answer is still shown
        XCTAssertTrue(w.state.applyList(response: page(2, more: false)))
        XCTAssertEqual(w.state.phase, .loaded)
        XCTAssertEqual(w.state.games.count, 2)
        // an older request's failure changes nothing then
        XCTAssertFalse(w.state.applyList(response: ["success": false, "message": "Database error"]))
        XCTAssertEqual(w.state.phase, .loaded)
    }

    func testAPageThatFailsIsAskedAgainOnlyByATap() {
        let w = Wire()
        let before = 2_000_000 - 19 * 1000
        w.state.open()
        w.state.applyList(response: page(20, more: true))
        w.state.requestMore(retry: false)
        w.state.applyList(response: ["success": false, "message": "Database error", "before": before])
        XCTAssertEqual(w.state.moreFailure, GameHistoryState.listFailed)
        XCTAssertEqual(w.state.games.count, 20, "the rows stay")
        w.state.requestMore(retry: false)
        XCTAssertEqual(w.lists.count, 2, "a scroll over the last row asks nothing")
        w.state.requestMore()
        XCTAssertEqual(w.lists, [nil, before, before])
        XCTAssertNil(w.state.moreFailure)
        w.fire()
        XCTAssertEqual(w.state.moreFailure, GameHistoryState.listFailed, "no answer")
        w.state.requestMore()
        XCTAssertTrue(w.state.applyServerError(["code": "rateLimit", "handler": "getGameHistory"]))
        XCTAssertEqual(w.state.moreFailure, GameHistoryState.listFailed)
        // the answer it gave up on still comes
        XCTAssertTrue(w.state.applyList(response: page(5, from: 20, more: false, before: before)))
        XCTAssertEqual(w.state.games.count, 25)
        XCTAssertNil(w.state.moreFailure)
    }

    func testAGameIsAskedForOncePerOpening() throws {
        let w = Wire()
        w.state.open()
        w.state.applyList(response: ["success": true, "games": [row()], "more": false])
        w.state.openDetail("g-1")
        w.state.openDetail("g-1")
        XCTAssertEqual(w.details, ["g-1"], "once while it waits")
        XCTAssertFalse(w.state.applyDetail(response: ["success": false, "gameId": "other", "message": "Game not found"]), "another game's answer")
        XCTAssertNil(w.state.detailFailures["g-1"])
        XCTAssertTrue(w.state.applyDetail(response: try json(["success": true, "gameId": "g-1", "game": historyGame()])))
        XCTAssertEqual(w.state.details["g-1"]?.hands.count, 2)
        w.state.openDetail("g-1")
        XCTAssertEqual(w.details, ["g-1"])
        // a later failure (a late reply) never takes the game away
        XCTAssertFalse(w.state.applyDetail(response: ["success": false, "gameId": "g-1", "message": "Database error"]))
        XCTAssertNotNil(w.state.details["g-1"])
        // another opening asks again
        w.state.open()
        XCTAssertTrue(w.state.details.isEmpty)
        w.state.openDetail("g-1")
        XCTAssertEqual(w.details, ["g-1", "g-1"])
    }

    func testAGamesFailures() throws {
        let w = Wire()
        w.state.open()
        w.state.openDetail("g-1")
        w.state.applyDetail(response: ["success": false, "gameId": "g-1", "message": "Game not found"])
        XCTAssertEqual(w.state.detailFailures["g-1"], GameHistoryState.detailGone)
        w.state.requestDetail("g-1")
        XCTAssertNil(w.state.detailFailures["g-1"])
        w.state.applyDetail(response: ["success": false, "gameId": "g-1", "message": "Database error"])
        XCTAssertEqual(w.state.detailFailures["g-1"], GameHistoryState.detailFailed)
        w.state.requestDetail("g-1")
        // a game the page cannot draw is a failure, not a blank card
        w.state.applyDetail(response: ["success": true, "gameId": "g-1", "game": historyGame(["hands": [[String: Any]]()])])
        XCTAssertEqual(w.state.detailFailures["g-1"], GameHistoryState.detailGone)
        // the rate limit refuses the game on screen (the newest asked)
        w.state.requestDetail("g-1")
        w.state.openDetail("g-2")
        XCTAssertTrue(w.state.applyServerError(["code": "rateLimit", "handler": "getGameDetail"]))
        XCTAssertEqual(w.state.detailFailures, ["g-2": GameHistoryState.detailFailed])
        XCTAssertEqual(w.state.detailsWaiting, ["g-1"])
        w.fire()
        XCTAssertEqual(w.state.detailFailures["g-1"], GameHistoryState.detailFailed, "no answer in 10 s")
        XCTAssertTrue(w.state.applyDetail(response: ["success": true, "gameId": "g-1", "game": historyGame()]), "late, and still shown")
        XCTAssertNil(w.state.detailFailures["g-1"])
        XCTAssertFalse(w.state.applyServerError(["code": "rateLimit", "handler": "getGameDetail"]), "nothing waits")
        XCTAssertFalse(w.state.applyServerError(["code": "rateLimit", "handler": "getProfile"]))
        // a reply under another game's id
        XCTAssertFalse(w.state.applyDetail(response: ["success": true, "gameId": "g-2", "game": historyGame()]))
    }

    func testWithoutASessionNothingIsAskedUntilItIsBack() {
        let w = Wire()
        w.ready = false
        w.state.open()
        XCTAssertEqual(w.lists.count, 0)
        XCTAssertEqual(w.state.phase, .failed(GameHistoryState.offline))
        w.ready = true
        w.state.sessionRestored()
        XCTAssertEqual(w.lists, [nil])
        // a request the old socket took with it is asked again on the new one
        w.state.sessionRestored()
        XCTAssertEqual(w.lists, [nil, nil])
        w.state.applyList(response: page(20, more: true))
        w.state.sessionRestored()
        XCTAssertEqual(w.lists.count, 2, "nothing waits")
        w.state.requestMore()
        w.state.openDetail("g3")
        w.state.sessionRestored()
        XCTAssertEqual(w.lists.count, 4)
        XCTAssertEqual(w.lists[2], w.lists[3])
        XCTAssertEqual(w.details, ["g3", "g3"])
        XCTAssertEqual(w.state.detailsWaiting, ["g3"])
        // offline for a page and a game
        w.state.applyList(response: page(20, from: 20, more: true, before: 2_000_000 - 19 * 1000))
        w.ready = false
        w.state.requestMore()
        w.state.openDetail("g4")
        XCTAssertEqual(w.state.moreFailure, GameHistoryState.offline)
        XCTAssertEqual(w.state.detailFailures["g4"], GameHistoryState.offlineDetail)
        w.ready = true
        w.state.sessionRestored()
        XCTAssertEqual(w.lists.count, 5)
        XCTAssertEqual(w.details.filter { $0 == "g4" }.count, 1)
        // closed: nothing
        w.state.close()
        w.state.sessionRestored()
        XCTAssertEqual(w.lists.count, 5)
        XCTAssertFalse(w.state.applyList(response: page(1, more: false)))
    }

    func testClosingStopsTheTimersAndForgetsEverything() {
        let w = Wire()
        w.state.open()
        w.state.applyList(response: page(20, more: true))
        w.state.requestMore()
        w.state.openDetail("g1")
        w.state.close()
        XCTAssertTrue(w.timers.allSatisfy { $0 == nil })
        XCTAssertTrue(w.state.games.isEmpty)
        XCTAssertFalse(w.state.loadingMore)
        XCTAssertTrue(w.state.detailsWaiting.isEmpty)
    }

    // MARK: - Wiring and words

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private func source(_ path: String) throws -> String { try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8) }

    func testTheRepliesAreReadAndTheRefusalsClaimed() throws {
        let handler = try source("BABOnline/Networking/Handlers/ProfileSocketHandler.swift")
        XCTAssertTrue(handler.contains("SocketEvents.Server.gameHistoryResponse"))
        XCTAssertTrue(handler.contains("SocketEvents.Server.gameDetailResponse"))
        XCTAssertTrue(handler.contains("self.gameHistory.applyServerError(dict)"))
        XCTAssertEqual(SocketEvents.Client.getGameHistory, "getGameHistory")
        XCTAssertEqual(SocketEvents.Client.getGameDetail, "getGameDetail")
    }

    /// The one way in (owner): a row of the Settings sheet, no main-room button or bar icon.
    func testOnlyTheSettingsSheetOpensGameHistory() throws {
        // (MacPushRow: iOS's NavigationLink, the Mac's button pushing onto the path, PR4b)
        XCTAssertTrue(try source("BABOnline/Views/MainRoom/AccountSettingsView.swift").contains("MacPushRow(route: .list, open: { path.append($0) })"))
        XCTAssertTrue(try source("BABOnline/Views/Profile/GameHistoryViews.swift").contains("NavigationLink(value: route) { label() }"))
        for file in ["MainRoom/MainRoomView.swift", "MainRoom/PlayersSheet.swift", "Profile/PlayerProfileView.swift", "Profile/OwnProfileSections.swift"] {
            XCTAssertFalse(try source("BABOnline/Views/\(file)").contains("GameHistory"), file)
        }
    }

    func testTheWordsAreTheWebs() throws {
        let web = Self.root.deletingLastPathComponent().appendingPathComponent("client/src/ui/screens/GameHistoryPage.js")
        let page = try String(contentsOf: web, encoding: .utf8)
        for s in [GameHistoryState.empty, GameHistoryState.listFailed, GameHistoryState.detailFailed, GameHistoryState.detailGone] {
            XCTAssertTrue(page.contains(s), s)
        }
    }

    // MARK: - The scorecard elsewhere

    func testOnlyGameHistoryPassesTheScorecardsOptions() throws {
        for file in ["Game/GameEndView.swift", "Game/ScoreBarView.swift"] {
            let s = try source("BABOnline/Views/\(file)")
            XCTAssertFalse(s.contains("openHand:"), file)
            XCTAssertFalse(s.contains("redeals:"), file)
        }
    }
}
