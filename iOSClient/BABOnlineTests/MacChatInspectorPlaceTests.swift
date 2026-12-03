import XCTest
@testable import BAB_Online

/// The Mac's lobby chat inspectors (Mac PR4b, `Views/Components/MacChatInspector.swift`): the
/// remembered choice, the toolbar toggle's ids, words and screen gate, and the tournament lobby's
/// standings column. Pure, so it runs on both platforms; the fixture reset is the Mac's.
final class MacChatInspectorPlaceTests: XCTestCase {
    func testTheKeys() {
        // the main room's key is pinned: renaming it would forget every player's saved choice
        XCTAssertEqual(MacChatInspectorPlace.mainRoomDefaultsKey, "macMainRoomInspectorClosed")
        // the two lobbies share one choice, apart from the main room's and the table's
        XCTAssertEqual(MacChatInspectorPlace.lobby.defaultsKey, "macLobbyInspectorClosed")
        XCTAssertEqual(MacChatInspectorPlace.tournament.defaultsKey, "macLobbyInspectorClosed")
        XCTAssertEqual(Set(MacChatInspectorPlace.defaultsKeys), ["macMainRoomInspectorClosed", "macLobbyInspectorClosed"])
        XCTAssertFalse(MacChatInspectorPlace.defaultsKeys.contains("macInspectorClosed"), "the table's Chat | Log keeps its own")
    }

    func testTheToggleIdsAndWords() {
        XCTAssertEqual(MacChatInspectorPlace.lobby.identifier, "lobby.inspector")
        XCTAssertEqual(MacChatInspectorPlace.tournament.identifier, "tournament.inspector")
        XCTAssertEqual(MacChatInspectorPlace.label(open: true), "Hide Chat")
        XCTAssertEqual(MacChatInspectorPlace.label(open: false), "Show Chat")
        XCTAssertEqual(MacChatInspectorPlace.lobby.help(open: true), "Hide the lobby chat (\u{2325}\u{2318}I)")
        XCTAssertEqual(MacChatInspectorPlace.lobby.help(open: false), "Show the lobby chat (\u{2325}\u{2318}I)")
        XCTAssertEqual(MacChatInspectorPlace.tournament.help(open: true), "Hide the tournament chat (\u{2325}\u{2318}I)")
        XCTAssertEqual(MacChatInspectorPlace.tournament.help(open: false), "Show the tournament chat (\u{2325}\u{2318}I)")
        // player names, never team words
        for place in MacChatInspectorPlace.allCases {
            for open in [true, false] {
                let words = [MacChatInspectorPlace.label(open: open), place.help(open: open)]
                for w in words {
                    for banned in ["Team", "T1", "T2", "Opponents"] {
                        XCTAssertFalse(w.contains(banned), "\(w)")
                    }
                }
            }
        }
    }

    /// The toggle is in the toolbar only while its own screen is the app's, so the 0.3 s crossfade
    /// between two screens never shows two "Hide Chat" buttons.
    func testTheToggleShowsOnlyOnItsOwnScreen() {
        XCTAssertEqual(MacChatInspectorPlace.lobby.screen, .gameLobby)
        XCTAssertEqual(MacChatInspectorPlace.tournament.screen, .tournamentLobby)
        let screens: [AppState.Screen] = [.signIn, .register, .mainRoom, .gameLobby, .tournamentLobby, .game]
        for place in MacChatInspectorPlace.allCases {
            let shown = screens.filter { place.showsToggle(on: $0) }
            XCTAssertEqual(shown, [place.screen], "\(place)")
        }
    }

    func testTheStandingsColumn() {
        // the 960 pt minimum window with a 300 pt inspector: a phone's width, never 45% (297)
        XCTAssertEqual(TournamentLobbyView.macStandingsWidth(660), 340)
        // the default 1180 pt window: the iPad's 45%
        XCTAssertEqual(TournamentLobbyView.macStandingsWidth(880), 396, accuracy: 0.001)
        // the inspector dragged to 380 pt at the minimum: the players keep 320
        XCTAssertEqual(TournamentLobbyView.macStandingsWidth(580), 260)
        for content in stride(from: CGFloat(320), through: 2400, by: 20) {
            let standings = TournamentLobbyView.macStandingsWidth(content)
            XCTAssertGreaterThanOrEqual(content - standings, 320 - 0.001, "players at \(content)")
            XCTAssertGreaterThanOrEqual(standings, 0)
            if content >= 660 { XCTAssertGreaterThanOrEqual(standings, 340, "standings at \(content)") }
        }
        XCTAssertEqual(TournamentLobbyView.macStandingsWidth(100), 0, "never a negative width")
        XCTAssertEqual(MacChatInspectorPlace.contentColumnMaxWidth, 640)
    }

    #if os(macOS)
    /// A fixture launch opens every chat inspector again, keeps the table's own key, and does
    /// nothing outside fixture mode.
    func testTheFixtureResetOpensTheChats() throws {
        let suite = "MacChatInspectorPlaceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func closeAll() {
            defaults.set(true, forKey: "macMainRoomInspectorClosed")
            defaults.set(true, forKey: "macLobbyInspectorClosed")
            defaults.set(true, forKey: "macInspectorClosed")
        }
        closeAll()
        UIFixture.resetMacInspectors(defaults, active: false)
        XCTAssertTrue(defaults.bool(forKey: "macLobbyInspectorClosed"), "a developer's own run keeps the choice")
        XCTAssertTrue(defaults.bool(forKey: "macMainRoomInspectorClosed"))

        UIFixture.resetMacInspectors(defaults, active: true)
        XCTAssertNil(defaults.object(forKey: "macLobbyInspectorClosed"))
        XCTAssertNil(defaults.object(forKey: "macMainRoomInspectorClosed"))
        XCTAssertTrue(defaults.bool(forKey: "macInspectorClosed"), "never the table's Chat | Log")
        // (a launch argument such as `-macLobbyInspectorClosed YES` lives in the argument domain,
        // which removeObject never touches: LobbyControlsTests.testLobbyChatRemembersClosed)
    }
    #endif
}
