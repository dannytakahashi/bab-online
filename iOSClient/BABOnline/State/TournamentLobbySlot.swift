import Foundation
import SwiftUI

/// The tournament lobby's one action slot at the bottom (owner 2026-11-26: "one primary action"):
/// Ready, then Unready; for the host, once Begin is allowed (`TournamentBegin.canBegin`, the
/// server's rule: every connected member ready, or between rounds past the ready deadline), the
/// same slot is Begin Tournament / Begin Next Round / Start with ready players. Pure: phase x role
/// x ready x canBegin.
///
/// The button is a fixed anchor (owner 2026-11-28 on the open Duo: Begin moved up when Ready
/// turned into it, since "Mark me not ready" sat under it): it keeps exactly the same frame in
/// every state, only its words and style change, and nothing is ever laid out below it. Its
/// height is the tallest of the phase's labels (`anchorLabels`), and the caption sits above it.
/// The host's own ready flag under Begin went with it: wherever there is a slot, my own row's
/// ready mark in the player list is the button for my flag, host and member alike (`MyMark`).
struct TournamentLobbySlot: Equatable {
    enum Primary: Equatable {
        /// Primary style; sends tournamentReady.
        case ready
        /// Secondary style; sends tournamentUnready.
        case unready
        /// The host's Begin (warning fill), with `TournamentBegin.label`'s words; sends
        /// beginTournament in the lobby, beginNextRound between rounds.
        case begin(String)
        /// A spectator's Join Tournament, until the rounds are over; sends joinTournament.
        case join
        /// A bot's seat for a member at no table of the round in play; sends joinTournament with
        /// `seat: true`.
        case seat
    }

    var primary: Primary
    /// One line above the button saying what it waits for (nil: nothing to wait for).
    var caption: String?

    /// The clientHello cap (ServerConfig.swift, ClientHello.caps).
    static let lateJoinCap = "lateJoin"

    /// Seconds a second tap on Join / Take a Bot's Seat waits for the first one's answer.
    static let joinWait: TimeInterval = 3

    /// nil: no slot (at a table of the round in play, the cut, the results, an unknown phase).
    /// `isReady` is the ready flag to show (TournamentLobbyView's `showsReady`: not ready while a
    /// re-entry waits); `me` my username.
    ///
    /// My own row is read with `isReady` (review of PR #430): a tap flips the local flag at once
    /// while the server's row only changes with tournamentReadyUpdate, so the host's unready (now
    /// a tap on my own check) takes Begin away at once, before the server answers.
    static func of(phase: String, isCreator: Bool, isSpectator: Bool, isReady: Bool,
                   deadlinePassed: Bool, players: [TournamentPlayer], me: String?, host: String?,
                   activeGames: [TournamentActiveGame] = [], currentRound: Int = 0, totalRounds: Int = 0) -> TournamentLobbySlot? {
        guard showsMarks(phase: phase), !isSpectator else {
            return late(phase: phase, isSpectator: isSpectator, activeGames: activeGames, me: me,
                        currentRound: currentRound, totalRounds: totalRounds)
        }
        let players = players.map { row -> TournamentPlayer in
            guard let me, row.username == me, row.isReady != isReady else { return row }
            var mine = row
            mine.isReady = isReady
            return mine
        }
        if isCreator && TournamentBegin.canBegin(phase: phase, deadlinePassed: deadlinePassed, players: players) {
            let label = TournamentBegin.label(phase: phase, deadlinePassed: deadlinePassed, players: players)
            let sitOut = TournamentBegin.startsWithReadyOnly(phase: phase, deadlinePassed: deadlinePassed, players: players)
            return TournamentLobbySlot(primary: .begin(label), caption: sitOut ? Copy.sitOutNote : nil)
        }
        guard isReady else { return TournamentLobbySlot(primary: .ready) }
        let waiting = players.filter { $0.connected && !$0.isReady && $0.username != me }.count
        let caption: String
        if waiting > 0 {
            caption = isCreator ? Copy.hostWaiting(waiting) : Copy.waitingFor(waiting)
        } else if isCreator {
            caption = Copy.waitingFor(0)  // my own row not in the list yet
        } else {
            caption = Copy.waitingForHost(host)
        }
        return TournamentLobbySlot(primary: .unready, caption: caption)
    }

    /// The slot of somebody not in the round (the web's `lateSlot`; the server's
    /// tournamentLateJoin.js): a spectator may join until the rounds are over, and a member at no
    /// table of this round may take a bot's seat. Somebody who has or had a seat in it gets none.
    private static func late(phase: String, isSpectator: Bool, activeGames: [TournamentActiveGame], me: String?,
                             currentRound: Int, totalRounds: Int) -> TournamentLobbySlot? {
        let botSeat = activeGames.contains { $0.status == "active" && $0.botCount > 0 }
        if isSpectator {
            switch phase {
            case "lobby": return TournamentLobbySlot(primary: .join)
            case "between_rounds": return TournamentLobbySlot(primary: .join, caption: Copy.missedRounds)
            case "round_active":
                if botSeat { return TournamentLobbySlot(primary: .join, caption: Copy.joinSeat) }
                guard !activeGames.isEmpty else { return TournamentLobbySlot(primary: .join) }
                return TournamentLobbySlot(primary: .join,
                                           caption: currentRound >= totalRounds ? Copy.joinLastRound : Copy.joinNextRound)
            default: return nil
            }
        }
        guard phase == "round_active", let me, botSeat,
              !activeGames.contains(where: { $0.humanPlayers.contains(me) }) else { return nil }
        return TournamentLobbySlot(primary: .seat, caption: Copy.sittingOut)
    }

    /// Ready / Unready / Begin: the slot is about my ready flag (never Join / Take a Bot's Seat).
    var isForReady: Bool { primary != .join && primary != .seat }

    init(primary: Primary, caption: String? = nil) {
        self.primary = primary
        self.caption = caption
    }

    /// Every label the button can show in this phase, whoever holds the host role (a hand-off
    /// mid-screen is a state too): the button's height is the tallest of them, so a label that
    /// wraps at the accessibility sizes ("Start with ready players" at AX5) never moves it.
    static func anchorLabels(phase: String, isSpectator: Bool = false) -> [String] {
        if isSpectator { return [Copy.join] }
        switch phase {
        case "round_active":
            return [Copy.takeSeat]
        case "lobby":
            return [Copy.ready, Copy.unready, TournamentBegin.label(phase: phase, deadlinePassed: false, players: [])]
        case "between_rounds":
            return [Copy.ready, Copy.unready, Copy.beginNextRound, Copy.startWithReady]
        default:
            return []
        }
    }

    /// My own row's ready mark in the player list (owner 2026-11-28): wherever there is a slot it
    /// is a button for my flag, host and member alike, sending tournamentReady / tournamentUnready
    /// exactly as Ready / Unready do (the lobby's toggleReady, the local flag `showsReady`). Where
    /// there is no slot it is status only, as every other player's mark always is, and it shows only
    /// in the lobby and between rounds (`showsMarks`).
    struct MyMark: Equatable {
        var isReady: Bool

        static let identifier = "tournament.myReady"

        /// VoiceOver's label: the status, as the other rows' marks read.
        var label: String { isReady ? "Ready" : "Not ready" }

        /// VoiceOver's hint: what a tap does (the slot buttons' hints, the same action).
        var hint: String { isReady ? Copy.unreadyHint : Copy.readyHint }
    }

    /// The player list shows ready marks only while they count: before the start and between rounds.
    static func showsMarks(phase: String) -> Bool { phase == "lobby" || phase == "between_rounds" }

    /// My mark as a button, or nil (status only): exactly where there is a slot for my ready flag.
    static func myMark(slot: TournamentLobbySlot?, isReady: Bool) -> MyMark? {
        slot?.isForReady == true ? MyMark(isReady: isReady) : nil
    }

    enum Copy {
        static let ready = "Ready"
        static let unready = "Unready"
        /// TournamentBegin.label's between-rounds words (`anchorLabels`).
        static let beginNextRound = "Begin Next Round"
        static let startWithReady = "Start with ready players"
        /// The VoiceOver hints of Ready / Unready and of my own mark.
        static let readyHint = "Marks you ready for the round"
        static let unreadyHint = "Marks you not ready"
        static let sitOutNote = "Players who aren't ready sit this round out."
        // Late arrivals (the web's SLOT_COPY, word for word)
        static let join = "Join Tournament"
        static let takeSeat = "Take a Bot's Seat"
        static let joinSeat = "You take over a bot's seat right away."
        static let joinNextRound = "Every seat is taken. You play from the next round."
        static let joinLastRound = "Every seat is taken, and this is the last round."
        static let missedRounds = "A round you missed gets a random middle score from that round."
        static let sittingOut = "You are sitting this round out."

        static func players(_ n: Int) -> String { n == 1 ? "1 player" : "\(n) players" }

        static func waitingFor(_ n: Int) -> String {
            n == 0 ? "Waiting for everyone to be ready" : "Waiting for \(players(n)) to ready up"
        }

        static func hostWaiting(_ n: Int) -> String {
            "Waiting for \(players(n)) to ready up, then you can begin"
        }

        static func waitingForHost(_ host: String?) -> String {
            guard let host, !host.isEmpty else { return "Waiting for the host to begin" }
            return "Waiting for \(host) to begin"
        }
    }
}

/// The lobby's Leave / End Tournament / Stop Watching (owner 2026-11-26): End Tournament for the
/// host, Leave for everyone (the host too: the role passes on, as the old Leave did), Stop Watching
/// for a spectator. One action = one button, never a menu within a menu (owner 2026-11-26 on the
/// open Duo, "it shouldn't be a menu within a menu within a menu", then "I think you're right
/// tournament host should get two separate icons"): a member, a spectator and the host during the
/// cut get that one choice's button; the host outside the cut gets two. Leave (and Stop Watching)
/// is the game lobby's back control exactly (owner 2026-11-27 on the open Duo: "This back arrow is
/// also the one used elsewhere in iOS for the duo, maybe we should use it instead of our rectangle
/// with arrow?"): a back chevron with its word on the header's leading side, before the title
/// (`LobbyBackButton`), and on the open Duo the vertical bar's leading item alone in the top pill;
/// End Tournament on the trailing side (the header's trailing corner; the bar's second pill,
/// `side`). A "…" menu of the two survives only as the fallback where the accessibility sizes'
/// controls row cannot fit Leave's words and End's icon (`fallbackIdentifier`; the lobby's
/// ViewThatFits). Each opens a centred alert that says what happens (`confirmMessage`) with a
/// destructive button and a keep button. End is not offered during Cut for a buck (as before), and
/// the complete phase has none (its back control reads "Main Room"). The wire event stays
/// `cancelTournament`; "End" is only the words (the web's too, #436).
enum TournamentLobbyMenu {
    enum Item: Equatable, Hashable { case end, leave, stopWatching }

    /// Where the choices sit: nothing, or one button per choice.
    enum Entry: Equatable {
        case none
        /// One choice: its own button.
        case button(Item)
        /// The host outside the cut: Leave and End Tournament, a button each (`displayOrder`).
        case buttons([Item])
    }

    static func items(phase: String, isCreator: Bool, isSpectator: Bool) -> [Item] {
        if phase == "complete" { return [] }
        if isSpectator { return [.stopWatching] }
        var items: [Item] = [.leave]
        if isCreator && phase != CutForABuck.phase { items.append(.end) }
        return items
    }

    /// One button per choice (a one-item menu is a wasted level, the game lobby's bar item is the
    /// precedent; two choices are two buttons, owner 2026-11-26).
    static func entry(phase: String, isCreator: Bool, isSpectator: Bool) -> Entry {
        let items = items(phase: phase, isCreator: isCreator, isSpectator: isSpectator)
        switch items.count {
        case 0: return .none
        case 1: return .button(items[0])
        default: return .buttons(items)
        }
    }

    /// Which side of the lobby's controls an item sits on (owner 2026-11-27, the game lobby as the
    /// reference): Leave and Stop Watching are the back control, the leading side (a header's
    /// leading edge, before the title, as the game lobby's Leave; the Duo's vertical bar's top
    /// pill, a leading item alone as the game lobby's bar Leave); End Tournament, which ends the
    /// tournament for everyone, the trailing side (a header's trailing corner, after the mic and
    /// the count; a trailing item in a pill of its own under Leave's, never beside it).
    enum Side: Equatable { case leading, trailing }

    static func side(_ item: Item) -> Side { item == .end ? .trailing : .leading }

    /// The items on one side, in order.
    static func items(_ entry: Entry, on side: Side) -> [Item] {
        displayOrder(entry).filter { Self.side($0) == side }
    }

    /// The buttons in the order they are laid out, leading side first: a header row reads Leave,
    /// the title, then End Tournament; the vertical bar's column Leave's pill above End's.
    static func displayOrder(_ entry: Entry) -> [Item] {
        switch entry {
        case .none: return []
        case .button(let item): return [item]
        case .buttons(let items):
            return items.filter { side($0) == .leading } + items.filter { side($0) == .trailing }
        }
    }

    /// A button's accessibility identifier: `tournament.leave`, `tournament.end`,
    /// `tournament.stopWatching`.
    static func identifier(_ item: Item) -> String {
        switch item {
        case .end: return "tournament.end"
        case .leave: return "tournament.leave"
        case .stopWatching: return "tournament.stopWatching"
        }
    }

    /// The fallback "…" menu of Leave and End (an accessibility controls row with no room for
    /// Leave's words and End's icon): `tournament.more`, its rows `tournament.menu.<item>`.
    static let fallbackIdentifier = "tournament.more"
    static func menuIdentifier(_ item: Item) -> String { "tournament.menu.\(item)" }

    /// The confirmation alert's buttons' identifiers (UIAlertAction's accessibilityIdentifier).
    static let confirmIdentifier = "tournament.confirm"
    static let keepIdentifier = "tournament.keep"

    static func title(_ item: Item) -> String {
        switch item {
        case .end: return "End Tournament"
        case .leave: return "Leave Tournament"
        case .stopWatching: return "Stop Watching"
        }
    }

    /// The fallback menu's row: the title with a trailing ellipsis (it opens a confirmation).
    static func menuTitle(_ item: Item) -> String { title(item) + "…" }

    /// A button's visible words (the full `title` is its VoiceOver label): "Leave" / "End
    /// Tournament" / "Stop Watching". Leave and Stop Watching always show theirs beside the chevron
    /// (the game lobby's Leave); End Tournament is its icon alone in the default one-row header, its
    /// words in the accessibility sizes' controls row, the bar, and the Large Content Viewer.
    static func buttonTitle(_ item: Item) -> String {
        switch item {
        case .end: return "End Tournament"
        case .leave: return "Leave"
        case .stopWatching: return "Stop Watching"
        }
    }

    /// Leave and Stop Watching are the back chevron, the game lobby's Leave's symbol (in its header
    /// and its vertical bar item; owner 2026-11-27: the game's mirrored Exit door before, which sat
    /// off centre in the Duo's bar). End Tournament is a stop, never an xmark (it reads as close /
    /// dismiss); its stop.circle is the bar's own symbol at the bar's size: measured on the open
    /// Duo (iOS 27.2) its ink is within 0.7 pt of the game's chat glyph's height at the default
    /// size, AX3 and Bold Text.
    static func icon(_ item: Item) -> String {
        switch item {
        case .end: return "stop.circle"
        case .leave, .stopWatching: return "chevron.left"
        }
    }

    /// A button's VoiceOver hint.
    static func hint(_ item: Item) -> String {
        switch item {
        case .end: return "Asks before ending the tournament for everyone"
        case .leave: return "Asks before you leave the tournament"
        case .stopWatching: return "Asks before you stop watching the tournament"
        }
    }

    /// The fallback menu's VoiceOver label and hint.
    static let fallbackLabel = "More"
    static let fallbackHint = "Leave or end the tournament"

    /// The accessibility sizes' controls row tries End Tournament's words at the reader's size,
    /// then capped at these sizes in turn (the largest that fits the row), before its icon alone;
    /// Leave keeps its word at the reader's size on the row's leading side ("Leave" and "End
    /// Tournament" at AX1 to AX5 do not fit a phone's row beside the mic).
    static let wordCaps: [DynamicTypeSize] = [.accessibility1, .xxxLarge, .xLarge]

    /// End Tournament ends the tournament for everyone: it alone is drawn in the danger colour.
    static func isDestructiveForEveryone(_ item: Item) -> Bool { item == .end }

    /// End Tournament waits for the session and the re-entry (the lobby's
    /// canSendTournamentActions); Leave and Stop Watching never wait.
    static func isEnabled(_ item: Item, canSend: Bool) -> Bool { item != .end || canSend }

    /// The alert's title, the question.
    static func confirmTitle(_ item: Item) -> String {
        switch item {
        case .end: return "End tournament?"
        case .leave: return "Leave tournament?"
        case .stopWatching: return "Stop watching?"
        }
    }

    /// What happens, in plain words, as the server does it (review of PR #430): the alert's message.
    /// - the lobby phase: a member may join again while it waits to start; the host's role passes
    ///   to another member; with nobody else in it the tournament is deleted
    ///   (`GameManager.leaveTournament`: deleteTournamentIfAbandoned before transferCreator). In the
    ///   lobby a disconnect is a leave, so the other rows are connected members, except in a lobby
    ///   restored after a deploy: its members come back disconnected and hold it open
    ///   (restoreTournament's restoreHolds), and one of them takes the role (transferCreator falls
    ///   back to a disconnected member). So the lobby counts every other row (`othersPresent`);
    /// - once it has begun a member who leaves is out: never a winner (getWinners takes members
    ///   only), unless they join again, as anybody may until the rounds are over;
    /// - between rounds with nobody else connected the tournament is deleted (no round game runs
    ///   then: deleteTournamentIfAbandoned). Not right away in a tournament restored after a deploy
    ///   while its abandon window holds it; the app cannot tell, and that window is short and rare;
    /// - the cut: leaving takes me out of it (cutForABuck.memberLeft).
    /// `othersConnected`: connected members besides me; `othersPresent`: every member besides me.
    /// One verb for the tournament going away, "ends", in End's and Leave's words alike ("closes"
    /// could read as closed to new players).
    static func confirmMessage(_ item: Item, phase: String, isCreator: Bool, othersConnected: Int,
                               othersPresent: Int) -> String {
        switch item {
        case .end:
            return phase == "lobby"
                ? "The tournament ends for everyone before it starts."
                : "The tournament ends for everyone, and any games still in play stop now."
        case .leave:
            switch phase {
            case "lobby":
                // alone in the lobby (the host, in practice: a lone member is handed the role)
                if othersPresent == 0 { return Copy.endsAlone }
                return isCreator ? "\(Copy.rejoinWhileWaiting) \(Copy.newHost)" : Copy.rejoinWhileWaiting
            case CutForABuck.phase:
                return isCreator && othersConnected > 0 ? "\(Copy.outOfTheCut) \(Copy.newHost)" : Copy.outOfTheCut
            default:
                if phase == "between_rounds" && othersConnected == 0 { return Copy.endsNobodyConnected }
                return isCreator && othersConnected > 0 ? "\(Copy.outUnlessBack) \(Copy.newHost)" : Copy.outUnlessBack
            }
        case .stopWatching:
            return "You go back to the main room."
        }
    }

    enum Copy {
        static let rejoinWhileWaiting = "You can join again while it's waiting to start."
        static let endsAlone = "The tournament ends, since nobody else has joined."
        static let endsNobodyConnected = "The tournament ends, since nobody else is connected."
        static let outUnlessBack = "You won't be among the winners unless you join again."
        /// Lowercase mid-sentence (the owner's rule, CutCopy).
        static let outOfTheCut = "You'll be out of cut for a buck."
        static let newHost = "Another player becomes the host."
    }

    /// The alert's destructive button.
    static func confirmButton(_ item: Item) -> String { title(item) }

    /// The alert's keep (cancel-role) button: never a bare "Cancel" (it would read as Cancel the
    /// tournament beside End Tournament), and VoiceOver hears the keep choice as a button.
    static func keepButton(_ item: Item) -> String {
        switch item {
        case .end: return "Keep Tournament"
        case .leave: return "Stay"
        case .stopWatching: return "Keep Watching"
        }
    }

    /// A confirm for a choice no longer offered (the role or the phase changed under the open
    /// alert: a host hand-off, the cut, the results) is dropped.
    static func stillOffers(_ item: Item, phase: String, isCreator: Bool, isSpectator: Bool) -> Bool {
        items(phase: phase, isCreator: isCreator, isSpectator: isSpectator).contains(item)
    }

    /// End's confirm waits for the session and the re-entry (`canSend`, the lobby's
    /// canSendTournamentActions), as its button does: an open End alert's destructive button is
    /// disabled in place while they drop (review of PR #437: it closed the alert and sent nothing).
    /// Leave and Stop Watching never wait.
    static func confirmEnabled(_ item: Item, canSend: Bool) -> Bool { isEnabled(item, canSend: canSend) }

    /// What the lobby knows that the open alert depends on.
    struct Context: Equatable {
        var hasTournament: Bool
        var phase: String
        var isCreator: Bool
        var isSpectator: Bool
        var othersConnected: Int
        var othersPresent: Int
        /// The lobby's canSendTournamentActions (`confirmEnabled`).
        var canSend: Bool = true

        /// The lobby's context from its state, read as the lobby reads it (its isCreator,
        /// othersConnected, othersPresent): `me` my username, `canSend` canSendTournamentActions.
        /// No tournament is an empty id (TournamentState.reset; review of PR #437: the view tested
        /// the non-optional id against nil, so "the tournament gone" never discarded the alert).
        init(tournament t: TournamentState, me: String, canSend: Bool) {
            hasTournament = !t.tournamentId.isEmpty
            phase = t.phase
            isCreator = me == t.creatorUsername
            isSpectator = t.isSpectator
            othersConnected = t.players.filter { $0.connected && $0.username != me }.count
            othersPresent = t.players.filter { $0.username != me }.count
            self.canSend = canSend
        }

        init(hasTournament: Bool, phase: String, isCreator: Bool, isSpectator: Bool, othersConnected: Int,
             othersPresent: Int, canSend: Bool = true) {
            self.hasTournament = hasTournament
            self.phase = phase
            self.isCreator = isCreator
            self.isSpectator = isSpectator
            self.othersConnected = othersConnected
            self.othersPresent = othersPresent
            self.canSend = canSend
        }
    }

    /// What an open alert does when the lobby changes under it.
    enum Change: Equatable {
        /// Nothing it shows changed.
        case none
        /// Only the consequence changed: the open alert's message becomes this, in place.
        case message(String)
        /// Its choice is no longer offered (or the tournament is gone): it goes, with no answer.
        case discard
    }

    static func change(open item: Item, showing message: String?, in c: Context) -> Change {
        guard c.hasTournament, stillOffers(item, phase: c.phase, isCreator: c.isCreator, isSpectator: c.isSpectator)
        else { return .discard }
        let now = confirmMessage(item, phase: c.phase, isCreator: c.isCreator, othersConnected: c.othersConnected,
                                 othersPresent: c.othersPresent)
        return now == message ? .none : .message(now)
    }
}
