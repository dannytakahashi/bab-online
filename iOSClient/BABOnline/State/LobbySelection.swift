import Foundation

/// A row of the Mac's main-room list (audit item 2, 2026-12-04): a waiting lobby, a game in
/// progress or a tournament. Their ids come from three server collections, so the kind is part
/// of the row's identity (a list selection tag).
enum MainRoomRowID: Hashable {
    case lobby(String)
    case game(String)
    case tournament(String)

    /// The server's id (`lobbyCard.<id>` and the emitters' ids).
    var raw: String {
        switch self {
        case let .lobby(id), let .game(id), let .tournament(id): return id
        }
    }
}

/// One row of the main-room list as the Mac's list and menus see it: what Return, a double click,
/// the row's button and Game > Join / Spectate do (`action`), and who View Players lists
/// (`members`; nil: no names, a tournament).
struct MainRoomRow: Identifiable, Equatable {
    let id: MainRoomRowID
    let action: LobbyRowAction?
    let members: LobbyMembers?
    /// A running tournament's Spectate, beside its Join (`LobbyRowAction.second`).
    var second: LobbyRowAction? = nil

    /// The rows in the list's order (waiting lobbies, games in progress, tournaments), so the
    /// arrow keys walk them as they show.
    static func of(lobbies: [Lobby], games: [Lobby], tournaments: [TournamentSummary], me: String?) -> [MainRoomRow] {
        lobbies.map { MainRoomRow(id: .lobby($0.id), action: LobbyRowAction.of($0, inProgress: false, username: me),
                                  members: LobbyMembers.of($0, inProgress: false, me: me)) }
            + games.map { MainRoomRow(id: .game($0.id), action: LobbyRowAction.of($0, inProgress: true, username: me),
                                      members: LobbyMembers.of($0, inProgress: true, me: me)) }
            + tournaments.map { MainRoomRow(id: .tournament($0.id), action: LobbyRowAction.of($0), members: nil,
                                            second: LobbyRowAction.second($0)) }
    }
}

/// The Mac's main-room list (audit item 2, 2026-12-04): a system `List(selection:)`, so a click
/// selects a row with the accent colour, the arrow keys move the selection, and Return or a
/// double click runs the row's primary action (the native `contextMenu(forSelectionType:
/// menu:primaryAction:)`); Game > Join / Spectate / View Players act on the selected row. These
/// are the rules every one of those reads (pure, tested on both platforms); iOS rows take taps
/// on their buttons only and never select.
enum LobbySelection {
    /// Return or a double click on `row`: its button's action (Join, Rejoin or Spectate, a
    /// tournament's Join or Spectate); nil for a Full lobby (nothing to do: a waiting lobby can
    /// only be joined, and a full one holds no seat of mine) or while the main room may not send
    /// (`SocketService.canSendMainRoomActions`, the session gate).
    static func primaryAction(_ row: MainRoomRow?, canSend: Bool) -> LobbyRowAction? {
        guard canSend else { return nil }
        return row?.action
    }

    /// Game > Join (titled Rejoin for my held seat): the selected row's Join / Rejoin / a
    /// tournament's Join, under the session gate.
    static func join(_ row: MainRoomRow?, canSend: Bool) -> LobbyRowAction? {
        guard let action = primaryAction(row, canSend: canSend), action.joins else { return nil }
        return action
    }

    /// Game > Spectate: the selected game in progress, or a tournament between or in its rounds
    /// (its second button, beside Join), under the session gate.
    static func spectate(_ row: MainRoomRow?, canSend: Bool) -> LobbyRowAction? {
        guard canSend else { return nil }
        return [row?.action, row?.second].compactMap { $0 }.first { !$0.joins }
    }

    /// Game > View Players and the row menu's: a row with names to list. It only informs, so it
    /// never waits for the session.
    static func viewPlayers(_ row: MainRoomRow?) -> Bool { row?.members != nil }

    /// The list changed: the selection while its row is still listed, else none.
    static func kept(_ selection: MainRoomRowID?, in rows: [MainRoomRow]) -> MainRoomRowID? {
        guard let selection, rows.contains(where: { $0.id == selection }) else { return nil }
        return selection
    }

    /// The row `selection` names, if it is listed.
    static func row(_ selection: MainRoomRowID?, in rows: [MainRoomRow]) -> MainRoomRow? {
        guard let selection else { return nil }
        return rows.first { $0.id == selection }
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

    /// A tournament's Join (until its rounds are over; returning members are re-attached at
    /// sign-in), else Spectate (Cut for a buck takes nobody new).
    static func of(_ tournament: TournamentSummary) -> LobbyRowAction? {
        if canJoin(tournament) { return .joinTournament(id: tournament.id) }
        if canSpectate(tournament) { return .spectateTournament(id: tournament.id) }
        return nil
    }

    /// A running tournament's Spectate, beside its Join; nil where the row has one button.
    static func second(_ tournament: TournamentSummary) -> LobbyRowAction? {
        canJoin(tournament) && canSpectate(tournament) ? .spectateTournament(id: tournament.id) : nil
    }

    /// The server's acceptsPlayers (the web's `tournamentActions`).
    static func canJoin(_ tournament: TournamentSummary) -> Bool {
        tournament.phase == "lobby" || (canSpectate(tournament) && !tournament.cut)
    }

    static func canSpectate(_ tournament: TournamentSummary) -> Bool {
        ["starting", "round_active", "between_rounds"].contains(tournament.phase)
    }

    /// Join, Rejoin or a tournament's Join (Game > Join); else a Spectate (Game > Spectate).
    var joins: Bool {
        switch self {
        case .join, .rejoin, .joinTournament: return true
        case .spectate, .spectateTournament: return false
        }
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
            TournamentEmitter.joinTournament(tournamentId: id, seat: true)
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
