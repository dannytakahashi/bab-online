import XCTest
@testable import BAB_Online

/// Game > Join / Spectate / View Players for the main room's selected row (the Mac, audit item 2,
/// App/RoomListCommands.swift): each item enabled from the rules the row's Return, double click
/// and button use (`LobbySelection`), through `CommandsEnablement`; disabled, never hidden. Pure.
@MainActor
final class RoomListCommandsTests: XCTestCase {
    private func lobby(_ dict: [String: Any]) throws -> Lobby { try XCTUnwrap(Lobby.from(dict)) }

    private func row(_ kind: String) throws -> MainRoomRow {
        let open = try lobby(["id": "l1", "name": "Open", "playerCount": 2, "players": [["username": "ann"], ["username": "bob"]]])
        let mine = try lobby(["id": "l2", "name": "Mine", "playerCount": 4, "players": [],
                              "memberUsernames": ["ann", "bob", "cat", "dan"]])
        let full = try lobby(["id": "l3", "name": "Full", "playerCount": 4, "players": [],
                              "memberUsernames": ["eve", "fay", "gus", "hal"]])
        let game = try lobby(["gameId": "g1", "inProgress": true, "players": [["position": 1, "username": "ann"]]])
        let cup = try XCTUnwrap(TournamentSummary.from(["id": "t1", "name": "Cup", "playerCount": 4, "phase": "lobby"]))
        let rows = MainRoomRow.of(lobbies: [open, mine, full], games: [game], tournaments: [cup], me: "cat")
        let id: MainRoomRowID
        switch kind {
        case "open": id = .lobby("l1")
        case "mine": id = .lobby("l2")
        case "full": id = .lobby("l3")
        case "game": id = .game("g1")
        default: id = .tournament("t1")
        }
        return try XCTUnwrap(rows.first { $0.id == id })
    }

    private func e(_ selected: MainRoomRow?, screen: AppState.Screen? = .mainRoom, canSend: Bool = true,
                   published: Bool = true) -> CommandsEnablement {
        CommandsEnablement.of(.init(app: screen.map { AppCommandState(screen: $0, signedIn: true) }, canSendMainRoomActions: canSend,
                                    lobby: nil, table: nil, inspector: nil, voiceActive: false, muted: true,
                                    editingText: false, zoomCeiling: .automatic,
                                    roomList: published ? RoomListCommands(selected: selected, perform: { _ in }, viewPlayers: {}) : nil))
    }

    func testNothingSelectedGreysEveryItem() {
        let none = e(nil)
        XCTAssertFalse(none.joinGame)
        XCTAssertFalse(none.spectateGame)
        XCTAssertFalse(none.viewPlayers)
        XCTAssertEqual(none.joinTitle, "Join")
        let unpublished = e(nil, published: false)
        XCTAssertFalse(unpublished.joinGame || unpublished.spectateGame || unpublished.viewPlayers, "no list: greyed")
    }

    func testAnOpenLobbyOffersJoinAndViewPlayers() throws {
        let x = e(try row("open"))
        XCTAssertTrue(x.joinGame)
        XCTAssertEqual(x.joinTitle, "Join")
        XCTAssertFalse(x.spectateGame)
        XCTAssertTrue(x.viewPlayers)
    }

    func testMyHeldSeatIsRejoin() throws {
        let x = e(try row("mine"))
        XCTAssertTrue(x.joinGame)
        XCTAssertEqual(x.joinTitle, "Rejoin")
        // the title follows the row even while the gate holds the item
        XCTAssertEqual(e(try row("mine"), canSend: false).joinTitle, "Rejoin")
    }

    func testAFullLobbyOffersOnlyViewPlayers() throws {
        let x = e(try row("full"))
        XCTAssertFalse(x.joinGame)
        XCTAssertFalse(x.spectateGame)
        XCTAssertTrue(x.viewPlayers)
    }

    func testAGameOffersSpectate() throws {
        let x = e(try row("game"))
        XCTAssertFalse(x.joinGame)
        XCTAssertTrue(x.spectateGame)
        XCTAssertTrue(x.viewPlayers)
    }

    func testATournamentHasNoViewPlayers() throws {
        let x = e(try row("cup"))
        XCTAssertTrue(x.joinGame)
        XCTAssertFalse(x.viewPlayers, "the list names no tournament's members")
    }

    func testJoinAndSpectateWaitForTheSessionAndViewPlayersDoesNot() throws {
        let open = e(try row("open"), canSend: false)
        XCTAssertFalse(open.joinGame)
        XCTAssertTrue(open.viewPlayers)
        XCTAssertFalse(e(try row("game"), canSend: false).spectateGame)
    }

    func testOnlyInTheMainRoom() throws {
        for screen: AppState.Screen? in [.gameLobby, .tournamentLobby, .game, .signIn, nil] {
            let x = e(try row("open"), screen: screen)
            XCTAssertFalse(x.joinGame || x.spectateGame || x.viewPlayers, "\(String(describing: screen))")
        }
    }
}
