import Foundation

// Domain types of the table store (Foundation only). The reducer
// (TableReducer) is the only writer; views and the scene read projections.

enum PhaseKind: String { case none, waiting, draw, bidding, playing, handResolving, ended }

/// Draw result for the draw phase (`position` is the draw order, as playerDrew sends it).
struct DrawResult: Equatable {
    let username: String
    let position: Int
    let cardIndex: Int
    let card: Card?
    var drawOrder: Int { position }
}

enum DrawStage: Equatable { case drawing, resolving, teamsAnnounced, dealing }

struct TeamsAnnounced: Equatable {
    var team1: [String]
    var team2: [String]
}

struct DrawState: Equatable {
    var stage: DrawStage
    var results: [DrawResult] = []
    var drawnCard: Card?
    var hasDrawn = false
    var teams: TeamsAnnounced?
    /// A tournament table's teams as the round's plan set them (startDraw.teams, snapshot
    /// draw.teams; 2 x 2, plan order), shown before the draw: the draw is then for first deal
    /// only (DrawCopy). nil at a casual table.
    var plannedTeams: [[TableSnapshot.PlannedTeamPlayer]]?
    /// Those teams came from a regular lobby's "Rotate partners" (startDraw.rotate, snapshot
    /// draw.rotate; 2026-11-28), not a tournament round: DrawCopy.rotated words the draw.
    var rotatesPartners = false
}

struct TeamPair: Equatable {
    var team1 = 0
    var team2 = 0

    subscript(team team: Int) -> Int {
        get { team == 1 ? team1 : team2 }
        set { if team == 1 { team1 = newValue } else { team2 = newValue } }
    }

    /// (my team's, the other team's) value as seen from `pos`.
    func relative(to pos: Int) -> (mine: Int, theirs: Int) {
        Positions.getTeamNumber(pos) == 1 ? (team1, team2) : (team2, team1)
    }
}

struct BidBook: Equatable {
    var byPosition: [String?] = [nil, nil, nil, nil]  // uppercase bid strings, index = position - 1
    var order: [Int] = [1, 2, 3, 4]                   // bidding order from the bidder
    var teamBids: TeamPair?                           // once bidding is over
    var mults = TeamPair(team1: 1, team2: 1)

    /// `seats`: 3 at a Get Your Bid table (the order has three seats; `byPosition` keeps its
    /// four slots, the fourth always nil, as the server pads the snapshot).
    static func fresh(bidder: Int, seats: Int = 4) -> BidBook {
        BidBook(order: (0..<seats).map { (bidder - 1 + $0) % seats + 1 })
    }

    /// A wire bid array (four seats, or three at a Get Your Bid table) as the four slots.
    static func padded(_ a: [String?]) -> [String?] {
        (0..<4).map { a.indices.contains($0) ? a[$0] : nil }
    }

    /// The bids so far in bidding order (bore availability in BidOverlay).
    var tempBids: [String] { order.compactMap { byPosition[$0 - 1] } }

    func bid(at pos: Int) -> String? { (1...4).contains(pos) ? byPosition[pos - 1] : nil }

    mutating func recomputeMults() {
        mults = TeamPair(team1: BidRules.calculateMultiplier(byPosition[0], byPosition[2]),
                         team2: BidRules.calculateMultiplier(byPosition[1], byPosition[3]))
    }
}

struct DealState: Equatable {
    var handNo: Int
    var handSize: Int
    var dealer: Int
    var bidder: Int
    var dealSeq: Int
    var trump: Card?
    var trumpBroken: Bool
}

/// Generation of a trick: animations tagged with an older key are no-ops.
struct TrickKey: Hashable {
    let dealSeq: Int
    let trick: Int
}

struct BiddingState: Equatable {
    var turn: Int?          // nil until updateTurn
    var bids: BidBook
}

struct PlayingState: Equatable {
    var trick: [PlayedCard] = []   // play order
    var lead: Int?
    var turn: Int?                 // 4 cards + nil turn = TRICK_RESOLVING
    var bids: BidBook
}

struct HandOutcome: Equatable {
    var team1Tricks: Int
    var team2Tricks: Int
    var team1OldScore: Int
    var team2OldScore: Int
}

struct HandResolvingState: Equatable {
    var bids: BidBook
    var outcome: HandOutcome?
}

enum GamePhase: Equatable {
    case none                               // no game context
    case waiting                            // CREATED: after allPlayersReady, before startDraw
    case draw(DrawState)                    // DRAWING / DRAW_RESOLVING / TEAMS_ANNOUNCED / DEALING
    case bidding(BiddingState)
    case playing(PlayingState)
    case handResolving(HandResolvingState)  // after the last trick; outcome set by handComplete
    case ended(GameEndData)

    var kind: PhaseKind {
        switch self {
        case .none: return .none
        case .waiting: return .waiting
        case .draw: return .draw
        case .bidding: return .bidding
        case .playing: return .playing
        case .handResolving: return .handResolving
        case .ended: return .ended
        }
    }

    var isBidding: Bool { kind == .bidding }
    var showsTable: Bool { [.bidding, .playing, .handResolving].contains(kind) }

    var turn: Int? {
        switch self {
        case .bidding(let b): return b.turn
        case .playing(let p): return p.turn
        default: return nil
        }
    }

    var trick: [PlayedCard] { if case .playing(let p) = self { return p.trick } else { return [] } }
    var lead: Int? { if case .playing(let p) = self { return p.lead } else { return nil } }

    var bids: BidBook? {
        switch self {
        case .bidding(let b): return b.bids
        case .playing(let p): return p.bids
        case .handResolving(let h): return h.bids
        default: return nil
        }
    }

    var draw: DrawState? { if case .draw(let d) = self { return d } else { return nil } }
}

enum TurnAction: String, Equatable { case bid, play }

enum Submission: Equatable {
    case play(Card)
    case bid(String)
    var action: TurnAction { if case .play = self { return .play } else { return .bid } }
}

struct PendingAction: Equatable {
    let submission: Submission
    let reqId: UInt32
    let key: TrickKey
}

enum MyTurnState: Equatable {
    case waiting
    case choosing(TurnAction)
    case submitted(Submission, reqId: UInt32)

    var isChoosing: Bool { if case .choosing = self { return true } else { return false } }
    var isSubmitted: Bool { if case .submitted = self { return true } else { return false } }
}

enum ViewerRole: String, Equatable { case none, entrant, seat, lazyWatcher, spectator }

/// The over-the-shoulder view (owner 2026-11-21; docs/claude/spectators.md "Over-the-shoulder
/// view", State/Table/Shoulder.swift): the seat a pure spectator watches, read-only.
struct ShoulderSeat: Equatable {
    var position: Int
    /// The table is paused (the server's self-fence): the seat is kept and the table is drawn
    /// from it, but no hand is shown (no stale cards) until the watch is served again.
    var paused = false
}

struct ViewerState: Equatable {
    var role: ViewerRole = .none
    var position: Int?
    var ownerView: String?
    /// The watched seat (a pure spectator only; the wire's viewer.position stays null): the
    /// table is drawn from it, its hand at the bottom, read-only.
    var shoulder: ShoulderSeat?
    /// The seat the table is drawn from (spectators: seat 1, or the seat they watch).
    var viewPosition: Int { watchedSeat ?? position ?? 1 }
    /// Holds a hand (a seat, or its lazy owner watching the bot). Never a watcher: this starts
    /// voice for a seat owner (GameSocketHandler) and gates the seat's own paths.
    var holdsSeat: Bool { role == .seat || role == .lazyWatcher }
    /// The seat a pure spectator watches over the shoulder, nil in the plain table view.
    var watchedSeat: Int? { role == .spectator ? shoulder?.position : nil }
    /// The watched seat is served (not paused): its hand is shown.
    var watchesHand: Bool { watchedSeat != nil && shoulder?.paused != true }
    /// The table has a hand at the bottom (the seated layout): my seat's, or the watched seat's
    /// (empty while paused).
    var showsHand: Bool { holdsSeat || watchedSeat != nil }
}

enum SeatController: String, Equatable { case human, lazyBot, resignBot, bot, unknown }
enum SeatPresence: String, Equatable { case connected, grace, resignable, away, gone, none }

struct SeatState: Equatable {
    var position: Int
    var username: String?
    var pic: Pic = .none
    var avatarUrl: String?
    var ownerUsername: String?
    var controller: SeatController = .human
    var presence: SeatPresence = .connected
    var isBot = false
    var lazy = false
    var cardsInHand = 0
    /// The avatar badges (owner 2026-11-23; State/Table/SeatBadges.swift): a counted /help on
    /// this seat's open turn (the lightbulb), and its owner's tutorial on (the graduation cap).
    var askedHelp = false
    var tutorial = false
}

/// Who is watching the table (spectatorsUpdated / snapshot v2 `watching`):
/// the server's whole list, at most 50 names, `count` the true total.
struct WatchingList: Equatable {
    struct Watcher: Equatable, Identifiable {
        var username: String
        var pic: Int?
        var avatarUrl: String?
        /// The seat whose hand this watcher looks at (the over-the-shoulder view, 1...4; only a
        /// socket with the cap shoulderView is sent it): WatchingList+Shoulder.swift.
        var shoulder: Int? = nil
        var id: String { username }
        /// What AvatarTextureCache / AvatarImage load: the URL when the server sent one, else the stock number.
        var pictureKey: String? { avatarUrl ?? pic.map(String.init) }
    }
    var spectators: [Watcher] = []
    var count = 0

    init() {}
    init(spectators: [TableSnapshot.Spectator], count: Int) {
        self.spectators = spectators.map { Watcher(username: $0.username, pic: $0.pic, avatarUrl: $0.avatarUrl,
                                                   shoulder: Position.valid($0.shoulder)) }
        self.count = max(count, 0)
    }
    init(_ list: TableSnapshot.SpectatorList) { self.init(spectators: list.spectators, count: list.count) }

    /// The badge's count: "99+" past 99, so the badge keeps its rect (VoiceOver reads the real count).
    var badgeText: String { count > 99 ? "99+" : "\(count)" }

    /// "1 person watching" / "2 people watching" (the badge's VoiceOver label).
    var accessibilityLabel: String { count == 1 ? "1 person watching" : "\(count) people watching" }
}

struct ResignationOffer: Equatable {
    var position: Int
    var username: String
    /// The tournament table's idle-seat offer (resignationAvailable `idle: true`): the player
    /// is connected and slow on their turn, so the seat's presence stays as it is and the
    /// banner says "seems idle", never "disconnected" / "timed out" (the web's dialog).
    var idle = false
    /// Which asking this is (the server repeats an idle offer while the seat stays idle):
    /// an offer I answered with Wait comes back with the next one. Always 0 for other offers.
    var round = 0

    /// The banner's words (the web ResignationDialog's): who, and the question.
    var title: String { idle ? "\(username) seems idle" : "\(username) timed out" }
    var question: String { "Replace with a bot?" }
    /// One sentence for VoiceOver.
    var spoken: String { idle ? "\(username) seems idle. Replace with a bot?" : "\(username) did not reconnect. Replace with a bot?" }
}

/// Why the server refused my bid or play (actionRejected `reason`), in the web's words
/// (client/src/main.js onActionRejected).
enum RejectReason {
    static let fallback = "Action not accepted"
    static let messages: [String: String] = [
        "not_your_turn": "Not your turn",
        "illegal_card": "That card can't be played now",
        "invalid_play": "That card can't be played",
        "already_played": "You already played this trick",
        "already_bid": "You already bid",
        "invalid_bid": "That bid isn't allowed",
    ]
    static func message(_ reason: String?) -> String { reason.flatMap { messages[$0] } ?? fallback }
}

struct Identity: Equatable {
    var username: String?
    var playerId: String?
    /// The over-the-shoulder view: the person's own pick per game (gameId -> a seat, or the
    /// plain table view), in memory for this app run (owner 2026-11-21: "remembered for that
    /// game in memory"). Kept with the identity across tables (`TableState.fresh(keeping:)`), so
    /// leaving and watching the same game again keeps it; a relaunch forgets it.
    var watchChoices: [String: WatchChoice] = [:]
}

/// What the person picked for one game's over-the-shoulder view.
enum WatchChoice: Equatable {
    /// "Table view": the plain spectator view. It wins over every default.
    case table
    /// An avatar tap: watch this seat.
    case seat(Int)
}

enum HapticKind: Equatable {
    case error
    /// My seat's bid or play turn just opened (a live delta, never a snapshot or catch-up):
    /// TurnHaptic plays one tap, once per `TurnCue`, if the setting is on and the app active.
    case myTurn(TurnCue)
}

/// Which turn opened: one bid turn per deal, one play turn per trick. A second `.myTurn`
/// for the same cue (the same turn seen open again) never plays again.
struct TurnCue: Equatable, Hashable {
    let gameId: String?
    let dealSeq: Int
    let action: TurnAction
    /// The trick number for a play turn (0 for a bid turn).
    let trick: Int
}

/// A table sound (SoundPlayer). The reducer emits one only for a live delta event, never
/// for a snapshot (restore, rejoin, resync, a rejected action) or buffered catch-up.
enum SoundKind: String, Equatable, CaseIterable {
    /// handEnd: a spectator's hand end (no team, so no verdict: made, quieter)
    /// draw: a card turned up in the draw for deal (the card takes, quieter; its own kind, so
    /// its throttle and take rotation are its own)
    /// gameWon / gameLost: the game end for a seat whose team's final score is above / below the
    /// other's, a brass fanfare / the sad trombone (owner 2026-11-22, "wah, wah, wah"); a tie and a
    /// spectator hear gameEnd, the soft arpeggio
    case deal, card, overTrump, turn, trick, trickOurs, made, set, handEnd, gameEnd, gameWon, gameLost, draw

    /// The bundle's files (Resources/Sounds, copied to the bundle root); a card rotates three takes.
    var files: [String] {
        switch self {
        case .deal: return ["deal"]
        case .card, .draw: return ["card-1", "card-2", "card-3"]
        case .overTrump: return ["overtrump"]
        case .turn: return ["turn"]
        case .trick: return ["trick"]
        case .trickOurs: return ["trick-ours"]
        case .made, .handEnd: return ["made"]
        case .set: return ["set"]
        case .gameEnd: return ["gameend"]
        case .gameWon: return ["gameend-win"]
        case .gameLost: return ["gameend-lose"]
        }
    }

    /// Times the player's volume (the web's OVER_TRUMP_GAIN / SPECTATOR_HAND_END_GAIN /
    /// DRAW_GAIN): the accent sits under the card it follows, a spectator's hand end under a
    /// seat's, a draw's card under a played one.
    var gain: Float {
        switch self {
        case .overTrump, .draw: return 0.8
        case .handEnd: return 0.6
        default: return 1
        }
    }
}

/// Bid multipliers (a port of server/game/rules.js calculateMultiplier).
enum BidRules {
    static let boreLevels = ["B", "2B", "3B", "4B"]

    static func calculateMultiplier(_ a: String?, _ b: String?) -> Int {
        let bids = [a, b].compactMap { $0?.uppercased() }
        if bids.contains("4B") { return 16 }
        if bids.contains("3B") { return 8 }
        if bids.contains("2B") { return 4 }
        if bids.contains("B") { return 2 }
        return 1
    }

    static func isBore(_ bid: String) -> Bool { boreLevels.contains(bid.uppercased()) }

    /// The bore buttons the bid sheet shows (BidOverlayView; the web sheet
    /// enables the same set): B until someone bid B, then each level once the
    /// one below is on the table and it is not. Whose bid it was (an
    /// opponent, the partner) and the bidding order do not matter.
    static func availableBores(bids: [String]) -> [String] {
        let bids = bids.map { $0.uppercased() }
        var levels: [String] = []
        if !bids.contains("B")                          { levels.append("B") }
        if bids.contains("B") && !bids.contains("2B")   { levels.append("2B") }
        if bids.contains("2B") && !bids.contains("3B")  { levels.append("3B") }
        if bids.contains("3B") && !bids.contains("4B")  { levels.append("4B") }
        return levels
    }
}

/// The over-trump ("OT") rule (owner 2026-11-11; web mirror
/// client/src/rules/overTrump.js): the card just played is a trump or a
/// joker, the trick's lead is not trump (a joker lead is), and it takes the
/// trick from an OPPONENT (team A seats 1 and 3, team B 2 and 4) whose
/// winning card was a trump or a joker. Beating a partner's trump, or an
/// under-trump while the partner's trump still wins, is not an over-trump.
/// The winner is the server's rules.determineWinner.
enum TrickRules {
    static func isTrump(_ card: Card, trump: Card) -> Bool { card.suit == trump.suit || card.suit == .joker }

    /// Index (play order) of the card winning `trick` so far; nil when empty.
    static func winnerIndex(trick: [PlayedCard], trump: Card) -> Int? {
        guard let lead = trick.first?.card else { return nil }
        let suitOf = { (c: Card) in c.suit == .joker ? trump.suit : c.suit }
        let value = { (c: Card) in CardConstants.rankValues[c.rank] ?? 0 }
        let leadSuit = suitOf(lead)
        var winner = 0
        for i in trick.indices.dropFirst() {
            let current = trick[i].card
            let winning = trick[winner].card
            let currentIsTrump = isTrump(current, trump: trump)
            let winningIsTrump = isTrump(winning, trump: trump)
            if currentIsTrump && !winningIsTrump {
                winner = i
            } else if currentIsTrump && winningIsTrump {
                if value(current) > value(winning) { winner = i }
            } else if suitOf(current) == leadSuit && suitOf(winning) == leadSuit {
                if value(current) > value(winning) { winner = i }
            }
        }
        return winner
    }

    /// Is the LAST card of `trick` (play order) an over-trump?
    /// `seats` 3 (Get Your Bid): every other seat is an opponent, so beating any other seat's
    /// trump is an over-trump.
    static func isOverTrump(trick: [PlayedCard], trump: Card?, seats: Int = 4) -> Bool {
        guard trick.count >= 3, let trump, let lead = trick.first?.card, !isTrump(lead, trump: trump) else { return false }
        let last = trick[trick.count - 1]
        guard isTrump(last.card, trump: trump),
              let b = winnerIndex(trick: Array(trick.dropLast()), trump: trump) else { return false }
        let before = trick[b]
        guard isTrump(before.card, trump: trump), Positions.areOpponents(before.position, last.position, seats: seats) else { return false }
        return winnerIndex(trick: trick, trump: trump) == trick.count - 1
    }
}

/// Hand sizes in deal order (server/game/snapshotV2.js HAND_SEQUENCE).
enum HandSequence {
    static let sizes = [12, 10, 8, 6, 4, 2, 1, 3, 5, 7, 9, 11, 13]
    static func handNo(forSize size: Int) -> Int { (sizes.firstIndex(of: size) ?? -1) + 1 }
}

/// The colour of the card back (owner 2026-11-13: alternate red and blue between hands): the
/// web's rule, cardFaces.js `backFrameForHand(GameState.handNo)`. Hand 1 red, hand 2 blue,
/// hand 3 red, ...; no hand (0: the draw for deal, before hand 1; nil; a negative) red. The
/// hand number is `DealState.handNo` (HandSequence: a zero-bid redeal keeps it, so the colour
/// switches with the next hand's deal, as the web's), the same number the web counts.
enum CardBackColour: String, Equatable {
    case red, blue

    static func forHand(_ handNo: Int?) -> CardBackColour {
        guard let n = handNo, n >= 1, n % 2 == 0 else { return .red }
        return .blue
    }

    /// The draw for deal's deck and face-down cards: before hand 1 (the web's handNo 0).
    static let draw = forHand(0)
}
