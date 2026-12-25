import SwiftUI

/// Voice in a tournament (owner 2026-11-24, iOS 1.2.6: "in a tournament nobody had voice even
/// with two humans at one table"; decisions: whole-table voice, and the tournament lobby and the
/// time between rounds are a voice room too). docs/claude/voice.md "iOS tournament voice";
/// server: server/voice/tournamentVoice.js.
///
/// Two rooms, one at a time:
/// - the table: its players, and the tournament's members watching it. The server opens it at the
///   seating, right after positionUpdate, as an SFU room (`sfuRoster` with the table's gameId;
///   SfuVoice) or as the mesh (the humans announced to each other: an older server, a player
///   whose app needs it). A seat starts voice once positionUpdate shows another human, the
///   roster lists one, or one of them offers first (`VoiceGate.peerOffered`); a watcher once the
///   table's voiceSettings admit it (role spectator).
/// - the tournament room (`tournament:<id>`): the members on the tournament lobby screen (the
///   lobby phase, between rounds, sitting a round out, back from a finished table, the
///   results), entered at tournamentCreated / tournamentJoined, left when seated at a round's
///   table. Only for a socket that sent the clientHello cap `tournamentVoice` (`cap`). The
///   tournament lobby wants voice (a member, never a spectator) and its company is who the
///   server announced there (`VoiceChatManager.tournamentPeers`), as on the web.
///
/// The room changes in the socket's event order, not at a screen's onAppear / onDisappear
/// (SwiftUI may run those after the new room's announcements arrived, and a teardown then would
/// drop them): tournamentCreated / tournamentJoined, tournamentGameAssignment and a table's full
/// state while the tournament lobby shows (rejoinSuccess; spectatorJoined, which also stops
/// wanting voice until the table admits me: `enterWatch`) end every call
/// and buffered signal of the old room (`VoiceChatManager.changeRoom`, wanted kept), the new
/// room's announcements follow, and the new screen's voice starts with its company (muted, or
/// unmuted after an unmute by hand this app run: session mute). The screens' exits only end
/// voice when the next screen is not a room of this tournament (`lobbyGone`, `tableGone`).
enum TournamentVoice {
    /// The clientHello cap (contract `$defs.clientCapTournamentVoice`, added on the
    /// voice/tournament branch; server/voice/tournamentVoice.js `CAP`). TODO(contract): the
    /// contract generator emits no Swift constant for caps today (every cap in
    /// `ClientHello.caps` is a literal, `ShoulderRules.cap` too); if the merged contract adds one
    /// to SocketEvents.swift, use it here.
    static let cap = "tournamentVoice"

    /// The over-cap notice's clientHello cap (iOS 1.2.7; contract `$defs.clientCapTournamentVoiceStatus`,
    /// server/voice/tournamentVoice.js `STATUS_CAP`): only a socket that sent it gets the private
    /// s2c `tournamentVoiceStatus {admitted, cap}` while it waits in line for a full room.
    static let statusCap = "tournamentVoiceStatus"

    /// The room's size limit from tournamentVoiceStatus (server maxRoom(): env
    /// TOURNAMENT_VOICE_MAX, clamped 2...20); nil for anything else.
    static func roomCap(_ any: Any?) -> Int? {
        if TournamentRounds.isBoolean(any) { return nil }
        guard let n = any as? Int, (2...20).contains(n) else { return nil }
        return n
    }

    /// The tournament lobby's line while this member waits in line (the web's
    /// setTournamentVoiceFull): "Voice is full (8 people)"; "Voice is full" without a cap.
    static func fullNote(cap: Int?) -> String {
        guard let cap, cap > 0 else { return "Voice is full" }
        return "Voice is full (\(cap) people)"
    }

    /// What a long press or VoiceOver's hint adds (the web's title).
    static let fullHint = "You'll join voice when someone leaves it."

    /// The tournament lobby wants voice: a member's (a spectator is not in the room).
    static func wantsVoice(_ tournament: TournamentState) -> Bool {
        !tournament.tournamentId.isEmpty && !tournament.isSpectator
    }

    /// What the tournament lobby reports to the gate: its `.onChange(of:initial:)` key, so the
    /// room change counts too, not only the company. A room change (`changeRoom`) clears the
    /// gate's word, and the lobby must say it again even when the company reads the same before
    /// and after: a reconnect with the lobby on screen (the restore's joinTournament answers
    /// tournamentJoined, the room's voicePeerList names the same members again, both before
    /// the next render, and the screen stays mounted) left the gate with no word, so voice
    /// never started and the buffered peers were never offered to (review 2026-11-24).
    @MainActor
    static func lobbyWord(_ voice: VoiceChatManager, me: String?) -> LobbyWord {
        LobbyWord(room: voice.roomChanges, company: voice.tournamentCompany(me: me))
    }

    struct LobbyWord: Equatable {
        /// `VoiceChatManager.roomChanges` (every room change, so every one is reported).
        var room: Int
        var company: Bool
    }

    /// The tournament lobby went away. To a table, mine or one I watch (its room change came with
    /// tournamentGameAssignment, rejoinSuccess or spectatorJoined, and the table's roster may be
    /// here already): nothing more. Anywhere else (the main room after Leave, a cancel or the
    /// results' Return): voice ends.
    @MainActor
    static func lobbyGone(screen: AppState.Screen, voice: VoiceChatManager) {
        voice.clearCompany(from: .tournament)
        if screen == .game { return }
        voice.shutdown()
    }

    /// A table went away. Back in the tournament lobby as a member (its room change came with
    /// tournamentJoined, and the room's announcements may be buffered already): voice is kept
    /// wanted and nothing is torn down (true: the caller skips its shutdown). Else false.
    @MainActor
    static func tableGone(screen: AppState.Screen, tournament: TournamentState?, voice: VoiceChatManager) -> Bool {
        guard screen == .tournamentLobby, let tournament, wantsVoice(tournament) else { return false }
        voice.clearCompany(from: .table)
        voice.ensureStarted()
        return true
    }
}

/// The app's `TournamentState` for the table's onDisappear only (not observed: the tournament's
/// chat and scoreboard must not rebuild the table view; the `LobbyStateLink` pattern).
struct TournamentStateLink {
    let state: TournamentState?
}

private struct TournamentStateLinkKey: EnvironmentKey {
    static let defaultValue = TournamentStateLink(state: nil)
}

extension EnvironmentValues {
    /// Set at the root (BABOnlineApp); nil elsewhere.
    var tournamentStateLink: TournamentStateLink {
        get { self[TournamentStateLinkKey.self] }
        set { self[TournamentStateLinkKey.self] = newValue }
    }
}
