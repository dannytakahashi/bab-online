import SwiftUI

/// The tournament lobby (owner 2026-11-26 layout): the header (as the game lobby's: Leave, a back
/// chevron and its word, on the leading side, then the title, round line and count, the mic and the
/// host's End Tournament on the trailing side; the host's Rounds picker in the lobby phase), the
/// players and standings, the chat, then ONE action slot at the bottom (TournamentLobbySlot: Ready
/// / Unready, or the host's Begin). Where the system shows the vertical bar (the iPhone Duo), Leave
/// / End Tournament (or the complete phase's Main Room) are toolbar items in that column
/// (VerticalBarHost), laid out as the game lobby's bar: Leave (its back chevron) alone in the top
/// pill, End Tournament in its own pill under it.
struct TournamentLobbyView: View {
    var body: some View {
        VerticalBarHost { TournamentLobbyScreen(bar: $0) }
    }

    /// The Mac's standings column beside the players, for `content` points of window left of the
    /// chat inspector: 45% (the iPad's right column) but never narrower than a phone's 340 pt, so
    /// the scoreboard's names fit, and never leaving the players under 320 pt. At the 960 pt
    /// minimum window with a 300 pt inspector (660 pt): 340; at 1180 (880): 396. Pure; read only
    /// on the Mac.
    static func macStandingsWidth(_ content: CGFloat) -> CGFloat {
        max(0, min(content - 320, max(340, content * 0.45)))
    }
}

private struct TournamentLobbyScreen: View {
    let bar: VerticalBarContext

    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var tournamentState: TournamentState
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Bumped by every hinge change so the fold is read again at the same size.
    @State private var hingeTick = 0
    @ObservedObject private var socketService = SocketService.shared
    @ObservedObject private var voiceManager = VoiceChatManager.shared
    @State private var showVoicePanel = false
    /// Cut for a buck's screen state (iOS 1.2.7 (41)): one for both halves of a tabletop layout.
    @StateObject private var cutModel = CutScreenModel()
    /// The compact cut's chat drawer, and how many lines it had when last closed.
    @State private var showsCutChat = false
    @State private var cutChatSeen = 0
    /// Leave / End Tournament / Stop Watching's confirmation (a UIKit alert on iOS, an NSAlert
    /// sheet on macOS: LeaveAlertPresenter says why), and the choice it confirms while it is up.
    @State private var confirmAlert = LeaveAlertPresenter()
    @State private var confirming: TournamentLobbyMenu.Item?
    /// The host's rename (TournamentRenameAlert).
    @State private var renaming = false

    /// Cut for a buck is on and this app has its state (phase 'cut', the cap sent).
    private var showsCut: Bool { tournamentState.isCutPhase && tournamentState.cut != nil }
    /// The tournament is over: the final results in the lobby itself, with the chat and voice.
    private var showsFinal: Bool { tournamentState.phase == "complete" }

    /// The header's mic: voice is on (iOS 1.2.6, the tournament room; fixture mode: `-uiVoice
    /// YES`), as the game lobby's header mic.
    private var showsMic: Bool {
        #if DEBUG
        voiceManager.isActive || UIFixture.showsVoiceButton
        #else
        voiceManager.isActive
        #endif
    }

    /// The server announced another member in the tournament room (no voice alone;
    /// TournamentVoice).
    private var voiceCompany: TournamentVoice.LobbyWord {
        TournamentVoice.lobbyWord(voiceManager, me: authState.username)
    }

    /// Ready, Begin and End Tournament wait for the session and for the restore's joinTournament
    /// (`TournamentState.rejoiningTournamentId`: this socket is not a member until it is
    /// answered). Leave never waits (during the re-entry it is `TournamentRejoin.abandon`).
    private var canSendTournamentActions: Bool {
        socketService.canSendMainRoomActions && tournamentState.rejoiningTournamentId == nil
    }

    /// The old socket's flag means nothing while the re-entry waits: it comes back as a new
    /// member, not ready (tournamentJoined then sets the server's flag).
    private var showsReady: Bool {
        tournamentState.isReady && tournamentState.rejoiningTournamentId == nil
    }

    var body: some View {
        ZStack {
            #if os(macOS)
            // the Mac's lobby is a grouped Form on the window's own background; the cut and the
            // results keep their felt
            if showsCut || showsFinal { Theme.background.ignoresSafeArea() }
            #else
            Theme.background.ignoresSafeArea()
            #endif

            // measures the room above the keyboard for the compact layout (draws
            // nothing; compact only: in the wide layout this extra layer changed
            // a few pixels of the status bar and the home indicator)
            if hSizeClass != .regular {
                Color.clear
                    .allowsHitTesting(false)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { visibleHeight = $0 }
            }

            // Two branches on purpose (their children differ); the chat draft
            // lives in TournamentState, so a size-class change keeps it.
            // Compact ignores the keyboard (it lays the keyboard out itself).
            GeometryReader { geo in
                let _ = hingeTick  // re-read the fold after a hinge change
                #if os(macOS)
                // the Mac (no fold; always regular): the chat is the window's inspector, so no
                // layout here holds a second chat
                macColumns(width: geo.size.width)
                #else
                let top = TopBand.read(geo, pills: !bar.usesVerticalBar && !typeSize.isAccessibilitySize, wide: hSizeClass == .regular)
                if showsCut, let fold = Self.tabletopFold(geo) {
                    cutTabletop(fold: fold, top: top)
                } else if hSizeClass == .regular {
                    // Regular width (iPad, the open Duo): side by side, as the main room.
                    // Both columns end at the keyboard's top (the keyboard safe area): the
                    // header stays, the player list scrolls in the room left, and the slot's
                    // button rides above the keyboard with the chat field. Until 2026-12-06
                    // the left column ignored the keyboard, which then covered Ready / Begin
                    // and took the tap (a player's iPad report; LobbyKeyboardReadyUITests).
                    // In book pose the left column ends at the hinge, which divides them.
                    let hinge = FoldReader.bookHinge(geo)
                    HStack(spacing: 0) {
                        leftPanel(top)
                            .frame(width: hinge?.lowerBound ?? geo.size.width * 0.55)
                        if let hinge {
                            Color.clear.frame(width: hinge.upperBound - hinge.lowerBound)
                        } else {
                            ColumnSeparator()
                        }
                        rightPanel(top)
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    compactLayout(height: geo.size.height, top: top)
                }
                #endif
            }
            .modifier(HingeTick(tick: $hingeTick))
            .ignoresSafeArea(.keyboard, edges: hSizeClass == .regular ? [] : .bottom)
        }
        #if os(iOS)
        .onTapGesture {
            Keyboard.dismiss()
        }
        #endif
        // the Mac: the tournament chat in the window's inspector, outside the tap that resigns
        // the field (iOS: nothing; the chat is in the layouts above)
        .macChatInspector(.tournament, room: tournamentState.tournamentId, messages: tournamentState.messages,
                          me: authState.username) {
            TournamentChatView(inspectorHeader: true)
        }
        .verticalBarChrome(bar, showsBarControls: bar.usesVerticalBar)
        .toolbar {
            #if os(iOS)
            if bar.usesSystemBar {
                if showsFinal {
                    ToolbarItem(placement: .barLeading) {
                        Button(action: returnToMainRoom) {
                            Label("Main Room", systemImage: "chevron.left")
                        }
                    }
                } else {
                    // as the game lobby's bar (owner 2026-11-27): Leave (Stop Watching) its back
                    // chevron alone in the top pill (a leading item), the host's End Tournament in
                    // its own pill under it (a trailing item; TournamentLobbyMenu.side)
                    ForEach(TournamentLobbyMenu.displayOrder(menuEntry), id: \.self) { item in
                        ToolbarItem(placement: TournamentLobbyMenu.side(item) == .leading ? .barLeading : .barTrailing) {
                            entryButton(item)
                                .tint(TournamentLobbyMenu.isDestructiveForEveryone(item) ? Theme.error : nil)
                        }
                    }
                }
            }
            #endif
        }
        #if os(iOS)
        .sideColumn(bar, showsRest: !showsFinal && !TournamentLobbyMenu.items(menuEntry, on: .trailing).isEmpty) {
            if showsFinal {
                Button(action: returnToMainRoom) { Label("Main Room", systemImage: "chevron.left") }
            } else {
                ForEach(TournamentLobbyMenu.items(menuEntry, on: .leading), id: \.self) { entryButton($0) }
            }
        } rest: {
            ForEach(TournamentLobbyMenu.items(menuEntry, on: .trailing), id: \.self) {
                entryButton($0).foregroundStyle(Theme.error)
            }
        }
        #endif
        #if os(macOS)
        // the Mac: Leave / Stop Watching (Main Room on the results), the mic and the host's End
        // Tournament in the window's toolbar (the tournament's name is the window's title)
        .toolbar {
            MacTournamentLobbyToolbar(shows: appState.screen == .tournamentLobby,
                                      back: macBack, end: TournamentLobbyMenu.items(menuEntry, on: .trailing).first,
                                      endEnabled: canSendTournamentActions, showsMic: showsMic,
                                      micHelp: MacLobbyRules.micHelp(listenOnly: voiceManager.isListenOnly, muted: voiceManager.isSelfMuted),
                                      ask: ask, mainRoom: returnToMainRoom, openVoicePanel: { showVoicePanel = true })
        }
        #endif
        // Tournament-room voice (iOS 1.2.6, TournamentVoice): a member wants it here (lobby,
        // between rounds, a round I sit out or whose table finished, the results); it runs,
        // muted at the start, while another member is in the room
        .onChange(of: TournamentVoice.wantsVoice(tournamentState), initial: true) { _, wants in
            if wants { VoiceChatManager.shared.ensureStarted() }
        }
        .onChange(of: voiceCompany, initial: true) { _, word in
            VoiceChatManager.shared.setCompany(word.company, from: .tournament)
        }
        // the open confirmation follows the lobby: its choice gone -> dropped, its consequence
        // changed -> new words in place
        .onChange(of: confirmContext) { _, context in confirmContextChanged(context) }
        .modifier(TournamentRenameAlert(isPresented: $renaming, current: tournamentState.name,
                                        offers: offersRename, canSend: canSendTournamentActions))
        .onDisappear {
            dropConfirm()
            TournamentVoice.lobbyGone(screen: appState.screen, voice: .shared)
        }
        #if DEBUG
        .overlay(alignment: .bottomLeading) {
            if SfuProbeView.isOn { SfuProbeView() }  // live checks only (-sfuProbe YES)
        }
        #endif
        #if os(macOS)
        // the Mac: a popover from the toolbar's mic, not a sheet (VoicePanelPopover+macOS.swift)
        .voicePanelPopoverHost(isPresented: $showVoicePanel)
        #else
        .sheet(isPresented: $showVoicePanel) {
            VoicePanelSheet()
                // medium first, large a drag away: on the open Duo in landscape half height hid the
                // watchers (owner 2026-12-02); macOS sheets ignore both
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        #endif
        .sheet(isPresented: $showsCutChat, onDismiss: { cutChatSeen = tournamentState.messages.count }) {
            TournamentChatView(showsTitle: true)
                .presentationDetents([.medium, .large])
                .sheetClosableOnMac(identifier: "tournamentChat.close")
                .sheetSizedOnMac()
                .presentationBackground(Theme.background)
        }
        // the Mac's Game menu: the slot's Ready / Unready (Cmd-R), Voice Panel…, Leave Tournament… /
        // Stop Watching… (Cmd-Delete; Return to Main Room on the results) and the host's End
        // Tournament…, each through its alert (BABCommands)
        .macCommands(lobby: LobbyCommands(readyTitle: slot?.primary == .unready ? TournamentLobbySlot.Copy.unready : TournamentLobbySlot.Copy.ready,
                                          canReady: canSendTournamentActions && (slot?.primary == .ready || slot?.primary == .unready),
                                          offersAddBot: false, canAddBot: false,
                                          ready: toggleReady, addBot: {},
                                          voicePanel: { showVoicePanel = true },
                                          leave: menuCommand(side: .leading), end: menuCommand(side: .trailing)))
        // Cut for a buck: the screen's own state follows the cut's (verdicts, sounds, the intro)
        .onAppear(perform: attachCut)
        .onChange(of: tournamentState.cut) { old, new in cutModel.update(old: old, new: new) }
        .onChange(of: tournamentState.isSpectator) { _, _ in configureCut() }
        .onChange(of: showsCut) { _, on in if !on { showsCutChat = false } }
        #if DEBUG
        .onAppear { if UIFixture.showsVoicePanel { showVoicePanel = true } }
        #endif
    }

    // MARK: - Wide Layout (regular width)

    /// The header (Leave, title, round) and the buttons stay pinned; the player
    /// list takes the height between them and scrolls when it is longer.
    private func leftPanel(_ top: TopBand = TopBand()) -> some View {
        // At the accessibility sizes the players' screen keeps only the header's controls row fixed
        // and scrolls the title, the round line, the count and the Rounds picker at the top of the
        // players, as the compact layout does: at AX5 the whole header and the slot left the list
        // about 50 pt with the chat keyboard up (the open Duo; LobbyKeyboardReadyUITests)
        let detailsScroll = typeSize.isAccessibilitySize && !showsCut && !showsFinal
        let buttonInset = Self.buttonInset(top)
        return VStack(spacing: 0) {
            #if os(iOS)
            header(scrollsDetails: detailsScroll, top: top)
                .fixedSize(horizontal: false, vertical: true)
            #endif
            if showsCut {
                CutForABuckView(model: cutModel)
                    .frame(maxHeight: .infinity)
            } else if showsFinal {
                ScrollView {
                    TournamentFinalView().padding(.vertical, Theme.Space.s3)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: .infinity, alignment: .top)
                finalButtons.padding(.horizontal, buttonInset)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        #if os(iOS)
                        if detailsScroll { headerDetails }
                        #endif
                        TournamentPlayerListView(myMark: myMark, showsCount: top.mode != .header)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: .infinity, alignment: .top)
                bottomButtons.padding(.horizontal, buttonInset)
            }
        }
    }

    /// Under top pills the buttons end where the rows do.
    private static func buttonInset(_ top: TopBand) -> CGFloat { top.mode == .header ? 0 : TopPills.edge - Theme.Space.s3 }

    /// The left column's header above its rule (header()): the chat's title row is as tall.
    @State private var wideHeaderHeight: CGFloat = 0

    /// The chat's minimum in the right column; the scoreboard and the active
    /// tables above it scroll inside the rest when they are taller.
    private static let chatMinHeight: CGFloat = 240

    /// The scoreboard (once there are scores), the pairings (once a round is planned) and the
    /// active tables (while a round is in play), else nothing: the chat then takes the whole column.
    private var hasStandings: Bool {
        // the cut and the final results show their own standings on the left
        !showsCut && !showsFinal && (!tournamentState.scoreboard.isEmpty
            || TournamentPairingRules.hasPairings(tournamentState.pairings)
            || (tournamentState.phase == "round_active" && tournamentState.activeGames.contains { $0.status == "active" }))
    }

    /// The scoreboard and the active tables on top, sized to their content (they
    /// scroll when that leaves the chat less than its minimum, e.g. with the
    /// keyboard up); the chat fills the rest of the column.
    private func rightPanel(_ top: TopBand) -> some View {
        CappedAboveChat(showsTop: hasStandings, chatMin: { _ in Self.chatMinHeight }) {
            VStack(spacing: Theme.Space.s3) {
                TournamentScoreboardView()
                TournamentPairingsView()
                TournamentActiveGamesView()
            }
            .padding(.vertical, Theme.Space.s3)
        } chat: {
            TournamentChatView(showsTitle: true, titleHeight: hasStandings ? nil : wideHeaderHeight, top: hasStandings ? TopBand() : top)
        }
    }

    #if os(macOS)
    /// The Mac: the chat is the window's inspector (macChatInspector); the content is the left panel
    /// and, once there are standings, the standings column beside it (`macStandingsWidth`). The
    /// players alone are a centred column of at most 640 pt; the cut and the results take the width.
    private func macColumns(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Group {
                if showsCut || showsFinal {
                    leftPanel()
                } else {
                    MacTournamentLobbyForm(slot: slot, myMark: myMark, canSend: canSendTournamentActions,
                                           showsRoundsPicker: showsRoundsPicker, roundLine: roundIndicator,
                                           toggleReady: toggleReady, begin: beginRound, join: joinLate,
                                           rename: offersRename ? { renaming = true } : nil)
                }
            }
                .frame(maxWidth: hasStandings || showsCut || showsFinal ? .infinity : MacChatInspectorPlace.contentColumnMaxWidth)
                .frame(maxWidth: .infinity)
            if hasStandings {
                Divider().background(Theme.inputBorder)
                ScrollView {
                    VStack(spacing: Theme.Space.s3) {
                        TournamentScoreboardView()
                        TournamentPairingsView()
                        TournamentActiveGamesView()
                    }
                    .padding(.vertical, Theme.Space.s3)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: TournamentLobbyView.macStandingsWidth(width))
            }
        }
    }

    /// The toolbar's back item: Main Room on the results, else Leave / Stop Watching.
    private var macBack: MacTournamentLobbyToolbar.Back {
        if showsFinal { return .mainRoom }
        if let item = TournamentLobbyMenu.items(menuEntry, on: .leading).first { return .item(item) }
        return .none
    }
    #endif

    // MARK: - Compact Layout (phones, the closed Duo)

    /// Compact: the chat keeps 55% of the height between the header and the
    /// buttons, at most 220 pt (closed Duo, iPhone 17 / 17e portrait: 220 pt;
    /// a short window, e.g. 250 pt between them: 137, the players ~113), so
    /// neither part collapses.
    private static func compactChatMin(_ height: CGFloat) -> CGFloat { min(220, height * 0.55) }
    /// Below this height between the header and pinned buttons (a short compact
    /// window, accessibility text sizes with the header's Rounds picker) the
    /// buttons scroll with the players instead, so the chat field keeps its room.
    private static let compactMinMiddle: CGFloat = 200
    /// Measured: the height above the keyboard (the screen's keyboard-aware
    /// safe area), the header's and the buttons' heights.
    @State private var visibleHeight: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var buttonsHeight: CGFloat = 0
    /// The slot's button alone (without its caption): whether the slot is pinned is decided by the
    /// button, so a caption that comes with Unready never unpins it (the button would jump into
    /// the scrolling players; owner 2026-11-28, the button stays put).
    @State private var anchorHeight: CGFloat = 0
    /// When Join / Take a Bot's Seat was last sent (`joinLate`).
    @State private var joinSentAt: Date?

    /// Header, then the players, scoreboard and active tables (sized to their
    /// content, scrolling once that would leave the chat less than its minimum),
    /// then the chat filling the rest with its field always on screen, then the
    /// buttons. `height` ignores the keyboard: with the keyboard up the chat
    /// ends at the keyboard's top (the top part shrinks) and the keyboard
    /// covers the buttons, as in Messages.
    ///
    /// At the accessibility sizes only the header's controls row stays fixed; the title, round
    /// line, count and the host's Rounds picker scroll at the top of the players (review of PR
    /// #430: at AX5 on an iPhone 17 the header took about half the screen, so the short-space
    /// rule unpinned Begin / Ready, which then scrolled in a strip one row tall).
    private func compactLayout(height: CGFloat, top: TopBand) -> some View {
        // pinned until measured, so the first frame does not move them
        let slotHeight = slot == nil ? buttonsHeight : anchorHeight + 2 * Theme.Space.s2
        let pinned = headerHeight == 0 || height - headerHeight - slotHeight >= Self.compactMinMiddle
        let keyboard = visibleHeight > 0 ? max(0, height - visibleHeight) : 0
        let detailsScroll = typeSize.isAccessibilitySize
        if showsCut { return AnyView(compactCut(top)) }
        if showsFinal { return AnyView(compactFinal(keyboard: keyboard, top: top)) }
        return AnyView(VStack(spacing: 0) {
            header(scrollsDetails: detailsScroll, top: top)
                // never squeezed under its content (a wrapped round line and the voice-full
                // notice at AX5 ran over the divider): the players and chat give the room
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { headerHeight = $0 }
                .zIndex(1)  // the voice panel tip hangs over what follows
            CappedAboveChat(chatMin: Self.compactChatMin) {
                VStack(spacing: Theme.Space.s4) {
                    if detailsScroll { headerDetails }
                    TournamentPlayerListView(myMark: myMark, showsCount: top.mode != .header)
                    TournamentScoreboardView()
                    TournamentPairingsView()
                    TournamentActiveGamesView()
                    if !pinned { measuredButtons.padding(.horizontal, Self.buttonInset(top)) }
                }
                .padding(.bottom, Theme.Space.s2)
            } chat: {
                TournamentChatView(top: top)
            }
            .padding(.bottom, max(0, keyboard - (pinned ? buttonsHeight : 0)))
            if pinned { measuredButtons.padding(.horizontal, Self.buttonInset(top)) }
        })
    }

    // MARK: - Cut for a buck and the final results (iOS 1.2.7 (41))

    /// A compact cut: the stage takes the screen; the chat is a drawer ("Chat (3)").
    private func compactCut(_ top: TopBand) -> some View {
        VStack(spacing: 0) {
            header(top: top)
            CutForABuckView(model: cutModel)
                .frame(maxHeight: .infinity)
            chatDrawerButton
        }
    }

    private var chatDrawerButton: some View {
        let unread = max(0, tournamentState.messages.count - cutChatSeen)
        return Button {
            showsCutChat = true
        } label: {
            HStack {
                Image(systemName: "bubble.left.and.bubble.right.fill").accessibilityHidden(true)
                Text(unread > 0 ? "Chat (\(unread))" : "Chat")
            }
            .font(.subheadline.bold())
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: .infinity, minHeight: Theme.hitTarget)
            .background(Theme.surface)
            .foregroundColor(Theme.textPrimary)
            .cornerRadius(Theme.Radius.md)
        }
        .padding(.horizontal, Theme.Space.s3)
        .padding(.vertical, Theme.Space.s2)
        .accessibilityIdentifier("cut.chat")
    }

    /// The Duo laid flat (tabletop): the ring above the fold; the status, a full-width Draw a card
    /// and the chat below it.
    private func cutTabletop(fold: CGRect, top: TopBand) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header(top: top)
                CutForABuckView(model: cutModel, part: .stage)
                    .frame(maxHeight: .infinity)
            }
            .frame(height: fold.minY)
            Color.clear.frame(height: fold.height)
            VStack(spacing: 0) {
                CutForABuckView(model: cutModel, part: .controls)
                    .fixedSize(horizontal: false, vertical: true)
                TournamentChatView()
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// A horizontal fold that leaves the ring at least 260 pt (the Duo in tabletop pose).
    static func tabletopFold(_ geo: GeometryProxy) -> CGRect? {
        guard let d = FoldReader.division(geo), d.width > d.height, d.minY >= 260, geo.size.height - d.maxY >= 160 else { return nil }
        return d
    }

    /// Compact final results: the card above the chat, Return to Main Room pinned under them.
    private func compactFinal(keyboard: CGFloat, top: TopBand) -> some View {
        VStack(spacing: 0) {
            header(top: top)
            CappedAboveChat(chatMin: Self.compactChatMin) {
                TournamentFinalView().padding(.vertical, Theme.Space.s3)
            } chat: {
                TournamentChatView(top: top)
            }
            .padding(.bottom, max(0, keyboard - buttonsHeight))
            finalButtons.padding(.horizontal, Self.buttonInset(top))
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { buttonsHeight = $0 }
        }
    }

    private var finalButtons: some View {
        #if os(macOS)
        // the Mac: a system push button, the window's default (Return)
        HStack(spacing: Theme.Space.s3) {
            Text(CutCopy.lobbyOpenNote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: returnToMainRoom) {
                Text("Return to Main Room").frame(minWidth: 88)
            }
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("results.return")
            .help("Back to the main room")
        }
        .padding(.horizontal, MacLobbyRules.buttonRowInset)
        .padding(.vertical, Theme.Space.s3)
        #else
        VStack(spacing: Theme.Space.s1) {
            Button(action: returnToMainRoom) {
                Text("Return to Main Room")
                    .font(.body.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.buttonBackground)
                    .foregroundColor(Theme.buttonForeground)
                    .cornerRadius(Theme.Radius.md)
            }
            .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
            .accessibilityIdentifier("results.return")
            .macTooltip("Back to the main room")
            Text(CutCopy.lobbyOpenNote)
                .font(.caption)
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Theme.Space.s3)
        .padding(.vertical, Theme.Space.s2)
        #endif
    }

    private func configureCut() {
        let spectator = tournamentState.isSpectator
        cutModel.me = spectator ? nil : authState.username
        cutModel.spectator = spectator
        cutModel.send = { round, slot in TournamentEmitter.cutForABuckDraw(round: round, slot: slot) }
        cutModel.play = { kind in SoundPlayer.shared.play(kind) }
        cutModel.announce = { text, urgent in
            if urgent { A11y.announceUrgent(text) } else { A11y.announce(text) }
        }
        cutModel.haptic = { kind in
            #if os(iOS)
            switch kind {
            case .light: HapticManager.lightImpact()
            case .warning: HapticManager.warning()
            case .success: HapticManager.success()
            }
            #endif
        }
        #if DEBUG
        UIFixture.configureCut(cutModel, tournament: tournamentState)
        #endif
    }

    private func attachCut() {
        configureCut()
        cutChatSeen = tournamentState.messages.count
        cutModel.attach(tournamentState.cut)
    }

    private var measuredButtons: some View {
        bottomButtons
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { buttonsHeight = $0 }
    }

    // MARK: - Header

    /// The host's Rounds picker shows (the lobby phase only).
    private var showsRoundsPicker: Bool {
        TournamentRounds.showsPicker(phase: tournamentState.phase, isCreator: isCreator,
                                     isSpectator: tournamentState.isSpectator)
    }

    /// The host's pencil shows (the lobby phase only).
    private var offersRename: Bool {
        TournamentRename.offers(phase: tournamentState.phase, isCreator: isCreator,
                                isSpectator: tournamentState.isSpectator)
    }

    private var roundsPicker: some View {
        TournamentRoundsPicker(enabled: canSendTournamentActions)
    }

    /// The header: the title with the round line, the member count, while voice runs the mic
    /// (iOS 1.2.6), and Leave / Stop Watching or the host's Leave and End Tournament (in the complete phase the back
    /// control "Main Room" leads instead); under them the host's Rounds picker in the lobby phase.
    /// At the accessibility text sizes (AX1 to AX5) one row left the title a letter wide on a
    /// phone, so the controls take a row of their own and the title, the round line and the count
    /// wrap under them. In the vertical bar Leave / End Tournament / Main Room are toolbar items.
    ///
    /// `scrollsDetails`: the compact layout at the accessibility sizes keeps only the controls row
    /// (the mic, Leave and End Tournament) fixed; the title, the round line, the count and the host's Rounds picker
    /// scroll at the top of the players instead (`headerDetails`, compactLayout).
    @ViewBuilder
    private func header(scrollsDetails: Bool = false, top: TopBand = TopBand()) -> some View {
        if top.mode != .header { pillHeader(top) } else { rowHeader(scrollsDetails: scrollsDetails) }
    }

    /// The header as top pills (`TopPills`): the bar's Leave and End as
    /// round glass pills, the title between them, no rule; what does not fit the line is under it.
    private func pillHeader(_ top: TopBand) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.s3) {
                if showsHeaderBack { headerBack(pill: true) }
                titleBlock(alignment: .leading, oneLine: true, showsVoiceFull: false)
                Spacer(minLength: 0)
                headerMic
                // else beside the list's "Players": with the mic and End here the title was cut
                if showsCut || showsFinal { countText.lineLimit(1).fixedSize() }
                if let end = headerEnd {
                    entryButton(end).foregroundStyle(Self.color(end)).topPill()
                }
            }
            .topPillLine(top)
            .overlay(alignment: .bottom) {
                VoicePanelTipToast()
                    .alignmentGuide(.bottom) { $0[.top] }
            }
            if tournamentState.voiceFullCap != nil || showsRoundsPicker {
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    voiceFullNote
                    if showsRoundsPicker { roundsPicker }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, TopPills.edge)
            }
        }
        .zIndex(1)  // the tip hangs over the player list
    }

    private func rowHeader(scrollsDetails: Bool) -> some View {
        let controlsOnly = scrollsDetails
        let hasControls = showsHeaderBack || showsMic || headerEnd != nil
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Space.s2) {
                Group {
                    if controlsOnly {
                        if hasControls { accessibilityControlsRow }
                    } else if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: Theme.Space.s2) {
                            accessibilityControlsRow
                            titleBlock(alignment: .leading)
                            countText
                        }
                    } else {
                        HStack {
                            // as the game lobby's row (Leave | title | mic, count), then the host's
                            // End: the back control (Leave / Stop Watching, Main Room on the
                            // results), the mic, the count and End keep their size and the title
                            // gives way (one line, shrunk, then cut)
                            if showsHeaderBack {
                                headerBack().fixedSize()
                                Spacer(minLength: Theme.Space.s2)
                            }
                            titleBlock(alignment: showsHeaderBack ? .center : .leading, oneLine: true)
                            Spacer(minLength: Theme.Space.s2)
                            headerMic
                            countText.lineLimit(1).fixedSize()
                            headerEndButton(withText: false)
                        }
                    }
                }
                // the mic coming and going never changes the header's height
                .frame(minHeight: controlsOnly && !hasControls ? 0 : Theme.hitTarget)
                // the host's round count, 1 to 5, before the tournament begins (TournamentRounds):
                // under "Waiting to start · N rounds"; everyone else reads the count in that line
                if !controlsOnly && showsRoundsPicker {
                    roundsPicker
                }
            }
            .padding(controlsOnly && !hasControls ? 0 : Theme.Space.s4)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { wideHeaderHeight = $0 }
            // the voice panel tip, once (VoicePanelTip): just under the header, off its mic
            .overlay(alignment: .bottom) {
                VoicePanelTipToast()
                    .alignmentGuide(.bottom) { $0[.top] }
            }
            .zIndex(1)

            Divider().background(Theme.inputBorder, ignoresSafeAreaEdges: .vertical)
        }
        .zIndex(1)  // the tip hangs over the player list
    }

    /// The accessibility sizes' controls row: the back control with its words on the leading side
    /// (Leave / Stop Watching, Main Room on the results; one line, scaled down rather than
    /// wrapped: at AX5 "Stop / Watching" doubled the row, review of PR #437), then the mic and the
    /// host's End Tournament (its words where they fit, `headerEndButton`). The back control lays
    /// out first (`layoutPriority(2)`), so Leave keeps its words at the reader's size and End gives
    /// way.
    private var accessibilityControlsRow: some View {
        HStack {
            if showsHeaderBack {
                headerBack()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .layoutPriority(2)
            }
            Spacer(minLength: Theme.Space.s2)
            headerMic
            headerEndButton(withText: true)
        }
    }

    /// What `header(scrollsDetails: true)` leaves out, at the top of the scrolling players.
    private var headerDetails: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s2) {
            titleBlock(alignment: .leading)
            countText
            if showsRoundsPicker { roundsPicker.padding(.top, Theme.Space.s2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.s4)
        .padding(.top, Theme.Space.s3)
    }

    /// The header's back control on its leading side, before the title, as the game lobby's Leave
    /// (`LobbyBackButton`; owner 2026-11-27): Main Room on the results, else Leave / Stop
    /// Watching. None in the vertical bar, which has its own.
    private var showsHeaderBack: Bool {
        !bar.usesVerticalBar && (showsFinal || headerBackItem != nil)
    }

    /// Leave or Stop Watching, the leading side's item (TournamentLobbyMenu.side).
    private var headerBackItem: TournamentLobbyMenu.Item? {
        TournamentLobbyMenu.items(menuEntry, on: .leading).first
    }

    /// The host's End Tournament on the trailing side (none in the bar, which has its own).
    private var headerEnd: TournamentLobbyMenu.Item? {
        bar.usesVerticalBar ? nil : TournamentLobbyMenu.items(menuEntry, on: .trailing).first
    }

    @ViewBuilder
    private func headerBack(pill: Bool = false) -> some View {
        if showsFinal {
            LobbyBackButton(title: "Main Room", pill: pill, action: returnToMainRoom)
        } else if let item = headerBackItem {
            backButton(item, pill: pill)
        }
    }

    /// Leave / Stop Watching in a header: the game lobby's Leave (a back chevron and the word, in
    /// the header's grey), asking first as every choice does; VoiceOver hears the whole choice
    /// ("Leave Tournament"), and the Large Content Viewer shows the words with the chevron.
    private func backButton(_ item: TournamentLobbyMenu.Item, pill: Bool) -> some View {
        LobbyBackButton(title: TournamentLobbyMenu.buttonTitle(item), pill: pill) { ask(item) }
            .accessibilityLabel(TournamentLobbyMenu.title(item))
            .accessibilityHint(TournamentLobbyMenu.hint(item))
            .accessibilityIdentifier(TournamentLobbyMenu.identifier(item))
            .accessibilityShowsLargeContentViewer {
                Label(TournamentLobbyMenu.buttonTitle(item), systemImage: TournamentLobbyMenu.icon(item))
            }
    }

    // MARK: - Leave / End Tournament / Stop Watching

    /// One button per choice: a member's Leave, a spectator's Stop Watching, the host's Leave and
    /// End Tournament (Leave alone during the cut).
    private var menuEntry: TournamentLobbyMenu.Entry {
        TournamentLobbyMenu.entry(phase: tournamentState.phase, isCreator: isCreator,
                                  isSpectator: tournamentState.isSpectator)
    }

    /// The host's End Tournament on the header's trailing side, after the mic (the vertical bar
    /// has it as a toolbar item). `withText`: the accessibility sizes' controls row tries its
    /// words, at the reader's size and then at smaller sizes (`TournamentLobbyMenu.wordCaps`: the
    /// largest that fits; review of PR #438: at every AX size the words went straight to a bare
    /// icon), then the icon, then, only where the row cannot fit even that beside Leave's words,
    /// the "…" menu of Leave and End (no tested device reaches it). The one-row header has the icon
    /// alone after the count (the title gives way first). In the controls row a gap from the mic
    /// keeps End apart from it (a stop beside a mic could read as a media control); in the one-row
    /// header the count sits between them.
    @ViewBuilder
    private func headerEndButton(withText: Bool) -> some View {
        if let end = headerEnd {
            if withText {
                ViewThatFits(in: .horizontal) {
                    headerButton(end, withText: true)
                    headerButton(end, withText: true).dynamicTypeSize(...TournamentLobbyMenu.wordCaps[0])
                    headerButton(end, withText: true).dynamicTypeSize(...TournamentLobbyMenu.wordCaps[1])
                    headerButton(end, withText: true).dynamicTypeSize(...TournamentLobbyMenu.wordCaps[2])
                    headerButton(end, withText: false)
                    fallbackMenu(TournamentLobbyMenu.displayOrder(menuEntry))
                }
                .layoutPriority(1)
                .padding(.leading, showsMic ? Theme.Space.s2 : 0)
            } else {
                headerButton(end, withText: false)
            }
        }
    }

    /// End Tournament's header button: the icon alone, or with its words (one line) in the
    /// controls row, in the danger colour (it ends the tournament for everyone; review of PR #438: in
    /// grey beside the mic a stop glyph read as a media control). A long press at the
    /// accessibility sizes shows the words in the Large Content Viewer.
    private func headerButton(_ item: TournamentLobbyMenu.Item, withText: Bool) -> some View {
        entryButton(item)
            .labelStyle(EntryLabelStyle(withText: withText))
            .lineLimit(1)
            .font(.title3)
            .foregroundColor(Self.color(item))
            .opacity(TournamentLobbyMenu.isEnabled(item, canSend: canSendTournamentActions) ? 1 : 0.4)
            .frame(minWidth: Theme.hitTarget, minHeight: Theme.hitTarget)
            .contentShape(Rectangle())
            .accessibilityShowsLargeContentViewer()
    }

    /// A button's colour: End Tournament the danger text colour, the others the header's grey.
    private static func color(_ item: TournamentLobbyMenu.Item) -> Color {
        TournamentLobbyMenu.isDestructiveForEveryone(item) ? Theme.error : Theme.textSecondary
    }

    /// Leave / End Tournament / Stop Watching, one action per button (owner 2026-11-26: "it
    /// shouldn't be a menu within a menu within a menu", then "tournament host should get two
    /// separate icons"): each opens a centred alert with the consequence, a destructive button and
    /// a keep button (`ask`). Never an anchored confirmationDialog: it showed as a popover pointing
    /// at the chat (owner 2026-11-26, "the same fix you did for game selection"). End Tournament
    /// waits for the session and the re-entry like the slot; Leave never waits (during the
    /// re-entry it is TournamentRejoin.abandon).
    private func entryButton(_ item: TournamentLobbyMenu.Item) -> some View {
        Button {
            ask(item)
        } label: {
            // a Label, so the Large Content Viewer and the bar have the words (the bar's Leave is
            // the game lobby's `Label("Leave", systemImage: "chevron.left")`)
            Label(TournamentLobbyMenu.buttonTitle(item), systemImage: TournamentLobbyMenu.icon(item))
        }
        .disabled(!TournamentLobbyMenu.isEnabled(item, canSend: canSendTournamentActions))
        .accessibilityLabel(TournamentLobbyMenu.title(item))
        .accessibilityHint(TournamentLobbyMenu.hint(item))
        .accessibilityIdentifier(TournamentLobbyMenu.identifier(item))
        .macTooltip(TournamentLobbyMenu.title(item))
    }

    /// The fallback where the accessibility controls row cannot fit Leave's words and End's icon:
    /// ONE level, a "…" menu of plain destructive rows, words alone (with the icon "End
    /// Tournament…" could break over two lines, as "Cancel Tournament…" did in #437), rebuilt
    /// (`.id`) when its choices change.
    private func fallbackMenu(_ items: [TournamentLobbyMenu.Item]) -> some View {
        Menu {
            ForEach(items, id: \.self) { item in
                Button(role: .destructive) {
                    ask(item)
                } label: {
                    Text(TournamentLobbyMenu.menuTitle(item))
                }
                .disabled(!TournamentLobbyMenu.isEnabled(item, canSend: canSendTournamentActions))
                .accessibilityIdentifier(TournamentLobbyMenu.menuIdentifier(item))
            }
        } label: {
            Label(TournamentLobbyMenu.fallbackLabel, systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundColor(Theme.textSecondary)
                .frame(minWidth: Theme.hitTarget, minHeight: Theme.hitTarget)
                .contentShape(Rectangle())
                .accessibilityShowsLargeContentViewer()
        }
        .id(items)
        .accessibilityLabel(TournamentLobbyMenu.fallbackLabel)
        .accessibilityHint(TournamentLobbyMenu.fallbackHint)
        .accessibilityIdentifier(TournamentLobbyMenu.fallbackIdentifier)
        .macTooltip(TournamentLobbyMenu.fallbackHint)
    }

    /// The Mac's Game menu items for the lobby's buttons (BABCommands): Leave / Stop Watching (the
    /// leading side, "Leave Tournament…" / "Stop Watching…"; on the results the screen's "Return to
    /// Main Room") and the host's End Tournament (the trailing side), the fallback menu's words,
    /// each asking in its own alert (`ask`): `TournamentLobbyMenu.leaveCommand` / `endCommand`.
    private func menuCommand(side: TournamentLobbyMenu.Side) -> ScreenCommand? {
        switch side {
        case .leading:
            return TournamentLobbyMenu.leaveCommand(menuEntry, phase: tournamentState.phase,
                                                    canSend: canSendTournamentActions,
                                                    ask: { ask($0) }, returnToMainRoom: { returnToMainRoom() })
        case .trailing:
            return TournamentLobbyMenu.endCommand(menuEntry, canSend: canSendTournamentActions, ask: { ask($0) })
        }
    }

    /// What the open confirmation depends on.
    private var confirmContext: TournamentLobbyMenu.Context {
        TournamentLobbyMenu.Context(tournament: tournamentState, me: authState.username, canSend: canSendTournamentActions)
    }

    private func confirmMessage(_ item: TournamentLobbyMenu.Item) -> String {
        TournamentLobbyMenu.confirmMessage(item, phase: tournamentState.phase, isCreator: isCreator,
                                           othersConnected: othersConnected, othersPresent: othersPresent)
    }

    /// Opens the alert for `item` on the next main-actor turn, so the menu's own dismissal is not
    /// in flight when UIKit presents it (the presenter also skips a controller being dismissed).
    private func ask(_ item: TournamentLobbyMenu.Item) {
        DispatchQueue.main.async {
            // an alert that went some other way than its buttons or a discard (a refused present,
            // a dismissal from outside) never locks the entry point (review of PR #437)
            if !confirmAlert.isPresented { dropConfirm() }
            guard confirming == nil,
                  TournamentLobbyMenu.stillOffers(item, phase: tournamentState.phase, isCreator: isCreator,
                                                  isSpectator: tournamentState.isSpectator) else { return }
            let words = LeaveAlertPresenter.Words(
                title: TournamentLobbyMenu.confirmTitle(item), message: confirmMessage(item),
                confirm: TournamentLobbyMenu.confirmButton(item), keep: TournamentLobbyMenu.keepButton(item),
                confirmIdentifier: TournamentLobbyMenu.confirmIdentifier, keepIdentifier: TournamentLobbyMenu.keepIdentifier)
            let shown = confirmAlert.present(words) { answer in
                confirming = nil
                if answer == .confirm { perform(item) }
            }
            if shown {
                confirming = item
                // End's confirm waits for the session and the re-entry, as its button does
                confirmAlert.setConfirmEnabled(TournamentLobbyMenu.confirmEnabled(item, canSend: canSendTournamentActions))
            }
            #if DEBUG
            if shown { UIFixture.tournamentConfirmPresented() }
            #endif
        }
    }

    /// The lobby changed under the open alert.
    private func confirmContextChanged(_ context: TournamentLobbyMenu.Context) {
        guard let item = confirming else { return }
        guard confirmAlert.isPresented else { dropConfirm(); return }  // it went some other way
        switch TournamentLobbyMenu.change(open: item, showing: confirmAlert.message, in: context) {
        case .none: break
        case .message(let words): confirmAlert.update(message: words)
        case .discard: dropConfirm(); return
        }
        // the session or the re-entry dropped under End's alert: its confirm waits (in place)
        confirmAlert.setConfirmEnabled(TournamentLobbyMenu.confirmEnabled(item, canSend: context.canSend))
    }

    /// The open alert goes with no answer (its choice is gone, or the lobby is).
    private func dropConfirm() {
        confirmAlert.discard()
        confirming = nil
    }

    /// Connected members besides me (a host alone closes the tournament by leaving).
    private var othersConnected: Int {
        tournamentState.players.filter { $0.connected && $0.username != authState.username }.count
    }

    /// Every member besides me, connected or not (a lobby restored after a deploy holds its
    /// disconnected members, so leaving it does not close it).
    private var othersPresent: Int {
        tournamentState.players.filter { $0.username != authState.username }.count
    }

    /// `oneLine`: the one-row header's title stays on one line (shrunk to 0.8, then cut at its
    /// end) rather than wrapping ("ana's / Tournament" beside "Main Room" on an iPhone 18 Pro);
    /// the accessibility sizes' own row lets it wrap.
    private func titleBlock(alignment: HorizontalAlignment, oneLine: Bool = false, showsVoiceFull: Bool = true) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "trophy.fill")
                    .foregroundColor(Theme.warning)
                    .accessibilityHidden(true)
                Text(tournamentState.name.isEmpty ? "Tournament" : tournamentState.name)
                    .font(.headline)
                    .foregroundColor(Theme.warning)
                    .lineLimit(oneLine ? 1 : nil)
                    .minimumScaleFactor(oneLine ? 0.8 : 1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("tournament.title")
                if offersRename {
                    TournamentRenameButton(enabled: canSendTournamentActions) { renaming = true }
                }
            }
            Text(roundIndicator)
                .font(.caption)
                .foregroundColor(Theme.textSecondary)
                // wraps rather than cutting the host's count ("Waiting to start · 4…" at AX5)
                .multilineTextAlignment(alignment == .leading ? .leading : .center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("tournament.roundLine")
            if showsVoiceFull { voiceFullNote }
        }
    }

    /// The over-cap notice (iOS 1.2.7; s2c tournamentVoiceStatus, TournamentVoice.fullNote): this
    /// member waits in line for the tournament's full voice room, under the round line (the web's
    /// spot beside the round indicator); gone once let in or off the screen.
    @ViewBuilder
    private var voiceFullNote: some View {
        if let cap = tournamentState.voiceFullCap {
            HStack(spacing: Theme.Space.s1) {
                Image(systemName: "mic.slash")
                    .accessibilityHidden(true)
                Text(TournamentVoice.fullNote(cap: cap))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundColor(Theme.textSecondary)
            .accessibilityElement(children: .combine)
            .accessibilityHint(TournamentVoice.fullHint)
            .accessibilityIdentifier("tournament.voiceFull")
        }
    }

    private var countText: some View {
        Text(TournamentLobbySlot.Copy.players(tournamentState.players.count))
            .font(.caption)
            .foregroundColor(Theme.textSecondary)
    }

    /// The game lobby's header mic (LobbyHeaderView): a tap mutes / unmutes, touch and hold
    /// opens the voice panel.
    @ViewBuilder
    private var headerMic: some View {
        if showsMic {
            VoiceMuteButton(onLongPress: { showVoicePanel = true })
                .scaleEffect(0.8)
                .accessibilityIdentifier("tournament.mic")
        }
    }

    /// "Waiting to start · 3 rounds", "Round 2 of 3", "Round 2 of 3 complete" (TournamentRounds,
    /// the web's roundLine: the host's count, 1 to 5).
    private var roundIndicator: String {
        if tournamentState.phase == CutForABuck.phase { return CutCopy.title }
        return TournamentRounds.roundLine(phase: tournamentState.phase, currentRound: tournamentState.currentRound,
                                          totalRounds: tournamentState.totalRounds)
    }

    // MARK: - Bottom Buttons

    private var isCreator: Bool {
        authState.username == tournamentState.creatorUsername
    }

    /// The one action slot (TournamentLobbySlot): nil in a round, the cut, the results and for a
    /// spectator.
    private var slot: TournamentLobbySlot? {
        TournamentLobbySlot.of(phase: tournamentState.phase, isCreator: isCreator,
                               isSpectator: tournamentState.isSpectator, isReady: showsReady,
                               deadlinePassed: tournamentState.readyDeadlinePassed,
                               players: tournamentState.players, me: authState.username,
                               host: tournamentState.creatorUsername, activeGames: tournamentState.activeGames,
                               currentRound: tournamentState.currentRound, totalRounds: tournamentState.totalRounds)
    }

    /// The bottom: a caption saying what the slot waits for, then one full-width button (Ready,
    /// Unready, or the host's Begin). The button is a fixed anchor (owner 2026-11-28): the last
    /// thing in the slot, nothing under it, its height the tallest of the phase's labels
    /// (`TournamentLobbySlot.anchorLabels`), so every state draws it in exactly the same frame; a
    /// caption that comes or goes grows the slot upwards. My own ready flag (the host's too) is my
    /// row's check in the player list (`myMark`). Nothing (zero height, still measured) where
    /// there is no slot.
    @ViewBuilder
    private var bottomButtons: some View {
        if let slot {
            VStack(spacing: Theme.Space.s1) {
                if let caption = slot.caption {
                    Text(caption)
                        .font(.caption)
                        // capped (review of PR #430): at AX5 on the closed Duo three lines of it
                        // left the players' region room for the title only, once Ready was tapped
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        .foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tournament.slotCaption")
                }
                primaryButton(slot.primary)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { anchorHeight = $0 }
            }
            .padding(.horizontal, Theme.Space.s3)
            .padding(.vertical, Theme.Space.s2)
            .animation(A11y.reduceMotion ? nil : .easeInOut(duration: 0.2), value: slot)
        } else {
            Color.clear.frame(height: 0)
        }
    }

    /// My own row's check as a button (wherever there is a slot), sending what Ready / Unready
    /// send through the same toggleReady and read with the same local flag.
    private var myMark: TournamentPlayerListView.MyMarkButton? {
        guard let mark = TournamentLobbySlot.myMark(slot: slot, isReady: showsReady) else { return nil }
        return .init(mark: mark, enabled: canSendTournamentActions, action: toggleReady)
    }

    @ViewBuilder
    private func primaryButton(_ primary: TournamentLobbySlot.Primary) -> some View {
        switch primary {
        case .ready:
            slotButton(TournamentLobbySlot.Copy.ready, fill: Theme.buttonBackground, text: Theme.buttonForeground,
                       action: toggleReady)
                .accessibilityHint(TournamentLobbySlot.Copy.readyHint)
                .accessibilityIdentifier("tournament.ready")
                .macTooltip(TournamentLobbySlot.Copy.readyHint)
        case .unready:
            slotButton(TournamentLobbySlot.Copy.unready, fill: Theme.surface, text: Theme.textPrimary, edge: true,
                       action: toggleReady)
                .accessibilityHint(TournamentLobbySlot.Copy.unreadyHint)
                .accessibilityIdentifier("tournament.ready")
                .macTooltip(TournamentLobbySlot.Copy.unreadyHint)
        case .begin(let label):
            slotButton(label, fill: Theme.warning, text: Theme.warningForeground, action: beginRound)
                .accessibilityIdentifier("tournament.begin")
                .macTooltip("\(label) for everyone")
        case .join, .seat:
            slotButton(primary == .join ? TournamentLobbySlot.Copy.join : TournamentLobbySlot.Copy.takeSeat,
                       fill: Theme.buttonBackground, text: Theme.buttonForeground, action: joinLate)
                .accessibilityIdentifier("tournament.join")
        }
    }

    /// Full width, grows with the text size (wraps, never cut). Its height is the tallest of the
    /// phase's labels (hidden copies under the shown one), so it never changes with the state.
    private func slotButton(_ title: String, fill: Color, text: Color, edge: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                ForEach(TournamentLobbySlot.anchorLabels(phase: tournamentState.phase, isSpectator: tournamentState.isSpectator), id: \.self) { reserve in
                    Text(reserve).hidden().accessibilityHidden(true)
                }
                Text(title)
            }
            .font(.title3.bold())
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: Theme.hitTarget)
            .padding(.vertical, 10)
            .background(fill)
            .foregroundColor(text)
            .cornerRadius(Theme.Radius.md)
            .overlay {
                if edge {
                    RoundedRectangle(cornerRadius: Theme.Radius.md).strokeBorder(Theme.inputBorder, lineWidth: 1)
                }
            }
        }
        .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
        .accessibilityLabel(Text(title))
        .disabled(!canSendTournamentActions)
        .opacity(canSendTournamentActions ? 1 : 0.5)  // custom fills do not dim by themselves
    }

    // MARK: - Actions

    private func toggleReady() {
        tournamentState.isReady.toggle()
        if tournamentState.isReady {
            TournamentEmitter.tournamentReady()
        } else {
            TournamentEmitter.tournamentUnready()
        }
        HapticManager.mediumImpact()
    }

    /// Join Tournament / Take a Bot's Seat. The answer is my seat, the lobby as a player's, or a
    /// line in the chat; a second tap before it would only be refused.
    private func joinLate() {
        guard let slot, !slot.isForReady else { return }
        if let sent = joinSentAt, Date().timeIntervalSince(sent) < TournamentLobbySlot.joinWait { return }
        joinSentAt = Date()
        TournamentEmitter.joinTournament(tournamentId: tournamentState.tournamentId, seat: true)
        HapticManager.mediumImpact()
    }

    private func beginRound() {
        if tournamentState.phase == "lobby" {
            TournamentEmitter.beginTournament()
        } else {
            TournamentEmitter.beginNextRound()
        }
    }

    private func leaveTournament() {
        // the re-entry unanswered: out at once (its leaveTournament is answered either way)
        if tournamentState.rejoiningTournamentId != nil {
            TournamentRejoin.abandon(tournamentState: tournamentState, appState: appState)
            return
        }
        TournamentEmitter.leaveTournament()
    }

    private func returnToMainRoom() {
        tournamentState.reset()
        appState.screen = .mainRoom
        LobbyEmitter.joinMainRoom()
    }

    /// End Tournament (the wire event stays cancelTournament).
    private func endTournament() {
        TournamentEmitter.cancelTournament()
    }

    /// Leave / End Tournament / Stop Watching, confirmed in its alert.
    private func perform(_ item: TournamentLobbyMenu.Item) {
        // the backstop: the role or the phase changed under the open alert (its choice no longer
        // offered); End re-checks the session at the confirm
        guard TournamentLobbyMenu.stillOffers(item, phase: tournamentState.phase, isCreator: isCreator,
                                              isSpectator: tournamentState.isSpectator) else { return }
        switch item {
        case .end:
            guard canSendTournamentActions, isCreator, !tournamentState.isCutPhase, !showsFinal else { return }
            endTournament()
        case .leave, .stopWatching:
            leaveTournament()
        }
    }
}

/// A header button's look: title and icon (the accessibility sizes' controls row), or the icon
/// alone (the one-row header; the title stays the Label's, for the Large Content Viewer).
private struct EntryLabelStyle: LabelStyle {
    let withText: Bool
    func makeBody(configuration: Configuration) -> some View {
        if withText {
            TitleAndIconLabelStyle().makeBody(configuration: configuration)
        } else {
            IconOnlyLabelStyle().makeBody(configuration: configuration)
        }
    }
}

/// Content above a chat that fills the rest of the height (the wide lobby's
/// right column, the compact lobby between its header and buttons): the top
/// part takes its natural height, capped so the chat keeps `chatMin` of the
/// region's height, and scrolls inside that cap when it is taller. While more
/// of it is below the cap (8 players on a phone or the closed Duo), its last
/// visible row fades out toward the chat instead of being cut off hard, and the
/// scroll indicator flashes when it appears, so the list reads as scrollable.
struct CappedAboveChat<Top: View, Chat: View>: View {
    var showsTop = true
    /// The chat's minimum for the region's height.
    let chatMin: (CGFloat) -> CGFloat
    @ViewBuilder let top: Top
    @ViewBuilder let chat: Chat

    @State private var height: CGFloat = 0
    @State private var topHeight: CGFloat = 0
    @State private var moreBelow = false

    /// The fade's height over the cut-off row.
    static var fadeHeight: CGFloat { 32 }

    /// More content below the visible part (half a point of slack).
    static func hasMoreBelow(contentHeight: CGFloat, visibleMaxY: CGFloat) -> Bool {
        contentHeight - visibleMaxY > 0.5
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsTop {
                ScrollView {
                    top
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { topHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)
                .modifier(MoreBelowReader(moreBelow: $moreBelow))
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: moreBelow ? Self.fadeHeight : 0)
                    }
                }
                .frame(height: min(topHeight, max(0, height - chatMin(height))))
            }
            chat
                .frame(maxHeight: .infinity)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
    }
}

/// Whether a scroll view has more content below what it shows (iOS 18 and later; iOS 17 keeps the hard edge).
private struct MoreBelowReader: ViewModifier {
    @Binding var moreBelow: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { g in
                CappedAboveChat<EmptyView, EmptyView>.hasMoreBelow(contentHeight: g.contentSize.height + g.contentInsets.bottom,
                                                                   visibleMaxY: g.visibleRect.maxY)
            } action: { _, more in
                if more != moreBelow { moreBelow = more }
            }
        } else {
            content
        }
    }
}
