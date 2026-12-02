import Foundation

/// The main room's list on the Mac (plan §3.2): a click selects a row, a double click activates
/// it (what the row's own button does: Join, Rejoin, Spectate, a tournament's Join or Spectate).
/// The row's buttons still act on one click. iOS rows take taps on their buttons only and never
/// select.
struct LobbySelection: Equatable {
    /// The selected row (a lobby, game or tournament id); nil when none is.
    private(set) var selectedId: String?

    enum Outcome: Equatable {
        /// The row is selected (a single click).
        case selected(String)
        /// The row's action runs (a double click: its second click; the first already selected it).
        case activate(String)
    }

    /// A click on row `id`; `count` is the click count (2 on a double click's second click; a
    /// third click of a triple counts as a double click's, once more).
    mutating func click(_ id: String, count: Int) -> Outcome {
        selectedId = id
        return count >= 2 ? .activate(id) : .selected(id)
    }

    func isSelected(_ id: String) -> Bool { selectedId == id }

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
