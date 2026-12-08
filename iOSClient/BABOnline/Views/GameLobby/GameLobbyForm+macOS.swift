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
        // "Bot" only where the name does not say it already (the server's "🤖 Bot 2": the chip
        // avatar and the robot in the name are enough; a persona bot such as "Mary" keeps it)
        if player.isBot && !botNamed(player.username) { notes.append(Note(text: "Bot")) }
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

    /// A bot whose name already says so: the server's own bots are named "🤖 Bot", "🤖 Bot 2".
    static func botNamed(_ username: String) -> Bool { username.hasPrefix("\u{1F916}") }

    /// The Players section's header ("Players") and its trailing count ("Ready 2/4").
    static let playersHeader = "Players"
    static let optionsHeader = "Options"
    /// An open seat's row (the Mac's ellipsis; iOS keeps "Waiting for player..."; the UI tests
    /// read `Fixture.emptySeatText`).
    static let emptySeat = "Waiting for player\u{2026}"
    /// The grouped form's scroll-content margin (`.contentMargins`), set rather than left to the
    /// system so the button row can be lined up with the cards from one source.
    static let formMargin: CGFloat = 20
    /// The grouped form draws its sections' cards a further 20 pt inside its content margin
    /// (measured in the VM run of 2026-12-04: the cards at 40 pt from the column's edges with a
    /// 20 pt margin, the first cut of the row at 20 pt sticking 20 pt out), so the button row's
    /// side inset is both: Add Bot's leading edge is the cards' leading edge and Ready's trailing
    /// edge their trailing edge at every width, as System Settings' buttons under a group
    /// (2026-12-04 review). `MacGameLobbyUITests` checks the edges against the header and count.
    static let groupedCardInset: CGFloat = 20
    static let buttonRowInset: CGFloat = formMargin + groupedCardInset
    /// The narrowest the tournament slot's caption may be beside its button before it goes above it
    /// (`MacTournamentLobbyForm.slotRow`): two lines of "Waiting for 2 players to ready up" at most.
    static let slotCaptionMinWidth: CGFloat = 160

    /// Under the players while the lobby's actions wait (the session gate, the re-entry after a
    /// reconnect): why Ready, Add Bot and the remove buttons are dimmed.
    static func waitNote(rejoining: Bool) -> String {
        rejoining ? "Getting back into the lobby\u{2026}" : "Reconnecting\u{2026}"
    }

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
    /// The members' cards (their pictures), asked for by `LobbyPictureRequests`.
    @ObservedObject private var search = PlayerSearchState.shared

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
    /// The form column's frame on screen (`lobby.headerCheck`: the count must stay inside it).
    @State private var column: CGRect = .zero

    var body: some View {
        VStack(spacing: 0) {
            Form {
                MacLobbyNoticeSection(backIn: lobbyState.backInNote, closeBackIn: { lobbyState.backInNote = nil })
                if lobbyState.mode == .gyb { gybSection }
                playersSection
                if !lobbyState.expected.isEmpty { expectedSection }
                if lobbyState.offersRotatePartners && rotateShown != .none { optionsSection }
            }
            .formStyle(.grouped)
            .contentMargins(.horizontal, MacLobbyRules.formMargin, for: .scrollContent)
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
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { column = $0 }
        .frame(maxWidth: .infinity)
        // the play-again line goes once I am ready, or with its lobby
        .onChange(of: isReady) { _, ready in if ready { lobbyState.backInNote = nil } }
        .onChange(of: lobbyState.lobbyId) { _, _ in lobbyState.backInNote = nil }
        // the members' pictures (the lobby events carry names only): asked for again whenever
        // the people change, a new lobby opens, or the session comes back (`canSend`)
        .onChange(of: picturesWanted, initial: true) { _, wanted in
            guard !lobbyState.lobbyId.isEmpty, !wanted.isEmpty else { return }
            LobbyPictureRequests.shared.want(wanted, room: picturesRoom)
        }
        .onChange(of: canSend) { _, now in
            guard now, !lobbyState.lobbyId.isEmpty, !picturesWanted.isEmpty else { return }
            LobbyPictureRequests.shared.want(picturesWanted, room: picturesRoom)
        }
        .onDisappear {
            if LobbyPictureRequests.shared.room == picturesRoom { LobbyPictureRequests.shared.stop() }
        }
    }

    private var picturesRoom: String { "lobby:\(lobbyState.lobbyId)" }

    /// The people whose pictures the rows draw: the members, then the expected players.
    private var picturesWanted: [String] {
        MacLobbyProfileRules.people(lobbyState.players.map { ($0.username, $0.isBot) }
                                    + lobbyState.expected.map { ($0, false) })
    }

    private func pictureKey(_ username: String, pic: String? = nil) -> String? {
        MacLobbyProfileRules.pictureKey(username, pic: pic, cards: search.cards)
    }

    // MARK: - Sections

    /// Get Your Bid: the mode above the seats (the web's lobbyMode line), its blurb the section's
    /// footer under the mode's name, never a card of grey text on its own.
    private var gybSection: some View {
        Section {
            LabeledContent("Game") {
                Text(GybRules.name)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(GybRules.name). \(GybRules.blurb)")
            .accessibilityIdentifier("lobby.mode")
        } footer: {
            Text(GybRules.blurb)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var playersSection: some View {
        Section {
            ForEach(lobbyState.players) { player in
                MacLobbyPlayerRow(player: player,
                                  pictureKey: pictureKey(player.username, pic: player.pic),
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
            MacLobbyPlayersHeader(count: LobbyCount(lobbyState), column: column)
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Space.s2) {
                #if DEBUG
                MacLobbyPicturesProbe(identifier: "lobby.pictures", value: MacLobbyProfileRules.probe(
                    lobbyState.players.map { ($0.username, $0.isBot, pictureKey($0.username, pic: $0.pic)) }
                    + lobbyState.expected.map { ($0, false, pictureKey($0)) }))
                #endif
                // why the controls are dimmed (the session gate, the re-entry after a reconnect)
                if !canSend {
                    MacLobbyWaitNote(text: MacLobbyRules.waitNote(rejoining: lobbyState.rejoiningLobbyId != nil),
                                     identifier: "lobby.waitNote")
                }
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
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
    }

    /// The last game's older-app players whose place is saved (no row yet): "Not back yet", and
    /// for the host (or anyone while the host is held) Don't wait.
    private var expectedSection: some View {
        Section {
            ForEach(lobbyState.expected, id: \.self) { name in
                MacExpectedPlayerRow(username: name, pictureKey: pictureKey(name), isMe: name == me,
                                     onRelease: mayRelease ? { release(name) } : nil,
                                     isReleasing: releasing.contains(name) || !canSend)
            }
        } header: {
            Text(PlayAgainCopy.expected)
                .accessibilityIdentifier("lobby.expected")
        }
    }

    /// Rotate partners (owner 2026-11-28): the host's switch, the label alone (owner 2026-12-02);
    /// while a send waits, a small spinner beside it says so. Everyone else has no switch (owner
    /// 2026-12-06), only the line "Partners rotate each game." while it is on, and no section
    /// while it is off (`RotatePartnersCopy.shown`).
    private var rotateShown: RotatePartnersCopy.Shown {
        RotatePartnersCopy.shown(isHost: isHost, on: lobbyState.rotatePartners)
    }

    private var optionsSection: some View {
        Section {
            if rotateShown == .hostSwitch {
                HStack(spacing: Theme.Space.s2) {
                    Toggle(RotatePartnersCopy.label, isOn: Binding(get: { rotateOn }, set: { setRotate($0) }))
                        .toggleStyle(.switch)
                        .disabled(!canSend || rotateWaiting)
                        .accessibilityIdentifier("lobby.rotatePartners")
                    if rotateWaiting {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Waiting for the server")
                            .accessibilityIdentifier("lobby.rotateWaiting")
                    }
                }
            } else {
                Text(RotatePartnersCopy.onNote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("lobby.rotateNote")
            }
        } header: {
            Text(MacLobbyRules.optionsHeader)
                .accessibilityIdentifier("lobby.rotate")
        }
    }

    /// Add Bot and Ready at the foot of the content, as a Mac sheet's buttons: Add Bot leading
    /// (only while a seat is open), Ready trailing, regular size, Ready the default button. The
    /// row's edges are the cards' (`MacLobbyRules.buttonRowInset`).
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

    /// Ready / Unready: ONE button whose words and default-button role change with the state (a
    /// Mac push button with `.defaultAction` is drawn as the accent-filled default button), so a
    /// click or Space on it keeps the focus on the same control (2026-12-04 review: two views in an
    /// if / else swapped the control under Full Keyboard Access and VoiceOver). The table filled
    /// without me: the reason as secondary text in the same place, not a disabled button.
    @ViewBuilder
    private var readyControl: some View {
        if readyButton == .tableFull {
            Label(readyButton.title, systemImage: "eye")
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(readyButton.title)
                .accessibilityIdentifier("lobby.tableFull")
                .macTooltip(LobbyTooltips.ready(isReady: isReady, watchesOnly: watchesOnly))
        } else {
            Button(action: toggleReady) {
                Text(readyButton.title)
                    .frame(minWidth: 88)
            }
            .controlSize(.large)
            .keyboardShortcut(readyButton.isDefault ? .defaultAction : nil)
            .disabled(!canSend)
            .accessibilityIdentifier("lobby.ready")
            .macTooltip(LobbyTooltips.ready(isReady: isReady, watchesOnly: watchesOnly))
        }
    }
}

/// The notices a Mac lobby shows as the first rows of its form, never as toasts over its headers
/// (2026-12-04 review: the play-again toast hid the ready count): play again's "Back in “X”.
/// Click Ready to play again." (`lobby.backIn`, with a close button) and the voice panel tip, once
/// (VoicePanelTip: `voicePanelTip`, a click dismisses it). Nothing (no section) while neither shows.
struct MacLobbyNoticeSection: View {
    var backIn: String? = nil
    var closeBackIn: () -> Void = {}
    @ObservedObject private var tip = VoicePanelTip.shared

    var body: some View {
        if backIn != nil || tip.text != nil {
            Section {
                if let backIn {
                    HStack(spacing: Theme.Space.s2) {
                        Label(backIn, systemImage: "info.circle.fill")
                            .symbolRenderingMode(.multicolor)
                            .accessibilityIdentifier("lobby.backIn")
                        Spacer(minLength: Theme.Space.s2)
                        Button(action: closeBackIn) {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("lobby.backIn.close")
                        .help("Close")
                    }
                }
                if let text = tip.text {
                    Label(text, systemImage: "lightbulb.fill")
                        .contentShape(Rectangle())
                        .onTapGesture { tip.dismiss() }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Dismisses the tip")
                        .accessibilityIdentifier("voicePanelTip")
                        .help("Click to dismiss")
                }
            }
        }
    }
}

/// Under the players while the lobby's actions wait: a small spinner and why.
struct MacLobbyWaitNote: View {
    let text: String
    let identifier: String

    var body: some View {
        HStack(spacing: Theme.Space.s2) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(text).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}

/// The Players section's header: "Players", and at its trailing edge the count ("Ready 2/4") as
/// metadata (secondary, the regular weight), never truncated (`.fixedSize`). In fixture mode the
/// DEBUG probe `lobby.headerCheck` says whether the count lies whole inside the header row and the
/// form's column ("list ok"), as the iOS header's probe does.
struct MacLobbyPlayersHeader: View {
    let count: LobbyCount
    /// The form column's frame on screen.
    let column: CGRect
    @State private var row: CGRect = .zero
    @State private var shown: CGRect = .zero

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(MacLobbyRules.playersHeader)
            Spacer(minLength: Theme.Space.s3)
            MacLobbyCountText(count: count)
                #if DEBUG
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { shown = $0 }
                #endif
        }
        #if DEBUG
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { row = $0 }
        .overlay(alignment: .topLeading) {
            if UIFixture.isActive {
                MacLobbyHeaderProbeView(check: MacLobbyHeaderCheck.check(count: shown, row: row, column: column))
            }
        }
        #endif
    }
}

/// The count: "Ready 2/4" on one line at its full width, VoiceOver "2 of 4 ready", `lobby.count`
/// (the iOS header's element, LobbyHeaderView).
struct MacLobbyCountText: View {
    let count: LobbyCount

    var body: some View {
        Text(count.text)
            .fontWeight(.regular)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(count.spoken)
            .accessibilityIdentifier("lobby.count")
            .macCountShownWords(count.text)
    }
}

/// The Mac's `lobby.headerCheck`: "list ok" while the count lies whole inside its header row and
/// the form's column (both on screen, global points), else what is wrong. (The iOS header's three
/// forms do not exist on the Mac: the title is the window's.)
enum MacLobbyHeaderCheck {
    static func check(count: CGRect, row: CGRect, column: CGRect) -> String {
        guard count.width > 0, row.width > 0, column.width > 0 else { return "list: count not laid out" }
        let slack: CGFloat = 0.5
        if !row.insetBy(dx: -slack, dy: -slack).contains(count) {
            return "list: count outside the header (\(describe(count)) in \(describe(row)))"
        }
        if !column.insetBy(dx: -slack, dy: -slack).contains(count) {
            return "list: count outside the column (\(describe(count)) in \(describe(column)))"
        }
        return "list ok"
    }

    private static func describe(_ r: CGRect) -> String {
        "\(Int(r.minX)) \(Int(r.minY)) \(Int(r.width)) \(Int(r.height))"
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
/// (You · Host · Playing ...), a bot's Remove (a small push button, VoiceOver "Remove Bot 2"),
/// Don't wait on a held row, and the ready state as the system's checkmark. A bot's removal is
/// also the row's context menu item.
struct MacLobbyPlayerRow: View {
    let player: LobbyPlayer
    /// The picture to draw (`MacLobbyProfileRules.pictureKey`: the player's card once known).
    var pictureKey: String? = nil
    let isCurrentUser: Bool
    let isHost: Bool
    let isReconnecting: Bool
    let status: LobbySeatStatus?
    let onRemove: () -> Void
    let isRemoving: Bool
    let onRelease: (() -> Void)?
    let isReleasing: Bool

    static let avatarSize: CGFloat = 28

    /// The profile in a popover from the picture (a person's row; a bot has none).
    @State private var profile: ProfileTarget?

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
                    .macLobbyNameOpensProfile(player.isBot ? nil : openProfile)
                if !notes.isEmpty { secondaryLine }
            }
            .opacity(dim)
            Spacer(minLength: Theme.Space.s2)
            if removable {
                // a small push button with its word, as Don't wait (2026-12-04 review: a grey
                // xmark.circle.fill beside the ready circle read as a second status glyph)
                Button("Remove", action: onRemove)
                    .controlSize(.small)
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
            if !player.isBot {
                Button(MacLobbyProfileRules.viewProfile, action: openProfile)
            }
            if removable {
                Button(player.removeBotLabel, action: onRemove)
                    .disabled(isRemoving)
            }
        }
    }

    private func openProfile() { profile = ProfileTarget(username: player.username) }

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
            MacLobbyAvatarButton(username: player.username, pictureKey: pictureKey, isMe: isCurrentUser,
                                 size: Self.avatarSize, open: openProfile)
                .profilePopover(item: $profile, entry: .lobbyPlayers, arrowEdge: .trailing)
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

/// The last game's older-app player whose place is saved (no row yet): their picture (a button to
/// their profile, as a member's), the name and "Not back yet" (`lobby.expected.<name>`), and Don't
/// wait for the host (or anyone while the host is held).
struct MacExpectedPlayerRow: View {
    let username: String
    let pictureKey: String?
    let isMe: Bool
    let onRelease: (() -> Void)?
    let isReleasing: Bool
    @State private var profile: ProfileTarget?

    var body: some View {
        HStack(spacing: Theme.Space.s3) {
            MacLobbyAvatarButton(username: username, pictureKey: pictureKey, isMe: isMe,
                                 size: MacLobbyPlayerRow.avatarSize, open: openProfile)
                .profilePopover(item: $profile, entry: .lobbyPlayers, arrowEdge: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(username)
                    .macLobbyNameOpensProfile(openProfile)
                Text(PlayAgainCopy.notBackYet)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lobby.expected.\(username)")
            Spacer(minLength: 0)
            if let onRelease {
                MacDontWaitButton(username: username, isReleasing: isReleasing, action: onRelease)
            }
        }
        .contextMenu {
            Button(MacLobbyProfileRules.viewProfile, action: openProfile)
        }
    }

    private func openProfile() { profile = ProfileTarget(username: username) }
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
/// menu's "Voice Panel…" opens the voice panel, a popover with its arrow on this mic:
/// VoicePanelPopover+macOS.swift), each only while the lobby is the screen (ContentView crossfades a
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
                // its own glass group, apart from the chat inspector's toggle (macOS 26 joins
                // neighbouring items into one capsule; 2026-12-04 review)
                ToolbarSpacer(.fixed, placement: .primaryAction)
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
