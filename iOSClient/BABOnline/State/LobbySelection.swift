import Foundation

/// The main room's list on the Mac (plan §3.2): a click selects a row, a double click activates
/// it (what the row's own button does: Join, Rejoin, Spectate, a tournament's Join or Spectate).
/// The row's buttons still act on one click, at once (2026-12-04: they waited ~0.35 s for the
/// row's double-click recognizer). One click run (the clicks of one multi-click, the event's
/// clickCount 1, 2, 3...) sends at most one action, wherever its clicks land: a double click on
/// Join joins once, a double click on the card activates once, a triple click no more.
/// iOS rows take taps on their buttons only and never select.
struct LobbySelection: Equatable {
    /// The selected row (a lobby, game or tournament id); nil when none is.
    private(set) var selectedId: String?
    /// An action (a double click's or a card button's) went out in this click run; a run's
    /// first click (count 1) clears it. Set only when one really went out (`acted()`), so a
    /// double click that sent nothing (a Full card, the session not ready) never stops a later
    /// press.
    private(set) var actedInRun = false

    enum Outcome: Equatable {
        /// The row is selected (a single click).
        case selected(String)
        /// The row's action runs (a double click: its second click; the first already selected it).
        case activate(String)
    }

    /// A click on row `id` (its body, not its button); `count` is the click count (2 on a double
    /// click's second click). The run's second click activates unless an action already went
    /// out in this run (its first click was on the row's button, or a triple click's third).
    /// The caller calls `acted()` once the activation's action went out.
    mutating func click(_ id: String, count: Int) -> Outcome {
        selectedId = id
        if count <= 1 {
            actedInRun = false
            return .selected(id)
        }
        guard !actedInRun else { return .selected(id) }
        return .activate(id)
    }

    /// An activation's action went out (`click` said `.activate` and the row performed it): the
    /// rest of this click run sends nothing more.
    mutating func acted() { actedInRun = true }

    /// A click on row `id`'s own button (Join, Rejoin, Spectate; the Mac): selects the row and
    /// says whether the button sends. A run's first click always sends (a keyboard press counts
    /// as one); a later click of the same run (a double click on the button, its second click)
    /// sends only if nothing went out in this run yet (its first click selected the row).
    mutating func buttonClick(_ id: String, count: Int) -> Bool {
        selectedId = id
        guard count <= 1 || !actedInRun else { return false }
        actedInRun = true
        return true
    }

    func isSelected(_ id: String) -> Bool { selectedId == id }

    /// Selects row `id` without activating it (a context menu's View Players, as a Mac list
    /// selects the row it acts on).
    mutating func select(_ id: String) { selectedId = id }

    /// The list changed: a selected row that is gone is no longer selected.
    mutating func keep(_ ids: Set<String>) {
        if let id = selectedId, !ids.contains(id) { selectedId = nil }
    }
}

/// What activating a main-room row does: its button's action, nil where it has none (a full
/// lobby, a finished tournament).
enum LobbyRowAction: Equatable {
    case join(lobbyId: String)
    case rejoin(lobbyId: String)
    case spectate(gameId: String)
    case joinTournament(id: String)
    case spectateTournament(id: String)

    /// A waiting lobby's Join / Rejoin (`Lobby.action`), or an in-progress game's Spectate.
    static func of(_ lobby: Lobby, inProgress: Bool, username: String?) -> LobbyRowAction? {
        if inProgress { return .spectate(gameId: lobby.id) }
        switch lobby.action(for: username) {
        case .join: return .join(lobbyId: lobby.id)
        case .rejoin: return .rejoin(lobbyId: lobby.id)
        case .full: return nil
        }
    }

    /// A tournament's Join (before it starts: returning members are re-attached at sign-in) or
    /// Spectate (a round on, or between rounds).
    static func of(_ tournament: TournamentSummary) -> LobbyRowAction? {
        if canJoin(tournament) { return .joinTournament(id: tournament.id) }
        if canSpectate(tournament) { return .spectateTournament(id: tournament.id) }
        return nil
    }

    static func canJoin(_ tournament: TournamentSummary) -> Bool { tournament.phase == "lobby" }

    static func canSpectate(_ tournament: TournamentSummary) -> Bool {
        tournament.phase == "round_active" || tournament.phase == "between_rounds"
    }

    /// The menu item's (and the tooltip's) word.
    var title: String {
        switch self {
        case .join, .joinTournament: return "Join"
        case .rejoin: return "Rejoin"
        case .spectate, .spectateTournament: return "Spectate"
        }
    }

    /// Sends it, as the row's button does.
    @MainActor
    func perform(tournamentState: TournamentState) {
        switch self {
        case let .join(id), let .rejoin(id):
            LobbyEmitter.joinLobby(lobbyId: id)
        case let .spectate(id):
            LobbyEmitter.joinAsSpectator(gameId: id)
        case let .joinTournament(id):
            TournamentRejoin.startFromMainRoom(tournamentState)
            TournamentEmitter.joinTournament(tournamentId: id)
        case let .spectateTournament(id):
            TournamentRejoin.startFromMainRoom(tournamentState)
            TournamentEmitter.spectateTournament(tournamentId: id)
        }
    }
}

/// What a main-room card's View Players shows (the Mac's context menu, Mac PR4b, plan §3.2):
/// every member by name; a game in progress by partnership, each headed by the partners' names
/// ("uma & wes", never a team number) with its score, or, Get Your Bid, each seat with its
/// score. nil: no names to show. Tournament cards have none (`TournamentSummary` carries only a
/// count), so they offer no View Players. Pure, so it is tested on both platforms.
struct LobbyMembers: Equatable {
    struct Member: Identifiable, Equatable {
        let username: String
        let isMe: Bool
        /// Get Your Bid: the seat's score.
        var score: Int? = nil
        var id: String { username }

        /// The main-room list carries no isBot: a bot is listed under the server's "🤖 …" name
        /// (`Lobby.memberNames`), as `PlayerProfileView` reads one ("Bots don't have a profile.").
        var isBot: Bool { username.hasPrefix("\u{1F916}") }
        /// A row that opens a profile (a person's, mine included).
        var hasProfile: Bool { !isBot }

        /// The name VoiceOver reads: a bot's without the 🤖 ("Bot 2", "Mary"), a person's as is.
        var spokenName: String {
            guard isBot else { return username }
            let name = username.replacingOccurrences(of: "\u{1F916}", with: "").trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? "Bot" : name
        }

        /// The name a row shows: a bot's without the 🤖, as the game lobby's row (the avatar draws
        /// the robot, `showsBotTag` the BOT tag); a person's as is.
        var shownName: String { isBot ? spokenName : username }
        /// The game lobby's BOT tag beside a bot's name, unless the name already says it ("Bot",
        /// "Bot 2": never "Bot BOT").
        var showsBotTag: Bool { isBot && !spokenName.lowercased().hasPrefix("bot") }

        /// VoiceOver: "kim, you", "ann, 26 points", "Bot 2", "Mary, bot" (no emoji read out).
        var spokenLabel: String {
            var parts: [String]
            if isBot {
                parts = [spokenName]
                if !spokenName.lowercased().hasPrefix("bot") { parts.append("bot") }
            } else {
                parts = [username]
                if isMe { parts.append("you") }
            }
            if let score { parts.append("\(score) points") }
            return parts.joined(separator: ", ")
        }

        /// VoiceOver's hint on a person's row (the Players sheet's words, PlayerSearchState.Row).
        var profileHint: String { isMe ? "Opens your profile" : "Opens their profile" }
    }

    struct Group: Identifiable, Equatable {
        /// The colour of a partnership's heading (`Theme.teamA` / `Theme.teamB`, as the card's
        /// score line); never shown as words.
        enum Tint: Equatable { case first, second }

        let id: Int
        /// The partners' names, "uma & wes"; nil for a plain list of members.
        let heading: String?
        /// The partnership's score, when the list sent one.
        let score: Int?
        let tint: Tint?
        let members: [Member]

        /// VoiceOver for the heading: "uma and wes, 120" (the card's spoken words; a bot partner
        /// by its spoken name, "Bot 2 and wes, 120").
        var spokenHeading: String? {
            guard heading != nil else { return nil }
            let names = members.map(\.spokenName).joined(separator: " and ")
            return score.map { "\(names), \($0)" } ?? names
        }
    }

    /// The card's name.
    let title: String
    /// "3/8 players", or in progress "Hand 5 • 2 watching".
    let subtitle: String
    let groups: [Group]

    /// Every name listed, in order.
    var usernames: [String] { groups.flatMap { $0.members.map(\.username) } }

    static func of(_ lobby: Lobby, inProgress: Bool, me: String?) -> LobbyMembers? {
        let me = me.flatMap { $0.isEmpty ? nil : $0 }
        func member(_ name: String, score: Int? = nil) -> Member { Member(username: name, isMe: name == me, score: score) }
        let countLine = "\(lobby.countText) players"
        var groups: [Group] = []
        var subtitle = countLine
        if inProgress {
            let progress = lobby.progress
            if let head = progress.map({ [$0.handText, $0.watchingText].compactMap { $0 } }), !head.isEmpty {
                subtitle = head.joined(separator: " \u{2022} ")
            }
            if let solo = progress?.soloScores, !solo.isEmpty {
                groups = [Group(id: 0, heading: nil, score: nil, tint: nil, members: solo.map { member($0.name, score: $0.score) })]
            } else if let p = progress, !p.team1Names.isEmpty, !p.team2Names.isEmpty {
                groups = [
                    Group(id: 0, heading: p.team1Names.joined(separator: " & "), score: p.team1Score, tint: .first,
                          members: p.team1Names.map { member($0) }),
                    Group(id: 1, heading: p.team2Names.joined(separator: " & "), score: p.team2Score, tint: .second,
                          members: p.team2Names.map { member($0) }),
                ]
            }
        }
        if groups.isEmpty {
            let names = lobby.memberList
            if !names.isEmpty { groups = [Group(id: 0, heading: nil, score: nil, tint: nil, members: names.map { member($0) })] }
        }
        guard groups.contains(where: { !$0.members.isEmpty }) else { return nil }
        return LobbyMembers(title: lobby.name, subtitle: subtitle, groups: groups)
    }
}
