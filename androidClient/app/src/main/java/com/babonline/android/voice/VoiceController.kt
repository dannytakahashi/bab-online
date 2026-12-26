package com.babonline.android.voice

import org.json.JSONObject

/**
 * Surface of [VoiceChatManager] used by [com.babonline.android.network.SocketService],
 * extracted so JVM replay tests can verify voice lifecycle transitions (e.g., shutdown on
 * lobby refusal or main-room restore) without Android/WebRTC natives.
 */
interface VoiceController {
    /** Game ID whose voice room this socket received `voiceSettings` for (casual game or tournament table). */
    var voiceSettingsGameId: String?
    val hasActiveSession: Boolean
    /** Non-null while admitted or waiting in line in a tournament table's SFU room. */
    val sfuTableGameId: String? get() = null
    /** Current SFU room's other members (empty when waiting in line or not in an SFU room). */
    val sfuMemberNames: List<String> get() = emptyList()
    /** Currently held SFU room key, or null. */
    val sfuRoom: SfuRoomKey? get() = null
    /** Whether any direct-call (mesh) peer entries are currently open. */
    val hasMeshPeers: Boolean get() = false

    fun onSocketConnectedChanged(connected: Boolean)
    fun onBackgroundChanged(backgrounded: Boolean)
    fun setWanted(wanted: Boolean, hasCompany: Boolean?)
    fun ensureStarted()
    fun changeRoom(sfuTournamentId: String? = null)
    /**
     * Entering a table as a pure spectator (from the tournament lobby or another table): ends the
     * old room's voice without resetting session mute, and waits for `voiceSettings` to admit us.
     */
    fun enterWatch() {
        changeRoom()
        setWanted(false, false)
    }
    /**
     * Re-spectating a watched game on a new socket after a reconnect: keeps an SFU session of
     * this same table alive for the roster that follows `spectatorJoined`, and shuts down any
     * other game's or direct-call voice session.
     */
    fun respectating(gameId: String) {
        shutdown()
    }
    /**
     * Re-entered the same table on a new socket (`rejoinSuccess` / `restorePlayerState` / `spectatorJoined`):
     * if an SFU table session is waiting on a post-reconnect roster, arm the 10 s roster wait.
     */
    fun tableRejoined(tournamentId: String?, gameId: String?) {}
    /**
     * Seat owner watching a bot play their seat (`/lazy`) on a direct-call table received
     * `voiceSettings { role: "none" }`: stop voice & hide mic with no notice, remember voice is
     * wanted, and prevent table company from restarting it until cleared (`role: "player"` or leave).
     */
    fun setRoleNoneBlocked(blocked: Boolean) {}
    fun shutdown()
    fun forgetSessionOnSignOut()

    fun onVoicePeerList(peers: List<Pair<String, String>>, isTournamentLobby: Boolean = false)
    fun onVoicePeerJoined(socketId: String, username: String, isTournamentLobby: Boolean = false)
    fun onVoicePeerLeft(socketId: String)
    fun onVoiceOffer(fromSocketId: String, type: String, sdp: String, username: String?)
    fun onVoiceAnswer(fromSocketId: String, type: String, sdp: String)
    fun onVoiceIceCandidate(fromSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int?)
    fun onVoiceIceServers(payload: JSONObject)

    fun onTournamentVoiceStatusMeshOrGone(reason: String)
    fun onSfuRoster(payload: JSONObject)
    fun onSfuMember(payload: JSONObject)
    fun onSfuReply(payload: JSONObject)

    /**
     * Same room (docs/claude/voice.md): the people to turn down as sitting in my physical room, and what the
     * panel shows ([SameRoomSync] passes its state after every change; null = nobody). Kept across a shutdown,
     * a suspend and a room change; never written into the per-person mutes.
     */
    fun setSameRoom(view: SameRoomView?)
}
