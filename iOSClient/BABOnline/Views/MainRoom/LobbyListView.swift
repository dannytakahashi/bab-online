import SwiftUI

struct LobbyListView: View {
    @EnvironmentObject var mainRoomState: MainRoomState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var tournamentState: TournamentState
    @ObservedObject private var socketService = SocketService.shared
    /// The one-time game notifications question at the top of the list (`GamePushAsk`).
    @ObservedObject private var pushAsk = GamePushAsk.shared
    #if os(macOS)
    /// The Mac list's selected row (`MacLobbyList`, audit item 2).
    @State private var selection: MainRoomRowID?
    #endif
    /// Under top pills (the open Duo and the iPad in portrait) each game is a rounded card between the
    /// pills' edges, and the empty room's words sit in the middle of the column.
    var top = TopBand()
    private var cards: Bool { top.mode != .header }
    /// The list's height, to centre the empty room's words.
    @State private var height: CGFloat = 0

    var body: some View {
        rooms
            // the question is due once the room stays empty, with the session up, for
            // `GamePushAsk.emptyWait` (the lists arrive a moment after the room shows)
            .task(id: isEmpty && socketService.canSendMainRoomActions) {
                guard isEmpty, socketService.canSendMainRoomActions else { return }
                try? await Task.sleep(for: GamePushAsk.emptyWait)
                guard !Task.isCancelled else { return }
                pushAsk.roomStayedEmpty()
            }
            .task { await pushAsk.checkPermission() }
            // back from Settings: an allowed or refused permission shows or hides the card
            .onReceive(NotificationCenter.default.publisher(for: AppPresence.becomeActiveNotification)) { _ in
                Task { @MainActor in await pushAsk.checkPermission() }
            }
    }

    @ViewBuilder
    private var rooms: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            if pushAsk.shows {
                GamePushAskCard(ask: pushAsk)
                Divider()
            }
            macRooms
        }
        #else
        iosRooms
        #endif
    }

    #if os(macOS)
    @ViewBuilder
    private var macRooms: some View {
        if isEmpty {
            macEmptyState
        } else {
            // a system List: selection, arrow keys, Return / double click, the row menu and Game >
            // Join / Spectate / View Players (MacLobbyList)
            MacLobbyList(rows: MainRoomRow.of(lobbies: mainRoomState.lobbies, games: mainRoomState.inProgressGames,
                                              tournaments: mainRoomState.tournaments, me: authState.username),
                         canSend: socketService.canSendMainRoomActions, selection: $selection,
                         perform: { $0.perform(tournamentState: tournamentState) }) { row in
                rowView(row)
            }
        }
    }
    #else
    private var iosRooms: some View {
        ScrollView {
            // the question needs no session: it sits outside the rows' session gate
            if pushAsk.shows {
                GamePushAskCard(ask: pushAsk)
            }
            LazyVStack(spacing: cards ? Theme.Space.s2 : 1) {
                if isEmpty {
                    // centred, a little above the middle (110: its own top air and half its height)
                    emptyState.padding(.top, cards ? max(0, height * 0.42 - 110) : 0)
                } else {
                    // Waiting lobbies
                    ForEach(mainRoomState.lobbies) { lobby in
                        LobbyRowView(lobby: lobby, isInProgress: false)
                    }

                    // In-progress games
                    if !mainRoomState.inProgressGames.isEmpty {
                        Text("In Progress")
                            .font(.caption.bold())
                            .foregroundColor(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, cards ? TopPills.edge * 2 : 16)
                            .padding(.top, cards ? Theme.Space.s2 : Theme.Space.s3)

                        ForEach(mainRoomState.inProgressGames) { game in
                            LobbyRowView(lobby: game, isInProgress: true)
                        }
                    }

                    // Tournaments
                    if !mainRoomState.tournaments.isEmpty {
                        Text("Tournaments")
                            .font(.caption.bold())
                            .foregroundColor(Theme.warning)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, cards ? TopPills.edge * 2 : 16)
                            .padding(.top, cards ? Theme.Space.s2 : Theme.Space.s3)

                        ForEach(mainRoomState.tournaments) { tournament in
                            TournamentRowView(tournament: tournament)
                        }
                    }
                }
            }
            // Join / Spectate wait for the session and a foreground probe (SocketService.canSendMainRoomActions); the list still scrolls
            .disabled(!socketService.canSendMainRoomActions)
            .environment(\.lobbyCards, cards)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
        .modifier(ListUnderPills(top: top))
    }
    #endif

    private var isEmpty: Bool {
        mainRoomState.lobbies.isEmpty && mainRoomState.inProgressGames.isEmpty && mainRoomState.tournaments.isEmpty
    }

    #if os(macOS)
    /// No games yet, the Mac's way (owner 2026-12-04: "increase the size of the suits and message
    /// here a lot"): a ContentUnavailableView centred in the list's area, as the Players window's
    /// and the Admin tables' empty states. Its image is the four suits in their colours (the
    /// app icon's), its title "No Games" and its line `MainRoomEmptyState.description`; its one
    /// action, New Game, opens the toolbar's New Game choices (`NewGameChoices`: the same menu,
    /// the same session gate). VoiceOver reads the title and the line as one element (the suits
    /// hidden), then New Game. Gone as soon as a lobby, a game or a tournament arrives (`isEmpty`).
    private var macEmptyState: some View {
        ContentUnavailableView {
            Label {
                // larger than ContentUnavailableView's own title (about 15 pt bold, grey, on the
                // Mac): the room's window is large, and the owner asked for the words "a lot" bigger
                Text(MainRoomEmptyState.title)
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(.primary)
            } icon: {
                HStack(spacing: MainRoomEmptyState.suitSpacing) {
                    ForEach(Self.suits, id: \.1) { suit, symbol in
                        // sized by frame: ContentUnavailableView sets its image slot's symbol
                        // size itself (a font here is not read), about 32 pt tall
                        Image(systemName: "suit.\(symbol).fill")
                            .resizable()
                            .scaledToFit()
                            .frame(width: MainRoomEmptyState.suitSize, height: MainRoomEmptyState.suitSize)
                            .foregroundStyle(Theme.suitOnDark(suit))
                    }
                }
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MainRoomEmptyState.spoken)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("mainRoom.emptyTitle")
        } description: {
            // no font here: ContentUnavailableView sets its description's size itself (about
            // 15 pt on the Mac) and a font on this Text is not read
            Text(MainRoomEmptyState.description)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        } actions: {
            Menu { NewGameChoices(tournamentState: tournamentState) } label: {
                Text(MainRoomEmptyState.action)
            }
            .menuIndicator(.hidden)
            .controlSize(.large)
            .fixedSize()
            .accessibilityHint(MainRoomControls.hint(.newGame))
            .accessibilityIdentifier("mainRoom.emptyNewGame")
            // New Game sends, so it waits for the session (MainRoomControls.waitsForSession), as
            // the toolbar's does
            .disabled(!socketService.canSendMainRoomActions)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mainRoom.empty")
    }

    /// The four suits in the icon's order, with their SF Symbol names.
    private static let suits: [(Suit, String)] = [(.spades, "spade"), (.hearts, "heart"), (.diamonds, "diamond"), (.clubs, "club")]
    #endif

    #if !os(macOS)
    /// No games yet: the four suits and the invitation (iOS; the Mac's is `macEmptyState`).
    private var emptyState: some View {
        VStack(spacing: Theme.Space.s3) {
            // the four suits, as on the app icon (owner: something card
            // related, not a game controller)
            HStack(spacing: Theme.Space.s2) {
                ForEach([(Suit.spades, "spade"), (.hearts, "heart"), (.diamonds, "diamond"), (.clubs, "club")], id: \.1) { suit, symbol in
                    Image(systemName: "suit.\(symbol).fill")
                        .foregroundColor(Theme.suitOnDark(suit))
                }
            }
            .font(.title)
            .opacity(0.8)
            .accessibilityHidden(true)
            Text("No games available")
                .foregroundColor(Theme.textDim)
            Text("Create one to get started!")
                .font(.caption)
                .foregroundColor(Theme.textDim)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
    #endif

    #if os(macOS)
    /// A row of the Mac list: the same card content as iOS's.
    @ViewBuilder
    private func rowView(_ row: MainRoomRow) -> some View {
        switch row.id {
        case let .lobby(id):
            if let lobby = mainRoomState.lobbies.first(where: { $0.id == id }) {
                LobbyRowView(lobby: lobby, isInProgress: false)
            }
        case let .game(id):
            if let game = mainRoomState.inProgressGames.first(where: { $0.id == id }) {
                LobbyRowView(lobby: game, isInProgress: true)
            }
        case let .tournament(id):
            if let tournament = mainRoomState.tournaments.first(where: { $0.id == id }) {
                TournamentRowView(tournament: tournament)
            }
        }
    }
    #endif
}

/// A main-room card: a waiting lobby (name, n/4 or n/8, the members' names, Join / Rejoin / Full) or
/// a game in progress (the teams, "Hand N", each team's score in its color, "N watching",
/// Spectate), as the web's MainRoom.js cards.
struct LobbyRowView: View {
    let lobby: Lobby
    let isInProgress: Bool
    @EnvironmentObject var authState: AuthState
    #if os(macOS)
    /// A selected row of the Mac's list (the accent fill while the list has the keys): its words
    /// go white, as a system list's (`RowInk`).
    @Environment(\.backgroundProminence) private var prominence
    private var ink: RowInk { RowInk(emphasized: prominence == .increased) }
    #else
    private var ink: RowInk { RowInk(emphasized: false) }
    #endif

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Space.s1) {
                Text(lobby.name)
                    .font(.body.bold())
                    .foregroundColor(ink(Theme.textPrimary))

                // Get Your Bid: the gold chip (the web's card chip)
                if lobby.mode == .gyb { GybChip() }

                if isInProgress, let progress = lobby.progress {
                    progressLines(progress)
                } else {
                    // "n/8" for a family lobby (memberCount / capacity, 1.2.2 (12)), else "n/4"
                    Text("\(lobby.countText) players")
                        .font(.caption)
                        .foregroundColor(ink.secondary(Theme.textSecondary))

                    if !isInProgress, !lobby.players.isEmpty {
                        Text(lobby.memberNames)
                            .font(.caption)
                            .foregroundColor(ink.secondary(Theme.textSecondary))
                            .lineLimit(2)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .modifier(SpokenLabel(text: spokenProgress))
            .accessibilityIdentifier("lobbyCard.\(lobby.id)")

            Spacer()

            if isInProgress {
                #if os(macOS)
                MacLobbyRowButton(title: "Spectate") { LobbyEmitter.joinAsSpectator(gameId: lobby.id) }
                #else
                Button(action: {
                    LobbyEmitter.joinAsSpectator(gameId: lobby.id)
                }) {
                    Text("Spectate")
                        .font(.callout.bold())
                        .padding(.horizontal, Theme.Space.s4)
                        .padding(.vertical, Theme.Space.s2)
                        .secondaryButtonStyle()
                }
                .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
                #endif
            } else {
                switch lobby.action(for: authState.username) {
                case .full:
                    #if os(macOS)
                    // a state, not a control: plain secondary words beside the rows' push buttons
                    Text("Full")
                        .foregroundColor(ink.secondary(Theme.textSecondary))
                    #else
                    Text("Full")
                        .font(.callout.bold())
                        .foregroundColor(Theme.buttonDisabledForeground)
                        .padding(.horizontal, Theme.Space.s5)
                        .padding(.vertical, Theme.Space.s2)
                        .background(Theme.buttonDisabled)
                        .cornerRadius(Theme.Radius.sm)
                    #endif
                case .join, .rejoin:
                    // Rejoin: a full lobby that still holds my seat; joinLobby moves the
                    // seat to this socket (the server answers lobbyCreated)
                    let rejoin = lobby.action(for: authState.username) == .rejoin
                    #if os(macOS)
                    MacLobbyRowButton(title: rejoin ? "Rejoin" : "Join", identifier: rejoin ? "lobby.rejoin" : "lobby.join") {
                        LobbyEmitter.joinLobby(lobbyId: lobby.id)
                    }
                    #else
                    Button(action: {
                        LobbyEmitter.joinLobby(lobbyId: lobby.id)
                    }) {
                        Text(rejoin ? "Rejoin" : "Join")
                            .font(.callout.bold())
                            .foregroundColor(Theme.buttonForeground)
                            .padding(.horizontal, rejoin ? Theme.Space.s4 : Theme.Space.s5)
                            .padding(.vertical, Theme.Space.s2)
                            .background(Theme.buttonBackground)
                            .cornerRadius(Theme.Radius.sm)
                    }
                    .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
                    .accessibilityIdentifier(rejoin ? "lobby.rejoin" : "lobby.join")
                    #endif
                }
            }
        }
        .lobbyRowChrome()
    }

    /// VoiceOver for an in-progress card: the names, then the hand, scores and watchers in
    /// words ("a and c 120", not "a/c: 120 | ..."); nil keeps the combined visible texts.
    private var spokenProgress: String? {
        let mode = lobby.mode == .gyb ? "\(GybRules.name). " : ""
        guard isInProgress, let spoken = lobby.progress?.spokenSummary, !spoken.isEmpty else {
            return mode.isEmpty ? nil : "\(lobby.name). \(mode)\(isInProgress ? "" : "\(lobby.countText) players")"
        }
        return "\(lobby.name). \(mode)\(spoken)"
    }

    /// "Hand 5 • 2 watching", then "a/c: 120 | b/d: 85" in the team colors.
    @ViewBuilder
    private func progressLines(_ progress: GameProgress) -> some View {
        let head = [progress.handText, progress.watchingText].compactMap { $0 }
        if !head.isEmpty {
            Text(head.joined(separator: " \u{2022} "))
                .font(.caption)
                .foregroundColor(ink.secondary(Theme.textSecondary))
        }
        if let solo = progress.soloText {
            Text(solo)
                .font(.caption)
                .foregroundColor(ink.secondary(Theme.textSecondary))
                .lineLimit(2)
        } else if let team1 = progress.teamText(1), let team2 = progress.teamText(2) {
            Text("\(Text(team1).foregroundColor(ink(Theme.teamA))) | \(Text(team2).foregroundColor(ink(Theme.teamB)))")
                .font(.caption)
                .foregroundColor(ink.secondary(Theme.textSecondary))
                .lineLimit(2)
        }
    }
}

struct TournamentRowView: View {
    let tournament: TournamentSummary
    @EnvironmentObject var tournamentState: TournamentState
    #if os(macOS)
    /// A selected row of the Mac's list (the accent fill while the list has the keys): its words
    /// go white, as a system list's (`RowInk`).
    @Environment(\.backgroundProminence) private var prominence
    private var ink: RowInk { RowInk(emphasized: prominence == .increased) }
    #else
    private var ink: RowInk { RowInk(emphasized: false) }
    #endif

    private var phaseDescription: String {
        // Cut for a buck (additive `cut: true`; the phase reads round_active for everyone)
        if tournament.cut { return CutCopy.mainRoomCard }
        switch tournament.phase {
        // the host's pick, 1 to 5 (the web's "Waiting for players · 3 rounds")
        case "lobby": return TournamentRounds.lobbyCardLine(totalRounds: tournament.totalRounds)
        case "round_active": return "Round \(tournament.currentRound) of \(tournament.totalRounds)"
        case "between_rounds": return "Between rounds (\(tournament.currentRound)/\(tournament.totalRounds))"
        case "cut": return CutCopy.mainRoomCard
        case "complete": return "Complete"
        default: return tournament.phase
        }
    }

    private var canJoin: Bool {
        // New entrants can only join before the tournament starts; returning
        // members are re-attached automatically at sign-in
        LobbyRowAction.canJoin(tournament)
    }

    private var canSpectate: Bool { LobbyRowAction.canSpectate(tournament) }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Space.s1) {
                HStack(spacing: 6) {
                    Image(systemName: "trophy.fill")
                        .font(.caption)
                        .foregroundColor(ink(Theme.warning))
                        .accessibilityHidden(true)
                    Text(tournament.name)
                        .font(.body.bold())
                        .foregroundColor(ink(Theme.warning))
                }

                Text("\(tournament.playerCount) players \u{2022} \(phaseDescription)")
                    .font(.caption)
                    .foregroundColor(ink.secondary(Theme.textSecondary))
            }

            Spacer()

            if canJoin {
                #if os(macOS)
                MacLobbyRowButton(title: "Join") { LobbyRowAction.joinTournament(id: tournament.id).perform(tournamentState: tournamentState) }
                #else
                Button(action: {
                    TournamentRejoin.startFromMainRoom(tournamentState)
                    TournamentEmitter.joinTournament(tournamentId: tournament.id)
                }) {
                    Text("Join")
                        .font(.callout.bold())
                        .foregroundColor(Theme.buttonForeground)
                        .padding(.horizontal, Theme.Space.s5)
                        .padding(.vertical, Theme.Space.s2)
                        .background(Theme.buttonBackground)
                        .cornerRadius(Theme.Radius.sm)
                }
                .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
                #endif
            } else if canSpectate {
                #if os(macOS)
                MacLobbyRowButton(title: "Spectate") { LobbyRowAction.spectateTournament(id: tournament.id).perform(tournamentState: tournamentState) }
                #else
                Button(action: {
                    TournamentRejoin.startFromMainRoom(tournamentState)
                    TournamentEmitter.spectateTournament(tournamentId: tournament.id)
                }) {
                    Text("Spectate")
                        .font(.callout.bold())
                        .padding(.horizontal, Theme.Space.s4)
                        .padding(.vertical, Theme.Space.s2)
                        .secondaryButtonStyle()
                }
                .bareButtonStyle()  // the face is the label's own (no push-button bezel round it on the Mac)
                #endif
            }
        }
        .lobbyRowChrome()
    }
}

/// A main-room row's text colours: as designed, or, in a selected row of the Mac's list while it
/// has the keys (`backgroundProminence == .increased`, the accent fill), white as a system
/// list's selected text. iOS is never emphasized.
struct RowInk {
    let emphasized: Bool

    func callAsFunction(_ color: Color) -> Color { emphasized ? .white : color }
    /// A secondary line's colour.
    func secondary(_ color: Color) -> Color { emphasized ? Color.white.opacity(0.85) : color }
}

private extension View {
    /// A row's padding and ground: iOS's card (the surface fill, the list's 1 pt gaps between
    /// cards); in the Mac's List the system's row (its own insets, clear, so the selection shows).
    @ViewBuilder
    func lobbyRowChrome() -> some View {
        #if os(macOS)
        self.padding(.vertical, Theme.Space.s1)
        #else
        modifier(LobbyRowGround())
        #endif
    }
}

/// Replaces an element's VoiceOver label when there is one to say; nil leaves it alone.
private struct SpokenLabel: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text { content.accessibilityLabel(text) } else { content }
    }
}

#if os(iOS)
/// A row's ground: a band the column's width, or under the top pills a rounded card between their edges.
private struct LobbyRowGround: ViewModifier {
    @Environment(\.lobbyCards) private var cards

    func body(content: Content) -> some View {
        if cards {
            content
                .padding(.horizontal, TopPills.edge)
                .padding(.vertical, Theme.Space.s3)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: TopPills.side / 2, style: .continuous))
                .padding(.horizontal, TopPills.edge)
        } else {
            content
                .padding(.horizontal)
                .padding(.vertical, Theme.Space.s3)
                .background(Theme.surface, ignoresSafeAreaEdges: .vertical)
        }
    }
}

/// The list's top under the pills: in the strip it scrolls on under them and dissolves; in the row it
/// ends there and fades.
private struct ListUnderPills: ViewModifier {
    let top: TopBand
    private var gap: CGFloat { top.mode == .header ? 0 : TopPills.gap }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), top.mode == .strip {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            // the fade is in the air under the pills: at rest the first card is whole
            content.contentMargins(.top, gap, for: .scrollContent)
                .fadesUnderTopPills(top)
                .padding(.top, -gap)
        }
    }
}

private extension EnvironmentValues {
    /// The game list's rows are rounded cards (`LobbyRowGround`).
    @Entry var lobbyCards = false
}
#endif
