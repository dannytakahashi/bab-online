#if os(macOS)
import SwiftUI

// The Mac's game lobby (owner 2026-12-04, on the iOS-style page in a Mac window: "I think this
// page could also be given some native macOS design thought? at least the ready button doesn't
// need to be so far toward the bottom?"). A grouped Form on the window's own background, no felt:
// the lobby's name is the window's title (MacWindowSubtitle), Leave and the mic are the window
// toolbar's (`MacGameLobbyToolbar`), the players a "Players" section with the ready count in its
// header, the options a section of their own, and Add Bot and Ready a button row at the foot of
// the content (Ready the prominent default button: Return), never a slab at the window's bottom.
// iOS keeps GameLobbyView's own layout; every rule, word and identifier is the iOS view's.

/// The Mac lobby's pure rules: the Ready button's form and a row's secondary words.
enum MacLobbyRules {
    /// The Ready button's three forms (the iOS button's words).
    enum ReadyButton: Equatable {
        /// Not ready: the prominent default button (Return).
        case ready
        /// Ready: a plain push button that takes it back (Cmd-R too); never the default button,
        /// so a Return meant for something else never unreadies.
        case unready
        /// The table filled without me: a disabled button saying so (the server would refuse Ready).
        case tableFull

        static func of(isReady: Bool, watchesOnly: Bool) -> ReadyButton {
            if watchesOnly { return .tableFull }
            return isReady ? .unready : .ready
        }

        var title: String {
            switch self {
            case .ready: "Ready"
            case .unready: "Unready"
            case .tableFull: VoiceCopy.tableFull
            }
        }

        /// The accent-filled default button (`.borderedProminent`, Return).
        var isDefault: Bool { self == .ready }
    }

    /// One piece of a row's secondary line, with the identifier the tests read (iOS's ids).
    struct Note: Equatable {
        let text: String
        var id: String? = nil
        /// Drawn in the system green (Playing).
        var positive = false
    }

    /// A row's secondary line: "You", "Host" (`lobby.host`), "Bot", then at most one state, in the
    /// iOS row's order: Not back yet (`lobby.returning`), Reconnecting… (`lobby.reconnecting`),
    /// Still on the results (`lobby.onResults`), else Playing / Will watch / Sitting out
    /// (`lobby.status.<name>`). Names, never team numbers.
    static func notes(_ player: LobbyPlayer, isCurrentUser: Bool, isHost: Bool, isReconnecting: Bool,
                      status: LobbySeatStatus?) -> [Note] {
        var notes: [Note] = []
        if isCurrentUser { notes.append(Note(text: "You")) }
        if isHost { notes.append(Note(text: "Host", id: "lobby.host")) }
        if player.isBot { notes.append(Note(text: "Bot")) }
        if player.returning, !player.isBot {
            notes.append(Note(text: PlayAgainCopy.notBackYet, id: "lobby.returning"))
        } else if isReconnecting {
            notes.append(Note(text: "Reconnecting\u{2026}", id: "lobby.reconnecting"))
        } else if player.showsOnResults(isCurrentUser: isCurrentUser, isReconnecting: isReconnecting) {
            notes.append(Note(text: PlayAgainCopy.stillOnResults, id: "lobby.onResults"))
        } else if let status {
            notes.append(Note(text: status.rawValue, id: "lobby.status.\(player.username)", positive: status == .playing))
        }
        return notes
    }

    /// The Players section's header ("Players") and its trailing count ("Ready 2/4").
    static let playersHeader = "Players"
    static let optionsHeader = "Options"
    static let emptySeat = "Waiting for player..."
    /// The button row's side inset from the form's column: inside the sections' cards, as a
    /// dialog's buttons sit inside its content (measured in the VM at 1180 x 820: the cards start
    /// 28 pt in, their text 38 pt in less the bordered button's own padding).
    static let buttonRowInset: CGFloat = 38

    /// How many empty seats the list shows: the table's seats while fewer are in, never over a
    /// place saved for the last game's expected players (the iOS view's range).
    static func emptySeats(players: Int, seats: Int, expected: Int) -> Int {
        max(0, seats - expected - players)
    }
}

/// The lobby's content on the Mac: GameLobbyScreen hands it the screen's state and actions (iOS
/// lays the same out itself).
struct MacGameLobbyForm: View {
    @EnvironmentObject private var authState: AuthState
    @EnvironmentObject private var lobbyState: LobbyState

    let isReady: Bool
    let watchesOnly: Bool
    let canSend: Bool
    let removing: Set<String>
    let releasing: Set<String>
    /// The switch's shown value (a sent one while it waits) and whether a send waits.
    let rotateOn: Bool
    let rotateWaiting: Bool
    let toggleReady: () -> Void
    let addBot: () -> Void
    let removeBot: (LobbyPlayer) -> Void
    let release: (String) -> Void
    let setRotate: (Bool) -> Void

    private var me: String? { authState.username }
    private var isHost: Bool { lobbyState.isHost(me) }
    private var mayRelease: Bool { lobbyState.canRelease(me) }
    private var readyButton: MacLobbyRules.ReadyButton { .of(isReady: isReady, watchesOnly: watchesOnly) }

    /// The form's whole height (its content and bottom inset), measured from its scroll view: the form
    /// is never taller, so the button row sits right under the last section, and in a window too
    /// short for it the form scrolls above the row, which stays in view (a dialog's buttons).
    @State private var formHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if lobbyState.mode == .gyb { gybSection }
                playersSection
                if !lobbyState.expected.isEmpty { expectedSection }
                if lobbyState.offersRotatePartners { optionsSection }
            }
            .formStyle(.grouped)
            .onScrollGeometryChange(for: CGFloat.self) { g in
                // the top inset is the toolbar's, which the form scrolls under outside its own
                // frame (counting it left a toolbar's height of empty form above the buttons)
                g.contentSize.height + g.contentInsets.bottom
            } action: { _, height in
                if abs(height - formHeight) > 0.5 { formHeight = height }
            }
            .frame(maxHeight: formHeight > 0 ? formHeight : .infinity)
            .accessibilityIdentifier("lobby.players")
            actionRow
                .padding(.horizontal, MacLobbyRules.buttonRowInset)
                .padding(.bottom, Theme.Space.s5)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: MacChatInspectorPlace.contentColumnMaxWidth)
        .frame(maxWidth: .infinity)
        // the voice panel tip, once (VoicePanelTip): at the content's top, under the toolbar's mic
        .overlay(alignment: .top) {
            VoicePanelTipToast()
                .padding(.top, Theme.Space.s2)
        }
    }

    // MARK: - Sections

    /// Get Your Bid: the mode above the seats (the web's lobbyMode line).
    private var gybSection: some View {
        Section {
            Text(GybRules.blurb)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(GybRules.name). \(GybRules.blurb)")
                .accessibilityIdentifier("lobby.mode")
        } header: {
            Text(GybRules.name)
        }
    }

    private var playersSection: some View {
        Section {
            ForEach(lobbyState.players) { player in
                MacLobbyPlayerRow(player: player,
                                  isCurrentUser: player.username == me,
                                  isHost: !player.isBot && lobbyState.isHost(player.username),
                                  isReconnecting: lobbyState.isReconnecting(player),
                                  status: LobbySeatStatus.of(player, in: lobbyState.players, seats: lobbyState.seats),
                                  onRemove: { removeBot(player) },
                                  isRemoving: removing.contains(player.id) || !canSend,
                                  onRelease: mayRelease ? { release(player.username) } : nil,
                                  isReleasing: releasing.contains(player.username) || !canSend)
            }
            ForEach(0..<MacLobbyRules.emptySeats(players: lobbyState.players.count, seats: lobbyState.seats,
                                                 expected: lobbyState.expected.count), id: \.self) { _ in
                emptySeat
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(MacLobbyRules.playersHeader)
                Spacer(minLength: Theme.Space.s3)
                MacLobbyCountText(count: LobbyCount(lobbyState))
            }
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.s3) {
                // family lobbies: who plays, while more are here than the table seats
                if lobbyState.hasSettings && lobbyState.hasExtras {
                    Text(VoiceCopy.lobbyHint(seats: lobbyState.seats))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("lobby.voiceHint")
                }
            }
        }
    }

    private var emptySeat: some View {
        HStack(spacing: Theme.Space.s3) {
            Image(systemName: "person.crop.circle.dashed")
                .font(.title2)
                .foregroundStyle(.tertiary)
                .frame(width: MacLobbyPlayerRow.avatarSize, height: MacLobbyPlayerRow.avatarSize)
                .accessibilityHidden(true)
            Text(MacLobbyRules.emptySeat)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    /// The last game's older-app players whose place is saved (no row yet): "Not back yet", and
    /// for the host (or anyone while the host is held) Don't wait.
    private var expectedSection: some View {
        Section {
            ForEach(lobbyState.expected, id: \.self) { name in
                HStack(spacing: Theme.Space.s3) {
                    Image(systemName: "person.crop.circle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .frame(width: MacLobbyPlayerRow.avatarSize, height: MacLobbyPlayerRow.avatarSize)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name)
                        Text(PlayAgainCopy.notBackYet)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("lobby.expected.\(name)")
                    Spacer(minLength: 0)
                    if mayRelease {
                        MacDontWaitButton(username: name, isReleasing: releasing.contains(name) || !canSend) { release(name) }
                    }
                }
            }
        } header: {
            Text(PlayAgainCopy.expected)
                .accessibilityIdentifier("lobby.expected")
        }
    }

    /// Rotate partners (owner 2026-11-28): the host's switch, read-only for everyone else; the
    /// label alone (owner 2026-12-02), the host-picks hint as its tooltip and VoiceOver hint.
    private var optionsSection: some View {
        Section {
            Toggle(RotatePartnersCopy.label, isOn: Binding(get: { rotateOn }, set: { setRotate($0) }))
                .toggleStyle(.switch)
                .disabled(!isHost || !canSend || rotateWaiting)
                .accessibilityHint(isHost ? "" : RotatePartnersCopy.readOnlyHint)
                .accessibilityIdentifier("lobby.rotatePartners")
                .macTooltip(isHost ? "" : RotatePartnersCopy.readOnlyHint)
        } header: {
            Text(MacLobbyRules.optionsHeader)
                .accessibilityIdentifier("lobby.rotate")
        }
    }

    /// Add Bot and Ready at the foot of the content, as a Mac sheet's buttons: Add Bot leading
    /// (only while a seat is open), Ready trailing, regular size, Ready the default button.
    private var actionRow: some View {
        HStack(spacing: Theme.Space.s3) {
            if lobbyState.canAddBot {
                Button(action: addBot) {
                    Label("Add Bot", systemImage: "cpu")
                }
                .controlSize(.large)
                .disabled(!canSend)
                .macTooltip(LobbyTooltips.addBot)
            }
            Spacer(minLength: Theme.Space.s3)
            readyControl
        }
    }

    @ViewBuilder
    private var readyControl: some View {
        let button = Button(action: toggleReady) {
            Text(readyButton.title)
                .frame(minWidth: 88)
        }
        .controlSize(.large)
        .disabled(!canSend || watchesOnly)
        .macTooltip(LobbyTooltips.ready(isReady: isReady, watchesOnly: watchesOnly))
        if readyButton.isDefault {
            button
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        } else {
            button
        }
    }
}

/// The Players header's count: "Ready 2/4" on one line at its full width, VoiceOver "2 of 4 ready",
/// `lobby.count` (the iOS header's element, LobbyHeaderView). In fixture mode the DEBUG probe
/// `lobby.headerCheck` says whether it shows whole ("list ok"), as the iOS header's does.
struct MacLobbyCountText: View {
    let count: LobbyCount
    @State private var shown: CGFloat = 0
    @State private var ideal: CGFloat = 0

    var body: some View {
        Text(count.text)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(count.spoken)
            .accessibilityIdentifier("lobby.count")
            .macCountShownWords(count.text)
            #if DEBUG
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { shown = $0 }
            .background {
                if UIFixture.isActive {
                    Text(count.text).monospacedDigit().lineLimit(1).fixedSize().hidden()
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { ideal = $0 }
                }
            }
            .overlay(alignment: .topLeading) {
                if UIFixture.isActive {
                    MacLobbyHeaderProbeView(check: MacLobbyHeaderCheck.check(shown: shown, ideal: ideal))
                }
            }
            #endif
    }
}

/// The Mac's `lobby.headerCheck`: "list ok" while the count shows at its full width, else what is
/// wrong. (The iOS header's three forms do not exist on the Mac: the title is the window's.)
enum MacLobbyHeaderCheck {
    static func check(shown: CGFloat, ideal: CGFloat) -> String {
        guard shown > 0, ideal > 0 else { return "list: count not laid out" }
        return ideal > shown + 0.5 ? "list: count cut off (\(Int(shown)) of \(Int(ideal)) pt)" : "list ok"
    }
}

private extension View {
    /// DEBUG fixture mode: the count's shown words as its value (the UI tests read them; the
    /// Mac's tree has the combined element only), as LobbyHeaderView's count.
    @ViewBuilder
    func macCountShownWords(_ words: String) -> some View {
        #if DEBUG
        if UIFixture.isActive {
            accessibilityValue(words).exposesValueOnMac()
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if DEBUG
private struct MacLobbyHeaderProbeView: View {
    let check: String

    var body: some View {
        Rectangle()
            .fill(Color.black)
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .allowsHitTesting(false)
            .accessibilityElement()
            .exposesValueOnMac()
            .accessibilityLabel("lobby.headerCheck")
            .accessibilityIdentifier("lobby.headerCheck")
            .accessibilityValue(check)
    }
}
#endif

/// A player's row in the Mac lobby: the picture (a bot's chip symbol), the name, a secondary line
/// (You · Host · Playing ...), a bot's remove control, Don't wait on a held row, and the ready
/// state as the system's checkmark. A bot's removal is also the row's context menu item.
struct MacLobbyPlayerRow: View {
    let player: LobbyPlayer
    let isCurrentUser: Bool
    let isHost: Bool
    let isReconnecting: Bool
    let status: LobbySeatStatus?
    let onRemove: () -> Void
    let isRemoving: Bool
    let onRelease: (() -> Void)?
    let isReleasing: Bool

    static let avatarSize: CGFloat = 28

    /// A held seat's picture, name and mark are dimmed, never its Don't wait (the iOS row's rule).
    private var dim: Double { isReconnecting ? 0.6 : 1 }
    private var removable: Bool { player.canBeRemoved }
    private var notes: [MacLobbyRules.Note] {
        MacLobbyRules.notes(player, isCurrentUser: isCurrentUser, isHost: isHost, isReconnecting: isReconnecting, status: status)
    }

    var body: some View {
        HStack(spacing: Theme.Space.s3) {
            avatar.opacity(dim)
            VStack(alignment: .leading, spacing: 1) {
                Text(player.username)
                    .fontWeight(isCurrentUser ? .semibold : .regular)
                    .lineLimit(1)
                if !notes.isEmpty { secondaryLine }
            }
            .opacity(dim)
            Spacer(minLength: Theme.Space.s2)
            if removable {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .disabled(isRemoving)
                .accessibilityLabel(player.removeBotLabel)
                .accessibilityIdentifier("lobby.removeBot")
                .help(player.removeBotLabel)
            }
            if let onRelease, player.returning, !player.isBot {
                MacDontWaitButton(username: player.username, isReleasing: isReleasing, action: onRelease)
            }
            readyMark.opacity(dim)
        }
        .contextMenu {
            if removable {
                Button(player.removeBotLabel, action: onRemove)
                    .disabled(isRemoving)
            }
        }
    }

    @ViewBuilder
    private var avatar: some View {
        if player.isBot {
            Image(systemName: "cpu")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: Self.avatarSize, height: Self.avatarSize)
                .background(Circle().fill(.quaternary))
                .accessibilityHidden(true)
        } else {
            AvatarImageView(pictureKey: player.pic, name: player.username)
                .frame(width: Self.avatarSize, height: Self.avatarSize)
                .accessibilityHidden(true)
        }
    }

    /// "You · Host", "Bot · Sitting out", "Playing": each piece its own text (the tests read the
    /// pieces by id), joined by middle dots.
    private var secondaryLine: some View {
        HStack(spacing: 0) {
            ForEach(Array(notes.enumerated()), id: \.offset) { i, note in
                if i > 0 {
                    Text(" \u{00B7} ").accessibilityHidden(true)
                }
                noteText(note)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ViewBuilder
    private func noteText(_ note: MacLobbyRules.Note) -> some View {
        let text = Text(note.text).foregroundStyle(note.positive ? AnyShapeStyle(Color.green) : AnyShapeStyle(.secondary))
        if let id = note.id {
            text.accessibilityIdentifier(id)
        } else {
            text
        }
    }

    private var readyMark: some View {
        Image(systemName: player.isReady ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(player.isReady ? AnyShapeStyle(Color.green) : AnyShapeStyle(.tertiary))
            .accessibilityLabel(player.isReady ? "Ready" : "Not ready")
            .help(player.isReady ? "Ready" : "Not ready")
    }
}

/// Don't wait on the Mac: a small push button ("Don't wait", VoiceOver and tooltip "Don't wait for
/// ivy"), `lobby.dontWait.<name>` as iOS's DontWaitButton.
struct MacDontWaitButton: View {
    let username: String
    var isReleasing = false
    let action: () -> Void

    var body: some View {
        Button(PlayAgainCopy.dontWait, action: action)
            .controlSize(.small)
            .disabled(isReleasing)
            .accessibilityLabel(PlayAgainCopy.dontWaitFor(username))
            .accessibilityIdentifier("lobby.dontWait.\(username)")
            .help(PlayAgainCopy.dontWaitFor(username))
    }
}

/// The game lobby's window toolbar on the Mac: Leave as the navigation item (the back chevron and
/// its word), the mic while voice is on (the table's VoiceBarButton: a click mutes / unmutes, its
/// menu opens the voice panel), each only while the lobby is the screen (ContentView crossfades a
/// screen change; two screens' items must not coexist). The chat toggle is the inspector's own
/// (macChatInspector).
struct MacGameLobbyToolbar: ToolbarContent {
    let shows: Bool
    let showsMic: Bool
    let micHelp: String
    let leave: () -> Void
    let openVoicePanel: () -> Void

    var body: some ToolbarContent {
        if shows {
            ToolbarItem(placement: .navigation) {
                Button(action: leave) {
                    Label("Leave", systemImage: LobbyBackButton.symbol)
                        .labelStyle(.titleAndIcon)
                }
                .help(LobbyTooltips.back("Leave"))
            }
            if showsMic {
                ToolbarItem(placement: .primaryAction) {
                    VoiceBarButton(onPanel: openVoicePanel, identifier: "lobby.mic")
                        .help(micHelp)
                }
            }
        }
    }
}

extension MacLobbyRules {
    /// The toolbar mic's tooltip, the table's words (GameContainerView.micHelp): what a click
    /// does, and that its menu opens the voice panel.
    static func micHelp(listenOnly: Bool, muted: Bool) -> String {
        if listenOnly { return "\(VoiceCopy.noMic). Its menu opens the voice panel." }
        return (muted ? "Unmute microphone" : "Mute microphone") + ". Its menu opens the voice panel."
    }
}
#endif
