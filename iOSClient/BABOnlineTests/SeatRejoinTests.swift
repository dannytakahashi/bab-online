import XCTest
@testable import BAB_Online

/// A socket that drops during the draw (after allPlayersReady, before the seating) gets a
/// restore with no `activeGameId`: the server writes a seat's pointer only at seating. The app
/// goes back to its table by the table's own id (`SeatRejoin`), as the web does from
/// sessionStorage, instead of the main room.
@MainActor
final class SeatRejoinTests: XCTestCase {
    override func tearDown() {
        SeatRejoin.pendingGameId = nil
        super.tearDown()
    }

    private func entrant(_ gameId: String, tournamentId: String? = nil) -> GameState {
        let store = GameState()
        store.apply(.local(.enterGameContext(gameId: gameId, tournamentId: tournamentId)))
        return store
    }

    func testTheDrawsTableIsRemembered() throws {
        let store = entrant("g7")
        XCTAssertEqual(store.table.viewer.role, .entrant)
        XCTAssertEqual(SeatRejoin.rememberedId(store, screen: .game), "g7")
        XCTAssertEqual(SeatRejoin.rememberedId(store, screen: .mainRoom), "", "only the table on screen")
        XCTAssertEqual(SeatRejoin.rememberedId(entrant("g8", tournamentId: "t1"), screen: .game), "",
                       "a tournament table: its tournament pointer routes the restore")
        XCTAssertEqual(SeatRejoin.rememberedId(GameState(), screen: .game), "", "no game")

        let spectator = GameState()
        spectator.apply(.snapshot(try TableSnapshot.decode(try FixtureLoader.v2Snapshot("spectator-mid-hand"), strict: true),
                                  .rejoin, hints: nil))
        XCTAssertEqual(SeatRejoin.rememberedId(spectator, screen: .game), "", "a pure spectator watches again instead")
    }

    func testTheRestoreRejoinsMySeatDuringTheDraw() {
        XCTAssertEqual(RestoreRoute.of([:], screen: .game, lobbyId: "", seatGameId: "g7"), .rejoinGame(gameId: "g7"))
        XCTAssertEqual(RestoreRoute.of(["activeGameId": "g2"], screen: .game, lobbyId: "", seatGameId: "g7"),
                       .rejoinGame(gameId: "g2"), "the server's game pointer wins")
        XCTAssertEqual(RestoreRoute.of(["activeTournamentId": "t1"], screen: .game, lobbyId: "", seatGameId: "g7"),
                       .tournament(tournamentId: "t1"))
        XCTAssertEqual(RestoreRoute.of([:], screen: .mainRoom, lobbyId: "", seatGameId: "g7"), .mainRoom)
        XCTAssertEqual(RestoreRoute.of([:], screen: .game, lobbyId: ""), .mainRoom, "no table: the main room")
    }

    func testARefusedRejoinByTheTablesIdLeavesTheTable() {
        let store = entrant("g7"), app = AppState()
        app.screen = .game
        SeatRejoin.pendingGameId = "g7"
        let handler = GameSocketHandler(socket: SocketService.shared, gameState: store, appState: app)
        handler.handle(event: "rejoinFailed", payload: [["reason": "Game not found"]])
        XCTAssertEqual(app.screen, .mainRoom, "the game ended meanwhile: never stranded at its table")
        XCTAssertNil(SeatRejoin.pendingGameId)
    }

    func testARefusedDuplicateRejoinKeepsTheTable() {
        let store = entrant("g7"), app = AppState()
        app.screen = .game
        let handler = GameSocketHandler(socket: SocketService.shared, gameState: store, appState: app)
        handler.handle(event: "rejoinFailed", payload: [["reason": "Already connected"]])
        XCTAssertEqual(app.screen, .game, "a duplicate of a rejoin that succeeded")
    }
}
