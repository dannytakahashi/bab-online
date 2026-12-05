import XCTest
@testable import BAB_Online

/// The Mac's menu items (App/BABCommands.swift, plan §3.4): each item's enabled state from the
/// predicates the screens' own buttons use (`CommandsEnablement`, App/MacCommands.swift).
@MainActor
final class CommandsEnablementTests: XCTestCase {
    private func inputs(screen: AppState.Screen? = .mainRoom, signedIn: Bool = true, canSend: Bool = true,
                        lobby: LobbyCommands? = nil, table: TableCommands? = nil, inspector: InspectorCommand? = nil,
                        voice: Bool = false, muted: Bool = true, editing: Bool = false,
                        ceiling: TableZoomCeiling = .automatic) -> CommandsEnablement.Inputs {
        .init(app: screen.map { AppCommandState(screen: $0, signedIn: signedIn) }, canSendMainRoomActions: canSend,
              lobby: lobby, table: table, inspector: inspector, voiceActive: voice, muted: muted, editingText: editing,
              zoomCeiling: ceiling)
    }

    private func lobby(title: String = "Ready", canReady: Bool = true, offersAddBot: Bool = true, canAddBot: Bool = true,
                       voicePanel: Bool = true, leave: ScreenCommand? = nil, end: ScreenCommand? = nil) -> LobbyCommands {
        var panel: (@MainActor () -> Void)?
        if voicePanel { panel = {} }
        return LobbyCommands(readyTitle: title, canReady: canReady, offersAddBot: offersAddBot, canAddBot: canAddBot,
                             ready: {}, addBot: {}, voicePanel: panel, leave: leave, end: end)
    }

    private func table(inGame: Bool = true, drawing: Bool = false, ask: Bool = false, barItem: Bool = true,
                       tutorialOn: Bool = false, waits: Bool = false, confirm: Bool = true,
                       zoom: CGFloat? = 1.2) -> TableCommands {
        TableCommands(inGame: inGame, drawing: drawing, showsAssistAsk: ask, showsAssistBarItem: barItem,
                      tutorialShowsOn: tutorialOn, tutorialWaits: waits, tutorialNeedsConfirm: confirm,
                      zoom: zoom, ask: {}, toggleTutorial: {}, leave: {}, voicePanel: {})
    }

    // MARK: - File

    func testNewGameWaitsForTheMainRoomsSession() {
        XCTAssertTrue(CommandsEnablement.of(inputs()).newGame)
        XCTAssertTrue(CommandsEnablement.of(inputs()).newTournament)
        // the session gate and the foreground probe (canSendMainRoomActions), as the spade menu
        XCTAssertFalse(CommandsEnablement.of(inputs(canSend: false)).newGame)
        XCTAssertFalse(CommandsEnablement.of(inputs(canSend: false)).newTournament)
        // only from the main room, signed in
        for screen in [AppState.Screen.gameLobby, .tournamentLobby, .game, .signIn, .register] {
            XCTAssertFalse(CommandsEnablement.of(inputs(screen: screen)).newGame, "\(screen)")
        }
        XCTAssertFalse(CommandsEnablement.of(inputs(signedIn: false)).newGame)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: nil)).newGame, "another window has the menus")
    }

    // MARK: - Game

    func testReadyAndAddBotAreTheLobbysButtons() {
        var e = CommandsEnablement.of(inputs(screen: .gameLobby, lobby: lobby()))
        XCTAssertTrue(e.ready)
        XCTAssertTrue(e.addBot)
        XCTAssertEqual(e.readyTitle, "Ready")
        e = CommandsEnablement.of(inputs(screen: .gameLobby, lobby: lobby(title: "Unready")))
        XCTAssertEqual(e.readyTitle, "Unready", "the button's own words")
        // canSendLobbyActions false (the session, the re-entry), or a full table I would only watch
        e = CommandsEnablement.of(inputs(screen: .gameLobby, lobby: lobby(canReady: false, canAddBot: false)))
        XCTAssertFalse(e.ready)
        XCTAssertFalse(e.addBot)
        // a full lobby (LobbyState.canAddBot) or the tournament lobby: no Add Bot
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .gameLobby, lobby: lobby(offersAddBot: false))).addBot)
        e = CommandsEnablement.of(inputs(screen: .tournamentLobby, lobby: lobby(offersAddBot: false, canAddBot: false)))
        XCTAssertTrue(e.ready)
        XCTAssertFalse(e.addBot)
        // a lobby value left over on another screen does nothing
        e = CommandsEnablement.of(inputs(screen: .game, lobby: lobby()))
        XCTAssertFalse(e.ready)
        XCTAssertFalse(e.addBot)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .gameLobby)).ready, "no lobby published")
    }

    func testAskFollowsShowsAssistAsk() {
        XCTAssertTrue(CommandsEnablement.of(inputs(screen: .game, table: table(ask: true))).askBot)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .game, table: table(ask: false))).askBot)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .game, table: table(drawing: true, ask: true))).askBot, "never under the draw")
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .mainRoom, table: table(ask: true))).askBot)
    }

    /// Game > Review Won Tricks (Cmd-T): a trick I may look at, at the table, never under the
    /// draw or the Mac's results.
    func testReviewWonTricksFollowsWhatIMayLookAt() {
        func reviewable(_ can: Bool, drawing: Bool = false, results: String? = nil) -> TableCommands {
            var t = table(drawing: drawing)
            t.canReviewTricks = can
            t.resultsReturnTitle = results
            return t
        }
        XCTAssertTrue(CommandsEnablement.of(inputs(screen: .game, table: reviewable(true))).reviewTricks)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .game, table: reviewable(false))).reviewTricks)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .game, table: reviewable(true, drawing: true))).reviewTricks)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .game, table: reviewable(true, results: "Return to Lobby"))).reviewTricks)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .mainRoom, table: reviewable(true))).reviewTricks)
        XCTAssertEqual(CommandsEnablement.reviewTricksTitle, "Review Won Tricks")
    }

    func testTheTutorialFollowsTheSwitch() {
        // showsAssistBarItem: the switch is there all game at my own seat
        var e = CommandsEnablement.of(inputs(screen: .game, table: table()))
        XCTAssertTrue(e.tutorial)
        XCTAssertFalse(e.tutorialOn)
        XCTAssertTrue(e.startTutorial)
        // needsConfirm: turning it on asks first (the item says so)
        XCTAssertEqual(e.tutorialTitle, "Tutorial\u{2026}")
        XCTAssertEqual(CommandsEnablement.of(inputs(screen: .game, table: table(confirm: false))).tutorialTitle, "Tutorial")
        e = CommandsEnablement.of(inputs(screen: .game, table: table(tutorialOn: true)))
        XCTAssertTrue(e.tutorialOn)
        XCTAssertEqual(e.tutorialTitle, "Tutorial", "turning it off asks nothing")
        XCTAssertFalse(e.startTutorial)
        // a spectator, a lazy watcher, Get Your Bid: no switch
        e = CommandsEnablement.of(inputs(screen: .game, table: table(barItem: false, tutorialOn: true)))
        XCTAssertFalse(e.tutorial)
        XCTAssertFalse(e.tutorialOn)
        // an on or off on its way, or the draw: it waits
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .game, table: table(waits: true))).tutorial)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .game, table: table(drawing: true))).tutorial)
    }

    /// Exit Game… is the toolbar's Exit (its alert "Exit game?" / "Exit Game"; audit item 6,
    /// 2026-12-04: the menu said "Leave Game…" beside the button's and the alert's Exit).
    func testExitGameIsTheToolbarsExit() {
        var e = CommandsEnablement.of(inputs(screen: .game, table: table()))
        XCTAssertTrue(e.leave)
        XCTAssertEqual(e.leaveTitle, "Exit Game\u{2026}")
        XCTAssertEqual(e.leaveFrom, .table)
        // under the draw Exit is disabled
        e = CommandsEnablement.of(inputs(screen: .game, table: table(drawing: true)))
        XCTAssertFalse(e.leave)
        // off the table (the game-end screen keeps the table up; a reset table is not inGame)
        e = CommandsEnablement.of(inputs(screen: .game, table: table(inGame: false)))
        XCTAssertFalse(e.leave)
        e = CommandsEnablement.of(inputs(screen: .mainRoom))
        XCTAssertFalse(e.leave)
        XCTAssertEqual(e.leaveTitle, "Exit Game\u{2026}", "greyed in the main room, never hidden")
        XCTAssertEqual(e.leaveFrom, .none)
        XCTAssertFalse(e.endTournament)
        XCTAssertEqual(CommandsEnablement.endTournamentTitle, "End Tournament\u{2026}")
    }

    func testLeaveGivesCmdDeleteBackToATextField() {
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .game, table: table(), editing: true)).leave)
        XCTAssertTrue(CommandsEnablement.of(inputs(screen: .game, table: table(), editing: false)).leave)
        // the lobbies' chat field too
        let leave = ScreenCommand(title: CommandsEnablement.leaveLobbyTitle, enabled: true, perform: {})
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .gameLobby, lobby: lobby(leave: leave), editing: true)).leave)
        XCTAssertTrue(CommandsEnablement.of(inputs(screen: .gameLobby, lobby: lobby(leave: leave), editing: false)).leave)
    }

    /// The same item leaves a lobby, in the lobby's own words: the game lobby's Leave ("Leave
    /// Lobby", no question, as the button), the tournament lobby's Leave / Stop Watching ("Leave
    /// Tournament…" / "Stop Watching…", through their alerts); the host's End Tournament… beside it.
    func testTheLeaveItemLeavesALobbyInItsOwnWords() {
        XCTAssertEqual(CommandsEnablement.leaveLobbyTitle, "Leave Lobby")
        var e = CommandsEnablement.of(inputs(screen: .gameLobby, lobby: lobby(leave: ScreenCommand(
            title: CommandsEnablement.leaveLobbyTitle, enabled: true, perform: {}))))
        XCTAssertTrue(e.leave)
        XCTAssertEqual(e.leaveTitle, "Leave Lobby")
        XCTAssertEqual(e.leaveFrom, .lobby)
        XCTAssertFalse(e.endTournament)
        // a tournament member and a spectator
        for item in [TournamentLobbyMenu.Item.leave, .stopWatching] {
            e = CommandsEnablement.of(inputs(screen: .tournamentLobby, lobby: lobby(leave: ScreenCommand(
                title: TournamentLobbyMenu.menuTitle(item), enabled: true, perform: {}))))
            XCTAssertTrue(e.leave, "\(item)")
            XCTAssertEqual(e.leaveFrom, .lobby)
        }
        XCTAssertEqual(TournamentLobbyMenu.menuTitle(.leave), "Leave Tournament\u{2026}")
        XCTAssertEqual(TournamentLobbyMenu.menuTitle(.stopWatching), "Stop Watching\u{2026}")
        // the host: End Tournament… waits for the session as its button does
        let end = { (on: Bool) in ScreenCommand(title: CommandsEnablement.endTournamentTitle, enabled: on, perform: {}) }
        XCTAssertTrue(CommandsEnablement.of(inputs(screen: .tournamentLobby, lobby: lobby(end: end(true)))).endTournament)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .tournamentLobby, lobby: lobby(end: end(false)))).endTournament)
        // the results: the item is the screen's own way back, Return to Main Room, enabled as its
        // button (review: a greyed Leave Tournament… left the menu bar no way out there)
        var back = 0
        let results = TournamentLobbyMenu.leaveCommand(.none, phase: "complete", canSend: false,
                                                       ask: { _ in XCTFail("the results ask nothing") },
                                                       returnToMainRoom: { back += 1 })
        e = CommandsEnablement.of(inputs(screen: .tournamentLobby, lobby: lobby(leave: results)))
        XCTAssertTrue(e.leave)
        XCTAssertEqual(e.leaveTitle, "Return to Main Room")
        XCTAssertEqual(e.leaveFrom, .lobby)
        results.perform()
        XCTAssertEqual(back, 1, "the item goes back to the main room")
        // a lobby value left over on another screen does nothing
        e = CommandsEnablement.of(inputs(screen: .mainRoom, lobby: lobby(leave: ScreenCommand(title: "x", enabled: true, perform: {}),
                                                                       end: end(true))))
        XCTAssertFalse(e.leave)
        XCTAssertFalse(e.endTournament)
        XCTAssertEqual(e.leaveFrom, .none)
    }

    // MARK: - Voice

    func testMuteAndTheVoicePanelNeedVoice() {
        var e = CommandsEnablement.of(inputs(screen: .game, table: table(), voice: true, muted: true))
        XCTAssertTrue(e.mute)
        XCTAssertEqual(e.muteTitle, "Unmute Microphone")
        XCTAssertTrue(e.voicePanel)
        e = CommandsEnablement.of(inputs(screen: .game, table: table(), voice: true, muted: false))
        XCTAssertEqual(e.muteTitle, "Mute Microphone")
        e = CommandsEnablement.of(inputs(screen: .game, table: table(), voice: false))
        XCTAssertFalse(e.mute)
        XCTAssertFalse(e.voicePanel)
        // the lobbies' voice panel
        XCTAssertTrue(CommandsEnablement.of(inputs(screen: .gameLobby, lobby: lobby(), voice: true)).voicePanel)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .gameLobby, lobby: lobby(voicePanel: false), voice: true)).voicePanel)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .mainRoom, voice: true)).voicePanel, "no panel in the main room")
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .signIn, voice: true)).mute)
    }

    // MARK: - View

    func testStatsAndTheInspector() {
        XCTAssertTrue(CommandsEnablement.of(inputs()).showStats, "the trophy never waits for the session")
        XCTAssertTrue(CommandsEnablement.of(inputs(canSend: false)).showStats)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .signIn, signedIn: false)).showStats)
        // Game History's window (Mac): signed in, on any screen, with or without the session
        XCTAssertTrue(CommandsEnablement.of(inputs()).showGameHistory)
        XCTAssertTrue(CommandsEnablement.of(inputs(canSend: false)).showGameHistory)
        XCTAssertTrue(CommandsEnablement.of(inputs(screen: .game)).showGameHistory)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .signIn, signedIn: false)).showGameHistory)
        // the Settings, Stats or Game History window key: no main-window scene publishes `app`,
        // so both follow the app-wide sign-in (Settings > Account's Show Game History beside them)
        var other = inputs(screen: nil)
        other.authenticated = true
        XCTAssertTrue(CommandsEnablement.of(other).showStats, "Show Stats from the Settings window")
        XCTAssertTrue(CommandsEnablement.of(other).showGameHistory, "Cmd-Y from the Settings window")
        XCTAssertFalse(CommandsEnablement.of(other).newGame, "the main window's own items still need it")
        other.authenticated = false
        XCTAssertFalse(CommandsEnablement.of(other).showStats)
        XCTAssertFalse(CommandsEnablement.of(other).showGameHistory)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: nil)).showGameHistory, "nil: the main window's sign-in")
        var e = CommandsEnablement.of(inputs(screen: .game, inspector: InspectorCommand(isOpen: false, toggle: {})))
        XCTAssertTrue(e.inspector)
        XCTAssertEqual(e.inspectorTitle, "Show Chat", "the toolbar toggle's words (audit item 6)")
        e = CommandsEnablement.of(inputs(screen: .game, inspector: InspectorCommand(isOpen: true, toggle: {})))
        XCTAssertEqual(e.inspectorTitle, "Hide Chat")
        XCTAssertEqual(CommandsEnablement.of(inputs(screen: .mainRoom)).inspectorTitle, "Show Chat", "greyed with the same words")
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .game, inspector: InspectorCommand(isOpen: false, enabled: false, toggle: {}))).inspector)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .gameLobby)).inspector, "no inspector published")
    }

    /// Mac PR4b: the game lobby and the tournament lobby publish their chat inspector, so View >
    /// Show Chat / Hide Chat (Opt-Cmd-I) works there, worded by whether the chat is open.
    func testTheLobbiesChatInspector() {
        for screen in [AppState.Screen.gameLobby, .tournamentLobby] {
            var e = CommandsEnablement.of(inputs(screen: screen, lobby: lobby(), inspector: InspectorCommand(isOpen: true, toggle: {})))
            XCTAssertTrue(e.inspector, "\(screen)")
            XCTAssertEqual(e.inspectorTitle, "Hide Chat", "\(screen)")
            e = CommandsEnablement.of(inputs(screen: screen, lobby: lobby(), inspector: InspectorCommand(isOpen: false, toggle: {})))
            XCTAssertTrue(e.inspector, "\(screen)")
            XCTAssertEqual(e.inspectorTitle, "Show Chat", "\(screen)")
            // the lobby's own items are unchanged beside it
            XCTAssertTrue(e.ready, "\(screen)")
            // the session gate never holds the chat back (the toggle is local)
            XCTAssertTrue(CommandsEnablement.of(inputs(screen: screen, canSend: false, lobby: lobby(),
                                                       inspector: InspectorCommand(isOpen: true, toggle: {}))).inspector, "\(screen)")
        }
    }

    func testTheTableSizeItems() {
        var e = CommandsEnablement.of(inputs(screen: .game, table: table(zoom: 1.2)))
        XCTAssertFalse(e.actualSize, "automatic already")
        XCTAssertFalse(e.larger, "automatic is the largest")
        XCTAssertTrue(e.smaller)
        e = CommandsEnablement.of(inputs(screen: .game, table: table(zoom: 1.0)))
        XCTAssertFalse(e.smaller, "a table at 1.0 cannot get smaller")
        e = CommandsEnablement.of(inputs(screen: .game, table: table(zoom: 1.0), ceiling: TableZoomCeiling(1.2)))
        XCTAssertTrue(e.actualSize)
        XCTAssertTrue(e.larger)
        XCTAssertFalse(e.smaller)
        // away from the table: from the ceiling itself
        e = CommandsEnablement.of(inputs(screen: .mainRoom, ceiling: TableZoomCeiling(1.2)))
        XCTAssertTrue(e.smaller)
        XCTAssertFalse(CommandsEnablement.of(inputs(screen: .mainRoom, ceiling: TableZoomCeiling(1.0))).smaller)
    }

    // MARK: - From the table's store

    /// The table's items read the toolbar's own predicates from the store (GameContainerView's
    /// `TableCommands(gameState:…)`): showsAssistAsk, showsAssistBarItem, TutorialRules.needsConfirm.
    func testTheTablesItemsFollowTheStoresPredicates() throws {
        for fixture in ["bidding-mid", "trick-mid-lead3"] {
            let store = GameState()
            store.apply(.local(.identity(username: "me", playerId: "sid-me")))
            store.apply(.snapshot(try T.snapshot(fixture), .rejoin, hints: nil))
            let t = TableCommands(gameState: store, inGame: true, zoom: 1.1, ask: {}, toggleTutorial: {},
                                  leave: {}, voicePanel: nil)
            let e = CommandsEnablement.of(inputs(screen: .game, table: t))
            XCTAssertEqual(e.askBot, store.showsAssistAsk && store.phase != .draw, fixture)
            XCTAssertEqual(e.tutorial, store.showsAssistBarItem && !store.tutorialOnSent && !store.tutorialOffSent && store.phase != .draw, fixture)
            XCTAssertEqual(e.tutorialTitle == "Tutorial\u{2026}", TutorialRules.needsConfirm(store.state) && !store.tutorialOn, fixture)
        }
        // a human game where the server says I am already bot-assisted: on asks nothing
        let store = GameState()
        store.apply(.local(.identity(username: "me", playerId: "sid-me")))
        store.apply(.snapshot(try T.snapshot("bidding-mid"), .rejoin, hints: nil))
        store.apply(T.ev("assistState", ["tutorial": false, "auto": false, "uses": 0, "freeUses": 3, "assisted": true]))
        let t = TableCommands(gameState: store, inGame: true, zoom: nil, ask: {}, toggleTutorial: {},
                              leave: {}, voicePanel: nil)
        XCTAssertFalse(t.tutorialNeedsConfirm)
        XCTAssertEqual(CommandsEnablement.of(inputs(screen: .game, table: t)).tutorialTitle, "Tutorial")
    }

    // MARK: - The window's title and subtitle

    /// Plan §3.1: "BAB Online" in the main room, the lobby or tournament name in a lobby, the
    /// lobby's name at the table (a tournament table: the tournament's).
    func testTheWindowTitleNamesTheRoom() {
        func t(_ screen: AppState.Screen, lobby: String = "", tournament: String = "", inTournament: Bool = false) -> String {
            MacWindowSubtitle.title(screen: screen, lobbyName: lobby, tournamentName: tournament, inTournament: inTournament)
        }
        XCTAssertEqual(t(.signIn), "BAB Online")
        XCTAssertEqual(t(.register), "BAB Online")
        XCTAssertEqual(t(.mainRoom), "BAB Online")
        XCTAssertEqual(t(.gameLobby, lobby: "kim's Game"), "kim's Game")
        XCTAssertEqual(t(.gameLobby, lobby: "  "), "BAB Online")
        XCTAssertEqual(t(.tournamentLobby, tournament: "Friday Cup"), "Friday Cup")
        XCTAssertEqual(t(.tournamentLobby), "Tournament")
        XCTAssertEqual(t(.game, lobby: "kim's Game"), "kim's Game")
        XCTAssertEqual(t(.game), "BAB Online")
        XCTAssertEqual(t(.game, lobby: "kim's Game", tournament: "Friday Cup", inTournament: true), "Friday Cup")
    }

    /// The main room's toolbar shows no title (it would only be the app's name beside New Game and
    /// the trophy), nor the table's (its room is the score's; 2026-12-05); the window keeps the
    /// title for its menus. The lobbies and the sign-in screens show theirs.
    func testTheMainRoomAndTheTableHideTheToolbarsTitle() {
        XCTAssertFalse(MacWindowSubtitle.showsTitle(screen: .mainRoom))
        XCTAssertFalse(MacWindowSubtitle.showsTitle(screen: .game))
        for screen in [AppState.Screen.signIn, .register, .gameLobby, .tournamentLobby] {
            XCTAssertTrue(MacWindowSubtitle.showsTitle(screen: screen), "\(screen)")
        }
    }

    /// Plan §3.1: the table's subtitle is "Hand 5 · Trump ♠" once dealt (the draw has neither);
    /// no subtitle anywhere else.
    func testTheTableSubtitleSaysTheHandAndTrump() {
        let spade = Card(suit: .spades, rank: .ace)
        let low = Card(suit: .joker, rank: .lo)
        XCTAssertEqual(MacWindowSubtitle.text(screen: .game, hand: 5, trump: spade), "Hand 5 \u{00B7} Trump A\u{2660}")
        XCTAssertEqual(MacWindowSubtitle.text(screen: .game, hand: 12, trump: low), "Hand 12 \u{00B7} Trump Low Joker")
        XCTAssertEqual(MacWindowSubtitle.text(screen: .game), "", "the draw: no hand yet")
        for screen in [AppState.Screen.signIn, .register, .mainRoom, .gameLobby, .tournamentLobby] {
            XCTAssertEqual(MacWindowSubtitle.text(screen: screen, hand: 5, trump: spade), "", "\(screen)")
        }
    }
}
