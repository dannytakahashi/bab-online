#if os(macOS)
import SwiftUI

/// The Mac's menus (plan §3.4). Each item is enabled from the same predicates as the screen's
/// own button (`CommandsEnablement`, from what the main window's screens publish through
/// `.focusedSceneValue`: App/MacCommands.swift); a disabled item is greyed, never hidden.
///
/// - App: Settings… (Cmd-,) is the system's item for the app's `Settings` scene.
/// - File (in place of New Window): New Game (Cmd-N), New Get Your Bid Game, New Tournament
///   (Opt-Cmd-N): the main room's spade menu. Close Window (Cmd-W) is the system's (the leave
///   flow at a seat, SeatedLeave).
/// - Game: Join (Rejoin) / Spectate / View Players for the main room's selected row, Ready (Cmd-R), Add Bot (Cmd-B), Ask a Bot for Advice (Cmd-/),
///   Review Won Tricks (Cmd-T: the trick review's popover on my latest won trick, Left / Right
///   step, Esc closes; GameSKScene+TrickReview+macOS.swift), Tutorial (the switch,
///   with its question), Take Back Control (the pill's button while a bot plays my seat: /active),
///   Exit Game… (Cmd-Delete; the screen's own words: Leave Lobby in the game
///   lobby, Leave Tournament… / Stop Watching… in the tournament lobby, Return to Main Room on its
///   results; under a table's results it reads and runs their Return to Lobby / Return to
///   Tournament; off while a text field has the keys, where Cmd-Delete deletes to the line's start),
///   End Tournament… (the host's).
/// - Voice: Mute / Unmute Microphone (Shift-Cmd-M; bare M at the table), Voice Panel… (no
///   shortcut: Cmd-` cycles the windows; hold bare `` ` `` at the table).
/// - View: Show Stats (Shift-Cmd-S); while the Stats window is key, Leaderboard (Cmd-1), Records
///   (Cmd-2) and Games Counted (its toolbar's choices: StatsCommands+macOS.swift); Show Game History (Cmd-Y), Show Chat / Hide Chat (Opt-Cmd-I: the
///   toolbar toggle's words; the table's one chat and log stream too), Actual Table Size /
///   Larger / Smaller (Cmd-0 / Cmd-+ / Cmd-−: TableZoomCeiling); Enter Full Screen is the system's.
/// - Help: BAB Online Help (the support page's FAQ), Rules, Start Tutorial.
struct BABCommands: Commands {
    /// The Stats window's id (MacAuxWindows' Window("Stats", id:): the leaderboard and records).
    static let statsWindowID = MacWindowID.stats
    /// The support page (its Frequently Asked Questions) and the rules.
    static let helpURL = URL(string: "https://babonline.io/support")!
    static let rulesURL = URL(string: "https://github.com/dannytakahashi/bab-online/blob/main/docs/RULES.md")!

    /// The sign-in, app-wide (Show Stats and Show Game History from any key window).
    @ObservedObject var auth: AuthState
    @FocusedValue(\.babApp) private var app
    @FocusedValue(\.babLobby) private var lobby
    @FocusedValue(\.babTable) private var table
    @FocusedValue(\.babInspector) private var inspector
    @FocusedValue(\.babRoomList) private var roomList
    @FocusedValue(\.babStats) private var stats
    @ObservedObject private var socket = SocketService.shared
    @ObservedObject private var voice = VoiceChatManager.shared
    @ObservedObject private var keyFocus = MacKeyFocus.shared
    @ObservedObject private var tableSize = TableZoomCeilingStore.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    private var enabled: CommandsEnablement {
        CommandsEnablement.of(.init(app: app, canSendMainRoomActions: socket.canSendMainRoomActions, lobby: lobby,
                                    table: table, inspector: inspector, voiceActive: voice.isActive,
                                    muted: voice.isSelfMuted, editingText: keyFocus.isEditingText,
                                    zoomCeiling: tableSize.ceiling, authenticated: auth.isAuthenticated,
                                    roomList: roomList))
    }

    var body: some Commands {
        let e = enabled
        CommandGroup(replacing: .newItem) {
            Button("New Game") { app?.startNewGame(.classic) }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!e.newGame)
            Button("New \(GybRules.name) Game") { app?.startNewGame(.gyb) }
                .disabled(!e.newGame)
            Button("New Tournament") { app?.startNewGame(.tournament) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(!e.newTournament)
        }

        CommandMenu("Game") {
            // the main room's selected row (App/RoomListCommands.swift; Return or a double click
            // on the row does its Join / Spectate too)
            Button(e.joinTitle) { roomList?.selected?.action.map { roomList?.perform($0) } }
                .disabled(!e.joinGame)
            Button("Spectate") { LobbySelection.spectate(roomList?.selected, canSend: true).map { roomList?.perform($0) } }
                .disabled(!e.spectateGame)
            Button(LobbyPlayersPopover.menuTitle) { roomList?.viewPlayers() }
                .disabled(!e.viewPlayers)
            Divider()
            Button(e.readyTitle) { lobby?.ready() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!e.ready)
            Button("Add Bot") { lobby?.addBot() }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(!e.addBot)
            Divider()
            Button("Ask a Bot for Advice") { table?.ask() }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(!e.askBot)
            Button(CommandsEnablement.reviewTricksTitle) { table?.reviewTricks() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(!e.reviewTricks)
            Toggle(e.tutorialTitle, isOn: Binding(get: { e.tutorialOn }, set: { _ in table?.toggleTutorial() }))
                .disabled(!e.tutorial)
            // the pill's "Take back control" under my seat while a bot plays it (/active)
            Button(TakeBackRules.menuTitle) { table?.takeBack() }
                .disabled(!e.takeBack)
            Divider()
            Button(e.leaveTitle) { leave(e.leaveFrom) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!e.leave)
            Button(CommandsEnablement.endTournamentTitle) { lobby?.end?.perform() }
                .disabled(!e.endTournament)
        }

        CommandMenu("Voice") {
            Button(e.muteTitle) { voice.toggleSelfMute() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(!e.mute)
            Button("Voice Panel\u{2026}") { (table?.voicePanel ?? lobby?.voicePanel)?() }
                .disabled(!e.voicePanel)
        }

        CommandGroup(before: .toolbar) {
            Button("Show Stats") { openWindow(id: Self.statsWindowID) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!e.showStats)
            StatsMenuItems(stats: stats)
            Divider()
            Button("Show Game History") { openWindow(id: MacWindowID.gameHistory) }
                .keyboardShortcut("y", modifiers: .command)
                .disabled(!e.showGameHistory)
            Button(e.inspectorTitle) { inspector?.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!e.inspector)
            Divider()
            Button("Actual Table Size") { tableSize.actualSize() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(!e.actualSize)
            Button("Larger Table") { tableSize.larger() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(!e.larger)
            Button("Smaller Table") { tableSize.smaller(shown: app?.screen == .game ? table?.zoom : nil) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(!e.smaller)
            Divider()
        }

        CommandGroup(replacing: .help) {
            Button("BAB Online Help") { openURL(Self.helpURL) }
            Button("Rules") { openURL(Self.rulesURL) }
            Divider()
            Button("Start Tutorial") { table?.toggleTutorial() }
                .disabled(!e.startTutorial)
        }
    }
}

extension BABCommands {
    /// Exit Game… / Leave Lobby / Leave Tournament… / Stop Watching… / Return to Main Room: the
    /// screen's own way out.
    @MainActor
    private func leave(_ from: CommandsEnablement.LeaveSource) {
        switch from {
        case .table: table?.leave()
        case .lobby: lobby?.leave?.perform()
        case .none: break
        }
    }
}

/// The main window's root (BABOnlineApp, macOS): its screen and session for the menus, New
/// Game's choices, and the window's title (the room, the lobby or the table's name) and
/// subtitle (the table's hand and trump).
struct MacAppCommands: ViewModifier {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var authState: AuthState
    @EnvironmentObject private var lobbyState: LobbyState
    @EnvironmentObject private var tournamentState: TournamentState
    @EnvironmentObject private var gameState: GameState
    @ObservedObject private var socket = SocketService.shared

    func body(content: Content) -> some View {
        let tournament = tournamentState
        content
            .macCommands(app: AppCommandState(screen: appState.screen, signedIn: authState.isAuthenticated,
                                              startNewGame: { choice in
                                                  NewGameCommand.start(choice, tournament: tournament, canSend: SocketService.shared.canSendMainRoomActions)
                                              }))
            .navigationTitle(MacWindowSubtitle.title(screen: appState.screen, lobbyName: lobbyState.lobbyName,
                                                     tournamentName: tournamentState.name,
                                                     inTournament: gameState.tournamentId != nil))
            .navigationSubtitle(MacWindowSubtitle.text(screen: appState.screen, hand: gameState.currentHand, trump: gameState.trump,
                                                       gameOver: GameEndPlacement.resultsUp(phase: gameState.phase, hasResults: gameState.gameEndData != nil)))
            .toolbar(removing: MacWindowSubtitle.showsTitle(screen: appState.screen) ? nil : .title)
    }
}

extension View {
    /// The main window's menus, title and subtitle (MacAppCommands).
    func macAppCommands() -> some View { modifier(MacAppCommands()) }
}
#endif
