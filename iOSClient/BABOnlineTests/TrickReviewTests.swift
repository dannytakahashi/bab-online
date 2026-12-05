import XCTest
@testable import BAB_Online

/// The table store's won tricks (ScoreSlice.wonTricks, State/Table/TrickReview.swift) and the
/// trick review's rule (who may look at which pile, the web's TrickManager rule), from live
/// events, snapshots and the recorded games; the Mac's popover over them is MacTrickReviewTests'.
final class TrickReviewTests: XCTestCase {
    // MARK: - Builders

    private func reduce(_ s: inout TableState, _ name: String, _ data: [String: Any]) {
        TableReducer.reduce(&s, T.ev(name, data))
    }

    /// Seat 1 ("me", partner P at 3; L at 2 and R at 4) dealt A♠ 2♥ K♣, bids done (L leads), at seq 3.
    private func playing() -> TableState {
        var s = T.dealtState()
        reduce(&s, "doneBidding", ["bids": ["1", "1", "0", "1"], "lead": 2, "seq": 3])
        return s
    }

    private func play(_ s: inout TableState, _ cards: [(Int, String, String)], winner: Int, seq: inout Int) {
        for (pos, suit, rank) in cards {
            seq += 1
            reduce(&s, "cardPlayed", ["card": T.card(suit, rank), "position": pos, "trump": false, "seq": seq])
        }
        seq += 1
        reduce(&s, "trickComplete", ["winner": winner, "seq": seq])
    }

    /// The first trick: L led, I won it with K♣.
    private let first: [(Int, String, String)] = [(2, "clubs", "4"), (3, "clubs", "9"), (4, "clubs", "2"), (1, "clubs", "K")]

    /// The between-tricks fixture (ivy at seat 1; trick 1 won by kim at seat 2, led by hal at 3)
    /// as `role`.
    private func betweenTricks(as role: String, position: Int? = nil, shoulder: Int? = nil) throws -> TableState {
        let snap = try T.snapshot("between-tricks") { raw in
            var v = raw["viewer"] as? [String: Any] ?? [:]
            v["role"] = role
            v["position"] = position.map { $0 as Any } ?? NSNull()
            v["canAct"] = false
            switch role {
            case "seat": v["ownerView"] = "seat"
            case "lazyWatcher": v["ownerView"] = "watch"
            default:
                v["ownerView"] = NSNull()
                v.removeValue(forKey: "assist")
                raw["hand"] = NSNull()
                raw["hsi"] = NSNull()
            }
            if let shoulder {
                v["shoulder"] = ["position": shoulder, "hand": [T.card("spades", "2")], "hsi": 99.0] as [String: Any]
            }
            raw["viewer"] = v
        }
        return TableReducer.state(from: snap, hints: nil, previous: nil, source: .requested("t"))
    }

    // MARK: - Live events

    func testLiveTricksAreKeptInPlayOrderWithTheirWinner() {
        var s = playing()
        var seq = 3
        play(&s, first, winner: 1, seq: &seq)
        XCTAssertEqual(s.scores.wonTricks.count, 1)
        let t = s.scores.wonTricks[0]
        XCTAssertEqual(t.number, 1)
        XCTAssertEqual(t.winner, 1)
        XCTAssertEqual(t.cards.map(\.position), [2, 3, 4, 1], "play order from the lead")
        XCTAssertEqual(t.cards.map(\.card), [T.c("clubs", "4"), T.c("clubs", "9"), T.c("clubs", "2"), T.c("clubs", "K")])
        play(&s, [(1, "spades", "A"), (2, "spades", "Q"), (3, "spades", "4"), (4, "spades", "5")], winner: 2, seq: &seq)
        XCTAssertEqual(s.scores.wonTricks.map(\.number), [1, 2])
        XCTAssertEqual(s.scores.wonTricks.map(\.winner), [1, 2])
        XCTAssertFalse(s.scores.wonTricksUnknown)
        let rows = TrickReview.rows(s)
        XCTAssertEqual(rows[.team]?.map(\.number), [1])
        XCTAssertEqual(rows[.opp]?.map(\.number), [2])
        // a seat looks at its own team's pile only
        XCTAssertEqual(TrickReview.reviewable(s).map(\.key), [TrickReview.Key(row: .team, index: 0)])
        XCTAssertNil(TrickReview.item(s, TrickReview.Key(row: .opp, index: 0)))
    }

    func testANewDealANewGameAndLeavingStartEmpty() {
        var s = playing()
        var seq = 3
        play(&s, first, winner: 1, seq: &seq)
        seq += 1
        reduce(&s, "handComplete", ["score": ["team1": 10, "team2": 0], "team1Tricks": 1, "team2Tricks": 0,
                                    "team1OldScore": 0, "team2OldScore": 0, "seq": seq])
        XCTAssertEqual(s.scores.wonTricks.count, 1, "kept through the hand's end, as the piles are")
        seq += 1
        reduce(&s, "gameStart", ["gameId": "g1", "hand": [T.card("spades", "A")], "trump": T.card("hearts", "5"),
                                 "score1": 10, "score2": 0, "dealer": 1, "position": 1, "currentHand": 1, "seq": seq])
        XCTAssertEqual(s.scores.wonTricks, [], "the next deal")
        XCTAssertFalse(s.scores.wonTricksUnknown)

        var leaving = playing()
        var seq2 = 3
        play(&leaving, first, winner: 1, seq: &seq2)
        TableReducer.reduce(&leaving, .local(.reset))
        XCTAssertEqual(leaving.scores.wonTricks, [], "leaving the table")

        var again = playing()
        var seq3 = 3
        play(&again, first, winner: 1, seq: &seq3)
        reduce(&again, "gameEnd", ["score": ["team1": 300, "team2": 0], "seq": seq3 + 1])
        reduce(&again, "startDraw", ["seq": seq3 + 2])
        XCTAssertEqual(again.scores.wonTricks, [], "a new game")
    }

    /// Events buffered behind a seq gap replay over the snapshot that closes it as live ones.
    func testABufferedCatchUpAddsItsTrickOverTheSnapshot() throws {
        var s = playing()
        TableReducer.reduce(&s, T.ev("cardPlayed", ["card": T.card("clubs", "4"), "position": 3, "trump": false, "seq": 6]))
        TableReducer.reduce(&s, T.ev("cardPlayed", ["card": T.card("clubs", "5"), "position": 4, "trump": false, "seq": 7]))
        TableReducer.reduce(&s, T.ev("cardPlayed", ["card": T.card("clubs", "10"), "position": 1, "trump": false, "seq": 8]))
        TableReducer.reduce(&s, T.ev("trickComplete", ["winner": 1, "seq": 9]))
        XCTAssertEqual(s.scores.wonTricks, [], "nothing applied while buffered")
        // the snapshot is at seq 6 (the 2nd trick: kim and hal played; trick 1 kim's)
        let snap = try T.snapshot("between-tricks") { raw in
            raw["gameId"] = "g1"; raw["seq"] = 6
            raw["trick"] = ["number": 2, "leadPosition": 2, "cards": [["position": 2, "card": T.card("clubs", "2")], ["position": 3, "card": T.card("clubs", "4")]]]
            raw["turn"] = ["position": 4, "action": "play"]
        }
        TableReducer.reduce(&s, .snapshot(snap, .requested("gap-1"), hints: nil))
        XCTAssertEqual(s.sync.lastSeq, 9)
        XCTAssertEqual(s.scores.wonTricks.map(\.number), [1, 2])
        XCTAssertEqual(s.scores.wonTricks.map(\.winner), [2, 1])
        XCTAssertEqual(s.scores.wonTricks.last?.cards.map(\.position), [2, 3, 4, 1])
        XCTAssertEqual(s.scores.wonTricks.last?.cards.map(\.card), [T.c("clubs", "2"), T.c("clubs", "4"), T.c("clubs", "5"), T.c("clubs", "10")])
        XCTAssertEqual(TrickReview.rows(s)[.team]?.count, TableRenderModel(s).history.team1)
    }

    /// A snapshot whose trick number disagrees with its history's length (a server or an older
    /// snapshot): the next trick won is numbered after the tricks kept, never under one already
    /// taken.
    func testTheNextTrickAfterASnapshotNeverRepeatsANumber() throws {
        let snap = try T.snapshot("between-tricks") { raw in
            raw["gameId"] = "g1"; raw["seq"] = 6
            raw["trick"] = ["number": 1, "leadPosition": 2, "cards": [["position": 2, "card": T.card("clubs", "2")], ["position": 3, "card": T.card("clubs", "4")]]]
            raw["turn"] = ["position": 4, "action": "play"]
        }
        var s = TableReducer.state(from: snap, hints: nil, previous: nil, source: .requested("t"))
        XCTAssertEqual(s.scores.wonTricks.map(\.number), [1])
        XCTAssertEqual(s.table.trickNo, 1, "the snapshot's own number")
        TableReducer.reduce(&s, T.ev("cardPlayed", ["card": T.card("clubs", "5"), "position": 4, "trump": false, "seq": 7]))
        TableReducer.reduce(&s, T.ev("cardPlayed", ["card": T.card("clubs", "10"), "position": 1, "trump": false, "seq": 8]))
        TableReducer.reduce(&s, T.ev("trickComplete", ["winner": 1, "seq": 9]))
        XCTAssertEqual(s.scores.wonTricks.map(\.number), [1, 2])
        XCTAssertEqual(Set(TrickReview.reviewable(s).map(\.trick.number)).count, TrickReview.reviewable(s).count)
    }

    // MARK: - Snapshots

    func testASnapshotsTrickHistoryInPlayOrder() throws {
        let s = try T.state(fixture: "between-tricks")
        XCTAssertEqual(s.scores.wonTricks.count, 1)
        let t = s.scores.wonTricks[0]
        XCTAssertEqual(t.number, 1)
        XCTAssertEqual(t.winner, 2)
        XCTAssertEqual(t.cards.map(\.position), [3, 4, 1, 2], "from the lead, seat 3")
        XCTAssertEqual(t.cards.map(\.card), [T.c("clubs", "4"), T.c("clubs", "6"), T.c("clubs", "Q"), T.c("clubs", "A")])
        XCTAssertFalse(s.scores.wonTricksUnknown)
    }

    /// A whole hand's history (hand-resolving: 12 tricks, 4 and 8 by team) is known; one that does
    /// not add up to the counts shows nothing this deal (the counts stay), as does a seat the
    /// table has not.
    func testAHistoryThatDoesNotMatchItsCountsIsUnknown() throws {
        let whole = try T.state(fixture: "hand-resolving")
        XCTAssertFalse(whole.scores.wonTricksUnknown)
        XCTAssertEqual(whole.scores.wonTricks.count, 12)
        XCTAssertEqual(TrickReview.reviewable(whole).count, 8, "seat 4's team (2 & 4) took 8")
        XCTAssertTrue(TrickReview.reviewable(whole).allSatisfy { [2, 4].contains($0.trick.winner) })

        let s = TableReducer.state(from: try T.snapshot("between-tricks") { raw in raw["tricks"] = ["team1": 0, "team2": 2] },
                                   hints: nil, previous: nil, source: .requested("t"))
        XCTAssertTrue(s.scores.wonTricksUnknown)
        XCTAssertEqual(s.scores.wonTricks, [])
        XCTAssertTrue(TrickReview.rows(s).isEmpty)
        XCTAssertEqual(TrickReview.reviewable(s), [])
        XCTAssertEqual(s.scores.tricks, TeamPair(team1: 0, team2: 2), "the counts stay")
        // the next deal starts known again
        var next = s
        TableReducer.reduce(&next, T.ev("gameStart", ["gameId": s.table.gameId ?? "", "hand": [T.card("spades", "A")],
                                                       "trump": T.card("hearts", "5"), "score1": 0, "score2": 0, "dealer": 1,
                                                       "position": 1, "currentHand": 1, "seq": (s.sync.lastSeq ?? 0) + 1]))
        XCTAssertFalse(next.scores.wonTricksUnknown)

        let bad = TableReducer.wonTricks(history: [(winner: 7, lead: 1, cards: [])], seats: 4, expected: [1: 0, 2: 1],
                                         pile: { Positions.getTeamNumber($0) })
        XCTAssertTrue(bad.unknown)
    }

    func testTheSnapshotReplacesWhatTheStoreHad() throws {
        var s = playing()
        var seq = 3
        play(&s, first, winner: 1, seq: &seq)
        let next = TableReducer.state(from: try T.snapshot("between-tricks"), hints: nil, previous: s, source: .requested("r"))
        XCTAssertEqual(next.scores.wonTricks.map(\.winner), [2])
    }

    // MARK: - Who may look

    func testASeatLooksOnlyAtItsOwnTeamsPile() throws {
        // between-tricks: seat 1; seat 2 (the opponents) won trick 1
        let s = try T.state(fixture: "between-tricks")
        XCTAssertEqual(TrickReview.rows(s)[.opp]?.count, 1)
        XCTAssertNil(TrickReview.item(s, .init(row: .opp, index: 0)), "never the opponents' trick for a seat")
        XCTAssertEqual(TrickReview.reviewable(s), [])
        // seat 2's view of the same table: its own team's trick
        let mine = try betweenTricks(as: "seat", position: 2)
        let item = try XCTUnwrap(TrickReview.item(mine, .init(row: .team, index: 0)))
        XCTAssertEqual(item.trick.winner, 2)
        XCTAssertEqual(TrickReview.reviewable(mine).map(\.key), [.init(row: .team, index: 0)])
    }

    func testAPureSpectatorLooksAtEveryPile() throws {
        let s = try betweenTricks(as: "spectator")
        XCTAssertTrue(TrickReview.seesEveryPile(s))
        // a spectator's table is drawn from seat 1: seat 2's trick is on the opponents' row
        XCTAssertNotNil(TrickReview.item(s, .init(row: .opp, index: 0)))
        XCTAssertEqual(TrickReview.reviewable(s).count, 1)
    }

    func testALazyOwnerAndAWatcherOverTheShoulderLookAtTheirSeatsTeam() throws {
        let lazy = try betweenTricks(as: "lazyWatcher", position: 1)
        XCTAssertEqual(TrickReview.reviewable(lazy), [], "seat 1's team won nothing")
        let lazy2 = try betweenTricks(as: "lazyWatcher", position: 4)
        XCTAssertEqual(TrickReview.reviewable(lazy2).count, 1, "seat 4's partner (2) won it")
        // over the shoulder of seat 1: the watched seat's team, as the web (its spectator mode off)
        let shoulder1 = try betweenTricks(as: "spectator", shoulder: 1)
        XCTAssertEqual(shoulder1.table.viewer.watchedSeat, 1)
        XCTAssertFalse(TrickReview.seesEveryPile(shoulder1))
        XCTAssertEqual(TrickReview.reviewable(shoulder1), [])
        let shoulder2 = try betweenTricks(as: "spectator", shoulder: 2)
        XCTAssertEqual(TrickReview.reviewable(shoulder2).map(\.key), [.init(row: .team, index: 0)])
        // nobody before seating
        let entrant = try betweenTricks(as: "entrant")
        XCTAssertEqual(TrickReview.reviewable(entrant), [])
    }

    /// Get Your Bid: three piles, one per seat; a seat looks only at its own, a spectator at all
    /// three (the web's solo piles: 'team' is mine, the others face down).
    func testGetYourBidSeatsLookOnlyAtTheirOwnPile() throws {
        let game = try RecordedGame("events-gyb-s19")
        var checked = (seat: 0, spectator: 0)
        for viewer in game.viewers {
            var replay = ReducerReplay(viewer: viewer)
            for e in game.logs[viewer.label] ?? [] where !GetYourBidTests.offTable.contains(e.event) {
                try replay.apply(e)
                let s = replay.state
                guard s.table.isGyb, s.table.phase.showsTable, !s.scores.wonTricks.isEmpty else { continue }
                let items = TrickReview.reviewable(s)
                if s.table.viewer.role == .seat {
                    let me = try XCTUnwrap(s.table.viewer.position)
                    XCTAssertTrue(items.allSatisfy { $0.key.row == .team && $0.trick.winner == me }, "a seat: its own pile only")
                    XCTAssertEqual(items.count, s.scores.wonTricks.filter { $0.winner == me }.count)
                    checked.seat += 1
                } else {
                    XCTAssertEqual(items.count, s.scores.wonTricks.count, "a spectator: every pile")
                    XCTAssertTrue(items.allSatisfy { $0.trick.cards.count == 3 })
                    checked.spectator += 1
                }
            }
        }
        XCTAssertGreaterThan(checked.seat, 20)
        XCTAssertGreaterThan(checked.spectator, 20)
    }

    // MARK: - Recorded games

    /// Every recorded game, every viewer, after every event: each pile's reviewable tricks are
    /// exactly the icons TrickHistoryNode draws (TableRenderModel.history / soloPiles), and at
    /// every server checkpoint the store's tricks are the snapshot's trickHistory (the carrier's
    /// gyb.trickHistory at a Get Your Bid table).
    func testRecordedGamesKeepTheTricksInStepWithThePiles() throws {
        var steps = 0
        var compared = 0
        for name in FixtureLoader.eventLogNames + ["events-gyb-s19"] {
            let game = try RecordedGame(name)
            let raw = try FixtureLoader.eventLog(name)
            let rawChecks = (raw["checkpoints"] as? [[String: Any]]) ?? []
            for viewer in game.viewers {
                let log = game.logs[viewer.label] ?? []
                var replay = ReducerReplay(viewer: viewer)
                var checks = rawChecks.filter { $0["viewer"] as? String == viewer.label }
                    .map { (after: $0["afterIndex"] as! Int, snap: $0["snapshot"] as! [String: Any], gyb: $0["gyb"]) }
                if let f = game.final[viewer.label] { checks.append((after: f.afterIndex, snap: f.snapshot, gyb: nil)) }
                for (i, e) in log.enumerated() {
                    if !GetYourBidTests.offTable.contains(e.event) { try replay.apply(e) }
                    let s = replay.state
                    if s.table.phase.showsTable, !s.scores.wonTricksUnknown {
                        let model = TableRenderModel(s)
                        let rows = TrickReview.rows(s)
                        let where_ = "\(name)/\(viewer.label) #\(i) \(e.event)"
                        XCTAssertEqual(rows[.team]?.count ?? 0, model.history.team1, "\(where_): my pile")
                        XCTAssertEqual(rows[.opp]?.count ?? 0, model.history.team2, "\(where_): the opponents' pile")
                        XCTAssertEqual(rows[.opp2]?.count ?? 0, model.soloPiles?.opp2Won ?? 0, "\(where_): the third pile")
                        XCTAssertEqual(s.scores.wonTricks.map(\.number), Array(1..<(s.scores.wonTricks.count + 1)), "\(where_): numbered in order")
                        steps += 1
                    }
                    for check in checks where check.after == i + 1 {
                        let snap = check.snap
                        // a Get Your Bid table's tricks are on its carrier's gyb (the final snapshot has none)
                        if name == "events-gyb-s19", check.gyb == nil { continue }
                        let history: [[String: Any]]
                        if let g = check.gyb as? [String: Any] {
                            history = (g["trickHistory"] as? [[String: Any]]) ?? []
                        } else {
                            history = (snap["trickHistory"] as? [[String: Any]]) ?? []
                        }
                        guard ["PLAYING", "TRICK_RESOLVING", "HAND_RESOLVING"].contains(snap["stage"] as? String ?? "") else { continue }
                        let where_ = "\(name)/\(viewer.label) after #\(check.after)"
                        XCTAssertFalse(replay.state.scores.wonTricksUnknown, where_)
                        XCTAssertEqual(replay.state.scores.wonTricks.map(\.winner), history.map { $0["winner"] as! Int }, "\(where_): winners")
                        XCTAssertEqual(replay.state.scores.wonTricks.map { $0.cards.first?.position }, history.map { $0["lead"] as? Int },
                                       "\(where_): leads")
                        XCTAssertEqual(replay.state.scores.wonTricks.map { $0.cards.map(\.card) },
                                       history.map { ($0["cards"] as! [[String: Any]]).map { Card.from($0)! } }, "\(where_): cards")
                        compared += 1
                    }
                }
            }
        }
        print("[trickReview] \(steps) steps, \(compared) checkpoints")
        XCTAssertGreaterThan(steps, 1000)
        XCTAssertGreaterThan(compared, 100)
    }

    // MARK: - Words

    func testTheWordsNameThePlayers() throws {
        let s = try betweenTricks(as: "spectator")
        let t = try XCTUnwrap(s.scores.wonTricks.first)
        let names = (1...4).map { s.players.ownerName($0) }
        XCTAssertEqual(TrickReview.label(t, s), "Trick 1, won by \(names[1])")
        XCTAssertEqual(TrickReview.value(t, s),
                       "\(names[2]): 4 of Clubs, \(names[3]): 6 of Clubs, \(names[0]): Queen of Clubs, \(names[1]): Ace of Clubs")
        XCTAssertFalse(TrickReview.label(t, s).contains("Team"), "player names, never team numbers")
    }

    func testTheRowOfAWinner() {
        // four seats: my team (1 & 3) and the opponents
        XCTAssertEqual(TrickReview.row(winner: 3, view: 1, seats: 4), .team)
        XCTAssertEqual(TrickReview.row(winner: 4, view: 1, seats: 4), .opp)
        // three seats: mine, the next in turn's, the one after's (TrickHistoryNode's solo rows)
        XCTAssertEqual(TrickReview.row(winner: 2, view: 2, seats: 3), .team)
        XCTAssertEqual(TrickReview.row(winner: 3, view: 2, seats: 3), .opp)
        XCTAssertEqual(TrickReview.row(winner: 1, view: 2, seats: 3), .opp2)
    }
}
