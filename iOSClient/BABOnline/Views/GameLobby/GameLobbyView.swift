import SwiftUI

/// The game lobby. Where the system shows the vertical bar (the iPhone Duo),
/// Leave is the leading toolbar item in that column (VerticalBarHost); the
/// title, the count and the Ready button stay in the content.
struct GameLobbyView: View {
    var body: some View {
        VerticalBarHost { GameLobbyScreen(bar: $0) }
    }
}

private struct GameLobbyScreen: View {
    let bar: VerticalBarContext

    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var lobbyState: LobbyState

    @State private var isReady = false
    /// Bots whose removeBot went out and whose row the server's list still shows.
    @State private var removing: Set<String> = []
    @State private var showVoicePanel = false
    /// Measured heights of the fixed parts: the lobby scrolls when they plus a 120 pt chat do not fit.
    @State private var topHeight: CGFloat = 0
    @State private var readyHeight: CGFloat = 0
    /// The header row's height: the wide chat column's title row matches it.
    @State private var headerHeight: CGFloat = 0
    /// Bumped by every hinge change so the fold is read again at the same size.
    @State private var hingeTick = 0
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var voiceManager = VoiceChatManager.shared
    @ObservedObject private var socketService = SocketService.shared

    /// Ready, Add Bot and removing a bot wait for the session (after a reconnect this socket
    /// is not in the lobby until the restore's joinLobby has gone out and been answered,
    /// `LobbyState.rejoiningLobbyId`) and for a foreground probe. Leave never waits (during
    /// the re-entry it goes through `LobbyRejoin.abandon`); the chat's Send waits for the
    /// re-entry too (LobbyChatView).
    private var canSendLobbyActions: Bool {
        socketService.canSendMainRoomActions && lobbyState.rejoiningLobbyId == nil
    }

    /// The header's mic button: voice is on (fixture mode: `-uiVoice YES`).
    private var showsMic: Bool {
        #if DEBUG
        voiceManager.isActive || UIFixture.showsVoiceButton
        #else
        voiceManager.isActive
        #endif
    }

    /// The table filled without me: Ready would be refused, I will watch the game.
    private var watchesOnly: Bool { !isReady && lobbyState.tableFullWithout(authState.username) }

    /// Family lobbies (1.2.2 (12)): what it means for those who do not get a seat. Spectators
    /// always may talk (owner 2026-11-18: no host switch), so it is one line, shown only while
    /// more people are in the lobby than the table seats (owner 2026-12-02: it said nothing to a
    /// lobby of four and pushed Ready under the chat field on the closed Duo).
    private var voiceSection: some View {
        Text(VoiceCopy.lobbyHint(seats: lobbyState.seats))
            .font(.caption)
            .foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Space.s4)
            .padding(.vertical, Theme.Space.s3)
            .background(Theme.surface)
            .cornerRadius(Theme.Radius.md)
            .padding(.horizontal)
            .padding(.bottom, Theme.Space.s2)
            .accessibilityIdentifier("lobby.voiceHint")
    }

    /// Rotate partners: the host's switch sent, until the server's list answers (or 5 s).
    @State private var rotatePending = RotateSwitchPending()

    private var isHost: Bool { lobbyState.isHost(authState.username) }

    /// Rotate partners (owner 2026-11-28) under the voice line (the web's "Rotate partners",
    /// GameLobby.js): the host's switch, the label alone (owner 2026-12-02: "least recently"
    /// confused people, and it cost the closed Duo its Ready button). Everyone else has no switch
    /// (owner 2026-12-06: a read-only switch that did nothing confused a player), only the line
    /// "Partners rotate each game." while the host has it on, and nothing while it is off
    /// (`RotatePartnersCopy.shown`; the caller leaves the section out then).
    private var rotateShown: RotatePartnersCopy.Shown {
        RotatePartnersCopy.shown(isHost: isHost, on: lobbyState.rotatePartners)
    }

    private var rotateSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s1) {
            if rotateShown == .hostSwitch {
                Toggle(isOn: Binding(get: { rotatePending.sent ?? lobbyState.rotatePartners }, set: { setRotate($0) })) {
                    Text(RotatePartnersCopy.label)
                        .font(.callout.weight(.medium))
                        .foregroundColor(Theme.textPrimary)
                }
                .tint(Theme.primary)
                .disabled(!canSendLobbyActions || rotatePending.sent != nil)
                .accessibilityIdentifier("lobby.rotatePartners")
            } else {
                Text(RotatePartnersCopy.onNote)
                    .font(.callout)
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("lobby.rotateNote")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.s4)
        .padding(.vertical, Theme.Space.s3)
        .background(Theme.surface)
        .cornerRadius(Theme.Radius.md)
        .padding(.horizontal)
        .padding(.bottom, Theme.Space.s2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lobby.rotate")
    }

    private func setRotate(_ on: Bool) {
        guard isHost, rotatePending.sent == nil, on != lobbyState.rotatePartners else { return }
        let id = rotatePending.send(on)
        LobbyEmitter.setRotatePartners(on: on)
        HapticManager.lightImpact()
        // a refusal changes no list: show the lobby's state again (this send's timer only)
        DispatchQueue.main.asyncAfter(deadline: .now() + RotateSwitchPending.timeout) { rotatePending.expire(id) }
    }

    /// Play again (1.2.2 (12)): "Don't wait for <name>" sent, until the server's list answers (or 5 s).
    @State private var releasing: Set<String> = []

    /// The host (or anyone present while the host is held) may give up a returning row or an
    /// expected player's place.
    private var mayRelease: Bool { lobbyState.canRelease(authState.username) }

    /// The last game's older-app players whose place is saved (no row): "Not back yet", and
    /// for the host "Don't wait".
    private var expectedSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s2) {
            Text(PlayAgainCopy.expected)
                .font(.caption.bold())
                .foregroundColor(Theme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(lobbyState.expected, id: \.self) { name in
                HStack(spacing: Theme.Space.s3) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.body.bold())
                            .foregroundColor(Theme.textPrimary)
                        Text(PlayAgainCopy.notBackYet)
                            .font(.caption2)
                            .foregroundColor(Theme.textSecondary)
                            .italic()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("lobby.expected.\(name)")
                    Spacer()
                    if mayRelease {
                        DontWaitButton(username: name, isReleasing: releasing.contains(name) || !canSendLobbyActions) {
                            releaseHold(name)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Theme.surface)
        .cornerRadius(Theme.Radius.md)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lobby.expected")
    }

    private func releaseHold(_ username: String) {
        guard !releasing.contains(username) else { return }
        releasing.insert(username)
        LobbyEmitter.releaseLobbyHold(username: username)
        HapticManager.lightImpact()
        // a refusal changes no list: let the control work again
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { releasing.remove(username) }
    }

    /// The chat is a column beside the players: at regular width on iOS (the iPad, the open Duo);
    /// never on the Mac, whose chat is the window's inspector (macChatInspector).
    private static func splitsChat(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        #if os(macOS)
        false
        #else
        sizeClass == .regular
        #endif
    }

    /// The Mac's form (GameLobbyForm+macOS.swift: the native lobby, owner 2026-12-04); iOS's
    /// layout below.
    @ViewBuilder
    private var lobbyContent: some View {
        #if os(macOS)
        MacGameLobbyForm(isReady: isReady, watchesOnly: watchesOnly, canSend: canSendLobbyActions,
                         removing: removing, releasing: releasing,
                         rotateOn: rotatePending.sent ?? lobbyState.rotatePartners, rotateWaiting: rotatePending.sent != nil,
                         toggleReady: toggleReady, addBot: addRandomBot, removeBot: removeBot,
                         release: releaseHold, setRotate: setRotate)
        #else
        iosContent
        #endif
    }

    var body: some View {
        lobbyContent
        // the Mac: the lobby chat in the window's inspector, outside the tap that resigns the
        // field (iOS: nothing; the chat is in the layout above)
        .macChatInspector(.lobby, room: lobbyState.lobbyId, messages: lobbyState.messages, me: authState.username) {
            LobbyChatView(titleHeight: 38)
        }
        .verticalBarChrome(bar, showsBarControls: bar.usesVerticalBar)
        .toolbar {
            #if os(iOS)
            if bar.usesSystemBar {
                ToolbarItem(placement: .barLeading) {
                    Button(action: leaveLobby) {
                        Label("Leave", systemImage: "chevron.left")
                    }
                }
            }
            #endif
        }
        #if os(iOS)
        .sideColumn(bar, showsRest: false) {
            Button(action: leaveLobby) { Label("Leave", systemImage: "chevron.left") }
        } rest: { EmptyView() }
        #endif
        #if os(macOS)
        // the Mac: Leave and the mic in the window's toolbar (the lobby's name is its title)
        .toolbar {
            MacGameLobbyToolbar(shows: appState.screen == .gameLobby, showsMic: showsMic,
                                micHelp: MacLobbyRules.micHelp(listenOnly: voiceManager.isListenOnly, muted: voiceManager.isSelfMuted),
                                leave: leaveLobby, openVoicePanel: { showVoicePanel = true })
        }
        #endif
        // the Mac's Game menu: Ready (Cmd-R), Add Bot (Cmd-B), Voice Panel…, Leave Lobby (Cmd-Delete;
        // Leave never waits, as the button) (BABCommands)
        .macCommands(lobby: LobbyCommands(readyTitle: isReady ? "Unready" : "Ready",
                                          canReady: canSendLobbyActions && !watchesOnly,
                                          offersAddBot: lobbyState.canAddBot, canAddBot: canSendLobbyActions,
                                          ready: toggleReady, addBot: addRandomBot,
                                          voicePanel: { showVoicePanel = true },
                                          leave: ScreenCommand(title: CommandsEnablement.leaveLobbyTitle, enabled: true,
                                                               perform: leaveLobby)))
        .onAppear {
            startVoice()
            syncReady()
            #if DEBUG
            if UIFixture.showsVoicePanel { showVoicePanel = true }
            #endif
        }
        .onChange(of: lobbyState.players) { _, _ in
            // every list the server sends answers the removals sent before it
            removing = []
            releasing = []
            syncReady()
        }
        .onChange(of: lobbyState.expected) { _, _ in releasing = [] }
        // my Ready / Unready refused ("Not in a lobby", "Lobby not found", ...): the tap flipped
        // the button before the answer, so show the server's word again (ReadyRefusal)
        .onChange(of: lobbyState.readyRefusals) { _, _ in
            isReady = ReadyRefusal.readyAfterRefusal(me: authState.username, players: lobbyState.players)
        }
        // the server's list answers the switch: any lobby event with the family keys says whether
        // it is on (the same value comes back too, to the sender only; the web clears on every render)
        .onChange(of: lobbyState.familyAnswers) { _, _ in rotatePending.answered() }
        // the host role passed on while a tap waited: that wait is no longer this person's
        .onChange(of: isHost) { _, host in if !host { rotatePending.answered() } }
        // no voice alone (owner 2026-11-19): voice runs while another human member is here
        .onChange(of: VoiceCompany.lobby(lobbyState.players, me: authState.username), initial: true) { _, company in
            VoiceChatManager.shared.setCompany(company, from: .lobby)
        }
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
        .onDisappear {
            VoiceChatManager.shared.clearCompany(from: .lobby)
            // Only shut down voice if we're not transitioning to game
            // (game screen takes over voice lifecycle)
            if appState.screen != .game {
                VoiceChatManager.shared.shutdown()
            }
        }
    }

    private var iosContent: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            // One always-present ScrollView and one AnyLayout (stable identity: the
            // keyboard or a size-class change never swaps views, so the chat field
            // keeps its focus and draft). Compact (phones, the closed Duo): stacked,
            // 560 pt readable width; the content fills the height, and scrolls once
            // the fixed parts plus a 120 pt chat do not fit. Regular width (iPad, the
            // open Duo), as the main room: the players and Ready in the left 55%, the
            // chat filling the right column. Both end at the keyboard's top (the
            // keyboard safe area, as on a phone): the players stay where they are (the
            // column is top-aligned) and Ready rides above the keyboard with the chat
            // field. Until 2026-12-06 only the chat column made room for it, so the
            // keyboard covered Ready and a tap on it landed on a key (a player's iPad
            // report; LobbyKeyboardReadyUITests). Where the players and Ready do not fit
            // above the keyboard (landscape, large text) the lobby scrolls, Ready and the
            // chat field both at its foot.
            // In book pose the left column ends at the hinge and the chat starts after it.
            // The Mac: one column (at most 640 pt, centred), the chat being the window's
            // inspector (macChatInspector below), so nothing makes room for one here.
            GeometryReader { g in
            let _ = hingeTick  // re-read the fold after a hinge change
            let wide = Self.splitsChat(hSizeClass)
            #if os(macOS)
            let chatMin: CGFloat = 0
            let columnMax = MacChatInspectorPlace.contentColumnMaxWidth
            #else
            let chatMin: CGFloat = wide ? 0 : 120
            let columnMax: CGFloat = wide ? .infinity : 560
            #endif
            let top = TopBand.read(g, pills: !bar.usesVerticalBar && !typeSize.isAccessibilitySize, wide: wide)
            let hinge = wide ? FoldReader.bookHinge(g) : nil
            let layout = wide ? AnyLayout(LobbySplitLayout(hinge: hinge)) : AnyLayout(VStackLayout(spacing: 0))
            ScrollView {
            layout {
                VStack(spacing: 0) {
                VStack(spacing: 0) {
                // Header (LobbyHeaderView: one row, the count under the title, or wrapped;
                // in the vertical bar Leave is a toolbar item and the title leads)
                LobbyHeaderView(title: lobbyState.lobbyName.isEmpty ? "Game Lobby" : lobbyState.lobbyName,
                                count: LobbyCount(lobbyState),
                                showsLeave: !bar.usesVerticalBar,
                                pills: top.mode != .header,
                                showsMic: showsMic,
                                leave: leaveLobby,
                                openVoicePanel: { showVoicePanel = true })
                .modifier(LobbyTopLine(top: top))
                // the voice panel tip, once (VoicePanelTip): just under the header, off its mic
                .overlay(alignment: .bottom) {
                    VoicePanelTipToast()
                        .alignmentGuide(.bottom) { $0[.top] }
                }
                .zIndex(1)  // over the player list it hangs across

                // Get Your Bid: the mode above the seats (the web's lobbyMode line)
                if lobbyState.mode == .gyb { GybModeBanner().padding(.horizontal).padding(.bottom, Theme.Space.s2) }
                }
                // all of it above the rule: the chat's title row is as tall, so the rules meet
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { headerHeight = $0 }
                .zIndex(1)

                if top.mode == .header { Divider().background(Theme.inputBorder, ignoresSafeAreaEdges: .vertical) }

                // Player slots: every member (up to 8 in a family lobby), then the table's
                // empty seats while fewer than 4 are in
                VStack(spacing: Theme.Space.s3) {
                    ForEach(lobbyState.players) { player in
                        LobbyPlayerRow(player: player,
                                       isCurrentUser: player.username == authState.username,
                                       onRemove: { removeBot(player) },
                                       isRemoving: removing.contains(player.id) || !canSendLobbyActions,
                                       isReconnecting: lobbyState.isReconnecting(player),
                                       isHost: !player.isBot && lobbyState.isHost(player.username),
                                       status: LobbySeatStatus.of(player, in: lobbyState.players, seats: lobbyState.seats),
                                       onRelease: mayRelease ? { releaseHold(player.username) } : nil,
                                       isReleasing: releasing.contains(player.username) || !canSendLobbyActions)
                    }
                    // (a place saved for the last game's expected players is not empty)
                    ForEach(lobbyState.players.count..<max(lobbyState.players.count, lobbyState.seats - lobbyState.expected.count), id: \.self) { index in
                        emptySlot(index: index)
                    }
                    if !lobbyState.expected.isEmpty { expectedSection }
                }
                .padding()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("lobby.players")

                if lobbyState.hasSettings && lobbyState.hasExtras { voiceSection }
                if lobbyState.offersRotatePartners && rotateShown != .none { rotateSection }

                // Bot button (not over a place saved for the last game's players: play again)
                if lobbyState.canAddBot {
                    Button(action: addRandomBot) {
                        Label("Add Bot", systemImage: "cpu")
                            .font(.callout)
                            .foregroundColor(Theme.textSecondary)
                            .padding(.horizontal, Theme.Space.s4)
                            .padding(.vertical, Theme.Space.s2)
                            .background(Theme.surface)
                            .cornerRadius(Theme.Radius.md)
                    }
                    .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
                    .disabled(!canSendLobbyActions)
                    .opacity(canSendLobbyActions ? 1 : 0.5)
                    .macTooltip(LobbyTooltips.addBot)
                    .padding(.bottom, Theme.Space.s2)
                }
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { topHeight = $0 }

                #if os(macOS)
                // the chat is the window's inspector: the room it took keeps Ready at the bottom
                Spacer(minLength: 0)
                #else
                // Chat - takes remaining space (wide: the right column, under a title
                // row as tall as the header, beside the ColumnSeparator below)
                LobbyChatView(titleHeight: wide ? headerHeight : nil, top: top)
                    .frame(minHeight: 120, maxHeight: .infinity)
                #endif

                // Ready button ("Table full — you'll watch" once 4 others hold the table)
                Button(action: toggleReady) {
                    Text(watchesOnly ? VoiceCopy.tableFull : isReady ? "Unready" : "Ready")
                        .font(watchesOnly ? .headline : .title3.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Space.s4)
                        .background(watchesOnly ? Theme.buttonDisabled : isReady ? Theme.danger : Theme.buttonBackground)
                        .foregroundColor(watchesOnly ? Theme.buttonDisabledForeground : isReady ? Theme.dangerForeground : Theme.buttonForeground)
                        .cornerRadius(Theme.Radius.md)
                }
                .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
                .disabled(!canSendLobbyActions || watchesOnly)
                .opacity(canSendLobbyActions ? 1 : 0.5)
                .macTooltip(LobbyTooltips.ready(isReady: isReady, watchesOnly: watchesOnly))
                // under top pills level with the chat field beside it, between the rows' edges
                .padding(.horizontal, top.mode == .header ? Theme.Space.s3 : TopPills.edge)
                .padding(.bottom, top.mode == .header ? Theme.Space.s1 : ChatInputEdges.bottom)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { readyHeight = $0 }
            }
            .frame(maxWidth: columnMax)
            .frame(maxWidth: .infinity)
            .frame(height: max(g.size.height, topHeight + chatMin + readyHeight))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            #if os(iOS)
            .modifier(KeyboardEndScroll(active: wide, bottomInset: g.safeAreaInsets.bottom))
            // outside the scroll view, so it reaches the window's edges (the hinge divides a book fold)
            .overlay(alignment: .topLeading) {
                if wide && hinge == nil { ColumnSeparator().offset(x: LobbySplitLayout.leftWidth(g.size.width)) }
            }
            #endif
            }
            .modifier(HingeTick(tick: $hingeTick))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: 0)
            }
            .onTapGesture {
                Keyboard.dismiss()
            }
        }
    }

    /// The lobby wants voice: it starts (muted) once another human is here (VoiceGate); a
    /// session carried in from the table (play again) runs on.
    private func startVoice() {
        VoiceChatManager.shared.ensureStarted()
    }

    private func addRandomBot() {
        let personalities = ["mary", "sharon", "danny", "mike", "zach"]
        LobbyEmitter.addBot(personality: personalities.randomElement()!)
    }

    /// Any lobby member may remove a bot that is not ready (the web's rule, LobbyPlayer.canBeRemoved);
    /// the server answers every member with playerReadyUpdate, every ready flag cleared.
    private func removeBot(_ player: LobbyPlayer) {
        guard player.canBeRemoved, !removing.contains(player.id) else { return }
        removing.insert(player.id)
        LobbyEmitter.removeBot(botSocketId: player.id)
        HapticManager.lightImpact()
        // a refusal (serverError) changes no list: let the control work again
        let id = player.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { removing.remove(id) }
    }

    /// The Ready button follows my ready flag in the server's list, as the web's does: a bot
    /// removed or a player leaving clears every flag, so a ready player is not ready any more.
    private func syncReady() {
        if let ready = LobbyPlayer.readyFlag(of: authState.username, in: lobbyState.players) {
            isReady = ready
        }
    }

    private func emptySlot(index: Int) -> some View {
        HStack {
            Circle()
                .fill(Theme.surfaceLight)
                .frame(width: 40, height: 40)
                .overlay(Image(systemName: "person.fill").foregroundColor(Theme.textDim).accessibilityHidden(true))

            Text("Waiting for player...")
                .foregroundColor(Theme.textDim)
                .italic()

            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Theme.surface)
        .cornerRadius(Theme.Radius.md)
    }

    private func toggleReady() {
        isReady.toggle()
        if isReady {
            print("[Lobby] Emitting playerReady")
            LobbyEmitter.playerReady()
        } else {
            print("[Lobby] Emitting playerUnready")
            LobbyEmitter.playerUnready()
        }
        HapticManager.mediumImpact()
    }

    private func leaveLobby() {
        // the re-entry unanswered: this socket may not be in the lobby, and a refused
        // leaveLobby would strand the screen (LobbyRejoin)
        if lobbyState.rejoiningLobbyId != nil {
            LobbyRejoin.abandon(lobbyState: lobbyState, appState: appState)
            isReady = false
            return
        }
        LobbyEmitter.leaveLobby()
        lobbyState.reset()
        isReady = false
    }
}

#if os(iOS)
/// Wide, a lobby taller than the room above the keyboard (the open Duo in landscape, an iPad at
/// AX5): once the chat keyboard is up, the lobby scrolls to its end, so Ready and the chat field
/// beside it sit just above the keyboard. SwiftUI's own scroll to the focused field stops short
/// (on the iPad at AX5 at 800 of 840: Ready 16 pt under the keyboard's top; on the open Duo about
/// 20 pt: the keyboard covered Ready's lower edge and the field's), and it starts only after the
/// keyboard's last frame change, so a scroll made then is overtaken by it (measured on the iPad,
/// 2026-12-07, with the scroll view's geometry). So the end is asked for at the keyboard's last
/// frame change (did, not will: the iPad's keyboard moves several times as it comes up, 337,
/// 361, 76, then 337 again) and again once any scroll animating then has come to rest
/// (`onScrollPhaseChange`), never on a timer; a drag by the person meanwhile cancels it.
/// iOS 18 and later (scroll phases, `ScrollPosition`); iOS 17 keeps SwiftUI's own scroll.
private struct KeyboardEndScroll: ViewModifier {
    /// The wide layout (the narrow one stacks Ready under the chat: SwiftUI's scroll is right there).
    var active: Bool
    /// The lobby's bottom safe-area inset: a keyboard's when it is `keyboardInset` or more.
    var bottomInset: CGFloat

    /// The least bottom inset that is a keyboard (a software keyboard is over 200 pt; the home
    /// indicator's inset is 20 to 34, the iPad's shortcut bar alone about 76).
    static let keyboardInset: CGFloat = 100

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.modifier(KeyboardEndScroll18(active: active, keyboardUp: bottomInset >= Self.keyboardInset))
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct KeyboardEndScroll18: ViewModifier {
    var active: Bool
    var keyboardUp: Bool
    @State private var position = ScrollPosition()
    /// The end was asked for and is asked for again when the scroll next comes to rest.
    @State private var pending = false

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .idle where pending:
                    pending = false
                    toEnd()
                case .tracking, .interacting:
                    pending = false  // the person took the scroll over
                default:
                    break
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
                // a launch, a rotation, a hide or the shortcut bar alone is no keyboard: no scroll
                guard active, keyboardUp else { pending = false; return }
                pending = true
                DispatchQueue.main.async { toEnd() }
            }
    }

    private func toEnd() {
        withAnimation(.easeOut(duration: 0.2)) { position.scrollTo(edge: .bottom) }
    }
}
#endif

/// The game lobby's wide layout for its three parts (top, chat, Ready), the
/// stacked one's partner in an AnyLayout: the top part and Ready (at the bottom)
/// share the left column, the chat fills the right column's full height.
private struct LobbySplitLayout: Layout {
    /// The left column's width: the main room's lobby browser's share.
    static func leftWidth(_ width: CGFloat) -> CGFloat { (width * 0.55).rounded() }
    /// A book fold's hinge (FoldReader.bookHinge, the same x as the bounds): the
    /// left column ends at it and the chat starts after it, so neither spans it.
    var hinge: ClosedRange<CGFloat>? = nil

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let left = hinge?.lowerBound ?? Self.leftWidth(bounds.width)
        let chatX = hinge?.upperBound ?? left
        let top = subviews[0], chat = subviews[1], ready = subviews[2]
        let topHeight = top.sizeThatFits(ProposedViewSize(width: left, height: nil)).height
        top.place(at: bounds.origin, proposal: ProposedViewSize(width: left, height: topHeight))
        let readyHeight = ready.sizeThatFits(ProposedViewSize(width: left, height: nil)).height
        ready.place(at: CGPoint(x: bounds.minX, y: bounds.maxY - readyHeight),
                    proposal: ProposedViewSize(width: left, height: readyHeight))
        chat.place(at: CGPoint(x: bounds.minX + chatX, y: bounds.minY),
                   proposal: ProposedViewSize(width: bounds.width - chatX, height: bounds.height))
    }
}

/// The gold "Get Your Bid" chip (the main room's cards, the lobby): the mode's name.
struct GybChip: View {
    var body: some View {
        Text(GybRules.name)
            .font(.caption2.bold())
            .foregroundColor(Theme.gold)
            .padding(.horizontal, Theme.Space.s2)
            .padding(.vertical, 2)
            .background(Capsule().strokeBorder(Theme.gold, lineWidth: 1))
            .accessibilityIdentifier("gybChip")
    }
}

/// The game lobby's line above the seats of a Get Your Bid lobby: the chip and its one-line rules.
struct GybModeBanner: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s1) {
            GybChip()
            Text(GybRules.blurb)
                .font(.caption)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("lobby.mode")
    }
}
