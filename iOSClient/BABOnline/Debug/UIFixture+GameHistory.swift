#if DEBUG
import Foundation

/// Game History in fixture mode (no socket): GameHistoryState's requests are answered here, 0.3 s
/// later, with the server's reply shapes through the same decoding. `-uiGameHistory`:
/// `ok` (the default; 45 games, so two full pages and five more), `empty`, `error` (Database
/// error for the list and the games; the second try is answered), `morefail` (the second page
/// fails once), `silent` (never answers: the timeout, shortened to 3 s), `offline` (no session;
/// `-uiGameHistoryBack <seconds>` later it is back and what could not be asked is), `refuse`
/// (the first request is refused as the rate limit refuses it), `gone` (a game answers Game not
/// found), `silentgame` (the list answers, a game never does, late: after its 3 s timeout).
/// `-uiGameHistorySlow YES`: 2 s instead of 0.3 (the loading lines).
///
/// Game `fx-1` is a whole game recorded on the real server's handlers (its record's compact
/// plays, server/game/playHistory.js, and scorecard rows): ivy (me, seat 1) & hal (3) against
/// kim (2) & jon (4), 167 - 232: an all-zero redeal before hand 3 (jon's 0 the bid clock's: made
/// up here), a hand a lazy seat's bot bid and played for kim (5), a set bore (6), faults, a bid
/// the clock made (9, jon). Every other game opens the same hands. The coach has three moves of
/// seat 1's (the games I sat there), none in `fx-2`, and is not sent for the rest. "fixture.sent" notes each
/// request (`getGameHistory:<before or ->`, `getGameDetail:<id>`).
extension UIFixture {
    static let gameHistoryMode: String = UserDefaults.standard.string(forKey: "uiGameHistory") ?? "ok"
    static let gameHistorySlow: Bool = UserDefaults.standard.bool(forKey: "uiGameHistorySlow")

    static func seedGameHistory(_ history: GameHistoryState) {
        guard isActive else { return }
        let mode = gameHistoryMode
        let delay: TimeInterval = gameHistorySlow ? 2 : 0.3
        if mode == "silent" || mode == "silentgame" { history.timeout = 3 }
        var ready = mode != "offline"
        history.isReady = { ready }
        if mode == "offline", let back = Double(UserDefaults.standard.string(forKey: "uiGameHistoryBack") ?? "") {
            DispatchQueue.main.asyncAfter(deadline: .now() + back) { [weak history] in
                ready = true
                history?.sessionRestored()
            }
        }
        var failed = Set<String>()
        /// True the first time `what` is asked (the failing modes answer the second try).
        func first(_ what: String) -> Bool { failed.insert(what).inserted }
        history.sendList = { [weak history] before in
            noteHistory("getGameHistory:\(before.map(String.init) ?? "-")")
            var reply = gameHistoryReply(before: before)
            switch mode {
            case "silent": return
            case "empty": reply = ["success": true, "games": [[String: Any]](), "more": false]
            case "error" where before == nil && first("list"), "morefail" where before != nil && first("more"):
                reply = ["success": false, "message": "Database error"]
                if let before { reply["before"] = before }
            case "refuse" where first("refuse"):
                let refusal: [String: Any] = ["code": "rateLimit", "message": "Too many requests, please slow down", "handler": "getGameHistory"]
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { _ = history?.applyServerError(refusal) }
                return
            default: break
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { history?.applyList(response: reply) }
        }
        history.sendDetail = { [weak history] id in
            noteHistory("getGameDetail:\(id)")
            var reply: [String: Any] = ["success": true, "gameId": id, "game": gameDetailFixture(id)]
            var after = delay
            switch mode {
            case "silent": return
            case "gone": reply = ["success": false, "gameId": id, "message": "Game not found"]
            case "error" where first("game"): reply = ["success": false, "gameId": id, "message": "Database error"]
            case "silentgame": after = 8
            default: break
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { history?.applyDetail(response: reply) }
        }
    }

    private static func noteHistory(_ message: String) {
        DispatchQueue.main.async {
            let probe = TableDebugProbe.shared
            probe.sent = probe.sent == "-" ? message : probe.sent + "|" + message
        }
    }

    /// 45 rows, newest first: fx-1 (lost), a won and a tied one, a negative score, long names, a
    /// deleted account, middling names, then plain ones; a day apart.
    static let historyRows: [[String: Any]] = (1...45).map { i in
        let at = 1_795_800_000_000 - (i - 1) * 86_400_000
        func row(_ names: [String], _ position: Any, _ scores: [Int]) -> [String: Any] {
            ["gameId": "fx-\(i)", "completedAt": at, "names": names, "position": position, "scores": scores]
        }
        switch i {
        case 1: return row(["ivy", "kim", "hal", "jon"], 1, [167, 232])
        case 2: return row(["kim", "ivy", "jon", "ora"], 2, [248, 312])
        case 3: return row(["ora", "kim", "ivy", "jon"], 3, [201, 201])
        case 4: return row(["hal", "jon", "kim", "ivy"], 4, [-40, 105])
        case 5: return row(["ivy", "Christopher Johnson1", "Bartholomew Smythe22", "[deleted]"], 1, [330, 118])
        case 6: return row(["Evangeline", "Christopher", "Maximilian", "Bartholomew"], 1, [206, 180])
        default: return row(["ivy", "kim", "hal", "jon"], 1, [200 + i, 180 + (i % 3) * 30])
        }
    }

    /// The server's gameHistoryResponse: 20 a page.
    static func gameHistoryReply(before: Int?) -> [String: Any] {
        let found = historyRows.filter { before == nil || ($0["completedAt"] as? Int ?? 0) < before! }
        var reply: [String: Any] = ["success": true, "games": Array(found.prefix(20)), "more": found.count > 20]
        if let before { reply["before"] = before }
        return reply
    }

    /// The server's gameDetailResponse.game: the row and the recorded hands.
    static func gameDetailFixture(_ id: String) -> [String: Any] {
        guard var game = historyRows.first(where: { $0["gameId"] as? String == id }) else { return [:] }
        game["scorecard"] = recordedHands.enumerated().map { i, h in
            ["handNo": i + 1, "handSize": h.plays.count / 11, "trump": historyCard(h.trump), "dealer": h.dealer,
             "bids": h.bids.components(separatedBy: " "), "took": h.took, "points": h.points, "scores": h.scores,
             "faults": h.faults, "set": h.set] as [String: Any]
        }
        game["hands"] = recordedHands.enumerated().map { i, h -> [String: Any] in
            let redeals: [[String: Any]] = i == 2 ? [["bids": ["0", "0", "0", "0"], "botBids": [Int](), "timeoutBids": [4]]] : []
            return ["handNo": i + 1, "tricks": historyTricks(h.plays), "botBids": i == 4 ? [2] : [Int](),
                    "timeoutBids": i == 8 ? [4] : [Int](), "redeals": redeals]
        }
        if id == "fx-2" { game["coach"] = [[String: Any]]() } else if game["position"] as? Int == 1 { game["coach"] = coachMoves }
        return game
    }

    /// The worst first: a card led and the bid in hand 13, a card played in hand 1.
    static let coachMoves: [[String: Any]] = [
        ["handNo": 13, "cost": 23, "trick": 5, "card": historyCard("4D")],
        ["handNo": 1, "cost": 11, "trick": 8, "card": historyCard("2H")],
        ["handNo": 13, "cost": 6, "bid": "4"],
    ]

    /// server/game/playHistory.js decodePlays: 11 characters a trick (lead, winner, the four cards
    /// by position, a hex digit masking the cards a bot played).
    static func historyTricks(_ plays: String) -> [[String: Any]] {
        let c = Array(plays)
        return stride(from: 0, to: c.count - 10, by: 11).map { s in
            let auto = Int(String(c[s + 10]), radix: 16) ?? 0
            return ["lead": Int(String(c[s])) ?? 1, "winner": Int(String(c[s + 1])) ?? 1,
                    "cards": (0..<4).map { historyCard(String(c[(s + 2 + $0 * 2)...(s + 3 + $0 * 2)])) },
                    "auto": (1...4).filter { auto & (1 << ($0 - 1)) != 0 }]
        }
    }

    static func historyCard(_ code: String) -> [String: Any] {
        if code.hasPrefix("X") { return ["suit": "joker", "rank": code == "XH" ? "HI" : "LO"] }
        let suit = ["S": "spades", "H": "hearts", "D": "diamonds", "C": "clubs"][String(code.suffix(1))] ?? "spades"
        let rank = String(code.prefix(1))
        return ["suit": suit, "rank": rank == "T" ? "10" : rank]
    }

    struct RecordedHand {
        let plays: String, trump: String, dealer: Int, bids: String, took: [Int], points: [Int], scores: [Int], faults: [Int], set: [Bool]
        init(_ plays: String, _ trump: String, _ dealer: Int, _ bids: String, _ took: [Int], _ points: [Int], _ scores: [Int],
             _ faults: [Int], _ set: [Bool]) {
            self.plays = plays; self.trump = trump; self.dealer = dealer; self.bids = bids; self.took = took
            self.points = points; self.scores = scores; self.faults = faults; self.set = set
        }
    }

    static let recordedHands: [RecordedHand] = [
        .init("424DJD9D7D022QCACJC3C022QHKH8H6H0239H5HKSAH034TCAS5SXL044QD5D6DKD0444CTD5C7C043TH3DTSAD033JH2SQS4S0323HJS8S6S0242H4H8C9S0449C7HKC2D0", "3S", 4, "0 2 2 3", [0, 4, 3, 5], [21, 54],
              [21, 54], [], [false, false]),
        .init("327DQD6DJD023QCJCAC9C0346H8H5HTH0423C2SAH7C021JSTS5S6S0122C3S3DKC021KHQH4D9H0138SQSKSKD0339D5DTD2D0314S3HAD8D0", "AS", 1, "0 1 4 0", [3, 3, 3, 1], [42, 13],
              [63, 67], [], [false, false]),
        .init("419H5H2H4H0149S3S2SXH0443C6CQCAC0449CAD4SJC0442C6D6SXL0435D4DQD2D033QSTD8H3H0347DKDKHKC0", "TC", 2, "0 1 1 4", [1, 0, 2, 5], [12, 50],
              [75, 117], [], [false, false]),
        .init("13TH7H3DAC0335D6DXLTD0318D2C5CQC011XHAD5STS011KDJD2SJC0115H9SJS8S0", "4D", 3, "2 1 1 1", [4, 0, 2, 0], [33, -20],
              [108, 97], [2, 4], [false, true]),
        .init("21QH6HTH5H211QC4C7CTC2139D9SXHXL232TSQS3SJC2", "8S", 4, "0 1 1 1", [2, 1, 1, 0], [22, -20],
              [130, 77], [4], [false, true]),
        .init("349C4C4SQS0446H7D2SKD0", "6D", 1, "0 0 B 1", [0, 0, 0, 2], [-40, 11],
              [90, 88], [], [true, false]),
        .init("31KD2SQDAC0", "6D", 2, "1 0 1 1", [1, 0, 0, 0], [10, -10],
              [100, 78], [4], [false, true]),
        .init("422S8D4SJS0236C3CQC5C031AD5DKHKD0", "9D", 3, "1 0 0 1", [1, 1, 1, 0], [11, 10],
              [111, 88], [], [false, false]),
        .init("135HAH6D6C0347CKS3CJC0445C8SQS9C041XL5STS6S0126H7D9S2S0", "5D", 4, "1 1 0 0", [1, 1, 1, 2], [11, 12],
              [122, 100], [], [false, false]),
        .init("11ACTCJS7S014KCQC9S5H0432H9DKH6H032TDAD7D4D0244C2S5SAS041AH3S8D7H0148C6S3D8H0", "JH", 1, "2 1 1 1", [2, 1, 1, 3], [30, 22],
              [152, 122], [], [false, false]),
        .init("342C6C4CJC042QC8HAC3C022AHXHKH4H0219D5D6D7D0146H2H7HQH0442S8S6S9S043AS2DTC8C033JSQS5CKS0325SJHKDJD0", "9H", 2, "2 1 2 1", [1, 3, 2, 3], [-40, 24],
              [112, 146], [1], [true, false]),
        .init("436C2CKC7C031TH3H8H9H0143S4S9SQS043QH8CKH4H034JCTC5C7D0449D6DTDXH0444DKD2DXL0443DJDASAD0445HQCKS7H0445D7S5S8D044TS6SJS2H0", "QD", 3, "0 1 1 3", [1, 0, 2, 8], [12, 44],
              [124, 190], [], [false, false]),
        .init("237H2H9H5H031JC4C6C5C011AC2CKC8C011QDJD5D2D0126HXH3HAH0235STSXL9S0324DKD9D8D021JSTC9C3C0137D6DAD7C0327SQS8HJH022KSAS4S8S0243D3SKH6S044TDQC4HQH0", "2S", 4, "2 3 2 1", [4, 4, 3, 2], [43, 42],
              [167, 232], [], [false, false]),
    ]
}
#endif
