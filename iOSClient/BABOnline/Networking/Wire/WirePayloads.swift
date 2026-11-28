import Foundation

/// Hand-written Decodables of the delta events the table reducer reads
/// (shapes from contract/src/s2c.js). Every field is optional except the
/// discriminants a handler cannot do without, so an additive server field
/// never breaks decoding.
enum WirePayload {
    struct SeqOnly: Decodable, Equatable { var seq: Int? }

    /// `mode` (additive 2026-11-24): 'gyb' for a Get Your Bid table (only to a client with the
    /// cap getYourBid), absent for the base game.
    struct AllPlayersReady: Decodable, Equatable {
        var gameId: String?
        var mode: String?
        init(gameId: String?, mode: String? = nil) { self.gameId = gameId; self.mode = mode }
        private enum CodingKeys: String, CodingKey { case gameId, mode }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            gameId = try c.decodeIfPresent(String.self, forKey: .gameId)
            mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? nil
        }
    }

    /// startDraw (2026-11-25): `teams` only at a tournament table whose teams the round's plan set
    /// (contract $defs plannedTeamPlayer: 2 x 2 `{username, isBot}`, staged or honest alike); the
    /// draw then decides only the seats and who deals first (DrawCopy). Lenient: a malformed or
    /// partial `teams` is nil (the draw shows as a casual one), never a decode failure, so every
    /// `{start: true}` recording replays as before.
    /// `rotate` (2026-11-28): true when a regular lobby's "Rotate partners" set the teams, not a
    /// tournament round (only with teams; DrawCopy.rotated words the draw).
    struct StartDraw: Decodable, Equatable {
        var teams: [[TableSnapshot.PlannedTeamPlayer]]?
        var rotate = false

        init(teams: [[TableSnapshot.PlannedTeamPlayer]]?, rotate: Bool = false) {
            self.teams = PlannedTeams.valid(teams)
            self.rotate = self.teams != nil && rotate
        }

        private enum CodingKeys: String, CodingKey { case teams, rotate }
        init(from decoder: Decoder) throws {
            let c = try? decoder.container(keyedBy: CodingKeys.self)
            teams = PlannedTeams.valid(c.flatMap { try? $0.decodeIfPresent([[TableSnapshot.PlannedTeamPlayer]].self, forKey: .teams) })
            rotate = teams != nil && (c.flatMap { try? $0.decodeIfPresent(Bool.self, forKey: .rotate) } ?? false) == true
        }
    }

    struct YouDrew: Decodable, Equatable { var card: Card?; var drawOrder: Int?; var position: Int? }

    struct PlayerDrew: Decodable, Equatable {
        var username: String?; var card: Card?; var drawOrder: Int; var cardIndex: Int?; var seq: Int?
    }

    struct PositionUpdate: Decodable, Equatable {
        struct Name: Decodable, Equatable { var username: String?; var socketId: String? }
        var positions: [Int]?
        var sockets: [String]?
        /// positions order, true for a bot seat (additive, contract/V1_REMOVALS #14). Read first;
        /// the bot: prefix of `sockets` is the fallback for a server that does not send it yet.
        var isBot: [Bool]?
        /// positions order, true only for a native bot seat (controller `bot`), never a draw-phase
        /// leaver's resign bot, whose isBot is true too (additive 2026-11-19; nil from an older server).
        var nativeBot: [Bool]?
        /// positions order, each seat's owner (null for a native bot; additive 2026-11-26, nil from
        /// an older server): a draw-phase leaver's resign bot shows the bot in `usernames` while the
        /// seat is the leaver's. Lenient: an entry that is not a non-empty string is no owner, and a
        /// value that is not an array is none at all, never a decode failure of the event.
        var owners: Owners?
        var usernames: [Name]?
        var pics: [PicWire]?
        var avatarUrls: [String: String]?
        var yourPosition: Int?
        var seq: Int?
    }

    /// `positionUpdate.owners`, read leniently: a value that is not an array reads as no owners
    /// (the LenientShoulder shape, never a decode failure of the event); each entry is
    /// `LenientOwner`.
    struct Owners: Decodable, Equatable {
        typealias List = [LenientOwner]
        var list: List?
        init(_ names: [String?]) { list = names.map(LenientOwner.init(name:)) }
        init(from decoder: Decoder) throws { list = try? List(from: decoder) }
        /// The owner of the seat at `i` (positions order), nil when there is none.
        func name(at i: Int) -> String? { i < (list?.count ?? 0) ? list![i].name : nil }
    }

    /// One `positionUpdate.owners` entry: a non-empty string, else nil (null, a number, an
    /// empty string), never a decode failure.
    struct LenientOwner: Decodable, Equatable {
        var name: String?
        init(name: String?) { self.name = name }
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { name = nil; return }
            let s = try? c.decode(String.self)
            name = (s?.isEmpty ?? true) ? nil : s
        }
    }

    struct TeamsAnnounced: Decodable, Equatable { var team1: [String]?; var team2: [String]?; var resumeInMs: Int?; var seq: Int? }

    struct PlayerInfo: Decodable, Equatable { var position: Int; var username: String?; var pic: PicWire? }

    struct GameStart: Decodable, Equatable {
        var gameId: String?
        /// Custom pictures by position (clientHello avatarUrl cap: the playerInfo slot is null then).
        var avatarUrls: [String: String]?
        var hand: [Card]?
        var trump: Card?
        var score1: Int?
        var score2: Int?
        var dealer: Int?
        var position: Int?
        var currentHand: Int?
        var hsiValues: [String: Double]?
        var playerInfo: [PlayerInfo]?
        var seq: Int?
        /// The over-the-shoulder view (additive 2026-11-21; only a watcher's own spectator
        /// gameStart, cap shoulderView): the watched seat's new hand and this deal's HSI for it.
        /// Lenient: a malformed one is nil and the deal still applies.
        var shoulder: LenientShoulder?
        /// Get Your Bid (additive 2026-11-24): each seat's score before this deal; its presence
        /// marks the table as a Get Your Bid one (GetYourBid.swift).
        var gyb: GybStart?
        /// The scorecard (additive 2026-11-27): how many rows the server's scorecard holds; its
        /// presence says the server keeps one (Scorecard.swift). Lenient: a wrong type is nil.
        var scorecardRows: LenientInt?
    }

    /// An Int decoded with `try?` (a field of another type is nil, never a failed event).
    struct LenientInt: Decodable, Equatable {
        var value: Int?
        init(_ value: Int?) { self.value = value }
        init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(Int.self) }
    }

    /// `{position, hand, hsi}` (gameStart.shoulder), decoded with `try?`.
    struct LenientShoulder: Decodable, Equatable {
        var value: TableSnapshot.ShoulderHand?
        init(_ value: TableSnapshot.ShoulderHand?) { self.value = value }
        init(from decoder: Decoder) throws { value = try? TableSnapshot.ShoulderHand(from: decoder) }
    }

    /// watchHandRefused (2026-11-21, private, unsequenced): my watchHand was refused; nothing
    /// changed. Every field optional (a newer reason is unknown and ignored as not_spectating).
    struct WatchHandRefused: Decodable, Equatable {
        var gameId: String?
        var position: Int?
        var reason: String?
        var message: String?
        var ownPosition: Int?
    }

    struct UpdateTurn: Decodable, Equatable { var currentTurn: Int?; var turn: Int?; var seq: Int? }

    struct BidReceived: Decodable, Equatable {
        var bid: BidWire
        var position: Int
        var bidArray: [BidWire?]?
        var seq: Int?
    }

    struct DoneBidding: Decodable, Equatable {
        var bids: [BidWire?]?
        var lead: Int?
        var teamBids: TableSnapshot.TeamPair?
        var mults: TableSnapshot.TeamPair?
        var seq: Int?
        /// Get Your Bid (additive): this deal's Forbidden Bid (null where none applied).
        var gyb: GybDoneBidding?
    }

    struct PositionOnly: Decodable, Equatable { var position: Int?; var seq: Int? }

    struct CardPlayed: Decodable, Equatable {
        var card: Card
        var position: Int
        var trump: Bool?
        var trumpBroken: Bool?
        var resumeInMs: Int?
        var seq: Int?
    }

    struct TrickComplete: Decodable, Equatable { var winner: Int; var resumeInMs: Int?; var seq: Int? }

    struct HandComplete: Decodable, Equatable {
        var score: TableSnapshot.TeamPair?
        var team1Tricks: Int?
        var team2Tricks: Int?
        var team1OldScore: Int?
        var team2OldScore: Int?
        var seq: Int?
        /// Get Your Bid (additive): the hand seat by seat (the team keys carry nothing there).
        var gyb: GybHand?
        /// The scorecard (additive 2026-11-27): this hand's row (lenient: a bad row is nil).
        var scorecardRow: LenientScorecardRow?
    }

    struct GameEnd: Decodable, Equatable { var tournamentId: String?; var seq: Int? }

    struct Presence: Decodable, Equatable { var position: Int?; var username: String?; var seq: Int? }

    /// resignationAvailable: `idle: true` (additive, 2026-11-15; absent otherwise) marks the
    /// tournament table's idle-seat offer: the player is connected, just slow on their turn.
    struct ResignationAvailable: Decodable, Equatable { var position: Int?; var username: String?; var idle: Bool?; var seq: Int? }

    struct PlayerResigned: Decodable, Equatable {
        var position: Int?; var oldUsername: String?; var botUsername: String?; var botPic: PicWire?; var seq: Int?
    }

    struct LazyMode: Decodable, Equatable {
        var position: Int?; var botUsername: String?; var botPic: PicWire?; var originalUsername: String?; var seq: Int?
    }

    struct ActiveMode: Decodable, Equatable {
        var position: Int?; var username: String?; var pic: PicWire?; var avatarUrl: String?; var seq: Int?
    }

    /// gameLogEntry. `fault` (additive 2026-11-19, the room variant): a set hand's fault line
    /// "Fault: <name> (bid N, took M)" from server rules.handFaults, drawn red in the log.
    struct GameLogEntry: Decodable, Equatable {
        /// The seat that fell short, its own bid (a bore as the server counts it) and its tricks.
        struct Fault: Decodable, Equatable { var position: Int?; var bid: Int?; var took: Int? }
        var message: String?; var type: String?; var playerPosition: Int?; var seq: Int?
        var fault: Fault?
        /// `help` (additive 2026-11-23, the room variant): the /help room notice
        /// "<name> used /help." (its seat), drawn in the suggestion's gold.
        struct Help: Decodable, Equatable { var position: Int? }
        var help: Help?
        /// `tutorial` (additive 2026-11-23, the room variant; stored too, as the snapshot log's
        /// `tutorial`): the tutorial's room lines ("<name> turned on the tutorial." and its
        /// variants, "This game now counts as bot-assisted for <name>.": `on` true; "<name> turned
        /// off the tutorial.": false), drawn in the cap's colour (ChatMessage.isTutorial); this live
        /// tag also moves the seat's graduation cap (SeatBadges.swift), a replayed one never.
        struct Tutorial: Decodable, Equatable { var position: Int?; var on: Bool? }
        var tutorial: Tutorial?
    }

    struct Chat: Decodable, Equatable {
        var username: String?; var message: String?; var position: Int?; var type: String?; var isSpectator: Bool?; var seq: Int?
    }

    /// seatLeft (additive 2026-11-19): a seat's owner left the game for good, UNSEQUENCED.
    struct SeatLeft: Decodable, Equatable {
        var gameId: String?
        var position: Int?
        var username: String?
    }

    /// spectatorsUpdated: the whole list each time, UNSEQUENCED (never carries seq).
    struct SpectatorsUpdated: Decodable, Equatable {
        var gameId: String?
        var spectators: [TableSnapshot.Spectator]?
        var count: Int?
    }

    /// bidClock (contract/README.md "Bid clock"): UNSEQUENCED (decoded with seq nil). `running`
    /// carries the time left from emission (`inMs`, relative: measured from receipt) and the
    /// clock's full length; `stopped` says why (`reason`). Fields optional but the two the
    /// reducer cannot do without, so a newer server's shape never fails the decode.
    struct BidClock: Decodable, Equatable {
        /// Why a clock stopped; a reason this build does not know is `.unknown` (treated as `turn`).
        enum Reason: Equatable, Decodable {
            case bid, timeout, turn, controller
            case unknown(String)

            init(from decoder: Decoder) throws {
                let raw = try decoder.singleValueContainer().decode(String.self)
                switch raw {
                case "bid": self = .bid
                case "timeout": self = .timeout
                case "turn": self = .turn
                case "controller": self = .controller
                default: self = .unknown(raw)
                }
            }
        }

        var gameId: String?
        var position: Int
        var running: Bool
        var inMs: Int?
        var durationMs: Int?
        var reason: Reason?
    }

    /// assistHint (s2c, private, UNSEQUENCED: decoded with seq nil): my own /help answer, sent
    /// only because this build's clientHello carries the cap `assist` (contract/src/s2c.js
    /// assistHint; docs/claude/assist.md). Every field optional, so a newer server's shape never
    /// fails the decode; one this build cannot show (v not 1, an unknown kind, no headline) is
    /// dropped by AssistRules.
    struct AssistHint: Decodable, Equatable {
        /// `suggest`: {bid} or {card}.
        struct Suggest: Decodable, Equatable { var bid: String?; var card: Card? }
        var v: Int?
        var source: String?
        var kind: String?
        var turnKey: String?
        var headline: String?
        var reasons: [String]?
        var uses: Int?
        var freeUses: Int?
        var assisted: Bool?
        var counted: Bool?
        var details: [String]?
        var confidence: String?
        var suggest: Suggest?
        var note: String?
        /// Additive (owner 2026-11-19): true only in a game with a native bot seat (server
        /// assistState.isFreeHelpGame), where /help has no limit and no count is shown.
        var unlimited: Bool?
        /// The tutorial (additive 2026-11-19; source `tutorial`, kind `tip`): the rule tip's id
        /// ("T.welcome", "T.trump", ...).
        var tipId: String?
        /// The tutorial's welcome tip only: ["keep", "off"] (Keep / Turn off).
        var actions: [String]?
        /// The over-the-shoulder view (additive 2026-11-21): a copy of the watched seat's hint
        /// (that seat's position), sent to its watchers; its counts are the watched player's.
        var watched: Int?

        enum CodingKeys: String, CodingKey {
            case v, source, kind, turnKey, headline, reasons, uses, freeUses, assisted, counted, details, confidence, suggest, note, unlimited
            case tipId, actions, watched
        }

        init(v: Int? = 1, source: String? = "help", kind: String?, turnKey: String? = nil, headline: String?, reasons: [String]? = nil,
             uses: Int? = nil, freeUses: Int? = nil, assisted: Bool? = nil, counted: Bool? = nil, details: [String]? = nil,
             confidence: String? = nil, suggest: Suggest? = nil, note: String? = nil, unlimited: Bool? = nil,
             tipId: String? = nil, actions: [String]? = nil, watched: Int? = nil) {
            self.v = v; self.source = source; self.kind = kind; self.turnKey = turnKey; self.headline = headline
            self.reasons = reasons; self.uses = uses; self.freeUses = freeUses; self.assisted = assisted; self.counted = counted
            self.details = details; self.confidence = confidence; self.suggest = suggest; self.note = note; self.unlimited = unlimited
            self.tipId = tipId; self.actions = actions; self.watched = watched
        }

        /// Lenient: a field of the wrong type is absent (a card this build cannot read is no card).
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func opt<T: Decodable>(_ t: T.Type, _ k: CodingKeys) -> T? { (try? c.decodeIfPresent(t, forKey: k)) ?? nil }
            v = opt(Int.self, .v)
            source = opt(String.self, .source)
            kind = opt(String.self, .kind)
            turnKey = opt(String.self, .turnKey)
            headline = opt(String.self, .headline)
            reasons = opt([String].self, .reasons)
            uses = opt(Int.self, .uses)
            freeUses = opt(Int.self, .freeUses)
            assisted = opt(Bool.self, .assisted)
            counted = opt(Bool.self, .counted)
            details = opt([String].self, .details)
            confidence = opt(String.self, .confidence)
            suggest = opt(Suggest.self, .suggest)
            note = opt(String.self, .note)
            unlimited = opt(Bool.self, .unlimited)
            tipId = opt(String.self, .tipId)
            // an action this build does not know is left out (a newer server's), the rest kept
            actions = opt([LenientString].self, .actions)?.compactMap(\.value)
            watched = opt(Int.self, .watched)
        }
    }

    /// One string of an array where a newer server might put something else (never fails).
    struct LenientString: Decodable, Equatable {
        var value: String?
        init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(String.self) }
    }

    /// assistState (s2c, private, UNSEQUENCED: decoded with seq nil; the tutorial, 2026-11-19):
    /// my seat's tutorial and /help state, sent only because this build's clientHello carries
    /// the cap `tutorial`, on every change and after rejoinSuccess / restorePlayerState
    /// (contract/src/s2c.js assistState; docs/claude/assist.md, The tutorial). Every field
    /// optional and lenient, as AssistHint.
    struct AssistState: Decodable, Equatable {
        var tutorial: Bool?
        var auto: Bool?
        var uses: Int?
        var freeUses: Int?
        var assisted: Bool?
        /// A game with a native bot seat: no count and no limit words (as AssistHint.unlimited).
        var unlimited: Bool?

        enum CodingKeys: String, CodingKey { case tutorial, auto, uses, freeUses, assisted, unlimited }

        init(tutorial: Bool? = nil, auto: Bool? = nil, uses: Int? = nil, freeUses: Int? = nil, assisted: Bool? = nil,
             unlimited: Bool? = nil) {
            self.tutorial = tutorial; self.auto = auto; self.uses = uses; self.freeUses = freeUses
            self.assisted = assisted; self.unlimited = unlimited
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func opt<T: Decodable>(_ t: T.Type, _ k: CodingKeys) -> T? { (try? c.decodeIfPresent(t, forKey: k)) ?? nil }
            tutorial = opt(Bool.self, .tutorial)
            auto = opt(Bool.self, .auto)
            uses = opt(Int.self, .uses)
            freeUses = opt(Int.self, .freeUses)
            assisted = opt(Bool.self, .assisted)
            unlimited = opt(Bool.self, .unlimited)
        }
    }

    struct SpectatorNotice: Decodable, Equatable { var username: String?; var spectatorCount: Int?; var seq: Int? }

    /// rejoinSuccess / restorePlayerState / the spectator full state: only the
    /// v2 snapshot plus what v1 alone carries (socket ids and pictures for
    /// voice and R5, isLazy, tournamentId). Everything else (playedCards with
    /// NSNull holes, legacy bids...) is never read.
    struct RejoinEnvelope: Decodable, Equatable {
        struct Player: Decodable, Equatable { var position: Int?; var socketId: String?; var username: String?; var pic: PicWire? }
        var gameId: String?
        var avatarUrls: [String: String]?
        var snapshot: TableSnapshot?
        var isLazy: Bool?
        var tournamentId: String?
        var hasTournamentId: Bool
        var players: [Player]?
        var hasFullState: Bool  // spectatorJoined: the full state (players + trump), not the notice
        /// Get Your Bid (additive): the real three-seat state beside the padded snapshot.
        var gyb: GybSnapshot?

        enum CodingKeys: String, CodingKey { case gameId, snapshot, isLazy, tournamentId, players, trump, avatarUrls, gyb }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            gameId = try c.decodeIfPresent(String.self, forKey: .gameId)
            avatarUrls = try c.decodeIfPresent([String: String].self, forKey: .avatarUrls)
            snapshot = try c.decodeIfPresent(TableSnapshot.self, forKey: .snapshot)
            isLazy = try c.decodeIfPresent(Bool.self, forKey: .isLazy)
            hasTournamentId = c.contains(.tournamentId)
            tournamentId = try c.decodeIfPresent(String.self, forKey: .tournamentId)
            players = try c.decodeIfPresent([Player].self, forKey: .players)
            hasFullState = c.contains(.players) && c.contains(.trump)
            gyb = (try? c.decodeIfPresent(GybSnapshot.self, forKey: .gyb)) ?? nil
        }

        var hints: LegacySeatHints {
            var h = LegacySeatHints()
            for p in players ?? [] {
                guard let pos = Position.valid(p.position) else { continue }
                if let pic = p.pic?.pic { h.pics[pos] = pic }
                if let sid = p.socketId, !sid.isEmpty { h.sockets[pos] = sid }
            }
            for (k, url) in avatarUrls ?? [:] { if let pos = Position.valid(Int(k)) { h.avatarUrls[pos] = url } }
            h.gyb = gyb
            return h
        }
    }

    struct ActionRejected: Decodable, Equatable {
        var action: String?; var reason: String?; var snapshot: TableSnapshot?
        /// Get Your Bid (additive): beside the snapshot, as every carrier.
        var gyb: GybSnapshot? = nil
    }

    /// stateSnapshot: `{snapshot, requestId?}` or `{snapshot: null, reason: 'not_in_game', requestId?}`.
    struct StateSnapshot: Decodable, Equatable {
        var snapshot: TableSnapshot?; var reason: String?; var requestId: String?
        /// Get Your Bid (additive): beside the snapshot, as every carrier.
        var gyb: GybSnapshot? = nil
    }

    /// The app-level `error` ({type?, message, handler?}) and `serverError` ({code, message, handler}, V1_REMOVALS #1).
    struct ServerError: Decodable, Equatable { var type: String?; var code: String?; var message: String?; var handler: String? }

    struct RejoinFailed: Decodable, Equatable { var reason: String? }
}

/// What a v1 snapshot carrier knows that the v2 snapshot leaves out
/// (`partial: customPics`) or never has (socket ids, for voice).
struct LegacySeatHints: Equatable {
    var pics: [Int: Pic] = [:]
    var sockets: [Int: String] = [:]
    /// Custom pictures as URLs (the carrier's `avatarUrls`, clientHello avatarUrl cap).
    var avatarUrls: [Int: String] = [:]
    /// rejoinSuccess always carries tournamentId (null for casual games); nil here = the key was absent.
    var tournamentId: String?? = nil
    /// The carrier's `gyb` (Get Your Bid: every carrier of such a table has it), nil elsewhere.
    var gyb: GybSnapshot? = nil
}

/// Seat positions from the wire: 1...4, anything else is no position (21.7).
enum Position {
    static func valid(_ v: Int?) -> Int? {
        guard let v, (1...4).contains(v) else { return nil }
        return v
    }
}

extension WirePayload.GameLogEntry {
    enum CodingKeys: String, CodingKey { case message, type, playerPosition, seq, fault, help, tutorial }

    /// Lenient, as every field is optional: a field of the wrong type is absent (a `fault`,
    /// `help` or `tutorial` this build cannot read leaves a plain system row, never a dropped line;
    /// the tutorial tag is on the broadcast and the stored line alike, and only the live one moves the cap).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func opt<T: Decodable>(_ t: T.Type, _ k: CodingKeys) -> T? { (try? c.decodeIfPresent(t, forKey: k)) ?? nil }
        message = opt(String.self, .message)
        type = opt(String.self, .type)
        playerPosition = opt(Int.self, .playerPosition)
        seq = opt(Int.self, .seq)
        fault = opt(Fault.self, .fault)
        help = opt(Help.self, .help)
        tutorial = opt(Tutorial.self, .tutorial)
    }
}
