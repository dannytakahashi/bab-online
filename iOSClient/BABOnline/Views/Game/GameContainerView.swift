import SwiftUI
import SpriteKit

/// The game screen. Where the system shows the vertical bar (the iPhone Duo's
/// side column with the status bar: closed, open in landscape, book pose),
/// Leave and the game log toggle are standard toolbar items that the system
/// lays out in that column (iOS 27.1 SDK); everywhere else they are the table's
/// own corner buttons and no navigation bar is shown.
struct GameContainerView: View {
    var body: some View {
        VerticalBarHost { bar in
            GameScreen(bar: bar)
        }
    }
}

/// The Exit icon, mirrored so its arrow points left (out of the game).
enum ExitIcon {
    static let symbolName = "rectangle.portrait.and.arrow.right"

    #if os(iOS)
    /// For the vertical bar's Exit (iOS 27.1). The bar draws a toolbar item's
    /// symbol itself, ignoring SwiftUI transforms and a symbol image's mirrored
    /// orientation, so the mirrored symbol is drawn into a template bitmap at the
    /// bar's own symbol size, measured against its unmirrored Exit on the iPhone Duo
    /// (iOS 27.2): body text style, large scale, medium weight (bold with Bold
    /// Text), growing with Dynamic Type up to xxLarge.
    static func barImage(dynamicTypeSize: DynamicTypeSize = .large, legibilityWeight: LegibilityWeight? = nil) -> UIImage {
        let bold = legibilityWeight == .bold
        let traits = UITraitCollection { t in
            t.preferredContentSizeCategory = UIContentSizeCategory(min(dynamicTypeSize, .xxLarge))
            t.legibilityWeight = bold ? .bold : .regular
        }
        let configuration = UIImage.SymbolConfiguration(textStyle: .body, scale: .large)
            .applying(UIImage.SymbolConfiguration(weight: bold ? .bold : .medium))
            .withTraitCollection(traits)
        guard let symbol = UIImage(systemName: symbolName, withConfiguration: configuration) else { return UIImage() }
        let mirrored = UIGraphicsImageRenderer(size: symbol.size).image { context in
            context.cgContext.translateBy(x: symbol.size.width, y: 0)
            context.cgContext.scaleBy(x: -1, y: 1)
            symbol.draw(at: .zero)
        }
        return mirrored.withRenderingMode(.alwaysTemplate)
    }
    #endif
}

/// Hosts the SpriteKit game scene with SwiftUI overlay panels.
///
/// Item 25: the table pane measures its chrome (safe-area insets, ScoreBar
/// height, the Leave / Log buttons, the bottom pill) into `TableChrome`, the
/// scene lays itself out from it (TableLayout), and the bid panel and the
/// HSI / voice accessory are placed from the same layout.
///
/// All of the screen's state lives here, inside the navigation container: the
/// container hosts its root in its own controller, and state owned outside it
/// stopped reaching the table's measurements after the root's first (zero-size)
/// layout pass.
private struct GameScreen: View {
    /// Leave / Log are in a column at the side: the system's vertical bar (toolbar items) or, on a
    /// wide iPad, the app's own (`drawsColumn`).
    let bar: VerticalBarContext
    private var usesVerticalBar: Bool { bar.usesVerticalBar }

    @EnvironmentObject var gameState: GameState
    @EnvironmentObject var appState: AppState
    /// Read only in onDisappear, so not observed (LobbyStateLink).
    @Environment(\.lobbyStateLink) private var lobbyLink
    /// Read only in onDisappear (back in the tournament room), so not observed.
    @Environment(\.tournamentStateLink) private var tournamentLink
    @EnvironmentObject var actions: ActionCoordinator

    @State private var scene: GameSKScene = {
        let s = GameSKScene()
        s.scaleMode = .resizeFill
        return s
    }()

    @State private var showGameLog = false
    /// The game log's chat field has the keyboard (iOS): a tap on the table pane only puts it
    /// away (`FeltKeyboardDismiss`).
    @State private var chatFocused = false
    /// The tip card's frame in a short column's scroll view (AssistLayout.scrollSpace), and its
    /// pinned title row's height: the row stays at the column's top while the tip is scrolled up.
    @State private var assistTipFrame: CGRect?
    @State private var pinnedTipHeight: CGFloat = 0
    @State private var showVoicePanel = false
    /// The Leave confirmation (a UIKit alert: LeaveAlertPresenter says why).
    @State private var leaveAlert = LeaveAlertPresenter()
    /// When the Leave alert opens and reopens (LeaveAlertFlow).
    @State private var leaveFlow = LeaveAlertFlow()
    /// A window close or quit waiting on the Leave alert's answer (SeatedLeave, macOS).
    @State private var windowLeaveAnswer: (@MainActor (Bool) -> Void)?
    @ObservedObject private var voiceManager = VoiceChatManager.shared

    /// Everything but the size TableLayout needs, measured below. Each input
    /// is its own @State and `chrome` is derived from them: several onChange
    /// handlers fire in one update pass, and read-modify-writes of one shared
    /// struct lost fields (a rejoin laid the table out with no corner buttons).
    @State private var paneSafeArea = TableInsets.zero
    @State private var paneOcclusions: [CGRect] = []
    @State private var paneFoldRect: CGRect? = nil
    @State private var scoreBarHeight: CGFloat = 0
    @State private var cornerSize: CGSize = .zero
    /// The tutorial's corner button, as last measured (TutorialCornerButton).
    @State private var tutorialButtonSize: CGSize = .zero
    @State private var pillHeight: CGFloat = 0

    // Item 27-4: the fold and the docked log
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverOn
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var vSizeClass
    // the vertical bar's Exit image follows the bar's symbol size and weight (ExitIcon)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    /// Bumped by every hinge change so the fold is read again at the same size.
    @State private var hingeTick = 0
    @State private var dock = Dock.none
    /// Inner landscape: the Log button hides / shows the docked panel.
    @State private var logCollapsed = false
    #if os(macOS)
    /// The Mac inspector (the game log, MacInspectorState): the player's choices, remembered
    /// across games, and the window's content below the toolbar, as last measured.
    @AppStorage("macInspectorClosed") private var inspectorClosed = false
    @AppStorage("macInspectorOpenedWithoutRoom") private var inspectorOpenedWithoutRoom = false
    @State private var windowContent: CGSize = .zero
    /// The player's table size (View > Larger / Smaller / Actual Table Size, TableZoomCeiling).
    @ObservedObject private var tableSize = TableZoomCeilingStore.shared
    /// The player whose profile popover is up at the table (Mac PR4b; `SeatTaps`), by name: the
    /// spot it points at is worked out at each render (`seatSpot`).
    @State private var seatProfile: ProfileTarget?
    #endif

    /// Where the game log goes: the drawer (`none`), a side panel in the open
    /// Duo's landscape (`side`, on the right), or the right page in book pose (`book`, from the hinge).
    enum Dock: Equatable {
        case none, side
        case book(hinge: CGRect)
    }

    private var isPureSpectator: Bool {
        gameState.isSpectator && !gameState.isLazy
    }

    /// A pure spectator watching a seat's hand over the shoulder (State/Table/Shoulder.swift).
    private var isWatching: Bool { gameState.watchedSeat != nil }
    /// The bidding phase: a watcher's eye and mic have their bidding spot (TableLayout.watcherCluster).
    private var watchBidding: Bool { gameState.table.phase.isBidding }

    /// The voice button in my seat's row: a seat's only (the plain spectator's is the pill's,
    /// 1.2.2 (12); a watcher's own is above the eye, `watcherVoice`: owner 2026-11-21, the watched
    /// seat's row shows only that player).
    private var seatRowVoice: Bool { micSpot == .seatRow }

    /// My own voice button is up at a seat (my seat's row, or the vertical bar).
    private var seatVoiceOn: Bool {
        #if DEBUG
        return (voiceManager.isActive || UIFixture.showsVoiceButton) && !isPureSpectator
        #else
        return voiceManager.isActive && !isPureSpectator
        #endif
    }

    /// Where my own mic is (MicSpot): the vertical bar while it shows the table's controls (the
    /// Duo closed, open in landscape, book pose; owner 2026-11-22) and the text is below the
    /// accessibility sizes (the bar's Large Content Viewer turns a hold into a tap there), else my
    /// seat's row, the spectator pill or a watcher's spot above the eye, as before.
    private var micSpot: MicSpot {
        MicSpot.of(barControls: showsBarControls, seatVoice: seatVoiceOn, pureSpectator: isPureSpectator,
                   spectatorVoice: showsSpectatorVoice, watching: isWatching,
                   accessibilityText: dynamicTypeSize.isAccessibilitySize)
    }

    private var micInBar: Bool { micSpot == .bar }

    /// My seat's row reserves the voice button's slot unless this pose puts my mic in the vertical
    /// bar (MicSpot.barHoldsMic; owner 2026-12-02). Read from the pose, not `micSpot`, which is
    /// `.none` until voice runs: the row keeps one shape all game, voice or not.
    private var seatRowReservesVoice: Bool {
        !MicSpot.barHoldsMic(barControls: showsBarControls, accessibilityText: dynamicTypeSize.isAccessibilitySize)
    }

    /// The watched player is talking (voice): by the seat owner's username (as the scene's
    /// speaking glows), the seat socket id as a fallback.
    private var watchedSpeaking: Bool {
        guard let w = gameState.watchedSeat else { return false }
        let seat = gameState.players.seats[w]
        let owner = seat?.ownerUsername ?? seat?.username
        let sid = gameState.players.socketBySeat[w]
        return voiceManager.speakingPeers.contains { id in
            (owner != nil && voiceManager.peerInfos[id]?.username == owner) || (sid != nil && id == sid)
        }
    }

    /// The bid overlay: my bid turn, and kept (disabled) while my bid is in flight.
    private var showsBidOverlay: Bool {
        guard !gameState.isReadOnly else { return false }
        switch gameState.myTurn {
        case .choosing(.bid), .submitted(.bid, _): return true
        default: return false
        }
    }

    /// The over-the-shoulder view (owner 2026-11-21): the watched seat's bid turn mirrored
    /// read-only where my bid panel goes (BidOverlayView `readOnly`), until its bid lands or the
    /// turn moves; never while paused.
    private var showsWatchedBidSheet: Bool {
        guard let w = gameState.watchedSeat, !gameState.watchPaused, gameState.isBidding, gameState.currentTurn == w else { return false }
        return gameState.bidBook?.bid(at: w) == nil
    }

    /// A bid sheet is up (mine, or the watched seat's mirror): my seat's row and the spectator
    /// badge hide under it, the /help column keeps above it.
    private var bidSheetUp: Bool { showsBidOverlay || showsWatchedBidSheet }

    private var showsTable: Bool { gameState.table.phase.showsTable }
    private var inGame: Bool { gameState.phase == .draw || showsTable }
    /// The game's results are up (GameEndView).
    private var resultsUp: Bool { GameEndPlacement.resultsUp(phase: gameState.phase, hasResults: gameState.gameEndData != nil) }
    /// The table's chrome (toolbar controls, the Mac's inspector) is up: `inGame`, and on the Mac
    /// also under the results, which cover the table pane only (GameEndPlacement).
    private var tableChromeUp: Bool { GameEndPlacement.keepsTableChrome(inGame: inGame, resultsUp: resultsUp) }
    /// The table is under the draw, game-end or unreadable overlay, or the log drawer covers the
    /// tip's spot: the voice panel tip waits (VoicePanelTip.cover).
    private var tipCovered: Bool {
        gameState.phase == .draw || (gameState.phase == .ended && gameState.gameEndData != nil)
            || gameState.table.snapshotTrouble != .none || showGameLog
    }
    private var showsPill: Bool { gameState.isSpectator || gameState.isLazy }
    /// The spectator pill's own Exit: only off the table (no corner / bar Leave) and with no game-end modal.
    private var pillShowsExit: Bool { !inGame && gameState.gameEndData == nil }

    /// Leave / Log as toolbar items in the vertical bar instead of the corner buttons.
    private var showsBarControls: Bool { controlsInBar && tableChromeUp }
    /// They are toolbar items (the Duo's bar, the Mac's toolbar), not the app's own column.
    private var showsToolbarControls: Bool {
        #if os(iOS)
        return showsBarControls && !bar.drawsColumn
        #else
        return showsBarControls
        #endif
    }

    /// The table's controls (Exit, Log, /help, the tutorial switch, my mic) are toolbar items
    /// instead of the felt's corner buttons: the Duo's vertical bar, or the Mac window's toolbar
    /// (plan §3.3), where the corner buttons are never drawn.
    private var controlsInBar: Bool { usesVerticalBar || Self.macToolbar }

    /// The score in the Mac window toolbar's principal slot (MacScoreBar): at the table only.
    private var scoreInToolbar: Bool {
        #if os(macOS)
        return MacScoreBar.inToolbar && showsTable
        #else
        return false
        #endif
    }

    /// The Mac window's toolbar holds the table's controls (always on macOS).
    static var macToolbar: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    var body: some View {
        gameContent
            // turning the tutorial on where it makes the game bot-assisted for me asks first; Turn
            // on re-checks that the switch is still mine to use (an AFK takeover, the game's end)
            .alert(TutorialRules.confirmTitle, isPresented: $confirmsTutorialOn) {
                Button(TutorialRules.confirmCancel, role: .cancel) {}
                Button(TutorialRules.confirmButton) {
                    if gameState.showsAssistBarItem && !gameState.tutorialOn { tutorialOn() }
                }
            } message: {
                Text(TutorialRules.confirmMessage)
            }
            // the table keeps the window's own top inset (VerticalBarHost)
            .verticalBarChrome(bar, showsBarControls: showsBarControls)
            .toolbar {
                if showsToolbarControls {
                    ToolbarItem(placement: .barLeading) { leaveBarButton.macHelp(leaveHelp) }
                    #if os(macOS)
                    // macOS puts `.primaryAction` items (barTrailing) on the toolbar's LEADING side,
                    // beside Exit, until something takes the middle: at the table the score's
                    // principal item does, so during the draw (and the results) the chat, /help and
                    // the tutorial sat at the top left and jumped to the top right at the deal (owner
                    // 2026-12-05). A flexible spacer holds them at the trailing edge whenever the
                    // score is not there; with the score there the toolbar is as before.
                    // MacGameToolbarUITests
                    if !scoreInToolbar { ToolbarSpacer(.flexible, placement: .barTrailing) }
                    #endif
                    // the bar's first trailing item: it folds its items into the overflow menu
                    // from the last one up, and the mic asks for the high visibility priority too
                    if micInBar && !Self.barMicLast { micBarItem }
                    #if DEBUG
                    // -uiBarFiller <n>: extra items that push the bar into its overflow menu
                    ForEach(0..<UIFixture.barFiller, id: \.self) { i in
                        ToolbarItem(placement: .barTrailing) {
                            Button {} label: { Label("Filler \(i + 1)", systemImage: "\(i + 1).circle") }
                                .accessibilityIdentifier("bar.filler.\(i + 1)")
                        }
                    }
                    #endif
                    if showsLogButton {
                        ToolbarItem(placement: .barTrailing) { logBarButton.macHelp(logHelp) }
                    }
                    if askInBar {
                        ToolbarItem(placement: .barTrailing) { askBarButton.macHelp(askHelpText) }
                    }
                    if tutorialInBar {
                        ToolbarItem(placement: .barTrailing) { tutorialBarToggle.macHelp(tutorialHelp) }
                    }
                    if micInBar && Self.barMicLast { micBarItem }
                }
                #if os(macOS)
                // the score in the window toolbar's principal slot (Mac PR4, MacScoreBar), over the
                // table pane's centre (MacScorePlacement); its own glass, not the toolbar's, which
                // would wrap the room after it too. One item: the room as a second principal item
                // froze the score item's width at its first (macOS UI tests, 2026-12-04)
                if scoreInToolbar {
                    ToolbarItem(placement: .principal) { ScoreToolbarItem(placement: scorePlacement) }
                        .sharedBackgroundVisibility(.hidden)
                }
                #endif
            }
            #if os(iOS)
            // a wide iPad: the same controls in the app's own column, in the bar's order
            .sideColumn(bar, shows: showsBarControls, showsRest: showsLogButton || askInBar || tutorialInBar || micInBar) {
                leaveBarButton
            } rest: {
                if micInBar { micColumnButton }
                if showsLogButton { logColumnButton }
                if askInBar { askBarButton.foregroundStyle(Theme.gold) }
                if tutorialInBar { tutorialColumnButton }
            }
            #endif
            // the Mac's menus (BABCommands: Game, Voice, View) and the table's bare keys
            // (TableKeyboard: M, hold `, the bid panel's keys, Esc); nothing on iOS
            .macCommands(table: tableCommands, inspector: InspectorCommand(isOpen: logIsOpen, enabled: tableChromeUp && gameState.phase != .draw,
                                                                           toggle: toggleLog))
            .tableKeys(scene: scene, voiceOn: voiceManager.isActive, voiceOverlay: $showVoicePanel)
            #if DEBUG
            .task { await UIFixture.runSelfSpeaking() }
            .onChange(of: voiceProbeText, initial: true) { _, text in
                if UIFixture.isActive { TableDebugProbe.shared.tableVoice = text }
            }
            .onChange(of: tutorialInBar, initial: true) { _, inBar in
                if UIFixture.isActive { TableDebugProbe.shared.tutorialInBar = inBar }
            }
            .onChange(of: showsCornerTutorial, initial: true) { _, inCorner in
                if UIFixture.isActive { TableDebugProbe.shared.tutorialInCorner = inCorner }
            }
            .onChange(of: askInBar ? (gameState.showsAssistAsk ? 2 : 1) : 0, initial: true) { _, state in
                if UIFixture.isActive { TableDebugProbe.shared.assistAskInBar = state == 0 ? nil : state == 2 }
            }
            #endif
    }

    private var gameContent: some View {
        ZStack {
            GeometryReader { outer in
                let _ = hingeTick  // re-read the regions after a hinge change
                let mode = dockMode(outer)
                // The table pane is always the first child and the docked panel an
                // optional one after it (on the right, like the drawer, the iPad
                // and the web client), so the table pane (and its SpriteView)
                // keeps its identity in every pose
                HStack(spacing: 0) {
                    tablePane
                        // the draw covers the table pane only (owner play test 2026-11-21, the
                        // iPhone Duo: over the whole window it was centred on table + log with the
                        // docked log dimmed under it, and in book pose it crossed the hinge): the
                        // left page in book pose, the log readable on its own page; fully open no
                        // log is docked during the draw (dockMode), so the pane is the window.
                        // DrawMetrics fits its four cards to the pane's width
                        .overlay {
                            if gameState.phase == .draw {
                                DrawPhaseView()
                                    .transition(.opacity)
                            }
                            // the Mac's results, as the draw: over the table pane only, the
                            // toolbar, the mic and the inspector kept (GameEndPlacement); first
                            // for VoiceOver, before the felt under them and the inspector
                            if showsResults(in: .tablePane) {
                                GameEndView()
                                    .accessibilitySortPriority(1)
                                    .transition(.opacity)
                            }
                            // the docked log's chat has the keyboard: a tap anywhere on the table
                            // pane (the draw included) only puts it away, the panel stays open
                            if chatFocused && showsDocked(mode) {
                                FeltKeyboardDismiss { chatFocused = false }
                            }
                        }
                        .frame(width: tablePaneWidth(mode))
                    if showsDocked(mode) {
                        if case .book(let hinge) = mode {
                            Color.black.frame(width: hinge.width).ignoresSafeArea()  // the scene never spans the hinge
                        } else {
                            ColumnSeparator(edges: dockedLogBleed)
                        }
                        GameLogPanel(style: .docked, chatFocus: $chatFocused, headerHeight: logHeaderHeight)
                            // a named container (every row, the field and the buttons stay
                            // reachable): the UI tests tell the docked log's rows from the table's
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("gameLog.docked")
                            .frame(width: dockWidth(mode))
                            // only up and down: the side insets are the Duo's vertical bar (the
                            // status column and the Leave / Log items), which shows the felt
                            .background(Theme.surface.ignoresSafeArea(edges: dockedLogBleed))
                    }
                    #if os(macOS)
                    // the Mac's game log inspector (one stream, as the docked log), on the right (the pane
                    // shrinks with it; MacInspectorState collapses it where the pane would drop
                    // under 900 x 600)
                    if inspectorOpen {
                        Separator(vertical: true)
                            .ignoresSafeArea(edges: .vertical)
                        GameInspector(chatClosed: resultsUp ? GameEndKeys.chatClosedNote : nil)
                    }
                    #endif
                }
                #if os(macOS)
                .onChange(of: outer.size, initial: true) { _, size in
                    windowContent = size
                    var state = inspectorState
                    state.sized(size)
                    inspectorState = state
                }
                #endif
                .onChange(of: mode, initial: true) { _, m in
                    dock = m
                    if m != .none { showGameLog = false }
                }
                .onChange(of: paneFold(mode, outer), initial: true) { _, fold in
                    if paneFoldRect != fold { paneFoldRect = fold }
                    #if DEBUG
                    if let d = FoldReader.division(outer) { print("[Regions] division \(d) (proxy-local) -> dock \(mode) tabletop \(fold.map { "\($0)" } ?? "-")") }
                    #endif
                }
            }
            .modifier(HingeTick(tick: $hingeTick))
            // the felt behind everything: what the vertical bar shows beside the docked log
            .background(feltBackground)
            .overlay(alignment: .top) { statusStrip }

            // Game end modal (iOS: over the whole window; the Mac's is over the table pane above)
            if showsResults(in: .window) {
                GameEndView()
                    .transition(.opacity)
            }

            // A snapshot this build cannot show: over everything, never a silent frozen table
            if gameState.table.snapshotTrouble != .none {
                UnreadableTableView(trouble: gameState.table.snapshotTrouble, onLeave: leaveUnreadableTable)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: bidSheetUp)
        .animation(.easeInOut(duration: 0.3), value: gameState.phase)
        // the voice panel tip waits while an overlay covers the table (the spectator pill's
        // headphones are mounted under the draw and game-end scrims) or the log drawer its spot
        .onChange(of: tipCovered, initial: true) { _, covered in VoicePanelTip.shared.cover(.table, covered) }
        #if os(macOS)
        // the results cover the hand on the Mac: no card keeps the keyboard's focus under them, so
        // Return is the results' default button (TableKeyboard routes Return to a focused card)
        .onChange(of: resultsUp) { _, up in
            if up && scene.isSetUp { scene.handNode.clearKeyboardFocus() }
        }
        #endif
        // a refused bid or play: why, in the app's toast (non-blocking; SocketService.serverError
        // announces every new toast to VoiceOver)
        .onChange(of: gameState.notice) { _, notice in
            guard let notice else { return }
            SocketService.shared.serverError = ServerErrorNotice(message: notice.text, kind: notice.info ? .info : .error)
        }
        .onChange(of: gameState.leaveOutcome) { _, outcome in
            runLeave(leaveFlow.changed(outcome: outcome, check: gameState.players.leaveCheck))
        }
        .onChange(of: gameState.players.leaveCheck) { _, check in
            runLeave(leaveFlow.changed(outcome: gameState.leaveOutcome, check: check))
        }
        .onAppear {
            scene.configure(gameState: gameState, actions: actions)
            // 21.14: a seat talks in every game (lobby, queue, tournament, rejoin); idempotent
            if !gameState.isSpectator { VoiceChatManager.shared.ensureStarted() }
            SeatedLeave.shared.install(owner: scene) { askLeaveForWindow($0) }
        }
        .onDisappear {
            SeatedLeave.shared.remove(owner: scene)
            answerWindowLeave(false)
            VoiceChatManager.shared.clearCompany(from: .table)
            // a SwiftUI alert went with the view; this UIKit one is dropped, and Leave starts over
            leaveAlert.discard()
            leaveFlow = LeaveAlertFlow()
            VoicePanelTip.shared.cover(.table, false)
            if gameState.players.leaveCheck != .idle { gameState.apply(.local(.leaveClosed)) }
            scene.cleanupAll()
            // play again (1.2.2 (12)): off to the lobby this game's end returned me to, voice
            // carries on (the server kept those calls); any other way off the table ends it
            // back in the tournament lobby (iOS 1.2.6): that room's voice, its room change done
            // at tournamentJoined (TournamentVoice), so nothing is torn down here
            if !TournamentVoice.tableGone(screen: appState.screen, tournament: tournamentLink.state, voice: .shared) {
                LobbyReturn.tableGone(lobbyState: lobbyLink.state, appState: appState, voice: .shared)
            }
        }
        // no voice alone (owner 2026-11-19): who is here, for the voice gate (a child of its own,
        // so the lobby kept behind the results is observed without rebuilding the table)
        .background {
            if let lobby = lobbyLink.state {
                TableVoiceCompany(lobby: lobby)
            } else {
                TableVoiceCompany(lobby: nil)
            }
        }
        #if os(macOS)
        // the Mac: a popover from the toolbar's mic, not a sheet (VoicePanelPopover+macOS.swift)
        .voicePanelPopoverHost(isPresented: $showVoicePanel, watching: Set(gameState.watching.spectators.map(\.username)),
                               forceListenOnly: fixtureSpectatorVoice == "denied")
        #else
        .sheet(isPresented: $showVoicePanel) {
            VoicePanelSheet(watching: Set(gameState.watching.spectators.map(\.username)),
                            forceListenOnly: fixtureSpectatorVoice == "denied")
                // medium first, large a drag away: on the open Duo in landscape half height hid the
                // watchers (owner 2026-12-02); macOS sheets ignore both
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        #endif
        // a tapped seat avatar opens that player's profile (GameSKScene+SeatTap; iOS 1.2.2): a
        // sheet on iOS, on the Mac a popover at the seat (or the watching pill), which a click on
        // another seat replaces (`layoutOverlays`, `pills`)
        #if os(macOS)
        .playerProfileHost()
        .onReceive(SeatTaps.subject) { name in
            guard !name.isEmpty else { return }
            seatProfile = ProfileTarget(username: name)
        }
        #if DEBUG
        // `-uiSeatProfile <name>` (fixtures): that seat's profile popover 1.5 s after the table
        // shows, as a click on its avatar opens it (the macOS UI tests' seat popover, whose felt
        // clicks MacUIGuard still skips)
        .task {
            guard UIFixture.isActive, let name = UserDefaults.standard.string(forKey: "uiSeatProfile"), !name.isEmpty else { return }
            try? await Task.sleep(for: .seconds(1.5))
            SeatTaps.subject.send(name)
        }
        #endif
        #else
        .playerProfileHost(seatTaps: true)
        #endif
        #if os(macOS)
        // the seat menu's Report and Block / Unblock (SeatSafetyHost); the inspector's chat shows
        // the feedback while it is open, this host otherwise
        .seatSafetyHost(showsFeedback: !inspectorOpen)
        #endif
    }

    /// The felt behind the iPad's status bar, one piece from the window's leading edge to the column
    /// (whose color it ends in), over the score bar and the docked log: the scene's own felt stops
    /// at the table's edge, a step in the green. With the log closed that felt crosses it all.
    @ViewBuilder private var statusStrip: some View {
        if drawsColumn && showsTable && showsDocked(dock) {
            LinearGradient(stops: [.init(color: Theme.Palette.Felt.deep.color, location: 0),
                                   .init(color: Theme.Palette.Felt.deep.color, location: 0.5),
                                   .init(color: Theme.Palette.Felt.edge.color, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: paneSafeArea.top)
                .offset(y: -paneSafeArea.top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The felt behind the table (and, on the Mac, run on under the window's Liquid Glass
    /// toolbar: plan §3.3).
    @ViewBuilder private var feltBackground: some View {
        #if os(macOS)
        Theme.Palette.Felt.edge.color.ignoresSafeArea()
            .backgroundExtensionEffect()
        #else
        Theme.Palette.Felt.edge.color.ignoresSafeArea()
        #endif
    }

    #if os(macOS)
    // MARK: - The Mac inspector (the game log)

    /// The window's content below the toolbar (the toolbar's width), the inspector included.
    private var macWindowContent: CGSize { windowContent.width > 0 ? windowContent : MacWindow.standardSize }

    /// The toolbar score's width and place: over the table pane's centre (MacScorePlacement),
    /// moving with the inspector and the window's size in the same update as the pane.
    private var scorePlacement: MacScorePlacement {
        MacScorePlacement.of(content: macWindowContent, inspectorOpen: inspectorOpen)
    }

    /// The player's choices (remembered across games).
    private var inspectorState: MacInspectorState {
        get { MacInspectorState(closedByPlayer: inspectorClosed, openedWithoutRoom: inspectorOpenedWithoutRoom) }
        nonmutating set {
            if inspectorClosed != newValue.closedByPlayer { inspectorClosed = newValue.closedByPlayer }
            if inspectorOpenedWithoutRoom != newValue.openedWithoutRoom { inspectorOpenedWithoutRoom = newValue.openedWithoutRoom }
        }
    }

    /// The inspector shows: at the table (the draw and the results included), as the player and
    /// the room allow.
    private var inspectorOpen: Bool { tableChromeUp && inspectorState.isOpen(in: windowContent) }

    /// The toolbar's chat toggle and View > Show Chat / Hide Chat (Opt-Cmd-I). Opening puts the
    /// cursor in the chat field (MacChatFocus), so typed keys go to the chat, not the table.
    private func toggleInspector() {
        var state = inspectorState
        state.toggle(in: windowContent)
        inspectorState = state
        MacChatFocus.shared.toggled(open: state.isOpen(in: windowContent))
        // no chatRead here: the inspector's GameLogPanel (.docked) marks chat read when it appears
    }
    #endif

    // MARK: - Fold and dock (27-4)

    /// The docked log's header is as tall as the score bar beside it on the iPad. nil elsewhere,
    /// and until the bar is measured.
    private var logHeaderHeight: CGFloat? {
        drawsColumn && showsTable && scoreBarHeight > 0 ? scoreBarHeight : nil
    }
    /// The edges the docked log's surface and line run past the safe area to: on the iPad only the
    /// bottom, so the felt behind the status bar crosses the whole window over the score bar, the
    /// log and the column; on the Duo both.
    private var dockedLogBleed: Edge.Set { drawsColumn ? .bottom : .vertical }

    /// The app draws the column (a wide iPad): the log docks as on the open Duo.
    private var drawsColumn: Bool {
        #if os(iOS)
        return bar.drawsColumn
        #else
        return false
        #endif
    }

    private func dockMode(_ p: GeometryProxy) -> Dock {
        guard showsTable || gameState.phase == .draw else { return .none }
        // the draw for deal: the log is docked only in book pose, its own page beside the
        // draw's; fully open the draw takes the window and the log comes with the deal (owner
        // play test 2026-11-21: "in book pose probably fine to show the game log in draw for
        // deal, but not in fully open")
        let drawing = gameState.phase == .draw
        if let div = FoldReader.division(p), div.height > div.width, div.minX > 0, div.maxX < p.size.width {
            // the right page holds the log only when both pages are wide enough (a readable log,
            // a table that needs no fallback); otherwise the table spans both pages and
            // TableLayout keeps its cluster and seats off the hinge
            let tablePage = div.minX + p.safeAreaInsets.leading
            let logPage = p.size.width - div.maxX
            return logPage >= 240 && tablePage >= 375 ? .book(hinge: div) : .none
        }
        let i = p.safeAreaInsets
        let w = p.size.width + i.leading + i.trailing, h = p.size.height + i.top + i.bottom
        if !drawing, DeviceClass.current == .phone || drawsColumn, hSizeClass == .regular, vSizeClass == .regular,
           w > h, w - 320 >= 560 {
            return .side
        }
        return .none
    }

    private func showsDocked(_ mode: Dock) -> Bool {
        switch mode {
        case .none: return false
        case .side: return !logCollapsed
        case .book: return true
        }
    }

    /// The side panel is 320 wide; in book pose the log takes the rest of the right page.
    private func dockWidth(_ mode: Dock) -> CGFloat? {
        if case .book = mode { return nil }
        return 320
    }

    /// In book pose the table pane is the left page, up to the hinge; otherwise it is flexible.
    private func tablePaneWidth(_ mode: Dock) -> CGFloat? {
        if case .book(let hinge) = mode { return max(0, hinge.minX) }
        return nil
    }

    /// The fold TableLayout sees in the table pane: undocked, the division as it is
    /// (tabletop: table above, hand below; book: cluster on the wider page); beside the
    /// inner-landscape side panel, a horizontal (tabletop) division only, which spans
    /// the pane (only its y matters); in book dock none (the scene never spans the hinge).
    private func paneFold(_ mode: Dock, _ p: GeometryProxy) -> CGRect? {
        switch mode {
        case .none:
            return sceneFold(p)
        case .side:
            guard let f = sceneFold(p), f.width > f.height else { return nil }
            let i = p.safeAreaInsets
            let fullWidth = p.size.width + i.leading + i.trailing
            return CGRect(x: -fullWidth / 2, y: f.minY, width: fullWidth, height: f.height)
        case .book:
            return nil
        }
    }

    /// The division in the scene's coordinates of the full window.
    private func sceneFold(_ p: GeometryProxy) -> CGRect? {
        guard let div = FoldReader.division(p) else { return nil }
        let i = p.safeAreaInsets
        let full = CGSize(width: p.size.width + i.leading + i.trailing, height: p.size.height + i.top + i.bottom)
        return FoldReader.toScene(div, in: full, insets: i)
    }

    // MARK: - Panes

    /// The table and what floats over it. Only the table layer ignores the
    /// keyboard: the log drawer's chat field keeps keyboard avoidance.
    private var tablePane: some View {
        ZStack {
            // every pass hands the scene its chrome (applied on the next main-queue turn): the
            // onChange below misses changes that land in one burst (presence-mixed's table kept
            // the score bar's first, wrapped 109.5 pt and a 109 pt banner while SwiftUI drew a
            // 71 pt bar and a 123.5 pt banner, so the banner found no spot and covered the partner)
            let _ = scene.takeChrome(chrome)
            tableLayer
                .ignoresSafeArea(.keyboard)

            // the voice panel tip, once (VoicePanelTip): at the top as the other toasts, clear
            // of my seat's row (the mic), my hand and the bid panel
            VStack(spacing: 0) {
                VoicePanelTipToast()
                    .padding(.top, Theme.Space.s2)
                Spacer(minLength: 0)
            }

            // the drawer's chat has the keyboard: a tap on the table beside it only puts it away
            if chatFocused && showGameLog {
                FeltKeyboardDismiss { chatFocused = false }
            }

            // Game log panel
            if showGameLog {
                GameLogView(isShowing: $showGameLog, chatFocus: $chatFocused)
                    .transition(.motion(.move(edge: .trailing), reduceMotion: reduceMotion))
            }
        }
    }

    @State private var bannerHeight: CGFloat = 0

    /// Disconnect banner: below the partner's seat where the table has room
    /// (TableLayout.disconnectBanner), else below the corner buttons. Placed from the pane's
    /// layout for this pass (the pane's size and chrome, the banner's own height included: a
    /// banner taller than the zoom's reserve steps a zoomed table down), so it never waits for
    /// the scene to take the new chrome.
    @ViewBuilder
    private func disconnectBanner(_ L: TableLayout, safeTop: CGFloat) -> some View {
        if gameState.showsPresenceBanner {
            VStack {
                DisconnectBannerView()
                    .frame(maxWidth: TableLayout.disconnectBannerMaxWidth)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { bannerHeight = $0 }
                    .padding(.top, bannerTop(L, safeTop: safeTop))
                Spacer()
            }
        }
    }

    /// The banner's top inset in the safe area: the layout's spot off the avatars, else under the corner buttons.
    private func bannerTop(_ L: TableLayout, safeTop: CGFloat) -> CGFloat {
        guard showsTable else { return 0 }
        // the banner's measured points in scene units (a zoomed table's are larger than points)
        if let r = L.disconnectBanner(height: bannerHeight / L.zoom, spectating: !gameState.table.viewer.showsHand) {
            return max(0, L.window(r).minY - safeTop)
        }
        return chrome.topBar + 8 + chrome.cornerButton.height + 8
    }

    /// One GeometryReader measures the pane: its size plus the safe-area
    /// insets is the scene size (the SpriteView ignores the safe area).
    ///
    /// Nothing is measured before the pane has a size: a navigation container's
    /// root is first laid out at zero size, where the ScoreBar wraps to 120-170 pt
    /// and the insets are 0, and those reports could land after the real ones.
    private var tableLayer: some View {
        GeometryReader { proxy in
            let ins = proxy.safeAreaInsets
            let full = CGSize(width: proxy.size.width + ins.leading + ins.trailing, height: proxy.size.height + ins.top + ins.bottom)
            let layout = TableLayout(size: full, chrome: chrome)
            // NavigationStack lays its root out once at 0 x 0 first: measure nothing until the
            // pane has a size. The pane must never pass through 0 x 0 later (it would rebuild the
            // SpriteView and re-run didMove); no dock or fold width reaches 0 today.
            if proxy.size.width > 0 && proxy.size.height > 0 {
            ZStack {
                // The scene and the layout-placed overlays share the full pane's
                // coordinates (an overlay of the safe-area-ignoring SpriteView, so
                // the full-size layer never resizes this ZStack)
                SpriteView(scene: scene)
                    .overlay(alignment: .topLeading) { layoutOverlays(layout, full: full) }
                    .ignoresSafeArea()

                // Score bar pinned to the top of the safe area (on the Mac a toolbar item instead:
                // MacScoreBar, ScoreToolbarItem)
                VStack(spacing: 0) {
                    if showsTable && !MacScoreBar.inToolbar {
                        ScoreBarView()
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { scoreBarHeight = $0 }
                    }
                    Spacer()
                }

                if inGame && !controlsInBar { cornerButtons(layout) }

                pills

                disconnectBanner(layout, safeTop: ins.top)
            }
            .onChange(of: TableInsets(top: ins.top, left: ins.leading, bottom: ins.bottom, right: ins.trailing), initial: true) { _, new in
                paneSafeArea = new
            }
            .onChange(of: FoldReader.occlusions(proxy), initial: true) { _, rects in
                // system UI over the app (25-4 step 6): joins the corner obstacles in TableLayout
                paneOcclusions = rects.map { FoldReader.toScene($0, in: full, insets: ins) }
                #if DEBUG
                print("[Regions] occlusions \(rects) (proxy-local) pane \(full) insets \(ins)")
                #endif
            }
            }
        }
        .onChange(of: chrome, initial: true) { _, new in
            scene.chrome = new
            #if DEBUG
            if UIFixture.isActive { TableDebugProbe.shared.chrome = new }
            #endif
        }
    }

    /// The bid panel and my seat's row (HSI / voice), placed from the layout in the full pane's coordinates.
    private func layoutOverlays(_ layout: TableLayout, full: CGSize) -> some View {
                ZStack(alignment: .topLeading) {
                    Color.clear.allowsHitTesting(false)
                    if bidSheetUp {
                        // bottom at layout.bidBand.minY, centered on the band (replaces padding 200);
                        // a watcher's is the watched seat's, read-only, in the same spot
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            BidOverlayView(zoom: layout.zoom, onClockFrame: { bidClockFrame = $0 }, onAskFrame: { bidAskFrame = $0 },
                                           askInBar: showsBarControls, readOnly: showsWatchedBidSheet)
                                .frame(maxWidth: layout.window(layout.bidBand).width)
                            Color.clear.frame(height: max(0, layout.bidPanelBottomInset))
                        }
                        .frame(width: full.width, height: full.height)
                        .offset(x: layout.window(layout.bidBand).midX - full.width / 2)
                        .transition(.motion(.move(edge: .bottom).combined(with: .opacity), reduceMotion: reduceMotion))
                    }
                    if showsTable {
                        pipsAccessibility(layout)
                        SeatWatchAccessibility(state: gameState.state, layout: layout)  // the seat eyes
                        #if os(macOS)
                        // the won tricks I may look at, each opening the trick review
                        TrickReviewAccessibility(state: gameState.state, layout: layout) { key in
                            scene.openTrickReview(key)
                        }
                        #endif
                    }
                    // my seat's row (my pips are the scene's; HSI and voice here); on my bid turn
                    // the panel covers its spot and shows HSI itself (BidOverlayView)
                    if showsTable && !bidSheetUp {
                        seatRow(layout)
                    }
                    // the over-the-shoulder view: the hand area while the table is paused
                    if showsTable && gameState.watchPaused, let name = gameState.watchedName {
                        pausedNote(layout, player: name, full: full)
                    }
                    // hidden under my bid panel's turn, as my seat's row (the panel may span its spot)
                    // the over-the-shoulder view: the watcher's own mic, above the eye (never in
                    // the watched seat's row), shown with the read-only bid sheet too
                    if showsTable && micSpot == .eye {
                        watcherVoice(layout)
                    }
                    // (a watcher's eye and mic are one cluster clear of the read-only sheet: both stay)
                    if showsTable && (isWatching || !bidSheetUp) && gameState.watching.count > 0 {
                        spectatorBadge(layout)
                    }
                    // /help: the lightbulb at my hand's right end on my play turn (on my bid turn
                    // it is on the bid panel's corner: BidOverlayView), and my answer's card
                    if showsTable && !showsBidOverlay && gameState.showsAssistAsk && !showsBarControls {
                        assistAsk(layout)
                    }
                    // my answer's card, and the tutorial's tips and chip above it (one column)
                    if showsTable && showsAssistColumn {
                        assistColumn(layout, full: full)
                    }
                    #if os(iOS)
                    // the won tricks: a tap on the pile shows the latest one's cards, over the rest
                    if showsTable {
                        TrickReviewLayer(state: gameState.state, layout: layout, covered: showGameLog)
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    }
                    #endif
                }
                .frame(width: full.width, height: full.height, alignment: .topLeading)
                #if os(macOS)
                // a seat's profile (Mac PR4b): at its avatar, from this layout (never stored)
                .modifier(SeatProfileAnchor(item: seatPopoverItem(onFelt: true),
                                            spot: seatProfile.map { seatSpot(for: $0.username) } ?? .pane,
                                            layout: layout, full: full))
                #endif
                .coordinateSpace(name: BidClockPill.paneSpace)
                #if DEBUG
                // only under -uiShoulder: the probe solves the badge and the mic spot (no cost elsewhere)
                .onChange(of: UIFixture.shoulderMode == nil ? "-" : shoulderProbe(layout), initial: true) { _, text in
                    if UIFixture.isActive { TableDebugProbe.shared.tableShoulder = text }
                }
                // what "Take back control" keeps clear of (probe "table.takeBack"), in the pane's points
                .onChange(of: gameState.isLazy ? takeBackKeeps(layout, full: full) : [:], initial: true) { _, keeps in
                    if UIFixture.isActive { TableDebugProbe.shared.takeBackKeeps = keeps }
                }
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { r in
                    if UIFixture.isActive { TableDebugProbe.shared.takeBackPane = r }
                }
                .onChange(of: bidClockKeeps(layout), initial: true) { _, keeps in
                    guard UIFixture.isActive else { return }
                    TableDebugProbe.shared.tableKeeps = keeps
                    TableDebugProbe.shared.tableFold = layout.foldIgnored ? nil : layout.chrome.fold.map(layout.window)
                }
                #endif
    }

    #if DEBUG
    /// The over-the-shoulder view's probe ("table.shoulder"): the watched seat, paused, the hand
    /// shown, and each seat avatar's centre in the pane's points (a UI test taps them).
    private func shoulderProbe(_ layout: TableLayout) -> String {
        let model = TableRenderModel(gameState.state)
        func r(_ f: CGRect) -> String { String(format: "%.0f,%.0f,%.0f,%.0f", f.minX, f.minY, f.width, f.height) }
        let seats = model.opponents.sorted { $0.position < $1.position }.map { o -> String in
            let a = layout.seatAnchor(o.rel)
            let r = layout.window(CGRect(x: a.x - 1, y: a.y - 1, width: 2, height: 2))
            return String(format: "%d:%.0f,%.0f", o.position, r.midX, r.midY)
        }.joined(separator: ";")
        return "watch=\(gameState.watchedSeat.map(String.init) ?? "-") paused=\(gameState.watchPaused ? 1 : 0) "
            + "hand=\(model.hand?.cards.count ?? -1) readOnly=\(model.hand?.readOnly == true ? 1 : 0) seats=\(seats) "
            + "row=\(r(layout.window(layout.seatRow.content))) voice=\(gameState.watchedSeat == nil ? "-" : r(layout.window(layout.watcherVoiceSpot(bidding: watchBidding)))) "
            + "badge=\(r(layout.window(layout.spectatorBadge(spectating: !gameState.table.viewer.showsHand, watching: isWatching, bidding: watchBidding)))) "
            + "cluster=\(isWatching ? clusterCheck(layout) : "-")"
    }

    /// "ok", or "over:<what>" (TableLayout.watcherClusterProblems).
    private func clusterCheck(_ layout: TableLayout) -> String {
        let p = layout.watcherClusterProblems(bidding: watchBidding)
        return p.isEmpty ? "ok" : "over:" + p.joined(separator: ",")
    }

    /// What "Take back control" keeps off (fixture probe "table.takeBack"), in the pane's points:
    /// my hand (as drawn, lifted cards included), my seat's row (pips, HSI, the voice button), the
    /// bid band, the other seats and their fans, and ("safe") the pane's safe area it stays inside.
    private func takeBackKeeps(_ layout: TableLayout, full: CGSize) -> [String: CGRect] {
        var out: [String: CGRect] = [:]
        let model = TableRenderModel(gameState.state)
        if !gameState.myCards.isEmpty { out["hand"] = handBox(layout) }
        out["seatRow"] = layout.window(layout.seatRow.content)
        out["bidBand"] = layout.window(layout.bidBand)
        let fans = layout.fans(spectating: model.hand == nil) ?? [:]
        for o in model.opponents {
            out["seat\(o.position)"] = layout.window(layout.seatFootprint(o.rel))
            if let fan = fans[o.rel] { out["fan\(o.position)"] = layout.window(fan) }
        }
        out["safe"] = CGRect(x: paneSafeArea.left, y: paneSafeArea.top, width: full.width - paneSafeArea.left - paneSafeArea.right,
                             height: full.height - paneSafeArea.top - paneSafeArea.bottom)
        return out
    }

    /// The table the bidder's countdown keeps off (fixture probe "table.bidClock"), in the pane's points.
    private func bidClockKeeps(_ layout: TableLayout) -> [String: CGRect] {
        var out: [String: CGRect] = [:]
        let model = TableRenderModel(gameState.state)
        let fans = layout.fans(spectating: model.hand == nil) ?? [:]
        for o in model.opponents {
            out["seat\(o.position)"] = layout.window(layout.seatFootprint(o.rel))
            out["bubble\(o.position)"] = layout.window(TableLayout.rect(layout.bubbleAnchor(o.rel), TableLayout.bubbleSize))
            if let fan = fans[o.rel] { out["fan\(o.position)"] = layout.window(fan) }
        }
        return out
    }
    #endif

    /// The table's chrome, derived from the measured inputs (0 when hidden).
    private var chrome: TableChrome {
        TableChrome(safeArea: paneSafeArea,
                    topBar: showsTable && !MacScoreBar.inToolbar ? scoreBarHeight : 0,
                    cornerButton: inGame && !controlsInBar ? cornerSize : .zero,
                    tutorialButton: showsCornerTutorial ? tutorialButtonSize : .zero,
                    bottomBar: showsPill && pillHeight > 0 ? pillHeight + 12 : 0,
                    fold: paneFoldRect,
                    occlusions: paneOcclusions,
                    // a zoomed table steps down while a banner taller than its reserve shows (TableLayout.zoom)
                    banner: showsTable && gameState.showsPresenceBanner ? bannerHeight : 0,
                    // Mac PR4 (plan §3.6): the Mac's table capped at the pane where the zoom
                    // reaches its cap, centred in a larger window (nil on iOS), the player's table
                    // size ceiling, and the score as a toolbar item
                    maxTablePane: TableLayout.platformMaxTablePane,
                    zoomCeiling: tableZoomCeiling,
                    scoreBarInToolbar: MacScoreBar.inToolbar,
                    seatRowVoice: seatRowReservesVoice)
    }

    /// The player's ceiling on the table's zoom (View > Larger / Smaller / Actual Table Size,
    /// Cmd-+ / Cmd-− / Cmd-0; nil: automatic), from TableZoomCeilingStore. Always nil on iOS.
    private var tableZoomCeiling: CGFloat? {
        #if os(macOS)
        return tableSize.ceiling.value
        #else
        return nil
        #endif
    }

    // MARK: - Corner buttons

    private func cornerButtons(_ layout: TableLayout) -> some View {
        VStack {
            HStack(alignment: .top) {
                // Leave/exit game button (always on screen during play — Guideline 4; in the
                // Duo's vertical bar the system may fold it into the bar's overflow menu)
                Button(action: handleLeaveTapped) {
                    HStack(spacing: Theme.Space.s1) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .accessibilityHidden(true)  // the button reads "Exit game"
                            .scaleEffect(x: -1, y: 1)    // mirrored: the arrow points left, out of the game
                        Text("Exit")
                    }
                    .font(.caption.bold())
                    .foregroundColor(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.s3)
                    .padding(.vertical, 10)
                    .background(Theme.surface.opacity(0.8))
                    .clipShape(Capsule())
                }
                .accessibilityIdentifier("leave")
                // not the symbol's "Portrait Rectangle With A Right Arrow, Leave"
                .accessibilityLabel(leaveLabel)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .accessibilityShowsLargeContentViewer()  // text stops growing at xxLarge
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { leaveSize = $0 }
                .padding(.leading, 12 + layout.paneOccludedLeft)  // clear of a full-height system strip

                Spacer()

                // Game log toggle button: the drawer, or the docked panel in inner landscape
                // (hidden in book pose: the log is the right page); the tutorial's under it, or
                // beside it on a short pane (TableLayout.tutorialPlacement)
                Group {
                    if layout.tutorialBeside {
                        HStack(alignment: .top, spacing: Self.cornerStackGap) {
                            if showsCornerTutorial { tutorialCornerItem }
                            if showsLogButton { logCornerButton }
                        }
                    } else {
                        VStack(alignment: .trailing, spacing: Self.cornerStackGap) {
                            if showsLogButton { logCornerButton }
                            if showsCornerTutorial { tutorialCornerItem }
                        }
                    }
                }
                .padding(.trailing, 12 + layout.paneOccludedRight)
            }
            .padding(.top, showsTable ? chrome.topBar + 8 : 80)
            Spacer()
        }
        // the buttons take their table spot at once when the deal ends the draw: carried by the
        // phase change's 0.3 s animation they faded in about 60 pt low (over the right seat's
        // card backs) and slid up, though no layout pass ever placed them there (live,
        // 2026-11-16; TableChromeAnimationTests)
        .animation(nil, value: showsTable)
        .animation(nil, value: chrome.topBar)
        #if DEBUG
        .onChange(of: layout.tutorialBeside, initial: true) { _, beside in
            if UIFixture.isActive { TableDebugProbe.shared.tutorialBeside = beside }
        }
        #endif
        .onChange(of: CGSize(width: max(leaveSize.width, logSize.width), height: max(leaveSize.height, logSize.height)), initial: true) { _, s in
            cornerSize = s
        }
    }

    /// The game log's round button in the corner.
    private var logCornerButton: some View {
        Button(action: toggleLog) {
            Image(systemName: logIsOpen ? "xmark.circle.fill" : "text.bubble.fill")
                .font(.title2)
                .foregroundColor(Theme.textSecondary)
                // a square glyph box: the circle is the same size open or closed and the
                // tutorial's button below it matches (a padded text.bubble was 53 x 50 pt, so
                // its circle was the short side)
                .modifier(CornerGlyphBox())
                .padding(Theme.Space.s3)
                .background(Theme.surface.opacity(0.8))
                .clipShape(Circle())
                .overlay(alignment: .topTrailing) {
                    if !logIsOpen && gameState.unreadChatCount > 0 {
                        Text("\(gameState.unreadChatCount)")
                            .font(.caption2.bold())
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            .foregroundStyle(Theme.dangerForeground)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Theme.danger)
                            .clipShape(Circle())
                            .offset(x: 4, y: -4)
                    }
                }
        }
        .accessibilityIdentifier("log")
        .accessibilityLabel("Game log")
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityShowsLargeContentViewer()
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { logSize = $0 }
    }

    /// The tutorial's round button in the corner, measured for the layout.
    private var tutorialCornerItem: some View {
        tutorialCornerButton
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { tutorialButtonSize = $0 }
            #if DEBUG
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(BidClockPill.paneSpace)) }) { r in
                if UIFixture.isActive { TableDebugProbe.shared.tutorialChipFrame = r }
            }
            // only once it is gone for good: a placement change (under <-> beside) rebuilds it,
            // and the old copy's onDisappear may come after the new copy's frame
            .onDisappear { if UIFixture.isActive && !showsCornerTutorial { TableDebugProbe.shared.tutorialChipFrame = nil } }
            #endif
    }

    // MARK: - Leave / Log in the vertical bar (iOS 27.1)

    private var leaveBarButton: some View {
        Button(action: exitTapped) {
            Label {
                Text("Exit")
            } icon: {
                // The vertical bar draws the image itself and drops SwiftUI transforms
                // (a scale-effect mirror still pointed right): the mirror is in the image.
                Image(platformImage: ExitIcon.barImage(dynamicTypeSize: dynamicTypeSize, legibilityWeight: legibilityWeight))
                    .accessibilityHidden(true)
            }
        }
        .disabled(gameState.phase == .draw)  // as the corner button under the draw overlay
        .accessibilityIdentifier("leave")
        .accessibilityLabel(leaveLabel)
    }

    /// "Exit game" at a seat and for a pure spectator alike (owner, 2026-11-12: one word for both; the button shows Exit).
    private var leaveLabel: String { "Exit game" }

    /// The Mac toolbar Exit's tooltip: under the results, the results' own way out ("Return to Lobby").
    private var leaveHelp: String {
        #if os(macOS)
        if GameEndPlacement.exitReturns(resultsUp: resultsUp) {
            return GameEndPlacement.returnTitle(inTournament: gameState.tournamentId != nil)
        }
        #endif
        return leaveLabel
    }

    /// The toolbar's Exit and Game > Leave Game…: the Leave flow, or on the Mac under the results
    /// the results' Return to Lobby / Return to Tournament (GameEndPlacement.exitReturns).
    private func exitTapped() {
        #if os(macOS)
        if GameEndPlacement.exitReturns(resultsUp: resultsUp) {
            return GameEndView.leaveResults(gameState: gameState, appState: appState, lobbyState: lobbyLink.state)
        }
        #endif
        handleLeaveTapped()
    }

    /// GameEndView shows in this place now (GameEndPlacement: the window on iOS, the table pane on the Mac).
    private func showsResults(in place: GameEndPlacement) -> Bool {
        resultsUp && GameEndPlacement.platform == place
    }

    /// The unread count is the standard toolbar badge. The vertical bar (seen with
    /// the iOS 27.2 SDK) draws a badge only when it builds the item, not when the
    /// count changes, so the item's identity follows the count. With VoiceOver on
    /// the item keeps its identity (a rebuild would drop VoiceOver focus on every
    /// chat line) and the count is spoken as the button's value instead.
    private var logBarButton: some View {
        #if os(macOS)
        // the inspector reads chat while it shows: only a hidden one counts (MacInspectorState.badge)
        let unread = MacInspectorState.badge(unread: gameState.unreadChatCount, open: logIsOpen)
        #else
        let unread = logIsOpen ? 0 : gameState.unreadChatCount
        #endif
        return Button(action: toggleLog) {
            Label(logLabel, systemImage: logSymbol)
        }
        // the Mac: Opt-Cmd-I is the menu's (BABCommands: View > Show Chat / Hide Chat)
        .disabled(gameState.phase == .draw)
        .accessibilityIdentifier("log")
        .accessibilityValue(unread > 0 ? "\(unread) unread" : "")
        .badge(unread)
        #if os(macOS)
        // again after the badge, whose count would otherwise be the window toolbar item's value
        // ("1", seen in the VM): VoiceOver says "1 unread", as the lobbies' chat toggle
        .accessibilityValue(unread > 0 ? "\(unread) unread" : "")
        #endif
        .id(voiceOverOn ? 0 : unread)
    }

    #if os(iOS)
    // The app's own column (a wide iPad): the bar's items, with the badge, tint and state the
    // system draws for a toolbar item drawn here.

    private var logColumnButton: some View {
        let unread = logIsOpen ? 0 : gameState.unreadChatCount
        return Button(action: toggleLog) {
            Label(logLabel, systemImage: logSymbol)
                .overlay(alignment: .topTrailing) {
                    if unread > 0 {
                        Text("\(unread)")
                            .font(.caption2.bold())
                            .foregroundStyle(Theme.dangerForeground)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Theme.danger, in: Capsule())
                            .offset(x: 10, y: -8)
                    }
                }
        }
        .disabled(gameState.phase == .draw)
        .accessibilityIdentifier("log")
        .accessibilityLabel(logLabel)
        .accessibilityValue(unread > 0 ? "\(unread) unread" : "")
    }

    private var micColumnButton: some View {
        let listenOnly = voiceManager.isListenOnly || (isPureSpectator && fixtureSpectatorVoice == "denied")
        let tint = VoiceBarButton.tint(listenOnly: listenOnly, muted: voiceManager.isSelfMuted, speaking: voiceManager.isSelfSpeaking)
        return micBarButton.foregroundStyle(tint ?? Theme.textPrimary)
    }

    private var tutorialColumnButton: some View {
        Button { if tutorialShowsOn { tutorialOff() } else { requestTutorialOn() } } label: {
            Label(tutorialShowsOn ? TutorialRules.chipText : TutorialRules.barOffText, systemImage: "graduationcap.fill")
        }
        .foregroundStyle(tutorialShowsOn ? Theme.primary : Theme.textPrimary)
        .disabled(tutorialSwitchDisabled)
        .accessibilityHint(tutorialShowsOn ? TutorialRules.chipHint : TutorialRules.barOnHint)
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier("tutorial.chip")
    }
    #endif

    /// The log button's words: "Game log" (iOS); on the Mac the inspector toggle's, as the main
    /// room's and the lobbies' ("Show Chat" / "Hide Chat", View's item with them).
    private var logLabel: String {
        #if os(macOS)
        return MacChatInspectorPlace.label(open: logIsOpen)
        #else
        return "Game log"
        #endif
    }

    /// The log button's symbol: the bar's close glyph while the log is open (iOS); on the Mac the
    /// inspector's toggle keeps its chat bubble, filled while the inspector shows.
    private var logSymbol: String {
        #if os(macOS)
        return logIsOpen ? "text.bubble.fill" : "text.bubble"
        #else
        return logIsOpen ? "xmark.circle.fill" : "text.bubble.fill"
        #endif
    }

    // The Mac toolbar's tooltips (`.help`; nothing on iOS).
    private var logHelp: String {
        if logIsOpen { return "Hide chat and game log (\u{2325}\u{2318}I)" }
        // the hidden inspector's unread lines, as the lobbies' toggle says them (MacChatInspectorPlace.help)
        let unread = gameState.unreadChatCount
        return unread > 0 ? "Show chat and game log: \(unread) unread (\u{2325}\u{2318}I)" : "Show chat and game log (\u{2325}\u{2318}I)"
    }
    private var askHelpText: String {
        gameState.showsAssistAsk ? "\(AssistRules.askLabel): what our strongest bot would play" : "\(AssistRules.askLabel) (on your turn)"
    }
    private var tutorialHelp: String {
        (gameState.tutorialOn && !gameState.tutorialOffSent) ? "Tutorial on: tips and advice every turn. Click to turn it off."
            : "Tutorial off. Click to turn it on: tips and advice every turn."
    }

    #if DEBUG
    private var voiceProbeText: String {
        let onFelt = micSpot != .bar && micSpot != .none
        let listenOnly = voiceManager.isListenOnly || (isPureSpectator && fixtureSpectatorVoice == "denied")
        return UIFixture.voiceProbe(inBar: micInBar, onFelt: onFelt, listenOnly: listenOnly, voice: voiceManager,
                                    accessibilityText: dynamicTypeSize.isAccessibilitySize)
    }
    #endif

    /// My mic's bar item, with the high visibility priority (iOS 27: the bar keeps it longest
    /// when it folds items into its overflow menu).
    @ToolbarContentBuilder
    private var micBarItem: some ToolbarContent {
        #if os(iOS)
        if #available(iOS 27.0, *), !Self.barMicStandardPriority {
            ToolbarItem(placement: .barTrailing) { micBarButton }
                .visibilityPriority(.high)
        } else {
            ToolbarItem(placement: .barTrailing) { micBarButton }
        }
        #else
        ToolbarItem(placement: .barTrailing) { micBarButton.macHelp(micHelp) }
        #endif
    }

    /// My mic's tooltip on the Mac: what a click does, and that its menu opens the voice panel.
    private var micHelp: String {
        if voiceManager.isListenOnly { return "\(VoiceCopy.noMic). Its menu opens the voice panel." }
        return (voiceManager.isSelfMuted ? "Unmute microphone" : "Mute microphone") + ". Its menu opens the voice panel."
    }

    /// DEBUG `-uiBarMicLast YES`: the mic as the bar's last item (the overflow check: does the
    /// priority keep it when the bar folds from the end?).
    private static var barMicLast: Bool {
        #if os(macOS)
        // the Mac toolbar's last item (plan §3.3): Log, Ask, Tutorial, then my mic
        return true
        #elseif DEBUG
        return UIFixture.barMicLast
        #else
        return false
        #endif
    }

    /// DEBUG `-uiBarMicPriority standard`: the bar's mic without its high visibility priority
    /// (the overflow check's control case).
    private static var barMicStandardPriority: Bool {
        #if DEBUG
        return UIFixture.barMicPriority == "standard"
        #else
        return false
        #endif
    }

    /// My mic as a vertical bar item (VoiceBarButton): a tap mutes / unmutes, touch and hold
    /// opens "Voice panel…".
    private var micBarButton: some View {
        VoiceBarButton(onPanel: { showVoicePanel = true },
                       forceListenOnly: isPureSpectator && fixtureSpectatorVoice == "denied")
    }

    /// The tutorial's switch is a vertical bar item under the log's (owner 2026-11-20: the
    /// iPhone Duo's column is short, and the chip took a row of it above the bid panel);
    /// elsewhere the round corner button under the log's (`showsCornerTutorial`).
    /// The vertical bar's switch is there all game at my own seat, on or off (owner 2026-11-21:
    /// "I shouldn't have to run /tutorial, I should see the icon"), as the lightbulb.
    private var tutorialInBar: Bool {
        #if os(macOS)
        // from the draw on, so the toolbar's items never move at the deal (showsAssistBarItemFromDraw)
        return showsBarControls && gameState.showsAssistBarItemFromDraw
        #else
        return showsBarControls && gameState.showsAssistBarItem
        #endif
    }
    /// Elsewhere (an iPhone, an iPad, the Duo without its bar) the same switch is a round button
    /// in the top trailing corner under the log's (owner 2026-11-21), for the whole game.
    private var showsCornerTutorial: Bool { inGame && !controlsInBar && gameState.showsAssistBarItem }
    /// The corner button's place: TableLayout puts it under the log's, or beside it on a short
    /// pane (`layout.tutorialBeside`), and keeps the trailing corner that much bigger
    /// (TableChrome.cornerTrailingExtra), the column too (cornerRects).
    static let cornerStackGap = TableLayout.tutorialGap
    /// The switch shows on: the server says on (or an on is on its way) and no off is on its way.
    private var tutorialShowsOn: Bool { (gameState.tutorialOn || gameState.tutorialOnSent) && !gameState.tutorialOffSent }
    /// The switch waits: an on or off is on its way, or the draw.
    private var tutorialSwitchDisabled: Bool {
        gameState.tutorialOffSent || gameState.tutorialOnSent || gameState.phase == .draw
    }
    // No welcome card on iOS (owner 2026-11-21: "we don't need tutorial on card when we have
    // the sidebar button"; the corner's button too): its row goes to the log
    // (TableReducer.tutorialTip) and the rule tip shows at once.

    private var tutorialCornerButton: some View {
        // the log's button's square glyph box (CornerGlyphBox), so the two read as one column of
        // round buttons
        TutorialCornerButton(on: tutorialShowsOn, disabled: tutorialSwitchDisabled) {
            if tutorialShowsOn { tutorialOff() } else { requestTutorialOn() }
        }
    }

    /// /help's lightbulb as a bar item (owner 2026-11-20, with the tutorial's switch): there for
    /// the whole game, so the bar does not rebuild every turn, and enabled only on my turn with no
    /// answer up or on its way (`showsAssistAsk`, the felt's lightbulb rule); the felt and the bid
    /// panel then show none.
    private var askInBar: Bool {
        #if os(macOS)
        // from the draw on, so the toolbar's items never move at the deal (showsAssistBarItemFromDraw)
        return showsBarControls && gameState.showsAssistBarItemFromDraw
        #else
        return showsBarControls && gameState.showsAssistBarItem
        #endif
    }

    private var askBarButton: some View {
        Button(action: askHelp) {
            Label(AssistRules.askLabel, systemImage: "lightbulb.fill")
        }
        .tint(Theme.gold)  // the felt lightbulb's gold
        .disabled(!gameState.showsAssistAsk || gameState.phase == .draw)
        .accessibilityLabel(AssistRules.askLabel)
        .accessibilityHint("Sends /help. Only you see the answer; the table sees that you asked.")
        .accessibilityIdentifier("assist.ask")
    }

    /// The tutorial's switch as a bar item: a button-style toggle (the bar draws it selected, in
    /// green, while on). Off -> on sends /tutorial on, on -> off /tutorial off; it follows the
    /// server's assistState (an off on its way shows off and waits).
    private var tutorialBarToggle: some View {
        let on = gameState.tutorialOn && !gameState.tutorialOffSent
        return Toggle(isOn: Binding(get: { on }, set: { $0 ? requestTutorialOn() : tutorialOff() })) {
            Label(on ? TutorialRules.chipText : TutorialRules.barOffText, systemImage: "graduationcap.fill")
        }
        .toggleStyle(.button)
        .tint(Theme.primary)  // the chip's switch green, not the system blue
        .disabled(tutorialSwitchDisabled)
        // the bar keeps an item's label but drops its value: the state is in the label
        // ("Tutorial on" / "Tutorial off"); the corner button says "Tutorial" with a value
        .accessibilityLabel(on ? TutorialRules.chipText : TutorialRules.barOffText)
        .accessibilityHint(on ? TutorialRules.chipHint : TutorialRules.barOnHint)
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier("tutorial.chip")
    }

    /// The Log button is hidden in book pose: the log is the right page.
    private var showsLogButton: Bool {
        if case .book = dock { return false }
        return true
    }

    /// The drawer, or the docked panel in inner landscape.
    private func toggleLog() {
        #if os(macOS)
        toggleInspector()
        #else
        withAnimation {
            if dock == .side {
                logCollapsed.toggle()
            } else {
                showGameLog.toggle()
                if showGameLog {
                    gameState.apply(.local(.chatRead))
                }
            }
        }
        #endif
    }

    /// The table's Game, Voice and View menu items (BABCommands), from the toolbar's own predicates.
    private var tableCommands: TableCommands {
        TableCommands(gameState: gameState, inGame: inGame,
                      zoom: scene.isSetUp ? scene.layout.zoom : nil,
                      ask: askHelp,
                      toggleTutorial: { if tutorialShowsOn { tutorialOff() } else { requestTutorialOn() } },
                      leave: exitTapped,
                      voicePanel: { showVoicePanel = true },
                      reviewTricks: {
                          #if os(macOS)
                          scene.openTrickReview(toggles: true)
                          #endif
                      },
                      takeBack: takeBack)
    }

    private var logIsOpen: Bool {
        #if os(macOS)
        return inspectorOpen
        #else
        switch dock {
        case .none: return showGameLog
        case .side: return !logCollapsed
        case .book: return true
        }
        #endif
    }

    @State private var leaveSize: CGSize = .zero
    /// The alert before turning the tutorial on makes the game bot-assisted for me.
    @State private var confirmsTutorialOn = false
    /// My bid clock's pill on the bid panel's edge, in the pane, as last laid out (nil: never
    /// shown): the /help card stays above it while my clock runs (`myBidClockRuns`).
    @State private var bidClockFrame: CGRect?
    /// The lightbulb on the bid panel's corner, in the pane, as last laid out: the tutorial's
    /// tips and chip keep above it while it shows (the /help card never shows with it).
    @State private var bidAskFrame: CGRect?

    /// My seat's bid clock runs (BidOverlayView.myClock: a seat holder's own clock), or the
    /// watched seat's on its read-only mirror.
    private var myBidClockRuns: Bool {
        if showsWatchedBidSheet { return gameState.watchedBidCountdown != nil }
        return gameState.bidCountdown?.position == gameState.position && gameState.table.viewer.role == .seat
    }
    @State private var logSize: CGSize = .zero

    // MARK: - My seat's row: my pips (the scene's), HSI, voice (layout.seatRow)

    /// HSI and the voice button at their slots of my seat's row (TableLayout+SeatRow.swift):
    /// side by side after my pips (`.row`) or beside the column of my pips over HSI
    /// (`.compact`), the button following HSI; each at its own slot in `.narrow` / `.stacked`.
    @ViewBuilder
    private func seatRow(_ layout: TableLayout) -> some View {
        let row = layout.seatRow
        let hsi = gameState.myHSIReading
        let voice = seatRowVoice
        if row.voiceFollowsHSI {
            if hsi != nil || voice {
                let rect = layout.window(row.hsi.union(row.voice))
                let compact = row.mode == .compact
                // the slots are scene units: a zoomed table's are `zoom` points each
                HStack(alignment: compact ? .bottom : .center,
                       spacing: (compact ? TableLayout.seatRowColumnSpacing : TableLayout.seatRowSpacing) * layout.zoom) {
                    // the button keeps its slot whatever HSI reads, or with none
                    SeatRowHSISlot(reading: hsi, zoom: layout.zoom)
                    if voice {
                        VoiceMuteButton(onLongPress: { showVoicePanel = true }, size: TableLayout.voiceButtonSize * layout.zoom)
                    }
                }
                .frame(width: rect.width, height: rect.height, alignment: compact ? .bottomLeading : .leading)
                .offset(x: rect.minX, y: rect.minY)
            }
        } else {
            if let hsi {
                let rect = layout.window(row.hsi)
                HSIBadge(reading: hsi)
                    .frame(width: rect.width, height: rect.height, alignment: .leading)
                    .offset(x: rect.minX, y: rect.minY)
            }
            if voice {
                let rect = layout.window(row.voice)
                VoiceMuteButton(onLongPress: { showVoicePanel = true }, size: TableLayout.voiceButtonSize * layout.zoom)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
    }

    // MARK: - The over-the-shoulder view (ShoulderViews.swift)

    /// The watcher's own voice button (mute / headphones, its long press the panel, its own
    /// speaking state), stacked above the spectator badge (TableLayout.watcherVoiceSpot).
    private func watcherVoice(_ layout: TableLayout) -> some View {
        let rect = layout.window(layout.watcherVoiceSpot(bidding: watchBidding))
        return VoiceMuteButton(onLongPress: { showVoicePanel = true }, size: TableLayout.voiceButtonSize * layout.zoom,
                               forceListenOnly: fixtureSpectatorVoice == "denied")
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
    }

    /// "Paused: Alice's hand comes back when the game resumes." where the watched hand would be.
    private func pausedNote(_ layout: TableLayout, player: String, full: CGSize) -> some View {
        let box = AssistLayout.handBox(layout, count: 1)
        let width = min(full.width - paneSafeArea.left - paneSafeArea.right - 32, 360)
        return ShoulderPausedNote(player: player)
            .frame(maxWidth: max(120, width))
            .position(x: box.midX, y: box.midY)
    }

    // MARK: - Trick pips for VoiceOver (the scene draws them; SeatPips)

    /// One element per seat whose bid counts, over the seat (or, mine, over my pips' box in my seat's row): "Ann: 2 of 3 tricks",
    /// "Your tricks: Team 7 of 10, bore", "Bo: Bid 0, no tricks". Taps go through to the table.
    @ViewBuilder
    private func pipsAccessibility(_ layout: TableLayout) -> some View {
        let model = TableRenderModel(gameState.state)
        ForEach(model.opponents, id: \.position) { o in
            if let p = model.spokenPips[o.position] {
                let rect = layout.window(layout.seatFootprint(o.rel))
                Color.clear
                    .frame(width: rect.width, height: rect.height)
                    .accessibilityElement()
                    .accessibilityLabel("\(o.spokenName): \(p.accessibilityLabel)")
                    .accessibilityIdentifier("pips.\(o.position)")
                    .allowsHitTesting(false)
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
        // the card backs ("kim: 5 cards") and the dealer marker, drawn by the scene
        if let fans = layout.fans(spectating: model.hand == nil) {
            ForEach(model.opponents, id: \.position) { o in
                if let box = fans[o.rel], o.cards > 0 {
                    let rect = layout.window(box)
                    Color.clear
                        .frame(width: rect.width, height: rect.height)
                        .accessibilityElement()
                        .accessibilityLabel("\(o.spokenName): \(o.cards) \(o.cards == 1 ? "card" : "cards")")
                        .accessibilityIdentifier("fan.\(o.position)")
                        .allowsHitTesting(false)
                        .offset(x: rect.minX, y: rect.minY)
                }
            }
        }
        if let dealer = model.dealer {
            let seat = model.opponents.first { $0.position == dealer }
            if seat != nil || model.iDeal {
                let rect = layout.window(seat.map { layout.dealerChip($0.rel) } ?? layout.myDealerChip(handCount: model.hand?.cards.count ?? 0))
                Color.clear
                    .frame(width: rect.width, height: rect.height)
                    .accessibilityElement()
                    .accessibilityLabel(seat.map { "Dealer: \($0.spokenName)" } ?? gameState.watchedName.map { "Dealer: \($0)" } ?? "You are the dealer")
                    .accessibilityIdentifier("dealer")
                    .accessibilityValue("\(dealer)")
                    .allowsHitTesting(false)
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
        if let mine = model.mySpokenPips {
            let rect = layout.window(layout.myPips)
            Color.clear
                .frame(width: rect.width, height: rect.height)
                .accessibilityElement()
                .accessibilityLabel("\(gameState.watchedName.map { "\(ShoulderRules.possessive($0)) tricks" } ?? "Your tricks"): \(mine.accessibilityLabel)")
                .accessibilityIdentifier("pips.mine")
                .allowsHitTesting(false)
                .offset(x: rect.minX, y: rect.minY)
        }
    }

    // MARK: - /help (AssistCardView): above my hand, or above the bid panel while I bid

    /// My hand's box in the pane's points (AssistLayout.handBox).
    private func handBox(_ layout: TableLayout) -> CGRect {
        AssistLayout.handBox(layout, count: gameState.myCards.count)
    }

    /// What the lightbulb keeps clear of on my play turn: my seat's row as it draws now (my
    /// pips' pill, HSI, the voice button: the same conditions as `seatRow` and the scene), the
    /// spectator badge while it shows, and the rest of the table (AssistAskLayout.swift).
    private func assistAskKeeps(_ layout: TableLayout) -> AssistLayout.AskKeeps {
        let voice = seatRowVoice
        let badge = gameState.watching.count > 0
            ? layout.window(layout.spectatorBadge(spectating: !gameState.table.viewer.showsHand, watching: isWatching, bidding: watchBidding)) : nil
        return AssistLayout.askKeeps(layout, handCount: gameState.myCards.count,
                                     pipSlots: TableRenderModel(gameState.state).myPips?.slots ?? 0,
                                     hsi: gameState.myHSIReading != nil, voice: voice, spectatorBadge: badge)
    }

    /// The lightbulb: its right edge at my hand's right end, just above the lifted cards, or, when
    /// that is on my seat's row (a short hand, or the voice button), one spot left of the row for
    /// as long as the row is in the way (AssistLayout.askFrame / askLane).
    private func assistAsk(_ layout: TableLayout) -> some View {
        let keeps = assistAskKeeps(layout)
        let f = AssistLayout.askFrame(keeps)
        return AssistAskButton(size: AssistLayout.askSize, action: askHelp)
            .frame(width: f.width, height: f.height)
            .offset(x: f.minX, y: f.minY)
            .transition(.opacity)
            #if DEBUG
            .onChange(of: f, initial: true) { _, r in
                if UIFixture.isActive { TableDebugProbe.shared.assistAsk = (r, AssistLayout.askProblems(r, keeps), Array(keeps.drawn.keys) + Array(keeps.taps.keys)) }
            }
            .onDisappear { if UIFixture.isActive && !gameState.showsAssistAsk { TableDebugProbe.shared.assistAsk = nil } }
            #endif
    }

    /// "Take back control": /active, as typed (ActionCoordinator.takeBack).
    private func takeBack() {
        #if DEBUG
        let connected = SocketService.shared.isConnected || UIFixture.isActive
        #else
        let connected = SocketService.shared.isConnected
        #endif
        if actions.takeBack(connected: connected) { HapticManager.selection() }
    }

    private func askHelp() {
        #if DEBUG
        let connected = SocketService.shared.isConnected || UIFixture.isActive
        #else
        let connected = SocketService.shared.isConnected
        #endif
        if actions.askHelp(connected: connected) { HapticManager.selection() }
    }

    /// The lightbulb's frame on my play turn (at my hand's right end, just above the lifted cards).
    private func assistAskFrame(_ layout: TableLayout) -> CGRect {
        let box = handBox(layout)
        let size = AssistLayout.askSize
        let hit = max(size, Theme.hitTarget)
        return CGRect(x: max(0, box.maxX - hit + (hit - size) / 2), y: max(0, box.minY - hit + (hit - size) / 2 - 2),
                      width: hit, height: hit)
    }

    /// Exit and the game log's button under the score bar (cornerButtons), in the pane's
    /// points: the column's box starts below them where it spans them (a phone's width).
    private func cornerRects(_ layout: TableLayout, full: CGSize) -> [CGRect] {
        guard inGame && !controlsInBar, cornerSize != .zero else { return [] }
        let y = paneSafeArea.top + chrome.topBar + 8
        let lead = CGRect(x: paneSafeArea.left + 12 + layout.paneOccludedLeft, y: y, width: cornerSize.width, height: cornerSize.height)
        // the tutorial's button under or beside the log's (its room in scene units, times the zoom)
        let extra = layout.chrome.cornerTrailingExtra
        let ex = extra.width * layout.zoom, ey = extra.height * layout.zoom
        let trail = CGRect(x: full.width - paneSafeArea.right - 12 - layout.paneOccludedRight - cornerSize.width - ex, y: y,
                           width: cornerSize.width + ex, height: cornerSize.height + ey)
        return [lead, trail]
    }

    /// The other seats' parts the column keeps clear of (AssistLayout.Keeps.seats / .sides), in
    /// the pane's points: each one's avatar and name, its bid bubble's spot, the dealer
    /// button and its avatar badge (TableLayout+Badges.swift); the seat across (the partner's, for a spectator seat 1's opposite) or the two
    /// side seats.
    private func otherSeats(_ layout: TableLayout, sides: Bool) -> [String: CGRect] {
        let model = TableRenderModel(gameState.state)
        var out: [String: CGRect] = [:]
        for o in model.opponents where (o.rel == .left || o.rel == .right) == sides {
            out["seat\(o.position)"] = layout.window(layout.seatFootprint(o.rel))
            out["bubble\(o.position)"] = layout.window(layout.bubbleRect(o.rel))
            if model.dealer == o.position { out["dealer\(o.position)"] = layout.window(layout.dealerChip(o.rel)) }
            if o.badge != nil { out["badge\(o.position)"] = layout.window(layout.seatBadge(o, model: model)) }
        }
        return out
    }

    /// Something of the column is up: my answer or a tutorial tip.
    private var showsAssistColumn: Bool {
        gameState.assistHint != nil || gameState.tutorialTip != nil || gameState.watchedAdvice != nil || gameState.watchedTip != nil
    }

    /// The column: a rule tip, then my answer's card, centred on my hand, its bottom just above
    /// the lifted cards and my seat's row (HSI, the voice button, my pips), or above the bid
    /// panel and its countdown while it shows, and above the lightbulb while that shows (the
    /// tutorial's tips may be up with it); in a tabletop pose it stays below the fold with them; scrolls inside when the
    /// room up to the score bar (or the fold) is short.
    private func assistColumn(_ layout: TableLayout, full: CGSize) -> some View {
        let box = handBox(layout)
        let bidding = bidSheetUp
        let ask: CGRect? = gameState.showsAssistAsk && !showsBarControls ? (bidding ? bidAskFrame : assistAskFrame(layout)) : nil
        let keeps = AssistLayout.Keeps(
            anchor: bidding ? layout.window(layout.bidBand).minY : box.minY,
            clock: bidding && myBidClockRuns ? bidClockFrame : nil,
            seatRow: bidding ? nil : layout.window(layout.seatRow.content),
            fold: layout.foldIgnored ? nil : layout.chrome.fold.map(layout.window),
            ask: ask,
            // a watcher's eye and its own mic above it (one cluster; no lightbulb for a watcher)
            cluster: isWatching ? layout.window(layout.watcherCluster(bidding: watchBidding).union) : nil,
            corners: cornerRects(layout, full: full),
            seats: otherSeats(layout, sides: false),
            sides: otherSeats(layout, sides: true))
        let f = AssistLayout.frame(paneWidth: full.width, handMidX: box.midX, handWidth: box.width,
                                   top: paneSafeArea.top + (MacScoreBar.inToolbar ? 0 : scoreBarHeight) + Theme.Space.s2, keeps: keeps,
                                   safeLeft: paneSafeArea.left, safeRight: paneSafeArea.right)
        let hasCards = showsAssistColumn
        // the cards scroll when the room is short (the column is bottom-aligned in its box, so a
        // short column's scroll view has all its room)
        return VStack(alignment: .leading, spacing: AssistLayout.gap) {
            if hasCards {
                ViewThatFits(in: .vertical) {
                    assistCards(inScroll: false)
                    // short of room (a phone or the iPhone Duo open: a tip and the advice are
                    // taller than the room above the bid panel and below the other seats): the
                    // advice's chip and headline in sight at the foot, the tip above scrolled up
                    // as far as needed (its row is in the log), its title and × pinned at the top
                    ScrollViewReader { proxy in
                        ScrollView { assistCards(inScroll: true) }
                            .coordinateSpace(name: AssistLayout.scrollSpace)
                            .overlay(alignment: .top) { pinnedTipHead }
                            // the pinned head pushed up by the tip's foot never draws over the
                            // score bar above a short column
                            .clipped()
                            .scrollBounceBehavior(.basedOnSize)
                            .onAppear { showAdviceHead(proxy) }
                            .onChange(of: gameState.assistHint) { _, _ in showAdviceHead(proxy) }
                            .onChange(of: gameState.watchedAdvice) { _, _ in showAdviceHead(proxy) }
                            .onChange(of: gameState.watchedTip) { _, _ in showAdviceHead(proxy) }
                            .onChange(of: gameState.tutorialTip) { _, _ in showAdviceHead(proxy) }
                            // the box moves (a watcher's mic and eye, the bid sheet, the clock): in sight again
                            .onChange(of: f.size) { _, _ in showAdviceHead(proxy) }
                    }
                }
                // the watched player's chat bubble keeps clear of the cards as drawn (GameSKScene)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(BidClockPill.paneSpace)) }) { r in
                    scene.assistColumnFrame = r
                }
                .onDisappear {
                    if !showsAssistColumn { scene.assistColumnFrame = nil }
                }
                #if DEBUG
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(BidClockPill.paneSpace)) }) { r in
                    if UIFixture.isActive { TableDebugProbe.shared.assistFrame = r }
                }
                // only once the cards are gone: a removed copy's onDisappear may come after a new one's frame
                .onDisappear {
                    if UIFixture.isActive && gameState.assistHint == nil && gameState.tutorialTip == nil {
                        TableDebugProbe.shared.assistFrame = nil
                    }
                }
                #endif
            }
        }
        #if DEBUG
        .onChange(of: keeps.probe, initial: true) { _, k in
            if UIFixture.isActive { TableDebugProbe.shared.assistKeeps = k }
        }
        .onChange(of: keeps.seatProbe, initial: true) { _, k in
            if UIFixture.isActive { TableDebugProbe.shared.assistSeats = k }
        }
        #endif
        .frame(width: f.width, height: f.height, alignment: .bottomLeading)
        .offset(x: f.minX, y: f.minY)
        .animation(.easeInOut(duration: 0.2), value: gameState.tutorialTip)
        .transition(.opacity)
    }

    /// The column's cards: the tip up (the welcome, else a rule tip: one at a time), then my
    /// answer. `inScroll`: the short column's copy, whose tip reports its frame in the scroll
    /// view (`pinnedTipHead`).
    private func assistCards(inScroll: Bool) -> some View {
        VStack(alignment: .leading, spacing: AssistLayout.gap) {
            if let tip = gameState.tutorialTip {
                TutorialTipView(tip: tip, watchedName: watchedHintName, onClose: tutorialTipClose)
                    .background { if inScroll { tipFrameReporter } }
                    .transition(.opacity)
            }
            if let hint = gameState.assistHint {
                AssistCardView(hint: hint, tutorialOn: gameState.tutorialOn, watchedName: watchedHintName,
                               onClose: { gameState.apply(.local(.assistDismissed)) })
                    .transition(.opacity)
            }
            // the watched seat's mirrored cards (the over-the-shoulder view, TableSlice.watchedTip /
            // watchedAssist): headed with the watched player's name, no count, read-only (the ×
            // only takes the card down: nothing is sent)
            if let name = gameState.watchedName {
                if let tip = gameState.watchedTip {
                    TutorialTipView(tip: tip, watchedName: name, onClose: watchedTipClose)
                        .background { if inScroll && gameState.tutorialTip == nil { tipFrameReporter } }
                        .transition(.opacity)
                }
                if let hint = gameState.watchedAdvice {
                    AssistCardView(hint: hint, watchedName: name, onClose: { gameState.apply(.local(.watchedHintDismissed(tip: false))) })
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func watchedTipClose() { gameState.apply(.local(.watchedHintDismissed(tip: true))) }

    /// The watched player's name on the column's cards (the over-the-shoulder view's mirrored
    /// hints: AssistCardView / TutorialTipView `watchedName`); nil: my own cards. A watcher's are
    /// the watched seat's slots above (my own slots are always empty for a spectator); the
    /// fixture `-uiWatchedHint <name>` (UIFixture+WatchedHint) heads my own slots' cards.
    private var watchedHintName: String? {
        #if DEBUG
        if let name = UIFixture.watchedHintName { return name }
        #endif
        return gameState.watchedName
    }

    /// The tip the short column pins (its title row and ×): my own, else the watched seat's.
    private var pinnableTip: (tip: AssistHint, name: String?, close: () -> Void)? {
        if let tip = gameState.tutorialTip { return (tip, watchedHintName, tutorialTipClose) }
        if let tip = gameState.watchedTip, let name = gameState.watchedName { return (tip, name, watchedTipClose) }
        return nil
    }

    private var tipFrameReporter: some View {
        Color.clear
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(AssistLayout.scrollSpace)) }) { r in
                assistTipFrame = r
            }
    }

    private func tutorialTipClose() { gameState.apply(.local(.tutorialTipDismissed)) }

    /// The tip's title row and × pinned at the short column's top while the tip's top is
    /// scrolled out of sight (the web's sticky .assist-tip__top): drawn over the tip's text on
    /// the card's fill, pushed up with the tip's foot as that leaves (the advice never under it).
    private var tipHeadPinned: Bool {
        guard pinnableTip != nil, let f = assistTipFrame else { return false }
        return f.minY < -0.5 && f.maxY > 0
    }

    @ViewBuilder private var pinnedTipHead: some View {
        if let p = pinnableTip, let f = assistTipFrame, tipHeadPinned {
            TutorialTipHead(tip: p.tip, watchedName: p.name, onClose: p.close, pinned: true)
                .padding(.horizontal, Theme.Space.s3)
                .padding(.vertical, Theme.Space.s1)
                .background(
                    UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.md, topTrailingRadius: Theme.Radius.md, style: .continuous)
                        .fill(Theme.surface)
                )
                .overlay(
                    UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.md, topTrailingRadius: Theme.Radius.md, style: .continuous)
                        .strokeBorder(Theme.inputBorder, lineWidth: 1)
                )
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("tip.pinned")
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { pinnedTipHeight = $0 }
                // pushed up as the tip's foot comes up past it
                .offset(y: min(0, f.maxY - pinnedTipHeight))
                #if DEBUG
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(BidClockPill.paneSpace)) }) { r in
                    if UIFixture.isActive { TableDebugProbe.shared.tutorialPinFrame = r }
                }
                .onDisappear { if UIFixture.isActive { TableDebugProbe.shared.tutorialPinFrame = nil } }
                #endif
        }
    }

    /// Scroll the short column so the advice's headline (and its chip above it) is in sight; a
    /// scroll that would go past the top stops there, so a column whose headline shows already
    /// stays as it is.
    private func showAdviceHead(_ proxy: ScrollViewProxy) {
        guard gameState.assistHint != nil || gameState.watchedAdvice != nil else { return }
        DispatchQueue.main.async { proxy.scrollTo(AssistLayout.adviceHeadId, anchor: .bottom) }
        // once more after the column settles (a scroll view that just replaced the plain stack
        // in ViewThatFits may not have its content laid out on the first pass)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { proxy.scrollTo(AssistLayout.adviceHeadId, anchor: .bottom) }
    }

    private var isConnectedForTutorial: Bool {
        #if DEBUG
        SocketService.shared.isConnected || UIFixture.isActive
        #else
        SocketService.shared.isConnected
        #endif
    }

    /// The switch (the corner's, the vertical bar's), off -> on: where that makes this game count
    /// as bot-assisted for me (TutorialRules.needsConfirm) the alert asks first, else /tutorial on.
    private func requestTutorialOn() {
        // offline: the reconnecting notice, not a question that then fails
        guard isConnectedForTutorial else {
            _ = actions.tutorialOn(connected: false)
            return
        }
        if TutorialRules.needsConfirm(gameState.state) {
            confirmsTutorialOn = true
        } else {
            tutorialOn()
        }
    }

    /// /tutorial on (the alert's Turn on, or no need to ask).
    private func tutorialOn() {
        if actions.tutorialOn(connected: isConnectedForTutorial) { HapticManager.selection() }
    }

    /// The switch (the corner's, the vertical bar's), on -> off: /tutorial off.
    private func tutorialOff() {
        if actions.tutorialOff(connected: isConnectedForTutorial) { HapticManager.selection() }
    }

    // MARK: - Spectator badge (layout.spectatorBadge: by HSI / voice, a spectator's in the corner)

    private func spectatorBadge(_ layout: TableLayout) -> some View {
        let rect = layout.window(layout.spectatorBadge(spectating: !gameState.table.viewer.showsHand, watching: isWatching, bidding: watchBidding))
        // a spectator talking lights the eye (never a seat's player or me: SpeakingWatchers)
        let speaking = SpeakingWatchers.select(speaking: voiceManager.speakingPeers, username: { voiceManager.peerInfos[$0]?.username },
                                               players: gameState.state.players, me: gameState.username)
        return SpectatorBadgeView(watching: gameState.watching, myUsername: gameState.username,
                                  seatNames: gameState.state.players.watchedSeatNames, speaking: speaking)
            // a watcher's eye is centred right under its mic (TableLayout.watcherCluster; the badge's
        // own type is not zoomed, so on a zoomed table it sits at the top of its spot)
            .frame(width: rect.width, height: rect.height, alignment: isWatching ? .top : .trailing)
            .offset(x: rect.minX, y: rect.minY)
    }

    // MARK: - Spectator / lazy pill (bottom)

    /// `-uiSpectatorVoice muted|denied|full` (fixture mode never starts voice).
    private var fixtureSpectatorVoice: String? {
        #if DEBUG
        return UIFixture.spectatorVoice
        #else
        return nil
        #endif
    }

    /// A pure spectator in the game's voice room (voiceSettings role spectator, voice on).
    private var showsSpectatorVoice: Bool {
        fixtureSpectatorVoice == "muted" || fixtureSpectatorVoice == "denied"
            || (voiceManager.isActive && voiceManager.settings?.role == .spectator)
    }

    /// "Spectating", "Spectating (listening only)" once the mic was refused, or why there is
    /// no voice: full.
    private var spectatingText: String {
        if fixtureSpectatorVoice == "full" || voiceManager.settings?.role == VoiceSettings.Role.none {
            return "Spectating \u{2022} \(VoiceCopy.voiceFull)"
        }
        if showsSpectatorVoice && (fixtureSpectatorVoice == "denied" || voiceManager.isListenOnly) {
            return "Spectating (listening only)"
        }
        return "Spectating"
    }

    @ViewBuilder
    private var pills: some View {
        if gameState.isSpectator && !gameState.isLazy {
            VStack {
                Spacer()
                HStack(spacing: 10) {
                    // a voice spectator's (a casual game, a tournament table): the mic button beside the pill
                    // (muted at the start, a tap unmutes; headphones once the mic was refused; a
                    // long press opens the panel)
                    // (a watcher's mic is in the watched seat's row, where the seated layout has it)
                    if micSpot == .pill {
                        VoiceMuteButton(onLongPress: { showVoicePanel = true }, size: Theme.hitTarget,
                                        forceListenOnly: fixtureSpectatorVoice == "denied")
                    }
                    if let w = gameState.watchedSeat {
                        // the over-the-shoulder view: whose hand, and the way back to the table view
                        watchingPill(w)
                            #if os(macOS)
                            // the watched player's profile (Mac PR4b): above the pill
                            .profilePopover(item: seatPopoverItem(onFelt: false), entry: .watchingPill, arrowEdge: SeatProfileSpot.watchingPill.arrowEdge)
                            #endif
                    } else {
                        // the web's spectating indicator: team.a on the panel surface
                        Text(spectatingText)
                            .font(.caption.bold())
                            .foregroundColor(Theme.teamA)
                            // VoiceOver's way to an avatar tap: watch a seat's hand
                            .accessibilityActions {
                                ForEach(ShoulderRules.watchableSeats(gameState.state), id: \.self) { pos in
                                    Button("Watch \(ShoulderRules.possessive(gameState.players.ownerName(pos))) hand") {
                                        gameState.apply(.local(.watchSeat(pos)))
                                    }
                                }
                            }
                    }
                    // one Exit: the corner / vertical-bar Leave reads "Exit" during play and
                    // the game-end modal has its own Return; the pill keeps one only when neither shows
                    if pillShowsExit {
                        Button(action: { ChatEmitter.sendMessage("/leave") }) {
                            Text("Exit")
                                .font(.caption.bold())
                                .padding(.horizontal, Theme.Space.s3)
                                .padding(.vertical, Theme.Space.s1)
                                .secondaryButtonStyle()
                        }
                        .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
                    }
                }
                .padding(.horizontal, Theme.Space.s4)
                .padding(.vertical, Theme.Space.s2)
                .background(Theme.surface.opacity(0.95))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(Theme.teamA, lineWidth: 1))
                .cornerRadius(Theme.Radius.md)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { pillHeight = $0 }
                .shoulderBadgeProbe("pill")
                .padding(.bottom, Theme.Space.s3)
            }
        } else if gameState.isLazy {
            // a bot plays my seat: "Take back control" right under my hand, in the bottom pill's
            // slot (TableLayout keeps my hand, my seat's row and the bid band above it)
            VStack {
                Spacer()
                TakeBackPill(showsButton: gameState.showsTakeBack, waiting: gameState.takeBackSent,
                             held: gameState.takeBackHeld, action: takeBack)
                    .padding(.horizontal, Theme.Space.s3 + max(paneSafeArea.left, paneSafeArea.right))
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { pillHeight = $0 }
                    #if DEBUG
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { r in
                        if UIFixture.isActive { TableDebugProbe.shared.takeBackFrame = r }
                    }
                    .onChange(of: "button=\(gameState.showsTakeBack ? 1 : 0) waiting=\(gameState.takeBackSent ? 1 : 0) held=\(gameState.takeBackHeld ? 1 : 0)", initial: true) { _, t in
                        if UIFixture.isActive { TableDebugProbe.shared.takeBackState = t }
                    }
                    .onDisappear { if UIFixture.isActive { TableDebugProbe.shared.takeBackState = "-" } }
                    #endif
                    .padding(.bottom, Theme.Space.s3)
            }
        }
    }

    #if os(macOS)
    /// Where `name`'s profile popover points: the seat showing it now, the watching pill, or
    /// the pane's centre (`SeatProfileSpot.spot`).
    private func seatSpot(for name: String) -> SeatProfileSpot {
        SeatProfileSpot.spot(for: name, opponents: TableRenderModel(gameState.state).opponents,
                             watchedOwner: gameState.watchedName)
    }

    /// The seat profile for the felt's popover (`onFelt`) or the pill's, nil while the other
    /// shows it; closing it clears it.
    private func seatPopoverItem(onFelt: Bool) -> Binding<ProfileTarget?> {
        Binding(get: {
            guard let t = seatProfile, seatSpot(for: t.username).onFelt == onFelt else { return nil }
            return t
        }, set: { new in
            if new == nil, let t = seatProfile, seatSpot(for: t.username).onFelt == onFelt { seatProfile = nil }
        })
    }
    #endif

    /// The watching pill (ShoulderViews.swift): the watched player's name opens their profile
    /// (the bottom seat has no avatar on the felt), Table view goes back to the plain view.
    private func watchingPill(_ w: Int) -> some View {
        let seat = gameState.players.seats[w]
        // the owner rule: a lazy seat's owner, never the bot playing it (the avatar shows the bot)
        let name = gameState.players.ownerName(w)
        let s = gameState.state
        let others = ShoulderRules.watchableSeats(s).filter { $0 != w }.map { (position: $0, name: gameState.players.ownerName($0)) }
        return WatchingPill(player: name, pictureKey: seat.flatMap { $0.avatarUrl ?? $0.pic.string }, paused: gameState.watchPaused,
                            speaking: watchedSpeaking, isTurn: gameState.currentTurn == w && !gameState.watchPaused,
                            badge: SeatBadge.of(seat), position: w, badgePop: gameState.badgePops[w] ?? 0, others: others,
                            onProfile: { SeatTaps.subject.send(name) },
                            onTableView: {
                                gameState.apply(.local(.watchTableView))
                                HapticManager.selection()
                            },
                            onWatch: { gameState.apply(.local(.watchSeat($0))) })
    }

    private func handleLeaveTapped() {
        if isPureSpectator {
            // Spectators just exit — nothing to confirm
            ChatEmitter.sendMessage("/leave")
        } else {
            gameState.apply(.local(.leaveAsked))
            runLeave(leaveFlow.tapped(check: gameState.players.leaveCheck))
        }
    }

    /// Leave from UnreadableTableView. Confirmed like any Leave, with the hedged message (the
    /// exact outcome reads seats this table may not have); a pure spectator just exits. The
    /// server's leftGame navigates as for any Leave; if none comes (the server no longer has
    /// us in a game) and no snapshot or reset has landed since, the app leaves on its own.
    private func leaveUnreadableTable() {
        let leave = {
            let resets = gameState.sceneResets
            ChatEmitter.sendMessage("/leave")
            DispatchQueue.main.asyncAfter(deadline: .now() + UnreadableTableLeave.fallback) {
                guard appState.screen == .game, gameState.sceneResets == resets else { return }
                GameSocketHandler.leaveTable(gameState: gameState, appState: appState, tournamentId: gameState.tournamentId)
            }
        }
        if isPureSpectator { return leave() }
        // an alert already up (a Leave opened before the trouble) sits above this view and asks the same
        let shown = leaveAlert.present(message: UnreadableTableLeave.message(inTournament: gameState.tournamentId != nil)) { answer in
            if answer == .confirm { leave() }
            // a Cmd-W / Cmd-Q made while this alert was up is answered by it (never left waiting
            // for a later Exit, which would then quit or close)
            answerWindowLeave(answer == .confirm)
        }
        // no window to ask on (an alert already up answers for itself): a waiting Cmd-W / Cmd-Q keeps the window
        if !shown && !leaveAlert.isUp { answerWindowLeave(false) }
    }

    /// Cmd-W or Cmd-Q at the table (SeatedLeave): a seat's Leave, as the Exit button's; a pure
    /// spectator closes and quits at once (false).
    private func askLeaveForWindow(_ answered: @escaping @MainActor (Bool) -> Void) -> Bool {
        guard !isPureSpectator else { return false }
        windowLeaveAnswer = answered
        if !leaveAlert.isUp { handleLeaveTapped() }
        return true
    }

    private func answerWindowLeave(_ exit: Bool) {
        guard let answer = windowLeaveAnswer else { return }
        windowLeaveAnswer = nil
        answer(exit)
    }

    /// Carries out a LeaveAlertFlow step.
    private func runLeave(_ step: LeaveAlertFlow.Step) {
        switch step {
        case .none:
            break
        case .present:
            guard !leaveAlert.isUp else { return }
            let outcome = gameState.leaveOutcome
            leaveFlow.presented(outcome)
            // the server's outcome: a bot keeps my seat, or (no other owner) the game ends;
            // hedged until Leave's snapshot settles owners who may have left unannounced
            let shown = leaveAlert.present(message: outcome.alertMessage) { answer in
                if answer == .confirm { ChatEmitter.sendMessage("/leave") }
                answerWindowLeave(answer == .confirm)
                leaveAlertGone()
            }
            // no window to ask on: a waiting Cmd-W / Cmd-Q keeps the window (Cancel)
            guard shown else { answerWindowLeave(false); leaveAlertGone(); return }
            #if DEBUG
            UIFixture.leaveAlertPresented(gameState)
            #endif
        case .wait(let n):
            DispatchQueue.main.asyncAfter(deadline: .now() + LeaveAlertFlow.timeout) { runLeave(leaveFlow.timedOut(wait: n)) }
        case .close:
            // reopens from UIKit's dismissal completion, never over the closing alert
            leaveAlert.close { leaveAlertGone() }
        }
    }

    /// The Leave alert is gone (a button, or the flow's close finished): reopen, or end Leave.
    private func leaveAlertGone() {
        let (next, ends) = leaveFlow.dismissed(check: gameState.players.leaveCheck)
        if ends { gameState.apply(.local(.leaveClosed)) }
        runLeave(next)
    }
}

/// Where the /help card goes (pure, pane points): centred on my hand, at most `maxWidth` wide
/// (and never under `minWidth` while the pane allows), kept 16 pt off the pane's safe sides; its
/// box runs from `top` (under the score bar) down to just above what it keeps clear of
/// (`Keeps`), the card at the box's bottom.
enum AssistLayout {
    static let maxWidth: CGFloat = 380
    static let minWidth: CGFloat = 240
    static let gap: CGFloat = 6
    /// The advice's headline (AssistCardView): where a short column scrolls to, so the advice's
    /// chip and headline are always in sight, with the tip above it (bottom first: its Keep /
    /// Turn off) as far as the room goes.
    static let adviceHeadId = "assistAdviceHead"
    /// The short column's scroll view (where its tip reports its frame: the pinned title row).
    static let scrollSpace = "assistScroll"
    static let askSize: CGFloat = 36
    /// The least box worth lifting the card into to clear my seat's row (a headline and a line;
    /// the card scrolls inside): with less room it keeps the hand's anchor.
    static let minRoom: CGFloat = 96
    /// The least room a cap below the side seats leaves the cards (a tip's title and a few
    /// lines, the advice's chip and headline): with less (a phone in portrait) the column may
    /// cover them rather than hide the tip.
    static let sideRoom: CGFloat = 160

    /// What the card keeps clear of, in the pane's points.
    struct Keeps: Equatable {
        /// The top of my lifted hand, or of the bid panel's band while I bid.
        var anchor: CGFloat
        /// My bid clock's pill on the bid panel's edge (it hangs above the band).
        var clock: CGRect?
        /// My seat's row (HSI, the voice button, my pips), just above my hand on my play turn.
        var seatRow: CGRect?
        /// The fold (none when the layout ignored it): in a tabletop pose the card stays in
        /// the lower half, with the hand and the bid panel.
        var fold: CGRect?
        /// The lightbulb while it shows (only with the tutorial's tips or chip: the /help card
        /// hides it): under the column's span, the column's bottom goes above it.
        var ask: CGRect? = nil
        /// A watcher's eye and mic (TableLayout.watcherCluster): the column narrows beside it
        /// where that leaves `minWidth` (it sits at a pane edge), else it ends above it, else
        /// starts below it. Never the column's bottom pushed up over a short room by it alone:
        /// the advice's chip and headline stay in sight (`showAdviceHead`).
        var cluster: CGRect? = nil
        /// Exit and the game log's button under the score bar: where the column spans one, its
        /// box starts below it (the buttons stay in reach and readable).
        var corners: [CGRect] = []
        /// The seat across the table (the partner): its avatar and name ("seat<n>"), bid bubble
        /// ("bubble<n>") and dealer button ("dealer<n>"). Where the column spans one, its box
        /// starts below it while that leaves the cards `minRoom` (the web's assistRoomTop): the
        /// tips and the advice never cover the partner's avatar or bid.
        var seats: [String: CGRect] = [:]
        /// The side seats' parts (same keys). Where the column crosses one, it narrows to the
        /// room between them (at least `minWidth`), else its box starts below them while that
        /// leaves the cards `sideRoom`; else (a phone in portrait: the side seats are level with
        /// the only room above the bid panel) it may cover them, as the room for a tip and the
        /// advice comes first.
        var sides: [String: CGRect] = [:]

        /// Every other seat's part, the side seats' as "side.<key>" (the probe's "seats=").
        var seatProbe: [String: CGRect] {
            var out = seats
            for (k, v) in sides { out["side." + k] = v }
            return out
        }

        /// For the fixture probe "table.assist" (the card's frame against these; the other
        /// seats are its "seats=" part).
        var probe: [String: CGRect] {
            var out: [String: CGRect] = [:]
            if let clock { out["bidClock"] = clock }
            if let seatRow { out["seatRow"] = seatRow }
            if let fold { out["fold"] = fold }
            if let ask { out["ask"] = ask }
            if let cluster { out["cluster"] = cluster }
            return out
        }
    }

    /// `foot`: what the column holds under its cards (nothing today: the tutorial's chip went
    /// with build 29), so a
    /// seat's cap leaves the cards themselves `minRoom`.
    static func frame(paneWidth: CGFloat, handMidX: CGFloat, handWidth: CGFloat, top: CGFloat, keeps: Keeps,
                      safeLeft: CGFloat = 0, safeRight: CGFloat = 0, foot: CGFloat = 0) -> CGRect {
        var top = top
        var bottom = keeps.anchor
        if let c = keeps.clock { bottom = min(bottom, c.minY) }
        // a tabletop fold (wider than tall) above the anchor: the box starts under it
        if let f = keeps.fold, f.width > f.height, f.maxY <= bottom { top = max(top, f.maxY + gap) }
        let lo = safeLeft + Theme.Space.s4, hi = paneWidth - safeRight - Theme.Space.s4
        let room = max(0, hi - lo)
        var width = min(room, min(maxWidth, max(minWidth, handWidth)))
        var x = min(max(handMidX - width / 2, lo), hi - width)
        for c in keeps.corners where c.minX < x + width && c.maxX > x && c.maxY > top && c.maxY + gap < bottom {
            top = c.maxY + gap
        }
        // my seat's row under the card's span (not one above the box, beside the trick cards
        // in a tabletop pose): the card's bottom goes above it while that leaves room
        if let r = keeps.seatRow, r.minX < x + width, r.maxX > x, r.maxY > top, r.minY < bottom,
           r.minY - gap - top >= minRoom {
            bottom = r.minY
        }
        // the lightbulb under the column's span (my play turn's at my hand's right end, my bid
        // turn's on the bid panel's corner): above it, as the countdown
        if let a = keeps.ask, a.minX < x + width, a.maxX > x, a.minY < bottom { bottom = min(bottom, a.minY) }
        func crosses(_ s: CGRect) -> Bool { s.minX < x + width && s.maxX > x && s.minY < bottom && s.maxY > top }
        // a watcher's eye and mic (TableLayout.watcherCluster), before the seats: beside it where
        // that leaves minWidth, else the larger of the room above and below it (the seats' rules
        // then work inside that room)
        var bandL = lo, bandR = hi
        if let c = keeps.cluster, crosses(c) {
            let l = c.midX >= handMidX ? lo : max(lo, c.maxX + gap)
            let r = c.midX >= handMidX ? min(hi, c.minX - gap) : hi
            if r - l >= minWidth {
                width = min(width, r - l)
                x = min(max(handMidX - width / 2, l), r - width)
                bandL = l; bandR = r
            } else if c.minY - top >= bottom - c.maxY {
                bottom = min(bottom, c.minY)
            } else {
                top = max(top, c.maxY + gap)
            }
        }
        // the seat across (the partner's avatar above the bid panel or my hand) under the
        // column's span: its top goes below it, while that leaves the cards minRoom
        for s in keeps.seats.values where crosses(s) {
            let below = s.maxY + gap
            if below > top, bottom - gap - foot - below >= minRoom { top = below }
        }
        // the side seats beside the box: between them where that leaves minWidth (the iPhone
        // Duo open above my hand), else below them where that leaves sideRoom
        let level = keeps.sides.values.filter { $0.maxY > top && $0.minY < bottom }
        if level.contains(where: crosses) {
            var l = bandL, r = bandR
            for s in level {
                if s.maxX <= handMidX { l = max(l, s.maxX + gap) } else if s.minX >= handMidX { r = min(r, s.minX - gap) }
            }
            if r - l >= minWidth {
                width = min(width, r - l)
                x = min(max(handMidX - width / 2, l), r - width)
            }
        }
        // below every side seat's part it crosses (all of them, or none: a cap below one part
        // that leaves another under the cards clears nothing)
        let crossing = keeps.sides.values.filter(crosses)
        if let lowest = crossing.map(\.maxY).max(), bottom - gap - foot - (lowest + gap) >= sideRoom {
            top = max(top, lowest + gap)
        }
        let height = max(0, bottom - gap - top)
        return CGRect(x: x, y: top, width: width, height: height)
    }
}

/// HSI's slot in my seat's row (TableLayout.hsiSize wide, the badge leading-aligned in it), so
/// the voice button after it (`.row`, `.compact`) never moves with the text's width; with no
/// reading the slot stays empty.
struct SeatRowHSISlot: View {
    let reading: HSIBadge.Reading?
    /// The table's zoom: the slot is hsiSize.width scene units (the badge's type stays Dynamic Type).
    var zoom: CGFloat = 1

    var body: some View {
        if let reading {
            HSIBadge(reading: reading).frame(width: TableLayout.hsiSize.width * zoom, alignment: .leading)
        } else {
            Color.clear.frame(width: TableLayout.hsiSize.width * zoom, height: 1).accessibilityHidden(true)
        }
    }
}

/// "HSI 119.2", 11 pt monospaced, in my seat's row beside the voice button (TableLayout.hsiSize
/// is its largest): the web's HSI box (on the seat-plate glass). `.panel` is the same text
/// inside the bid panel (no box: the panel is the surface, and a box there would read as one
/// more button). The value reads red (weak) through yellow to green (strong), HSIScale.color;
/// a live deal's "HSI --" (`.pending`, until HSIScale.revealDelay after it) is text.secondary,
/// as wide as a three-digit value so nothing moves when the value comes. VoiceOver reads
/// "Hand strength index 119.2" ("Hand strength index pending").
struct HSIBadge: View {
    enum Style { case table, panel }
    /// The value, or `.pending` while a live deal holds it (GameState.myHSIReading).
    enum Reading: Equatable {
        case pending
        case value(Double)
    }
    let reading: Reading
    var style: Style = .table

    init(reading: Reading, style: Style = .table) {
        self.reading = reading
        self.style = style
    }

    init(value: Double, style: Style = .table) {
        self.init(reading: .value(value), style: style)
    }

    /// "HSI 119.2".
    static func text(_ value: Double) -> String { "HSI \(String(format: "%.1f", value))" }
    /// "HSI --": a live deal's, until its value shows (the web's "HSI: --").
    static let pendingText = "HSI --"
    /// The pending badge's width: a three-digit value's (the commonest; monospaced digits).
    static let pendingWidthTemplate = "HSI 000.0"
    /// "Hand strength index 119.2" (VoiceOver: "HSI" is not a word).
    static func spoken(_ value: Double) -> String { "Hand strength index \(String(format: "%.1f", value))" }
    static let pendingSpoken = "Hand strength index pending"

    static func text(_ reading: Reading) -> String {
        switch reading {
        case .pending: return pendingText
        case .value(let v): return text(v)
        }
    }

    static func spoken(_ reading: Reading) -> String {
        switch reading {
        case .pending: return pendingSpoken
        case .value(let v): return spoken(v)
        }
    }

    /// The text's colour: HSIScale's for a value, text.secondary for "HSI --".
    static func color(_ reading: Reading) -> ThemeColor {
        switch reading {
        case .pending: return Theme.Palette.Text.secondary
        case .value(let v): return HSIScale.color(v)
        }
    }

    var body: some View {
        label
            .font(.caption2.monospaced())
            .dynamicTypeSize(...DynamicTypeSize.large)  // the row's HSI slot (and the panel's row) is sized for 11 pt
            .foregroundColor(Self.color(reading).color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(style == .table ? Theme.Palette.Surface.s2.opacity(0.86).color : Color.clear)
            .cornerRadius(Theme.Radius.sm)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.sm)
                    .stroke(style == .table ? Theme.inputBorder : Color.clear, lineWidth: 1)
            )
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.spoken(reading))
            .accessibilityIdentifier(style == .table ? "hsi" : "bidOverlay.hsi")
    }

    @ViewBuilder
    private var label: some View {
        switch reading {
        case .value(let v):
            Text(Self.text(v)).latinLines()
        case .pending:
            Text(Self.pendingWidthTemplate).latinLines().hidden()
                .overlay(alignment: .leading) { Text(Self.pendingText).latinLines() }
        }
    }
}

/// Tells the voice gate who is at the table (VoiceCompany.tableScreen): seat owners not gone,
/// spectators (only at a game this socket got voiceSettings for); while this table's SFU room
/// holds me (a tournament's), exactly that room's members; and on a play-again score screen the
/// reopened lobby's members.
/// Draws nothing.
private struct TableVoiceCompany: View {
    @EnvironmentObject var gameState: GameState
    @EnvironmentObject var appState: AppState
    @ObservedObject private var voice = VoiceChatManager.shared
    let lobby: LobbyState?

    var body: some View {
        let spectators = VoiceCompany.spectatorsInVoice(gameId: gameState.gameId, casualVoiceGameId: voice.casualVoiceGameId)
        let sfuMembers = gameState.gameId != nil && gameState.gameId == voice.sfuTableGameId ? voice.sfuMemberNames : nil
        let noPlace = VoiceCompany.watchesWithoutVoice(isLazy: gameState.isLazy, settings: voice.settings)
        if let lobby {
            Observed(lobby: lobby, gameState: gameState, appState: appState, spectators: spectators, sfuMembers: sfuMembers,
                     noPlace: noPlace, rooms: rooms)
        } else {
            report(VoiceCompany.table(gameState.players, seats: gameState.table.seats, me: me, spectators: spectators,
                                      sfuMembers: sfuMembers, noPlace: noPlace))
        }
    }

    private var me: String? { gameState.username ?? SocketService.shared.authState?.username }
    private var rooms: Int { voice.roomChanges }

    /// The onChange key: a room change clears the gate's words, so the company is told again after
    /// one even when it reads the same (a watcher seated at their next table with this screen up).
    private struct Word: Equatable {
        var room: Int
        var company: Bool?
    }

    /// Only while the table is the screen: fading out, its room is the next screen's to tell about.
    static func tell(_ company: Bool?, on screen: AppState.Screen) {
        guard screen == .game else { return }
        VoiceChatManager.shared.setCompany(company, from: .table)
    }

    private func report(_ company: Bool?) -> some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: Word(room: rooms, company: company), initial: true) { _, w in TableVoiceCompany.tell(w.company, on: appState.screen) }
    }

    private struct Observed: View {
        @ObservedObject var lobby: LobbyState
        @ObservedObject var gameState: GameState
        let appState: AppState
        let spectators: Bool
        let sfuMembers: [String]?
        let noPlace: Bool
        let rooms: Int

        var body: some View {
            let me = gameState.username ?? SocketService.shared.authState?.username
            let company = VoiceCompany.tableScreen(gameState.players, seats: gameState.table.seats, gameId: gameState.gameId,
                                                   returnFromGameId: lobby.returnFromGameId, lobbyId: lobby.lobbyId,
                                                   lobbyPlayers: lobby.players, me: me, spectators: spectators,
                                                   sfuMembers: sfuMembers, noPlace: noPlace)
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .onChange(of: Word(room: rooms, company: company), initial: true) { _, w in TableVoiceCompany.tell(w.company, on: appState.screen) }
        }
    }
}

private extension View {
    /// A toolbar item's tooltip on the Mac (`.help`); nothing on iOS, where the Duo bar's items
    /// keep their labels and hints exactly as they were.
    @ViewBuilder func macHelp(_ text: String) -> some View {
        #if os(macOS)
        help(text)
        #else
        self
        #endif
    }
}
