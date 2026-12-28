#if os(macOS)
import SwiftUI

// The Mac's tournament lobby (2026-12-04, the native lobby pass; owner on the game lobby: "I think
// this page could also be given some native macOS design thought? at least the ready button
// doesn't need to be so far toward the bottom?"): the game lobby's native treatment where the two
// share their patterns. The tournament's name is the window's title (MacWindowSubtitle); Leave /
// Stop Watching (Main Room on the results) is the toolbar's navigation item, the mic and the host's
// End Tournament toolbar items (`MacTournamentLobbyToolbar`); the round line, the host's Rounds
// picker and the voice-full notice are rows of a grouped Form, the players its "Players" section;
// the slot (Ready / Unready / Begin) a regular button right under the content, Ready and Begin the
// window's default button, its caption beside it. The tournament's own rules stay (TournamentLobbySlot:
// the button's fixed anchor, my own row's check as the button for my flag; TournamentLobbyMenu:
// Leave / End Tournament, each asking first). iOS keeps TournamentLobbyView's own layout.

/// The Mac tournament lobby's pure rules: a row's secondary words.
enum MacTournamentRules {
    /// "You", "Host", then "Reconnecting…" or "Sitting out" (`tournament.sittingOut`), the iOS
    /// row's words; names, never team numbers.
    static func notes(_ player: TournamentPlayer, isMe: Bool, sitsOut: Bool) -> [MacLobbyRules.Note] {
        var notes: [MacLobbyRules.Note] = []
        if isMe { notes.append(.init(text: "You")) }
        if player.isCreator { notes.append(.init(text: "Host")) }
        if !player.connected {
            notes.append(.init(text: "Reconnecting\u{2026}"))
        } else if sitsOut {
            notes.append(.init(text: "Sitting out", id: "tournament.sittingOut"))
        }
        return notes
    }

    static let statusLabel = "Status"

    /// Under the players while the slot waits (the session gate, the re-entry after a reconnect).
    static func waitNote(rejoining: Bool) -> String {
        rejoining ? "Getting back into the tournament\u{2026}" : "Reconnecting\u{2026}"
    }
}

/// The lobby and between rounds (and a round in play) on the Mac: the form and the slot under it.
/// The cut and the final results keep their own views (TournamentLobbyScreen.leftPanel).
struct MacTournamentLobbyForm: View {
    @EnvironmentObject private var authState: AuthState
    @EnvironmentObject private var tournamentState: TournamentState
    /// The members' cards (their pictures), asked for by `LobbyPictureRequests`.
    @ObservedObject private var search = PlayerSearchState.shared

    let slot: TournamentLobbySlot?
    let myMark: TournamentPlayerListView.MyMarkButton?
    let canSend: Bool
    let showsRoundsPicker: Bool
    let roundLine: String
    let toggleReady: () -> Void
    let begin: () -> Void
    let join: () -> Void
    /// The host's rename (nil: not offered).
    let rename: (() -> Void)?

    /// The form's whole height: never taller than its content, so the slot sits right under it
    /// (the game lobby's MacGameLobbyForm).
    @State private var formHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Form {
                MacLobbyNoticeSection()
                statusSection
                playersSection
            }
            .formStyle(.grouped)
            .contentMargins(.horizontal, MacLobbyRules.formMargin, for: .scrollContent)
            .onScrollGeometryChange(for: CGFloat.self) { g in
                g.contentSize.height + g.contentInsets.bottom
            } action: { _, height in
                if abs(height - formHeight) > 0.5 { formHeight = height }
            }
            .frame(maxHeight: formHeight > 0 ? formHeight : .infinity)
            .accessibilityIdentifier("tournament.players")
            if let slot {
                slotRow(slot)
                    .padding(.horizontal, MacLobbyRules.buttonRowInset)
                    .padding(.bottom, Theme.Space.s5)
            }
            Spacer(minLength: 0)
        }
        // the members' pictures (the tournament events carry a stock number at most): asked for
        // whenever the members change, another tournament opens, or the session comes back
        .onChange(of: picturesWanted, initial: true) { _, wanted in
            guard !tournamentState.tournamentId.isEmpty, !wanted.isEmpty else { return }
            LobbyPictureRequests.shared.want(wanted, room: picturesRoom)
        }
        .onChange(of: canSend) { _, now in
            guard now, !tournamentState.tournamentId.isEmpty, !picturesWanted.isEmpty else { return }
            LobbyPictureRequests.shared.want(picturesWanted, room: picturesRoom)
        }
        .onDisappear {
            if LobbyPictureRequests.shared.room == picturesRoom { LobbyPictureRequests.shared.stop() }
        }
    }

    private var picturesRoom: String { "tournament:\(tournamentState.tournamentId)" }

    private var picturesWanted: [String] {
        MacLobbyProfileRules.people(tournamentState.players.map { ($0.username, false) })
    }

    private func pictureKey(_ player: TournamentPlayer) -> String? {
        MacLobbyProfileRules.pictureKey(player.username, pic: player.pic, cards: search.cards)
    }

    // MARK: - Sections

    /// The host's name row in the lobby phase (`tournament.name`, Rename… `tournament.rename`), the
    /// round line ("Waiting to start · 4 rounds", `tournament.roundLine`), the host's Rounds
    /// picker in the lobby phase (`tournament.rounds`), and the over-cap voice notice.
    private var statusSection: some View {
        Section {
            if let rename {
                LabeledContent(TournamentRename.field) {
                    HStack(spacing: Theme.Space.s3) {
                        Text(tournamentState.name)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(tournamentState.name)
                            .accessibilityIdentifier("tournament.name")
                        Button("Rename\u{2026}", action: rename)
                            .fixedSize()
                            .disabled(!canSend)
                            .accessibilityLabel(TournamentRename.title)
                            .accessibilityIdentifier("tournament.rename")
                            .help("Give the tournament another name")
                    }
                }
            }
            LabeledContent(MacTournamentRules.statusLabel) {
                Text(roundLine)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("tournament.roundLine")
            }
            if showsRoundsPicker {
                TournamentRoundsPicker(enabled: canSend, inForm: true)
            }
            if let cap = tournamentState.voiceFullCap {
                Label(TournamentVoice.fullNote(cap: cap), systemImage: "mic.slash")
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(TournamentVoice.fullHint)
                    .accessibilityIdentifier("tournament.voiceFull")
            }
        }
    }

    private var playersSection: some View {
        Section {
            ForEach(tournamentState.players) { player in
                row(player)
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(MacLobbyRules.playersHeader)
                Spacer(minLength: Theme.Space.s3)
                Text(TournamentLobbySlot.Copy.players(tournamentState.players.count))
                    .fontWeight(.regular)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("tournament.count")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 0) {
                #if DEBUG
                MacLobbyPicturesProbe(identifier: "tournament.pictures", value: MacLobbyProfileRules.probe(
                    tournamentState.players.map { ($0.username, false, pictureKey($0)) }))
                #endif
                if slot != nil && !canSend {
                    MacLobbyWaitNote(text: MacTournamentRules.waitNote(rejoining: tournamentState.rejoiningTournamentId != nil),
                                     identifier: "tournament.waitNote")
                }
            }
        }
    }

    private func row(_ row: TournamentPlayer) -> some View {
        let isMe = row.username == authState.username
        let mine = isMe ? myMark : nil
        // my row reads the local flag where it is a button, as the slot does
        var player = row
        if let mine { player.isReady = mine.mark.isReady }
        let sitsOut = TournamentBegin.sitsOut(player, phase: tournamentState.phase,
                                              deadlinePassed: tournamentState.readyDeadlinePassed)
        return MacTournamentPlayerRow(player: player, pictureKey: pictureKey(row), isMe: isMe, sitsOut: sitsOut, myMark: mine,
                                      showsMark: TournamentLobbySlot.showsMarks(phase: tournamentState.phase))
    }

    // MARK: - The slot

    /// The slot's caption leading, its one button trailing, in a row of one height: the button is a
    /// fixed anchor (owner 2026-11-28): Ready, Unready, Begin Tournament, Begin Next Round and Start
    /// with ready players all draw it in the same frame (its width the widest of the phase's labels,
    /// `TournamentLobbySlot.anchorLabels`, never cut short), and a caption that comes or goes never
    /// moves it. Where the column leaves the caption under `slotCaptionMinWidth` beside the button
    /// (the 960 x 640 window with the scoreboard: "Begin Tournam…" before), the caption goes above it
    /// with two lines kept for it whether or not one shows. The choice reads only the width (the
    /// caption's ideal width is fixed), so a caption never switches the form.
    private func slotRow(_ slot: TournamentLobbySlot) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.s3) {
                slotCaption(slot)
                    .frame(minWidth: MacLobbyRules.slotCaptionMinWidth,
                           idealWidth: MacLobbyRules.slotCaptionMinWidth,
                           maxWidth: .infinity, alignment: .leading)
                slotButton(slot.primary)
            }
            .frame(height: 44)
            VStack(alignment: .trailing, spacing: Theme.Space.s2) {
                ZStack(alignment: .bottomTrailing) {
                    Text("\n").hidden().accessibilityHidden(true)
                    slotCaption(slot).multilineTextAlignment(.trailing)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                slotButton(slot.primary).frame(height: 44)
            }
        }
    }

    private func slotCaption(_ slot: TournamentLobbySlot) -> some View {
        Text(slot.caption ?? "")
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .accessibilityHidden(slot.caption == nil)
            .accessibilityIdentifier(slot.caption == nil ? "" : "tournament.slotCaption")
    }

    /// ONE button for every state of the slot (its identity kept, so the focus stays on it under Full
    /// Keyboard Access and VoiceOver): Ready and Begin the default button (Return), Unready a plain
    /// push button.
    private func slotButton(_ primary: TournamentLobbySlot.Primary) -> some View {
        let action: () -> Void, identifier: String
        switch primary {
        case .ready, .unready: (action, identifier) = (toggleReady, "tournament.ready")
        case .begin: (action, identifier) = (begin, "tournament.begin")
        case .join, .seat: (action, identifier) = (join, "tournament.join")
        }
        let isDefault = primary != .unready
        let title = Self.title(primary)
        return Button(action: action) {
            ZStack {
                ForEach(TournamentLobbySlot.anchorLabels(phase: tournamentState.phase, isSpectator: tournamentState.isSpectator), id: \.self) { reserve in
                    Text(reserve).hidden().accessibilityHidden(true)
                }
                Text(title)
            }
            .frame(minWidth: 88)
        }
        .controlSize(.large)
        .fixedSize()
        .keyboardShortcut(isDefault ? .defaultAction : nil)
        .disabled(!canSend)
        .accessibilityLabel(Text(title))
        .accessibilityHint(Self.hint(primary))
        .accessibilityIdentifier(identifier)
        .macTooltip(Self.tooltip(primary))
    }

    static func title(_ primary: TournamentLobbySlot.Primary) -> String {
        switch primary {
        case .ready: TournamentLobbySlot.Copy.ready
        case .unready: TournamentLobbySlot.Copy.unready
        case .begin(let label): label
        case .join: TournamentLobbySlot.Copy.join
        case .seat: TournamentLobbySlot.Copy.takeSeat
        }
    }

    private static func hint(_ primary: TournamentLobbySlot.Primary) -> String {
        switch primary {
        case .ready: TournamentLobbySlot.Copy.readyHint
        case .unready: TournamentLobbySlot.Copy.unreadyHint
        case .begin, .join, .seat: ""
        }
    }

    private static func tooltip(_ primary: TournamentLobbySlot.Primary) -> String {
        switch primary {
        case .ready: TournamentLobbySlot.Copy.readyHint
        case .unready: TournamentLobbySlot.Copy.unreadyHint
        case .begin(let label): "\(label) for everyone"
        case .join: "Play in this tournament"
        case .seat: "Play on for a bot in this round"
        }
    }
}

/// A member's row: the picture, the name, You / Host / Reconnecting… / Sitting out as secondary
/// text, and the ready state as the system's checkmark; my own mark is the button for my flag
/// wherever the lobby shows its slot (`tournament.myReady`, VoiceOver "Ready" / "Not ready").
struct MacTournamentPlayerRow: View {
    let player: TournamentPlayer
    /// The picture to draw (`MacLobbyProfileRules.pictureKey`: the member's card once known).
    var pictureKey: String? = nil
    let isMe: Bool
    let sitsOut: Bool
    let myMark: TournamentPlayerListView.MyMarkButton?
    /// Off during a round and after (`TournamentLobbySlot.showsMarks`).
    var showsMark = true

    private var notes: [MacLobbyRules.Note] { MacTournamentRules.notes(player, isMe: isMe, sitsOut: sitsOut) }

    var body: some View {
        HStack(spacing: Theme.Space.s3) {
            AvatarImageView(pictureKey: pictureKey, name: player.username)
                .frame(width: MacLobbyPlayerRow.avatarSize, height: MacLobbyPlayerRow.avatarSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(player.username)
                    .fontWeight(isMe ? .semibold : .regular)
                    .lineLimit(1)
                if !notes.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(Array(notes.enumerated()), id: \.offset) { i, note in
                            if i > 0 { Text(" \u{00B7} ").accessibilityHidden(true) }
                            if let id = note.id {
                                Text(note.text).accessibilityIdentifier(id)
                            } else {
                                Text(note.text)
                            }
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            Spacer(minLength: Theme.Space.s2)
            MacLobbyProfileButton(username: player.username, identifierPrefix: "tournament")
            if let myMark {
                Button(action: myMark.action) {
                    mark(player.isReady)
                        .contentShape(Rectangle())
                }
                // plain, not borderless: no inset, so my mark lines up with the others' (a
                // borderless button sat my check ~10 pt left of theirs)
                .buttonStyle(.plain)
                .disabled(!myMark.enabled)
                .accessibilityLabel(myMark.mark.label)
                .accessibilityHint(myMark.mark.hint)
                .accessibilityIdentifier(TournamentLobbySlot.MyMark.identifier)
                .help(myMark.mark.hint)
            } else if showsMark {
                mark(player.isReady)
                    .accessibilityLabel(player.isReady ? "Ready" : "Not ready")
                    .help(player.isReady ? "Ready" : "Not ready")
            }
        }
        .opacity(player.connected ? 1 : 0.6)
        .contextMenu {
            MacLobbyProfileRequests.menuItem(player.username, identifierPrefix: "tournament")
        }
    }

    /// Every row's mark in the same 28 pt square (my own is the button's whole target), so the
    /// marks share one column.
    private func mark(_ ready: Bool) -> some View {
        Image(systemName: ready ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(ready ? AnyShapeStyle(Color.green) : AnyShapeStyle(.tertiary))
            .frame(width: Self.markSide, height: Self.markSide)
    }

    static let markSide: CGFloat = 28
}

/// The tournament lobby's window toolbar on the Mac, only while it is the screen (ContentView
/// crossfades; two screens' items must not coexist): the back item (Leave / Stop Watching, Main Room
/// on the results) as the navigation item; the mic (the table's split control, `tournament.mic`:
/// a click mutes, its menu's "Voice Panel…" opens the voice panel's popover at this mic) and the
/// host's End Tournament (`stop.circle` in
/// the danger colour, its own group), each apart from the chat inspector's toggle.
struct MacTournamentLobbyToolbar: ToolbarContent {
    enum Back: Equatable { case none, mainRoom, item(TournamentLobbyMenu.Item) }

    let shows: Bool
    let back: Back
    let end: TournamentLobbyMenu.Item?
    let endEnabled: Bool
    let showsMic: Bool
    let micHelp: String
    let ask: (TournamentLobbyMenu.Item) -> Void
    let mainRoom: () -> Void
    let openVoicePanel: () -> Void

    var body: some ToolbarContent {
        if shows {
            ToolbarItem(placement: .navigation) {
                switch back {
                case .none:
                    EmptyView()
                case .mainRoom:
                    Button(action: mainRoom) {
                        Label("Main Room", systemImage: LobbyBackButton.symbol)
                            .labelStyle(.titleAndIcon)
                    }
                    .help("Back to the main room")
                case .item(let item):
                    // the whole choice as its word ("Leave Tournament", "Stop Watching"): an AppKit
                    // toolbar item is named by its title, never by SwiftUI's accessibilityLabel, so
                    // VoiceOver hears what the button does (iOS's header says "Leave" and is
                    // labelled "Leave Tournament")
                    Button { ask(item) } label: {
                        Label(TournamentLobbyMenu.title(item), systemImage: TournamentLobbyMenu.icon(item))
                            .labelStyle(.titleAndIcon)
                    }
                    .accessibilityLabel(TournamentLobbyMenu.title(item))
                    .accessibilityHint(TournamentLobbyMenu.hint(item))
                    .accessibilityIdentifier(TournamentLobbyMenu.identifier(item))
                    .help(TournamentLobbyMenu.title(item))
                }
            }
            if showsMic {
                ToolbarItem(placement: .primaryAction) {
                    VoiceBarButton(onPanel: openVoicePanel, identifier: "tournament.mic")
                        .help(micHelp)
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            if let end {
                ToolbarItem(placement: .primaryAction) {
                    Button { ask(end) } label: {
                        Label(TournamentLobbyMenu.title(end), systemImage: TournamentLobbyMenu.icon(end))
                    }
                    .tint(Theme.error)
                    .foregroundStyle(Theme.error)
                    .disabled(!endEnabled)
                    .accessibilityLabel(TournamentLobbyMenu.title(end))
                    .accessibilityHint(TournamentLobbyMenu.hint(end))
                    .accessibilityIdentifier(TournamentLobbyMenu.identifier(end))
                    .help(TournamentLobbyMenu.title(end))
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
        }
    }
}
#endif
