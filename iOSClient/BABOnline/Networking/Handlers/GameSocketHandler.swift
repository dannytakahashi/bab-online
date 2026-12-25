import Foundation

/// Game-phase socket events: decode, apply to the table store, then navigate
/// exactly as before. All table state lives in GameState (TableReducer).
final class GameSocketHandler {
    private let socket: SocketService
    private let gameState: GameState
    private let appState: AppState
    /// The app's voice manager (a unit test passes a silent one).
    private let voice: @MainActor () -> VoiceChatManager

    /// Every event this handler routes into the store (SeqCoverageTests).
    static let events: [String] = [
        SocketEvents.Server.positionUpdate, SocketEvents.Server.startDraw, SocketEvents.Server.youDrew,
        SocketEvents.Server.playerDrew, SocketEvents.Server.teamsAnnounced,
        SocketEvents.Server.createUI, SocketEvents.Server.gameStart, SocketEvents.Server.bidReceived,
        SocketEvents.Server.doneBidding, SocketEvents.Server.updateTurn, SocketEvents.Server.cardPlayed,
        SocketEvents.Server.actionRejected, SocketEvents.Server.trickComplete, SocketEvents.Server.handComplete,
        SocketEvents.Server.destroyHands, SocketEvents.Server.gameEnd, SocketEvents.Server.rainbow,
        SocketEvents.Server.abortGame, SocketEvents.Server.playerDisconnected,
        SocketEvents.Server.playerReconnected, SocketEvents.Server.resignationAvailable, SocketEvents.Server.playerResigned,
        SocketEvents.Server.gameLogEntry, SocketEvents.Server.rejoinSuccess, SocketEvents.Server.rejoinFailed,
        SocketEvents.Server.spectatorJoined, SocketEvents.Server.playerLazyMode, SocketEvents.Server.playerActiveMode,
        SocketEvents.Server.leftGame, SocketEvents.Server.restorePlayerState, SocketEvents.Server.stateSnapshot,
        // unsequenced: ServerEvent decodes them with seq nil, so they go around the seq gate
        SocketEvents.Server.spectatorsUpdated, SocketEvents.Server.bidClock, SocketEvents.Server.seatLeft,
        // my own /help answer (private; the clientHello cap `assist`)
        SocketEvents.Server.assistHint,
        // my seat's tutorial and /help state (private; the clientHello cap `tutorial`)
        SocketEvents.Server.assistState,
        // my watchHand refused (private; the clientHello cap `shoulderView`)
        SocketEvents.Server.watchHandRefused,
    ]

    /// Snapshot carriers that open the game screen when they apply.
    static let enteringCarriers: Set<String> = [
        SocketEvents.Server.rejoinSuccess, SocketEvents.Server.restorePlayerState, SocketEvents.Server.spectatorJoined,
    ]

    init(socket: SocketService, gameState: GameState, appState: AppState,
         voice: @escaping @MainActor () -> VoiceChatManager = { .shared }) {
        self.voice = voice
        self.socket = socket
        self.gameState = gameState
        self.appState = appState
    }

    func register() {
        for name in Self.events {
            // One FIFO hop to main per event, as every handler did before
            socket.on(name) { [weak self] data, _ in
                DispatchQueue.main.async { self?.handle(event: name, payload: data) }
            }
        }
    }

    /// Test seam: the whole path of one raw event.
    @MainActor
    func handle(event name: String, payload: [Any]) {
        let savedTournamentId = gameState.tournamentId
        let troubleBefore = gameState.table.snapshotTrouble
        let hadTable = gameState.gameId != nil
        let decoded = gameState.apply(serverEvent: name, payload: payload)
        guard case .success(let ev) = decoded else {
            // the server put us at a table this build cannot show: open the game screen anyway,
            // where it says so and offers Leave (UnreadableTableView), never a silent main room
            if case .failure(.snapshot(let event, _, _)) = decoded, Self.enteringCarriers.contains(event) {
                leaveTournamentRoom(watching: event == SocketEvents.Server.spectatorJoined)
                appState.screen = .game
            }
            return
        }

        switch ev.event {
        case .startDraw(_), .gameStart:
            appState.screen = .game
        case .rejoinSuccess:
            leaveTournamentRoom(watching: false)
            appState.screen = .game
            voice().tableRejoined()
            SeatRejoin.pendingGameId = nil
            // 21.14: a seat owner (or its lazy watcher) talks again after a rejoin;
            // reconnectOwner sends the peer list, buffered while voice starts. An entrant (a
            // rejoin during the draw) too: reconnectEntrant announces its voice
            let viewer = gameState.table.viewer
            if viewer.holdsSeat || viewer.role == .entrant { voice().ensureStarted() }
            RestartNotices.shared.survived()
            print("[Game] Rejoin success")
        case .rejoinFailed(let p):
            print("[Game] Rejoin failed: \(p.reason ?? "Rejoin failed")")
            RestartNotices.shared.lost()  // after a serverShutdown: the game ended with the restart
            // Don't navigate away if we're already in a game (a duplicate rejoin whose first
            // succeeded), unless this was the rejoin by the table's own id (SeatRejoin)
            let byTableId = SeatRejoin.pendingGameId != nil
            SeatRejoin.pendingGameId = nil
            if appState.screen != .game || byTableId {
                appState.screen = .mainRoom
                LobbyEmitter.joinMainRoom()
            }
        case .abortGame:
            // a seq'd abortGame behind a table this build could not show was dropped or
            // buffered, not applied: reset here so no stale retry or count outlives the game
            if gameState.table.snapshotTrouble != .none { gameState.reset() }
            // why the table went (an info toast; a cancelled tournament says it itself, a
            // restart's notice explains its own); VoiceOver hears it once the next screen is up,
            // at high priority, so that screen's speech does not cut it off
            if !RestartNotices.shared.isRestarting,
               let text = NoticeText.abortText((payload.first as? [String: Any])?["reason"] as? String) {
                socket.serverError = ServerErrorNotice(message: text, kind: .info, urgent: true,
                                                       announceDelay: ServerErrorNotice.screenChangeDelay)
            }
            if savedTournamentId != nil {
                TournamentEmitter.returnToTournament()
            } else {
                appState.screen = .mainRoom
            }
        case .leftGame:
            // already off the table (UnreadableTableView's Leave fallback went on its own):
            // a late leftGame must not move the player again (e.g. out of the tournament)
            guard hadTable || appState.screen == .game else { break }
            if savedTournamentId != nil {
                TournamentEmitter.returnToTournament()
            } else {
                appState.screen = .mainRoom
                LobbyEmitter.joinMainRoom()
            }
        case .spectatorState:
            SpectateRejoin.pendingGameId = nil  // a restore's re-spectate answered (1.2.2 (12))
            leaveTournamentRoom(watching: true)
            appState.screen = .game
            voice().tableRejoined()  // a watched tournament table's SFU session waits for its roster
            RestartNotices.shared.survived()
            print("[Game] Joined as spectator")
        case .stateSnapshot(let p) where p.snapshot == nil:
            // not_in_game: after a serverShutdown, the game is gone
            RestartNotices.shared.lost()
            // and the table was one this build could not show (it may never have applied,
            // e.g. a rejoin from the main room): leave it rather than sit on it, unless a
            // gameEnd landed meanwhile (GameEndView has its own way out)
            if troubleBefore != .none, appState.screen == .game, gameState.phase != .ended {
                Self.leaveTable(gameState: gameState, appState: appState, tournamentId: savedTournamentId)
            }
        case .restorePlayerState:
            leaveTournamentRoom(watching: false)
            appState.screen = .game
            print("[Game] Player state restored")
        default:
            break
        }
    }

    /// A table's full state while the tournament lobby shows: the lobby's voice room ends here, in
    /// the socket's event order, before the table's roster or peer list that follows
    /// (TournamentVoice). Watching, voice waits for the table's voiceSettings.
    @MainActor
    private func leaveTournamentRoom(watching: Bool) {
        guard appState.screen == .tournamentLobby else { return }
        if watching { voice().enterWatch() } else { voice().changeRoom() }
    }

    /// Off a table the server no longer has us at, as leftGame does, the table reset first.
    @MainActor
    static func leaveTable(gameState: GameState, appState: AppState, tournamentId: String?) {
        gameState.reset()
        if tournamentId != nil {
            TournamentEmitter.returnToTournament()
        } else {
            appState.screen = .mainRoom
            LobbyEmitter.joinMainRoom()
        }
    }
}
