import Foundation

enum LobbyEmitter {
    private static var socket: SocketService { .shared }

    static func joinMainRoom() {
        socket.emit(SocketEvents.Client.joinMainRoom)
    }

    static func mainRoomChat(message: String) {
        socket.emit(SocketEvents.Client.mainRoomChat, ["message": message])
    }

    /// `mode` .gyb: a Get Your Bid lobby (`createLobby {mode: 'gyb'}`, the cap getYourBid);
    /// the base game sends `{}` as before.
    static func createLobby(mode: GameMode = .classic) {
        socket.emit(SocketEvents.Client.createLobby, mode == .gyb ? ["mode": GybRules.wireMode] : [:])
    }

    static func joinLobby(lobbyId: String) {
        socket.emit(SocketEvents.Client.joinLobby, ["lobbyId": lobbyId])
    }

    static func leaveLobby() {
        socket.emit(SocketEvents.Client.leaveLobby)
    }

    static func lobbyChat(message: String) {
        socket.emit(SocketEvents.Client.lobbyChat, ["message": message])
    }

    static func playerReady() {
        socket.emit(SocketEvents.Client.playerReady)
    }

    static func playerUnready() {
        socket.emit(SocketEvents.Client.playerUnready)
    }

    static func addBot(personality: String = "mary") {
        socket.emit(SocketEvents.Client.addBot, ["personality": personality])
    }

    /// The server needs the bot's socket id (lobbyHandlers.removeBot); a
    /// payload-less removeBot is answered with an error.
    static func removeBot(botSocketId: String) {
        socket.emit(SocketEvents.Client.removeBot, ["botSocketId": botSocketId])
    }

    /// "Don't wait for <name>" (play again, 1.2.2 (12)): gives up a returning row's hold or an
    /// expected player's reservation at once. The host only, or anyone present while the host
    /// is held; the server answers with the lobby's list (a refusal: serverError 'rejected').
    static func releaseLobbyHold(username: String) {
        socket.emit(SocketEvents.Client.releaseLobbyHold, ["username": username])
    }

    /// Rotate partners (the build after 1.2.8 (54)): the lobby host turns the option on or off
    /// (`setRotatePartners {on}`); the server answers every member with the lobby's list
    /// (`rotatePartners: true` while on), a refusal with serverError.
    static func setRotatePartners(on: Bool) {
        socket.emit(SocketEvents.Client.setRotatePartners, ["on": on])
    }

    /// Play again (1.2.2 (12)): the person left the last game's results for the lobby the server
    /// moved this socket into at the game's end (`LobbyReturn.enter`). No reply. An empty
    /// payload, so fixture mode records it ("fixture.sent").
    static func lobbyReturnSeen() {
        socket.emit(SocketEvents.Client.lobbyReturnSeen, [:])
    }

    static func joinAsSpectator(gameId: String) {
        socket.emit(SocketEvents.Client.joinAsSpectator, ["gameId": gameId])
    }
}
