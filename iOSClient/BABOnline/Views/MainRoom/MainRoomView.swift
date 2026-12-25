import SwiftUI

/// The main room. Where the system shows the vertical bar (the iPhone Duo), the
/// header's controls are toolbar items in that column (VerticalBarHost) and the
/// lobby list starts at the top; a wide iPad window has the same column drawn by the app
/// (SideColumn+iOS.swift); on the Mac they are the window toolbar's items
/// (`macToolbar`, Mac PR4b) and the lobby list starts under it; everywhere else the
/// header row is unchanged.
struct MainRoomView: View {
    var body: some View {
        VerticalBarHost { MainRoomScreen(bar: $0) }
    }
}

private struct MainRoomScreen: View {
    let bar: VerticalBarContext

    @EnvironmentObject var appState: AppState
    @EnvironmentObject var mainRoomState: MainRoomState
    @EnvironmentObject var tournamentState: TournamentState
    /// `isAdmin` shows the Admin button (display only: the server checks every request).
    @EnvironmentObject var authState: AuthState
    /// New Game (a lobby or a tournament) waits for the session: after a reconnect, a tap before the
    /// restore's answer made a lobby that the restore's joinMainRoom then left at once.
    @ObservedObject private var socketService = SocketService.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.displayScale) private var displayScale
    @State private var hingeTick = 0
    /// The header row's height: the chat's title row beside it is as tall, so their rules meet.
    @State private var headerHeight: CGFloat = 0
    @State private var showLeaderboard = false
    @State private var showOnlineUsers = false
    #if os(iOS)
    @State private var showAccountSettings = false
    #endif
    @State private var didEnterBackground = false
    /// The admin panel (admins only): the shield is its one entry on every platform (the header's
    /// and the Duo bar's on iOS, the toolbar's on macOS).
    @ObservedObject private var admin = AdminState.shared
    #if os(macOS)
    /// Stats, Admin and Players are windows of their own on the Mac (App/MacAuxWindows.swift).
    @Environment(\.openWindow) private var openWindow
    /// The gear opens the Settings window on its Profile pane (Mac PR4b; `openAccount`).
    @Environment(\.openSettings) private var openSettings
    /// The main-room chat as the window's inspector (plan §3.2), closed by the player and remembered.
    @AppStorage("macMainRoomInspectorClosed") private var inspectorClosed = false
    #endif

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            #if os(macOS)
            // the lobby list fills the window under its toolbar, which holds the header's
            // controls (`macToolbar`); the chat is the inspector's (below)
            LobbyListView()
                // laid out in place, never animated: the room arrives inside ContentView's 0.3 s
                // screen animation, and in it the empty room's suits and title grew out of the
                // window's top-left corner to the middle (owner 2026-12-05). The screen's own
                // crossfade is ContentView's and stays. MacEmptyRoomUITests. The chat tray's
                // slide is let through (`macTraySlide`): the empty room's suits glide to the new
                // middle with the tray instead of jumping there (owner 2026-12-20)
                .transaction { if !$0.macTraySlide { $0.animation = nil } }
            #else
            // Regular width (iPad, the open Duo): side by side; compact: stacked.
            // One AnyLayout keeps the children's identity (and the chat field's
            // focus and draft) across a size-class change.
            // In book pose the browser ends at the hinge (FoldReader.bookHinge), as the lobbies'
            // left column: a card's Join / Rejoin never sits under it.
            GeometryReader { geo in
                let _ = hingeTick  // re-read the fold after a hinge change
                let wide = hSizeClass == .regular
                let top = TopBand.read(geo, wide: wide && !bar.usesVerticalBar)
                let hinge = wide ? FoldReader.bookHinge(geo) : nil
                let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    lobbyBrowserPanel(top)
                        .frame(width: wide ? (hinge?.lowerBound ?? geo.size.width * 0.55) : nil)
                        .frame(maxHeight: wide ? .infinity : geo.size.height * 0.55)
                    Separator(vertical: wide)
                        .ignoresSafeArea(.container, edges: wide ? .vertical : [])  // edge to edge, as ColumnSeparator
                        .opacity(hinge == nil ? 1 : 0)
                        .padding(.horizontal, hinge.map { max(0, ($0.upperBound - $0.lowerBound - Separator.thickness(displayScale)) / 2) } ?? 0)
                    MainRoomChatView(showsOnlineCount: bar.usesVerticalBar,
                                     titleHeight: wide && !bar.usesVerticalBar ? headerHeight : nil,
                                     top: top)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            #endif
        }
        #if os(macOS)
        // the chat as a tray, not `.inspector`: beside the inspector the game list slid left and
        // snapped back as it opened (owner 2026-12-06; MacTray+macOS.swift)
        .macTray(isPresented: inspectorShown, width: MacTrayRules.chatWidth) {
            // the whole chat rides the tray's slide (MacMainRoomChatOpenTests): no
            // animation is kept out of it (owner 2026-12-08)
            MainRoomChatView()
        }
        .toolbar { macToolbar }
        // View > Show Chat / Hide Chat (Opt-Cmd-I) toggles the chat here (BABCommands owns the key)
        .macCommands(inspector: InspectorCommand(isOpen: !inspectorClosed, toggle: toggleChat))
        #endif
        .modifier(HingeTick(tick: $hingeTick))
        .verticalBarChrome(bar, showsBarControls: bar.usesVerticalBar)
        .toolbar {
            #if os(iOS)
            if bar.usesSystemBar { barControls }
            #endif
        }
        #if os(iOS)
        .sideColumn(bar) { columnNewGame } rest: { columnRest }
        #endif
        #if os(iOS)
        // a tap beside the chat field puts the keyboard away. Not on the Mac (audit item 2): a
        // click on the room's background would take the keys from the game list (its arrow keys
        // and Return) and the chat field alike, and a gesture over the whole room sat on top of
        // the list's own clicks
        .onTapGesture {
            Keyboard.dismiss()
        }
        #endif
        .onAppear {
            LobbyEmitter.joinMainRoom()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                didEnterBackground = true
            } else if newPhase == .active && didEnterBackground {
                // Re-join main room after a real background to re-establish the server-side
                // room subscription. Skipped for inactive -> active (Control Center, alerts),
                // where the socket and room subscription never went away.
                didEnterBackground = false
                LobbyEmitter.joinMainRoom()
            }
        }
        // iOS: the sheets (the Mac opens the Stats and Admin windows instead: openStats, openAdmin)
        .sheet(isPresented: $showLeaderboard) {
            StatsView()
                .pageSheetSizing()
        }
        .sheet(isPresented: $showOnlineUsers) {
            // the Players sheet: who is online, and search (owner 2026-11-27)
            PlayersSheet()
        }
        #if os(iOS)
        // the Settings sheet (the Mac's gear opens Settings > Profile instead: openAccount)
        .sheet(isPresented: $showAccountSettings) {
            AccountSettingsView()
                .pageSheetSizing()
        }
        .sheet(isPresented: $admin.isPresented, onDismiss: { admin.close() }) {
            AdminPanelView(admin: admin)
                .pageSheetSizing()
        }
        #endif
    }

    /// The trophy: the Stats sheet (iOS) or window (macOS).
    private func openStats() {
        #if os(macOS)
        openWindow(id: MacWindowID.stats)
        #else
        showLeaderboard = true
        #endif
    }

    /// The gear: the Settings sheet (iOS) or the Settings window on its Profile pane (macOS, plan
    /// §3.1; Mac PR4b). Every gear calls this: the header's, the Duo bar's and the Mac toolbar's.
    private func openAccount() {
        #if os(macOS)
        MacSettingsView.select(.profile)
        openSettings()
        #else
        showAccountSettings = true
        #endif
    }

    #if os(macOS)
    /// The main room's controls in the window toolbar (Mac PR4b, plan §3.2): leading, the header's
    /// own actions (MainRoomControls: New Game, the spade menu with Tournament among its choices,
    /// and the trophy), with their words and the header's tints; trailing, the online count
    /// (Players), Admin (admins only), the gear (Settings > Profile), then the chat toggle in its
    /// own group. No Tournament or Stats button and no avatar (one action = one icon). One
    /// builder, shown only while the main room is the screen: ContentView crossfades a screen
    /// change for 0.3 s, and the items must not be clickable over a lobby meanwhile.
    @ToolbarContentBuilder
    private var macToolbar: some ToolbarContent {
        if appState.screen == .mainRoom {
            ToolbarItemGroup(placement: .navigation) {
                ForEach(MainRoomControls.items, id: \.self) { item in
                    macToolbarControl(item)
                }
            }
            // the flexible gap the window's title used to be: with the title gone from the main
            // room's toolbar (MacWindowSubtitle.showsTitle) the trailing group sat beside New Game
            ToolbarSpacer(.flexible, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                // the words only (a toolbar draws a Label's icon alone, which would hide the
                // number); a Label, so the item has a name in the overflow menu
                // the Players window (iOS: the Players sheet)
                Button { openWindow(id: MacWindowID.players) } label: {
                    Label("\(mainRoomState.onlineCount) online", systemImage: "person.2.fill")
                        .labelStyle(.titleOnly)
                        .monospacedDigit()
                }
                .accessibilityIdentifier("mainRoom.online")
                .macTooltip("Who is online, and find a player")
                if authState.isAdmin {
                    // admins only, as the web's main room header; the Mac's only Admin entry
                    Button(action: openAdmin) {
                        Label("Admin", systemImage: "shield.lefthalf.filled")
                    }
                    .accessibilityIdentifier("mainRoom.admin")
                    .macTooltip("Admin panel")
                }
                Button(action: openAccount) {
                    Label("Account settings", systemImage: "gearshape.fill")
                }
                .accessibilityIdentifier("mainRoom.settings")
                .macTooltip("Account settings")
            }
            // the chat toggle last, in its own group
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) { inspectorToggle }
        }
    }

    /// One of the header's actions as a toolbar item: its words show (owner 2026-11-16: a new
    /// player needs to see "New Game"), in the header's tints; its hint, identifier and session
    /// gate come from MainRoomControls as the header's do.
    @ViewBuilder
    private func macToolbarControl(_ item: MainRoomControls.Item) -> some View {
        let label = Label(MainRoomControls.title(item), systemImage: MainRoomControls.icon(item))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(color(item, in: .header))
        switch item {
        case .newGame:
            Menu { newGameChoices } label: { label }
                .menuIndicator(.hidden)
                .controlTraits(item)
                .macTooltip(MainRoomControls.hint(item))
        case .leaderboard:
            Button { openStats() } label: { label }
                .controlTraits(item)
                .macTooltip(MainRoomControls.hint(item))
        }
    }

    /// The inspector shows unless the player closed it.
    private var inspectorShown: Binding<Bool> {
        Binding(get: { !inspectorClosed }, set: { inspectorClosed = !$0 })
    }

    /// The toolbar's and the menu's chat toggle: opening it puts the cursor in the chat's field
    /// (MacChatFocus); the remembered open at launch does not.
    private func toggleChat() {
        inspectorClosed.toggle()
        MacChatFocus.shared.toggled(open: !inspectorClosed)
    }

    /// The toolbar's chat toggle. Its Opt-Cmd-I is View > Show Chat / Hide Chat's (BABCommands,
    /// through `.macCommands(inspector:)` above): one key, registered once.
    ///
    /// No unread badge here, deliberately (unlike the lobbies' toggles, `MacChatUnread`): the
    /// room-wide chat is the one players hide as noise, and a count would nag them back to it.
    private var inspectorToggle: some View {
        Button(action: toggleChat) {
            Label(MacChatInspectorPlace.label(open: !inspectorClosed), systemImage: "sidebar.trailing")
        }
        .accessibilityIdentifier("mainRoom.inspector")
        .help(inspectorClosed ? "Show the main room chat (\u{2325}\u{2318}I)" : "Hide the main room chat (\u{2325}\u{2318}I)")
    }
    #endif

    /// Only on the main room and only with the flag (`AdminState.open` checks it): either
    /// can have gone by the time the shield is tapped (a forceLogout, a game starting).
    private func openAdmin() {
        guard appState.screen == .mainRoom else { return }
        admin.open()
        #if os(macOS)
        // the panel opened (an admin): its window (AdminWindowView closes with the panel)
        if admin.isPresented { openWindow(id: MacWindowID.admin) }
        #endif
    }

    // MARK: - Lobby Browser

    /// iOS's lobby browser (the Mac shows `LobbyListView` alone: its header is `macToolbar`).
    private func lobbyBrowserPanel(_ top: TopBand) -> some View {
        VStack(spacing: 0) {
            #if os(iOS)
            if top.mode != .header { topPills.topPillLine(top) }
            #endif

            // Header: New Game (the spade menu) and the trophy (the leaderboard and records):
            // words when the whole row fits on one line; else New Game keeps
            // its word and the trophy is an icon (phones, the open Duo's 55% panel: owner
            // 2026-11-16, a new player needs to see "New Game"); icons only as the last
            // resort (large Dynamic Type on a narrow screen). Measured, not size-class
            // based, so no label ever wraps mid-word. Icon-only labels keep their title
            // for VoiceOver. In the vertical bar the same controls are toolbar items.
            if !bar.usesVerticalBar && top.mode == .header {
                ViewThatFits(in: .horizontal) {
                    lobbyHeader(.words)
                    lobbyHeader(.newGameWord)
                    lobbyHeader(.icons)
                }
                .padding()
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { headerHeight = $0 }

                Divider().background(Theme.inputBorder, ignoresSafeAreaEdges: .vertical)
            }

            // Lobby list
            LobbyListView(top: top)
        }
    }

    /// New Game's choices (`NewGameChoices`, shared with the Mac's empty main room's New Game).
    private var newGameChoices: some View { NewGameChoices(tournamentState: tournamentState) }

    /// How much of the header's action row shows words.
    enum HeaderWords { case words, newGameWord, icons }

    private func lobbyHeader(_ words: HeaderWords) -> some View {
        return HStack(spacing: words != .words ? 4 : 8) {
            // New Game and the trophy (MainRoomControls.items: the leaderboard and records, owner
            // 2026-11-26; the Stats icon is gone)
            ForEach(MainRoomControls.items, id: \.self) { item in
                headerControl(item, iconsOnly: words == .icons || (words == .newGameWord && item != .newGame))
            }

            Spacer(minLength: 8)

            Button(action: { showOnlineUsers = true }) {
                Text("\(mainRoomState.onlineCount) online")
                    .font(.caption)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundColor(Theme.textSecondary)
            }
            .macTooltip("Who is online, and find a player")

            if authState.isAdmin {
                // admins only, as the web's main room header
                Button(action: openAdmin) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.callout)
                        .foregroundColor(Theme.textSecondary)
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Admin")
                .accessibilityIdentifier("mainRoom.admin")
                .macTooltip("Admin panel")
            }

            Button(action: openAccount) {
                Image(systemName: "gearshape.fill")
                    .font(.callout)
                    .foregroundColor(Theme.textSecondary)
                    .frame(minWidth: 32, minHeight: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Account settings")
            .macTooltip("Account settings")
        }
    }

    /// One of the header's actions (MainRoomControls): its look, words, hint, identifier and
    /// whether it waits for the session all come from there.
    @ViewBuilder
    private func headerControl(_ item: MainRoomControls.Item, iconsOnly: Bool) -> some View {
        let label = headerLabel(MainRoomControls.title(item), icon: MainRoomControls.icon(item),
                                color: color(item, in: .header), iconsOnly: iconsOnly)
        switch item {
        case .newGame:
            Menu { newGameChoices } label: { label }
                .menuIndicator(.hidden)
                .controlTraits(item)
                .macTooltip(MainRoomControls.hint(item))
        case .leaderboard:
            Button { openStats() } label: { label }
                .controlTraits(item)
                .macTooltip(MainRoomControls.hint(item))
        }
    }

    private func color(_ item: MainRoomControls.Item, in place: MainRoomControls.Place) -> Color {
        switch MainRoomControls.tint(item, in: place) {
        case .primary: return Theme.primary
        case .gold: return Theme.gold
        case .plain: return Theme.textPrimary
        }
    }

    // MARK: - Vertical bar (iOS 27.1)

    /// The header's controls as toolbar items, in two pills (`MainRoomControls.barPill`): New
    /// Game alone on top; the trophy, the online count (Players), Admin and the account settings
    /// as the trailing group.
    @ToolbarContentBuilder
    private var barControls: some ToolbarContent {
        ToolbarItemGroup(placement: .barLeading) {
            ForEach(MainRoomControls.barItems(.play), id: \.self) { item in
                barControl(item)
            }
        }
        ToolbarItemGroup(placement: .barTrailing) {
            ForEach(MainRoomControls.barItems(.browse), id: \.self) { item in
                barControl(item)
            }
            // The vertical bar lays out symbols only (a text or custom label lands outside
            // the column), and a badge reads as an alert: the count is in the chat header.
            Button(action: { showOnlineUsers = true }) {
                Label("\(mainRoomState.onlineCount) online", systemImage: "person.2.fill")
            }
            if authState.isAdmin {
                Button(action: openAdmin) {
                    Label("Admin", systemImage: "shield.lefthalf.filled")
                }
                .accessibilityIdentifier("mainRoom.admin")
            }
            Button(action: openAccount) {
                Label("Account settings", systemImage: "gearshape.fill")
            }
        }
    }

    #if os(iOS)
    /// The same controls in two pills on one line (the open Duo and the iPad in portrait: `TopPills`),
    /// the column turned on its side: New Game alone, the rest together, symbols only, all white but
    /// the spade (owner 2026-12-25); the online count is beside "Chat" (`TopChatTitle`).
    private var topPills: some View {
        // side by side at the leading edge, as far apart as in the column (owner 2026-12-25)
        HStack(spacing: Theme.Space.s4) {
            columnNewGame.topPill()
            HStack(spacing: 0) { columnRest }
                .foregroundStyle(Theme.textPrimary)
                .topPill(several: true)
            Spacer(minLength: 0)
        }
    }

    /// The same controls in the app's own column (a wide iPad), symbols only as in the bar (owner
    /// 2026-12-21: no word under New Game).
    private var columnNewGame: some View {
        barControl(.newGame).foregroundStyle(color(.newGame, in: .bar))
    }

    @ViewBuilder private var columnRest: some View {
        ForEach(MainRoomControls.barItems(.browse), id: \.self) { barControl($0).foregroundStyle(color($0, in: .bar)) }
        Button(action: { showOnlineUsers = true }) {
            Label("\(mainRoomState.onlineCount) online", systemImage: "person.2.fill")
        }
        if authState.isAdmin {
            Button(action: openAdmin) { Label("Admin", systemImage: "shield.lefthalf.filled") }
                .accessibilityIdentifier("mainRoom.admin")
        }
        Button(action: openAccount) { Label("Account settings", systemImage: "gearshape.fill") }
    }
    #endif

    /// One of the bar's actions (the vertical bar lays out symbols only).
    @ViewBuilder
    private func barControl(_ item: MainRoomControls.Item) -> some View {
        let label = Label(MainRoomControls.title(item), systemImage: MainRoomControls.icon(item))
        switch item {
        case .newGame:
            Menu { newGameChoices } label: { label }
                .tint(color(item, in: .bar))
                .controlTraits(item)
        case .leaderboard:
            Button { openStats() } label: { label }
                .tint(color(item, in: .bar))
                .controlTraits(item)
        }
    }

    /// A header control's look (a Button's or New Game's Menu's label).
    private func headerLabel(_ title: String, icon: String, color: Color, iconsOnly: Bool) -> some View {
        Label(title, systemImage: icon)
            .labelStyle(HeaderLabelStyle(iconsOnly: iconsOnly))
            .font(.callout.bold())
            .foregroundColor(color)
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: iconsOnly ? 44 : nil, minHeight: 32)
            .contentShape(Rectangle())
    }
}

/// Title + icon, or icon only (the title stays the accessibility label).
private struct HeaderLabelStyle: LabelStyle {
    let iconsOnly: Bool
    func makeBody(configuration: Configuration) -> some View {
        if iconsOnly {
            IconOnlyLabelStyle().makeBody(configuration: configuration)
        } else {
            TitleAndIconLabelStyle().makeBody(configuration: configuration)
        }
    }

}

/// New Game's choices (owner 2026-11-26: a native menu on the control, replacing the
/// confirmation dialog; then "we could fold tournament into the spade menu"): each one's name
/// with its one line as the item's subtitle (a Button whose label is two Texts: title +
/// subtitle, iOS 17+; `NewGameChoice`). "Back Alley Bridge" sends createLobby {} as before,
/// "Get Your Bid" createLobby {mode: 'gyb'}, "Tournament" createTournament (what the trophy
/// sent until then). The content of every New Game menu: the header's, the Duo bar's, the Mac
/// toolbar's and the Mac's empty main room's (`LobbyListView`).
struct NewGameChoices: View {
    /// Passed in, not read from the environment: a menu's content in a toolbar item is no place
    /// to count on an environment object.
    let tournamentState: TournamentState
    @ObservedObject private var socketService = SocketService.shared

    var body: some View {
        ForEach(NewGameChoice.allCases) { choice in
            Button { start(choice) } label: {
                Text(choice.title)
                Text(choice.blurb)
            }
            .accessibilityIdentifier(choice.identifier)
            .menuItemWordsOnMac("\(choice.title), \(choice.blurb)")
        }
    }

    /// The choice was made: only while the main room may still send (the session gate).
    private func start(_ choice: NewGameChoice) {
        guard socketService.canSendMainRoomActions else { return }
        if let mode = choice.lobbyMode {
            LobbyEmitter.createLobby(mode: mode)
        } else {
            TournamentRejoin.startFromMainRoom(tournamentState)
            TournamentEmitter.createTournament()
        }
    }
}

private extension View {
    /// A main room control's hint, identifier and session gate (MainRoomControls): New Game sends,
    /// so it waits for the session; the trophy opens a sheet and never waits.
    func controlTraits(_ item: MainRoomControls.Item) -> some View {
        modifier(MainRoomControlTraits(item: item))
    }
}

private struct MainRoomControlTraits: ViewModifier {
    let item: MainRoomControls.Item
    @ObservedObject private var socketService = SocketService.shared

    @ViewBuilder
    func body(content: Content) -> some View {
        let gated = content
            .accessibilityHint(MainRoomControls.hint(item))
            .disabled(MainRoomControls.waitsForSession(item) && !socketService.canSendMainRoomActions)
        if let id = MainRoomControls.identifier(item) {
            gated.accessibilityIdentifier(id)
        } else {
            gated
        }
    }
}
