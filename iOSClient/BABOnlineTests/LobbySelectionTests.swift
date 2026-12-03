import XCTest
@testable import BAB_Online

/// The Mac's main-room list (Mac PR4, plan §3.2): a click selects a card, a double click runs
/// its button (State/LobbySelection.swift); the Stats and Admin windows' rules
/// (App/MacAuxWindows.swift); the lobbies' tooltips' words. Pure, so they run on both platforms.
final class LobbySelectionTests: XCTestCase {
    // MARK: - Click and double click

    func testAClickSelectsAndADoubleClickActivates() {
        var s = LobbySelection()
        XCTAssertNil(s.selectedId)
        XCTAssertEqual(s.click("l1", count: 1), .selected("l1"))
        XCTAssertTrue(s.isSelected("l1"))
        // a double click is a click (selects at once) then its second click (activates)
        XCTAssertEqual(s.click("l2", count: 1), .selected("l2"))
        XCTAssertEqual(s.click("l2", count: 2), .activate("l2"))
        XCTAssertTrue(s.isSelected("l2"))
        XCTAssertFalse(s.isSelected("l1"), "one row at a time")
        // a triple click's third click counts as a double click's
        XCTAssertEqual(s.click("l2", count: 3), .activate("l2"))
    }

    func testADoubleClickOnAnotherRowSelectsAndActivatesIt() {
        var s = LobbySelection()
        _ = s.click("l1", count: 1)
        XCTAssertEqual(s.click("t1", count: 2), .activate("t1"))
        XCTAssertEqual(s.selectedId, "t1")
    }

    func testARowThatLeftTheListIsNoLongerSelected() {
        var s = LobbySelection()
        _ = s.click("l1", count: 1)
        s.keep(["l1", "l2"])
        XCTAssertEqual(s.selectedId, "l1")
        s.keep(["l2"])
        XCTAssertNil(s.selectedId)
        s.keep([])
        XCTAssertNil(s.selectedId)
    }

    // MARK: - What a row's activation does

    private func lobby(_ dict: [String: Any]) throws -> Lobby { try XCTUnwrap(Lobby.from(dict)) }

    func testALobbysActionIsItsButtons() throws {
        let open = try lobby(["id": "l1", "name": "Open", "playerCount": 2, "players": [["username": "ann"], ["username": "bob"]]])
        XCTAssertEqual(LobbyRowAction.of(open, inProgress: false, username: "cat"), .join(lobbyId: "l1"))
        let full = try lobby(["id": "l2", "name": "Full", "playerCount": 4, "players": [],
                              "memberUsernames": ["ann", "bob", "cat", "dan"]])
        XCTAssertNil(LobbyRowAction.of(full, inProgress: false, username: "eve"), "Full: nothing to do")
        XCTAssertEqual(LobbyRowAction.of(full, inProgress: false, username: "cat"), .rejoin(lobbyId: "l2"), "my seat: Rejoin")
        let game = try lobby(["gameId": "g1", "inProgress": true, "players": [["position": 1, "username": "ann"]]])
        XCTAssertEqual(LobbyRowAction.of(game, inProgress: true, username: "eve"), .spectate(gameId: "g1"))
        XCTAssertEqual([LobbyRowAction.join(lobbyId: "x"), .rejoin(lobbyId: "x"), .spectate(gameId: "x")].map(\.title),
                       ["Join", "Rejoin", "Spectate"])
    }

    func testATournamentsActionFollowsItsPhase() throws {
        func t(_ phase: String) throws -> TournamentSummary {
            try XCTUnwrap(TournamentSummary.from(["id": "t1", "name": "Cup", "playerCount": 4, "phase": phase]))
        }
        XCTAssertEqual(LobbyRowAction.of(try t("lobby")), .joinTournament(id: "t1"))
        XCTAssertEqual(LobbyRowAction.of(try t("round_active")), .spectateTournament(id: "t1"))
        XCTAssertEqual(LobbyRowAction.of(try t("between_rounds")), .spectateTournament(id: "t1"))
        XCTAssertNil(LobbyRowAction.of(try t("complete")))
        XCTAssertEqual(LobbyRowAction.joinTournament(id: "t1").title, "Join")
        XCTAssertEqual(LobbyRowAction.spectateTournament(id: "t1").title, "Spectate")
    }

    // MARK: - The Stats and Admin windows

    func testStatsClosesOnSignOutOnly() {
        XCTAssertFalse(MacAuxWindowRules.statsStaysOpen(screen: .signIn))
        XCTAssertFalse(MacAuxWindowRules.statsStaysOpen(screen: .register))
        for screen in [AppState.Screen.mainRoom, .gameLobby, .tournamentLobby, .game] {
            XCTAssertTrue(MacAuxWindowRules.statsStaysOpen(screen: screen), "\(screen)")
        }
    }

    func testAdminFollowsThePanel() {
        XCTAssertTrue(MacAuxWindowRules.adminStaysOpen(isPresented: true))
        XCTAssertFalse(MacAuxWindowRules.adminStaysOpen(isPresented: false))
    }

    func testEverySidebarRowHasASymbol() {
        XCTAssertEqual(Set(StatsTab.allCases.map(MacAuxWindowRules.symbol)).count, StatsTab.allCases.count)
        XCTAssertEqual(Set(AdminTab.allCases.map(MacAuxWindowRules.symbol)).count, AdminTab.allCases.count)
        XCTAssertEqual([MacWindowID.main, MacWindowID.stats, MacWindowID.admin], ["main", "stats", "admin"],
                       "main is the close guard's id (MacWindowCloseGuard.isMainWindow)")
    }

    // MARK: - Tooltips

    func testTheLobbiesTooltipsSayWhatTheButtonDoes() {
        XCTAssertEqual(LobbyTooltips.back("Leave"), "Leave this lobby")
        XCTAssertEqual(LobbyTooltips.back("Main Room"), "Back to the main room")
        XCTAssertEqual(LobbyTooltips.back("Stop Watching"), "Stop watching this tournament")
        XCTAssertEqual(LobbyTooltips.back("Something"), "Something")
        XCTAssertNotEqual(LobbyTooltips.ready(isReady: false, watchesOnly: false), LobbyTooltips.ready(isReady: true, watchesOnly: false))
        XCTAssertTrue(LobbyTooltips.ready(isReady: false, watchesOnly: true).contains("watch"))
        for text in [LobbyTooltips.addBot, LobbyTooltips.ready(isReady: false, watchesOnly: false)] {
            XCTAssertFalse(text.contains("Team 1") || text.contains("Team 2"), "names, never team numbers")
        }
    }
}
