import Foundation

enum TournamentEmitter {
    private static var socket: SocketService { .shared }

    static func createTournament() {
        socket.emit(SocketEvents.Client.createTournament, [:])
    }

    /// `seat`: asks for a bot's seat in the round in play too (the server's
    /// tournamentLateJoin.js); the answer is the seat, or a line in the tournament chat. Every
    /// button sends it; a restore never does, so a phone that reconnects by itself takes none.
    static func joinTournament(tournamentId: String, seat: Bool = false) {
        var payload: [String: Any] = ["tournamentId": tournamentId]
        if seat { payload["seat"] = true }
        socket.emit(SocketEvents.Client.joinTournament, payload)
    }

    static func leaveTournament() {
        socket.emit(SocketEvents.Client.leaveTournament)
    }

    static func tournamentReady() {
        socket.emit(SocketEvents.Client.tournamentReady)
    }

    static func tournamentUnready() {
        socket.emit(SocketEvents.Client.tournamentUnready)
    }

    /// The host's round count, 1 to 5 (lobby phase only; TournamentRounds). The server answers
    /// the room with tournamentSettingsUpdated, or refuses with serverError.
    static func setTournamentRounds(_ totalRounds: Int) {
        socket.emit(SocketEvents.Client.setTournamentRounds, ["totalRounds": totalRounds])
    }

    /// The host's new name (lobby phase only; TournamentRename). Answered as setTournamentRounds.
    static func renameTournament(_ name: String) {
        socket.emit(SocketEvents.Client.renameTournament, ["name": name])
    }

    static func beginTournament() {
        socket.emit(SocketEvents.Client.beginTournament)
    }

    static func beginNextRound() {
        socket.emit(SocketEvents.Client.beginNextRound)
    }

    static func tournamentChat(message: String) {
        socket.emit(SocketEvents.Client.tournamentChat, ["message": message])
    }

    static func spectateTournament(tournamentId: String) {
        socket.emit(SocketEvents.Client.spectateTournament, ["tournamentId": tournamentId])
    }

    static func spectateTournamentGame(gameId: String) {
        socket.emit(SocketEvents.Client.spectateTournamentGame, ["gameId": gameId])
    }

    static func returnToTournament() {
        socket.emit(SocketEvents.Client.returnToTournament)
    }

    /// Cut for a buck: my draw for the open round, the fan's slot I touched or nil for a random one
    /// (VoiceOver's "Draw a card", the list's button, a tap after the server drew for me).
    static func cutForABuckDraw(round: Int, slot: Int?) {
        socket.emit(SocketEvents.Client.cutForABuckDraw, ["round": round, "slot": slot.map { $0 as Any } ?? NSNull()])
        #if os(macOS)
        // any draw of mine ends the server's away strikes: the Mac's attention asks again
        GameAttentionWatcher.cutDrawSent()
        #endif
    }

    static func cancelTournament() {
        socket.emit(SocketEvents.Client.cancelTournament)
    }
}
