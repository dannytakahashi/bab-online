import SwiftUI

// The Mac's menus (App/BABCommands.swift, plan §3.4): what each screen offers them. The main
// window's screens publish their actions through `.focusedSceneValue` (`macCommands(…)`, nothing
// on iOS, where the values are never even built), and `CommandsEnablement` turns the same
// predicates the screens' buttons use into each item's enabled state (pure, tested). A disabled
// item is greyed, never hidden.

/// The window's screen and session, and New Game's choices (published from the main window's
/// root, `MacAppCommands`).
struct AppCommandState {
    var screen: AppState.Screen
    var signedIn: Bool
    /// Sends a New Game choice as the main room's spade menu does (`NewGameCommand.start`).
    var startNewGame: @MainActor (NewGameChoice) -> Void = { _ in }
}

/// The game lobby's or the tournament lobby's Ready, Add Bot and voice panel.
struct LobbyCommands {
    /// "Ready" / "Unready" (the button's own words).
    var readyTitle: String
    /// The Ready button is enabled (`canSendLobbyActions`, not a full table I would only watch;
    /// the tournament's slot offers Ready / Unready).
    var canReady: Bool
    /// The lobby offers Add Bot (`LobbyState.canAddBot`; never the tournament lobby).
    var offersAddBot: Bool
    /// Add Bot is enabled (`canSendLobbyActions`).
    var canAddBot: Bool
    var ready: @MainActor () -> Void
    var addBot: @MainActor () -> Void
    /// Opens the voice panel (nil where the screen has none).
    var voicePanel: (@MainActor () -> Void)?
}

/// The table's Game, Voice and View items.
struct TableCommands {
    /// At the table or its draw (`inGame`): Leave and the log are offered.
    var inGame: Bool
    /// The draw covers the table (Exit and the log button are disabled under it).
    var drawing: Bool
    /// The results are up over the table pane with the window's chrome kept (the Mac,
    /// GameEndPlacement): the log is still offered, and Leave is the results' way out.
    var resultsKeepChrome = false
    /// Under those results, Game > Leave Game\u{2026} runs `leave` as the results' primary action
    /// under its name ("Return to Lobby" / "Return to Tournament": GameEndPlacement.returnTitle); nil
    /// at the table.
    var resultsReturnTitle: String? = nil
    /// `GameState.showsAssistAsk`: my turn at my seat, no answer up or on its way.
    var showsAssistAsk: Bool
    /// `GameState.showsAssistBarItem`: the tutorial's switch (and /help's lightbulb) at my seat.
    var showsAssistBarItem: Bool
    /// The switch shows on (the server's on, or an on on its way, and no off on its way).
    var tutorialShowsOn: Bool
    /// An on or off is on its way (the switch waits).
    var tutorialWaits: Bool
    /// `TutorialRules.needsConfirm`: turning it on asks first.
    var tutorialNeedsConfirm: Bool
    /// The log (the Mac's game log inspector) shows.
    var logOpen: Bool
    /// The table's zoom (TableLayout.zoom), for Smaller.
    var zoom: CGFloat?
    var ask: @MainActor () -> Void
    /// The switch, through the same confirmation as the toolbar's.
    var toggleTutorial: @MainActor () -> Void
    /// The toolbar's log button (the inspector on the Mac).
    var toggleLog: @MainActor () -> Void
    /// The Exit button's Leave (the "Exit game?" alert at a seat; under the Mac's results, the
    /// results' Return to Lobby / Return to Tournament).
    var leave: @MainActor () -> Void
    var voicePanel: (@MainActor () -> Void)?
}

extension TableCommands {
    /// The toolbar's own predicates, read from the table's store (GameContainerView: the Exit
    /// button, the log button, the lightbulb and the tutorial's switch).
    @MainActor
    init(gameState g: GameState, inGame: Bool, logOpen: Bool, zoom: CGFloat?,
         ask: @escaping @MainActor () -> Void, toggleTutorial: @escaping @MainActor () -> Void,
         toggleLog: @escaping @MainActor () -> Void, leave: @escaping @MainActor () -> Void,
         voicePanel: (@MainActor () -> Void)?) {
        let resultsUp = GameEndPlacement.resultsUp(phase: g.phase, hasResults: g.gameEndData != nil)
        self.init(inGame: inGame, drawing: g.phase == .draw,
                  resultsKeepChrome: GameEndPlacement.keepsTableChrome(inGame: false, resultsUp: resultsUp),
                  resultsReturnTitle: GameEndPlacement.exitReturns(resultsUp: resultsUp)
                      ? GameEndPlacement.returnTitle(inTournament: g.tournamentId != nil) : nil,
                  showsAssistAsk: g.showsAssistAsk,
                  showsAssistBarItem: g.showsAssistBarItem,
                  tutorialShowsOn: (g.tutorialOn || g.tutorialOnSent) && !g.tutorialOffSent,
                  tutorialWaits: g.tutorialOffSent || g.tutorialOnSent,
                  tutorialNeedsConfirm: TutorialRules.needsConfirm(g.state), logOpen: logOpen, zoom: zoom,
                  ask: ask, toggleTutorial: toggleTutorial, toggleLog: toggleLog, leave: leave, voicePanel: voicePanel)
    }
}

/// A screen's inspector (the table's game log; the main room's chat and players, Mac PR4; the game
/// lobby's and the tournament lobby's chat, Mac PR4b: `macChatInspector`).
struct InspectorCommand {
    var isOpen: Bool
    /// The inspector can be shown or hidden now.
    var enabled: Bool = true
    var toggle: @MainActor () -> Void
}

extension FocusedValues {
    @Entry var babApp: AppCommandState?
    @Entry var babLobby: LobbyCommands?
    @Entry var babTable: TableCommands?
    @Entry var babInspector: InspectorCommand?
}

extension View {
    /// Publishes this screen's menu actions to the Mac's menus (nothing on iOS: `make` never runs).
    @ViewBuilder
    func macCommands(app make: @autoclosure () -> AppCommandState) -> some View {
        #if os(macOS)
        focusedSceneValue(\.babApp, MacCommandsProbe.seen(make()))
        #else
        self
        #endif
    }

    @ViewBuilder
    func macCommands(lobby make: @autoclosure () -> LobbyCommands) -> some View {
        #if os(macOS)
        focusedSceneValue(\.babLobby, MacCommandsProbe.seen(make()))
        #else
        self
        #endif
    }

    @ViewBuilder
    func macCommands(table make: @autoclosure () -> TableCommands, inspector: @autoclosure () -> InspectorCommand) -> some View {
        #if os(macOS)
        focusedSceneValue(\.babTable, MacCommandsProbe.seen(make()))
            .focusedSceneValue(\.babInspector, MacCommandsProbe.seen(inspector()))
        #else
        self
        #endif
    }

    @ViewBuilder
    func macCommands(inspector make: @autoclosure () -> InspectorCommand) -> some View {
        #if os(macOS)
        focusedSceneValue(\.babInspector, MacCommandsProbe.seen(make()))
        #else
        self
        #endif
    }
}

/// Every menu item's enabled state (and the words that follow the state), from what the screens
/// publish and the app-wide predicates. Pure.
struct CommandsEnablement: Equatable {
    struct Inputs {
        var app: AppCommandState?
        /// `SocketService.canSendMainRoomActions`.
        var canSendMainRoomActions: Bool
        var lobby: LobbyCommands?
        var table: TableCommands?
        var inspector: InspectorCommand?
        /// `VoiceChatManager.isActive` (the mic shows).
        var voiceActive: Bool
        /// `VoiceChatManager.isSelfMuted`.
        var muted: Bool
        /// A text field has the keys (Cmd-Delete edits text there).
        var editingText: Bool
        var zoomCeiling: TableZoomCeiling
        /// `AuthState.isAuthenticated`, app-wide: the items that open a window of their own (Show
        /// Stats, Show Game History) stay on while the Settings, Stats or Game History window is
        /// key, where no main-window scene publishes `app`. nil: `app?.signedIn`.
        var authenticated: Bool? = nil
        /// The main room's list and its selected row (App/RoomListCommands.swift).
        var roomList: RoomListCommands? = nil
    }

    // File
    var newGame = false
    var newTournament = false
    // Game: the main room's selected row (LobbySelection's rules), then the lobby's and table's
    var joinGame = false
    var joinTitle = "Join"
    var spectateGame = false
    var viewPlayers = false
    var ready = false
    var readyTitle = "Ready"
    var addBot = false
    var askBot = false
    var tutorial = false
    var tutorialOn = false
    var tutorialTitle = "Tutorial"
    var showGameLog = false
    var gameLogTitle = "Show Game Log"
    var leaveGame = false
    /// "Leave Game\u{2026}" (its alert), or under the Mac's results the results' way out ("Return to Lobby").
    var leaveTitle = "Leave Game\u{2026}"
    // Voice
    var mute = false
    var muteTitle = "Mute Microphone"
    var voicePanel = false
    // View
    var showStats = false
    var showGameHistory = false
    var inspector = false
    var inspectorTitle = "Show Inspector"
    var actualSize = false
    var larger = false
    var smaller = false
    // Help
    var startTutorial = false

    static func of(_ i: Inputs) -> CommandsEnablement {
        var e = CommandsEnablement()
        let screen = i.app?.screen
        let signedIn = i.app?.signedIn == true
        // New Game's choices wait for the session, as the main room's spade menu (MainRoomControls)
        e.newGame = screen == .mainRoom && signedIn && i.canSendMainRoomActions
        e.newTournament = e.newGame
        // the main room's selected row: its Join (Rejoin) or Spectate under the session gate;
        // View Players only informs and never waits
        if let list = i.roomList, screen == .mainRoom {
            let join = LobbySelection.join(list.selected, canSend: i.canSendMainRoomActions)
            e.joinGame = join != nil
            e.joinTitle = (join ?? list.selected?.action.flatMap { $0.joins ? $0 : nil })?.title ?? "Join"
            e.spectateGame = LobbySelection.spectate(list.selected, canSend: i.canSendMainRoomActions) != nil
            e.viewPlayers = LobbySelection.viewPlayers(list.selected)
        }
        // the lobby's own buttons (only while a lobby is the screen)
        let lobbyScreen = screen == .gameLobby || screen == .tournamentLobby
        if let lobby = i.lobby, lobbyScreen {
            e.ready = lobby.canReady
            e.readyTitle = lobby.readyTitle
            e.addBot = lobby.offersAddBot && lobby.canAddBot
        }
        if let t = i.table, screen == .game {
            // the toolbar's lightbulb: enabled while showsAssistAsk, never under the draw
            e.askBot = t.showsAssistAsk && !t.drawing
            // the tutorial's switch: there all game at my own seat; waits while a change is on
            // its way and under the draw; turning it on asks first where needsConfirm
            e.tutorial = t.showsAssistBarItem && !t.tutorialWaits && !t.drawing
            e.tutorialOn = t.showsAssistBarItem && t.tutorialShowsOn
            e.tutorialTitle = !e.tutorialOn && t.tutorialNeedsConfirm ? "Tutorial\u{2026}" : "Tutorial"
            e.startTutorial = e.tutorial && !e.tutorialOn
            // the log button and Exit: at the table, never under the draw
            e.showGameLog = (t.inGame || t.resultsKeepChrome) && !t.drawing
            e.gameLogTitle = t.logOpen ? "Hide Game Log" : "Show Game Log"
            // Cmd-Delete deletes text in a text field: the item gives the key back there
            // under the Mac's results it is their Return to Lobby / Return to Tournament, by that name
            e.leaveGame = (t.inGame || t.resultsReturnTitle != nil) && !t.drawing && !i.editingText
            if let title = t.resultsReturnTitle { e.leaveTitle = title }
            e.voicePanel = i.voiceActive && t.voicePanel != nil
        } else if let lobby = i.lobby, lobbyScreen {
            e.voicePanel = i.voiceActive && lobby.voicePanel != nil
        }
        e.mute = i.voiceActive && screen != nil && screen != .signIn && screen != .register
        e.muteTitle = i.muted ? "Unmute Microphone" : "Mute Microphone"
        // the leaderboard and records need no session (the trophy never waits); both open their
        // own window, so they follow the sign-in from any key window (Settings > Account's Show
        // Game History is beside them), not only the main one
        let signedInAnywhere = i.authenticated ?? signedIn
        e.showStats = signedInAnywhere
        // my own games (the Account pane's Show Game History): signed in, no session wait
        e.showGameHistory = signedInAnywhere
        if let inspector = i.inspector {
            e.inspector = inspector.enabled
            e.inspectorTitle = inspector.isOpen ? "Hide Inspector" : "Show Inspector"
        }
        // the table size is a preference: it steps from the size the table shows now
        e.actualSize = i.zoomCeiling.canReset
        e.larger = i.zoomCeiling.canEnlarge
        e.smaller = i.zoomCeiling.canShrink(shown: screen == .game ? i.table?.zoom : nil)
        return e
    }
}

/// The main window's title and subtitle (Mac, plan §3.1): the title is "BAB Online" in the main
/// room, the lobby's or tournament's name in a lobby, and the lobby's (a tournament table: the
/// tournament's) name at the table; the subtitle is the table's hand and trump once dealt
/// ("Hand 5 · Trump ♠"), else empty. Pure.
enum MacWindowSubtitle {
    static let appName = "BAB Online"
    /// The subtitle under the results.
    static let gameOverText = "Game over"

    private static func name(_ s: String, else fallback: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : t
    }

    static func title(screen: AppState.Screen, lobbyName: String, tournamentName: String, inTournament: Bool) -> String {
        switch screen {
        case .signIn, .register, .mainRoom: return appName
        case .gameLobby: return name(lobbyName, else: appName)
        case .tournamentLobby: return name(tournamentName, else: NewGameChoice.tournamentName)
        case .game:
            return inTournament ? name(tournamentName, else: NewGameChoice.tournamentName) : name(lobbyName, else: appName)
        }
    }

    /// Whether the toolbar shows the window's title. Not in the main room (owner 2026-12-03, on a
    /// screenshot: "BAB Online" after New Game and the trophy "doesn't seem quite right"): there it
    /// is only the app's name beside the room's two controls, so the toolbar drops it. The window
    /// keeps the title for the Window menu, Mission Control and the Dock. A lobby, a tournament and
    /// a table show their names; the sign-in screens have no toolbar items beside it.
    static func showsTitle(screen: AppState.Screen) -> Bool { screen != .mainRoom }

    /// `gameOver`: the results are up (the Mac keeps the window round them): "Game over" in
    /// place of the last hand's.
    static func text(screen: AppState.Screen, hand: Int = 0, trump: Card? = nil, gameOver: Bool = false) -> String {
        guard screen == .game else { return "" }
        if gameOver { return gameOverText }
        var parts: [String] = []
        if hand > 0 { parts.append("Hand \(hand)") }
        if let trump { parts.append("Trump \(ScoreBarView.trumpText(trump))") }
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// New Game's choices from the menu: what the main room's spade menu sends (MainRoomView.start),
/// only while the main room may still send (the session gate).
enum NewGameCommand {
    @MainActor
    static func start(_ choice: NewGameChoice, tournament: TournamentState, canSend: Bool) {
        guard canSend else { return }
        if let mode = choice.lobbyMode {
            LobbyEmitter.createLobby(mode: mode)
        } else {
            TournamentRejoin.startFromMainRoom(tournament)
            TournamentEmitter.createTournament()
        }
    }
}

#if os(macOS)
/// What the main window's screens last published to the menus, kept in DEBUG builds only for
/// `-uiMenuDump` (MacProbes): the menus enable from the focused scene's values, which an app in
/// the background (an agent's `open -g` launch) never has, so the dump also computes each item's
/// state as the key window would see it. A pass-through in Release.
@MainActor
enum MacCommandsProbe {
    #if DEBUG
    static var app: AppCommandState?
    static var lobby: LobbyCommands?
    static var table: TableCommands?
    static var inspector: InspectorCommand?
    #endif

    static func seen(_ v: AppCommandState) -> AppCommandState {
        #if DEBUG
        app = v
        #endif
        return v
    }
    static func seen(_ v: LobbyCommands) -> LobbyCommands {
        #if DEBUG
        lobby = v
        #endif
        return v
    }
    static func seen(_ v: TableCommands) -> TableCommands {
        #if DEBUG
        table = v
        #endif
        return v
    }
    static func seen(_ v: InspectorCommand) -> InspectorCommand {
        #if DEBUG
        inspector = v
        #endif
        return v
    }
}
#endif
