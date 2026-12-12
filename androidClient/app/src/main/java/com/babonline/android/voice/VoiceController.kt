package com.babonline.android.voice

import org.json.JSONObject

/**
 * Surface of [VoiceChatManager] used by [com.babonline.android.network.SocketService],
 * extracted so JVM replay tests can verify voice lifecycle transitions (e.g., shutdown on
 * lobby refusal or main-room restore) without Android/WebRTC natives.
 */
interface VoiceController {
    var casualVoiceGameId: String?
    val hasActiveSession: Boolean

    fun onSocketConnectedChanged(connected: Boolean)
    fun onBackgroundChanged(backgrounded: Boolean)
    fun setWanted(wanted: Boolean, hasCompany: Boolean?)
    fun ensureStarted()
    fun changeRoom(sfuTournamentId: String? = null)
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
