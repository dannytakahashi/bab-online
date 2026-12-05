#if DEBUG
import Foundation

/// The trick review in fixture mode (MacTrickReviewUITests). `-uiTrickReview YES` on
/// `trick-mid-lead3` (ivy at seat 1, my turn; with `-uiAsSpectator YES` a pure spectator's view)
/// moves the hand on to its 4th trick: three tricks won, two by my team (ivy, then hal) and one by
/// the opponents (jon), each with its four cards in the snapshot's trickHistory, the cards played
/// gone from the hands, the trick in play hal's 4 of Clubs and jon's 6 of Clubs as before:
///
///   1. kim led: kim 5♦, hal 7♦, jon 6♦, ivy 9♦ (ivy won)
///   2. ivy led: ivy 5♠, kim 6♠, hal 3♠, jon A♠ (jon won)
///   3. jon led: jon 2♦, ivy 4♦, kim 10♦, hal J♦ (hal won, so hal leads the 4th)
///
/// The card I play then is answered as the server would (`answerTrickReviewPlay`): my card, kim's
/// 2 of Clubs, and the trick goes to me (ivy follows clubs with a higher club, no trump played),
/// so a review open over the piles sees the history change.
extension UIFixture {
    static let trickReviewMode: Bool = isActive && UserDefaults.standard.bool(forKey: "uiTrickReview")

    private static func c(_ suit: String, _ rank: String) -> [String: Any] { ["suit": suit, "rank": rank] }

    static func editTrickReview(_ snap: inout [String: Any]) {
        guard trickReviewMode, name == "trick-mid-lead3" else { return }
        trickReviewSnapshot(&snap)
    }

    /// The edit itself (MacTrickReviewTests use it on the same fixture).
    static func trickReviewSnapshot(_ snap: inout [String: Any]) {
        snap["trickHistory"] = [
            ["winner": 1, "lead": 2, "cards": [c("diamonds", "5"), c("diamonds", "7"), c("diamonds", "6"), c("diamonds", "9")]],
            ["winner": 4, "lead": 1, "cards": [c("spades", "5"), c("spades", "6"), c("spades", "3"), c("spades", "A")]],
            ["winner": 3, "lead": 4, "cards": [c("diamonds", "2"), c("diamonds", "4"), c("diamonds", "10"), c("diamonds", "J")]],
        ]
        snap["tricks"] = ["team1": 2, "team2": 1]
        snap["tricksByPosition"] = [1, 0, 1, 1]
        var trick = snap["trick"] as? [String: Any] ?? [:]
        trick["number"] = 4
        snap["trick"] = trick
        // ivy played 9♦, 5♠ and 4♦
        let played: Set<String> = ["9_diamonds", "5_spades", "4_diamonds"]
        if let hand = snap["hand"] as? [[String: Any]] {
            snap["hand"] = hand.filter { !played.contains("\($0["rank"] as? String ?? "")_\($0["suit"] as? String ?? "")") }
        }
        // three cards gone from every hand, and hal's and jon's 4th already down
        let left: [Int: Int] = [1: 9, 2: 9, 3: 8, 4: 8]
        if let seats = snap["seats"] as? [[String: Any]] {
            snap["seats"] = seats.map { seat -> [String: Any] in
                var s = seat
                if let pos = s["position"] as? Int, let n = left[pos] { s["cardsInHand"] = n }
                return s
            }
        }
    }

    /// The table store the answers go to (set by `seedTrickReview`).
    @MainActor private static weak var trickReviewStore: GameState?

    @MainActor
    static func seedTrickReview(_ store: GameState) {
        guard trickReviewMode else { return }
        trickReviewStore = store
    }

    /// My card (fixture.sent `playCard`): the server's cardPlayed for it, kim's, then the trick.
    static func answerTrickReviewPlay(_ data: [String: Any]) {
        guard trickReviewMode, let card = data["card"] as? [String: Any] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            MainActor.assumeIsolated {
                guard let store = trickReviewStore else { return }
                _ = store.apply(serverEvent: "cardPlayed", payload: [["card": card, "position": 1, "seq": (store.state.sync.lastSeq ?? 0) + 1] as [String: Any]])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    MainActor.assumeIsolated {
                        _ = store.apply(serverEvent: "cardPlayed", payload: [["card": c("clubs", "2"), "position": 2, "seq": (store.state.sync.lastSeq ?? 0) + 1] as [String: Any]])
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            MainActor.assumeIsolated {
                                _ = store.apply(serverEvent: "trickComplete", payload: [["winner": 1, "seq": (store.state.sync.lastSeq ?? 0) + 1] as [String: Any]])
                            }
                        }
                    }
                }
            }
        }
    }
}
#endif
