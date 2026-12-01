package com.babonline.android.voice

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import org.webrtc.AudioTrack
import org.webrtc.PeerConnectionFactory
import org.webrtc.RtpReceiver
import org.webrtc.RtpSender

internal class FakeSfuTransceiverHandle(
    override val mid: String?,
) : SfuTransceiverHandle {
    private var stopped = false
    var replacedTracks = mutableListOf<AudioTrack?>()

    override val isStopped: Boolean get() = stopped
    override val receiver: RtpReceiver? = null
    override val sender: RtpSender? = null
    override val audioTrack: AudioTrack? = null

    override fun stop() {
        stopped = true
    }

    override fun setTrack(track: AudioTrack?) {
        replacedTracks.add(track)
    }
}

internal class FakeSfuPeerConnection(
    val observer: SfuPeerConnectionObserver,
) : SfuPeerConnection {
    private var connState: SfuConnState = SfuConnState.NEW
    private var sigState: SfuSigState = SfuSigState.STABLE
    private var localSdp: String? = null
    private var nextLocalMid = 0
    val transceivers = mutableListOf<FakeSfuTransceiverHandle>()
    val pulledHandles = linkedMapOf<String, FakeSfuTransceiverHandle>()

    var closed: Boolean = false
        private set
    var iceRestartCalls: Int = 0
        private set
    var rollbackCalls: Int = 0
        private set
    var createOfferIceRestarts: Int = 0
        private set

    /** When true, createOffer never invokes onDone (simulates WebRTC dropping callbacks on close). */
    var hangCreateOffer: Boolean = false

    /** When true, setRemoteDescription never invokes onDone. */
    var hangSetRemote: Boolean = false

    /** When true, setRemoteDescription reports failure. */
    var failSetRemote: Boolean = false

    /** Thrown by the next createAnswer (native WebRTC calls can throw on a broken PeerConnection). */
    var throwOnNextCreateAnswer: RuntimeException? = null

    /** When true, getStats never invokes onDone (the PC was closed under it). */
    var hangGetStats: Boolean = false
    var getStatsCalls: Int = 0
        private set

    /** Optional stats returned by getStats(). */
    var simulatedStats: List<SfuTrackStats> = emptyList()

    fun setConnectionState(state: SfuConnState) {
        connState = state
        observer.onConnectionChange(state)
    }

    override fun connectionState(): SfuConnState = connState

    override fun signalingState(): SfuSigState = sigState

    override fun localDescriptionSdp(): String? = localSdp

    override fun addSendOnlyAudio(track: AudioTrack?): SfuTransceiverHandle {
        val mid = allocateMid()
        val tx = FakeSfuTransceiverHandle(mid)
        transceivers.add(tx)
        return tx
    }

    private fun allocateMid(): String {
        val used = (transceivers.mapNotNull { it.mid } + pulledHandles.keys).toSet()
        while (used.contains(nextLocalMid.toString())) {
            nextLocalMid++
        }
        return (nextLocalMid++).toString()
    }

    private fun activeMids(): List<String> {
        val list = mutableListOf<String>()
        for (tx in transceivers) {
            val m = tx.mid ?: continue
            if (!tx.isStopped && !list.contains(m)) list.add(m)
        }
        for ((m, tx) in pulledHandles) {
            if (!tx.isStopped && !list.contains(m)) list.add(m)
        }
        return list
    }

    private fun buildSdp(mids: List<String>, iceRestart: Boolean = false): String {
        val sb = StringBuilder()
        sb.append("v=0\r\n")
        sb.append("o=- 1 1 IN IP4 127.0.0.1\r\n")
        sb.append("s=-\r\n")
        sb.append("t=0 0\r\n")
        if (mids.isNotEmpty()) {
            sb.append("a=group:BUNDLE ").append(mids.joinToString(" ")).append("\r\n")
        }
        if (iceRestart) {
            sb.append("a=ice-ufrag:restart").append(iceRestartCalls).append("\r\n")
        }
        for (m in mids) {
            sb.append("m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n")
            sb.append("a=mid:").append(m).append("\r\n")
        }
        return sb.toString()
    }

    private fun extractMids(sdp: String): List<String> =
        sdp.lineSequence()
            .map { it.trim() }
            .filter { it.startsWith("a=mid:") }
            .map { it.removePrefix("a=mid:").trim() }
            .filter { it.isNotEmpty() }
            .toList()

    override fun createOffer(iceRestart: Boolean, onDone: (SfuSdp?) -> Unit) {
        if (iceRestart) createOfferIceRestarts++
        if (hangCreateOffer) return
        val mids = activeMids()
        onDone(SfuSdp("offer", buildSdp(mids, iceRestart = iceRestart)))
    }

    override fun createAnswer(onDone: (SfuSdp?) -> Unit) {
        throwOnNextCreateAnswer?.let {
            throwOnNextCreateAnswer = null
            throw it
        }
        val mids = activeMids()
        onDone(SfuSdp("answer", buildSdp(mids)))
    }

    override fun setLocalDescription(sdp: SfuSdp, onDone: (Boolean) -> Unit) {
        when (sdp.type) {
            "rollback" -> {
                rollbackCalls++
                sigState = SfuSigState.STABLE
            }
            "offer" -> {
                localSdp = sdp.sdp
                sigState = SfuSigState.HAVE_LOCAL_OFFER
            }
            "answer" -> {
                localSdp = sdp.sdp
                sigState = SfuSigState.STABLE
            }
        }
        onDone(true)
    }

    override fun setRemoteDescription(sdp: SfuSdp, onDone: (Boolean) -> Unit) {
        if (hangSetRemote) return
        if (failSetRemote) {
            onDone(false)
            return
        }
        val mids = extractMids(sdp.sdp)
        when (sdp.type) {
            "offer" -> {
                sigState = SfuSigState.HAVE_REMOTE_OFFER
                for (m in mids) {
                    if (!pulledHandles.containsKey(m) && transceivers.none { it.mid == m }) {
                        val h = FakeSfuTransceiverHandle(m)
                        pulledHandles[m] = h
                        observer.onTrack(m, h)
                    }
                }
            }
            "answer" -> {
                sigState = SfuSigState.STABLE
            }
        }
        onDone(true)
    }

    override fun restartIce() {
        iceRestartCalls++
    }

    override fun getStats(onDone: (List<SfuTrackStats>) -> Unit) {
        getStatsCalls++
        if (!hangGetStats) onDone(simulatedStats)
    }

    override fun closeAndDispose() {
        closed = true
        connState = SfuConnState.CLOSED
        sigState = SfuSigState.CLOSED
    }
}

internal class FakeSfuPeerConnectionFactory : SfuPeerConnectionFactory {
    val created = mutableListOf<FakeSfuPeerConnection>()
    var lastIceServerUrls: List<String> = emptyList()
        private set
    var nextPcConfigurer: ((FakeSfuPeerConnection) -> Unit)? = null
    var returnNullOnNextCreate: Boolean = false
    var returnNull: Boolean = false
    var throwOnNextCreate: RuntimeException? = null

    val current: FakeSfuPeerConnection? get() = created.lastOrNull()

    override fun create(iceServerUrls: List<String>, observer: SfuPeerConnectionObserver): SfuPeerConnection? {
        if (returnNull) return null
        if (returnNullOnNextCreate) {
            returnNullOnNextCreate = false
            return null
        }
        throwOnNextCreate?.let {
            throwOnNextCreate = null
            throw it
        }
        lastIceServerUrls = iceServerUrls
        val pc = FakeSfuPeerConnection(observer)
        nextPcConfigurer?.invoke(pc)
        nextPcConfigurer = null
        created.add(pc)
        return pc
    }
}

internal class FakeSfuVoiceOwner : SfuVoiceOwner {
    override var sfuVoiceRunning: Boolean = true
    override var sfuVoiceStarting: Boolean = false
    override var sfuWantsToPublish: Boolean = false
    override val sfuLocalTrack: AudioTrack? = null
    var hasLocalTrack: Boolean = true
    override val sfuHasLocalTrack: Boolean get() = hasLocalTrack

    var pcOpenedCount = 0
    var pcClosedCount = 0
    val droppedTracks = mutableListOf<String>()
    var roomChangedCount = 0

    override fun sfuEnsureFactory(): PeerConnectionFactory? = null

    /** Like VoiceChatManager: a close gives focus back only when no session is held any more. */
    var holdsSession: () -> Boolean = { false }
    var focusHeld = false
    override fun sfuPeerConnectionOpened() {
        pcOpenedCount++
        focusHeld = true
    }
    override fun sfuPeerConnectionClosed() {
        pcClosedCount++
        if (!holdsSession()) focusHeld = false
    }
    override fun sfuTrackPulled(username: String, track: AudioTrack) {}
    override fun sfuTrackDropped(username: String) { droppedTracks.add(username) }
    override fun sfuRoomChanged() { roomChangedCount++ }
}

/**
 * In-process scripted SFU server mirroring `iOSClient/BABOnlineTests/Support/FakeSfuServer.swift`.
 * Drives `SfuVoice` with deterministic coroutine virtual time, tracking request serialization
 * (`maxBusy`), scripted per-event / per-track errors, `noReply`, dead sessions (`session_gone`),
 * BUNDLE-tag force closes, and SDP offers/answers.
 */
internal class FakeSfuServer(
    private val scope: CoroutineScope,
) {
    sealed interface Scripted {
        data class Error(
            val code: String,
            val retryable: Boolean = false,
            val retryAfterMs: Int? = null,
            val status: Int? = null,
            val cfCode: Int? = null,
        ) : Scripted

        data object NoReply : Scripted

        /** Per-track error codes for a pull, keyed by publisher sessionId ("code" or "code:description"). */
        data class TrackErrors(val errors: Map<String, String>) : Scripted
    }

    var deliver: ((JSONObject) -> Unit)? = null
    val requests = mutableListOf<Pair<String, JSONObject>>()
    val script = mutableMapOf<String, ArrayDeque<Scripted>>()
    val publishers = mutableMapOf<String, String>()
    val deadSessions = mutableSetOf<String>()

    private data class ServerSession(
        val id: String,
        var nextMid: Int = 0,
        val activeMids: MutableList<String> = mutableListOf(),
        val pulled: MutableMap<String, String> = linkedMapOf(),
    )

    private val sessions = linkedMapOf<String, ServerSession>()
    private var nextSession = 0

    var busy: Int = 0
        private set
    var maxBusy: Int = 0
        private set
    val forceClosed = mutableSetOf<String>()
    var replyDelayMs: Long = 0L

    fun script(event: String, vararg items: Scripted) {
        script[event] = ArrayDeque(items.toList())
    }

    fun count(event: String): Int = requests.count { it.first == event }

    fun last(event: String): JSONObject? = requests.lastOrNull { it.first == event }?.second

    fun pulledMid(clientSessionId: String, publisherSessionId: String): String? =
        sessions[clientSessionId]?.pulled?.get(publisherSessionId)

    fun receive(event: String, payload: JSONObject) {
        val copy = JSONObject(payload.toString())
        requests.add(event to copy)
        val requestId = copy.optString("requestId", "")
        if (requestId.isEmpty()) return
        val op = opOf(event)

        val queue = script[event]
        if (queue != null && queue.isNotEmpty()) {
            when (val next = queue.removeFirst()) {
                is Scripted.Error -> {
                    sendError(
                        requestId = requestId,
                        op = op,
                        sessionId = copy.optString("sessionId", "").takeIf { it.isNotEmpty() },
                        code = next.code,
                        retryable = next.retryable,
                        retryAfterMs = next.retryAfterMs,
                        status = next.status,
                        cfCode = next.cfCode,
                    )
                    return
                }
                Scripted.NoReply -> return
                is Scripted.TrackErrors -> {
                    scope.launch { answer(event, op, requestId, copy, next.errors) }
                    return
                }
            }
        }
        scope.launch { answer(event, op, requestId, copy, emptyMap()) }
    }

    private fun reply(body: JSONObject) {
        scope.launch {
            deliver?.invoke(body)
        }
    }

    private fun sendError(
        requestId: String,
        op: String,
        sessionId: String? = null,
        code: String,
        retryable: Boolean = false,
        retryAfterMs: Int? = null,
        status: Int? = null,
        cfCode: Int? = null,
    ) {
        val err = JSONObject()
            .put("code", code)
            .put("retryable", retryable)
            .put("retryAfterMs", retryAfterMs ?: JSONObject.NULL)
            .put("status", status ?: JSONObject.NULL)
            .put("cfCode", cfCode ?: JSONObject.NULL)
        reply(
            JSONObject()
                .put("requestId", requestId)
                .put("op", op)
                .put("ok", false)
                .put("sessionId", sessionId ?: JSONObject.NULL)
                .put("error", err),
        )
    }

    private suspend fun answer(
        event: String,
        op: String,
        requestId: String,
        payload: JSONObject,
        trackErrors: Map<String, String>,
    ) {
        busy++
        if (busy > maxBusy) maxBusy = busy
        try {
            // Suspend while busy is held so overlapping client requests genuinely bump maxBusy > 1 (r6-sfu-maxbusy-vacuous).
            if (replyDelayMs > 0) delay(replyDelayMs)
            val sid = payload.optString("sessionId", "")
            if (event != "sfuSession" && event != "sfuLeave" && deadSessions.contains(sid)) {
                sendError(requestId, op, sid, "session_gone")
                return
            }
            when (event) {
                "sfuSession" -> {
                    nextSession++
                    val id = "%064x".format(0xC0FFEE00L + nextSession)
                    sessions[id] = ServerSession(id)
                    reply(
                        JSONObject()
                            .put("requestId", requestId)
                            .put("op", op)
                            .put("ok", true)
                            .put("sessionId", id)
                            .put("sessionToken", "t".repeat(43)),
                    )
                }
                "sfuPush" -> {
                    val sess = sessions[sid]
                    if (sess == null || payload.optJSONObject("offer") == null) {
                        sendError(requestId, op, sid, "invalid")
                        return
                    }
                    val mid = payload.optString("mid", "0")
                    if (!sess.activeMids.contains(mid)) sess.activeMids.add(mid)
                    val trackName = payload.optString("trackName", "mic")
                    val tracks = JSONArray().put(
                        JSONObject()
                            .put("mid", mid)
                            .put("trackName", trackName)
                            .put("errorCode", JSONObject.NULL)
                            .put("errorDescription", JSONObject.NULL),
                    )
                    reply(
                        JSONObject()
                            .put("requestId", requestId)
                            .put("op", op)
                            .put("ok", true)
                            .put("sessionId", sid)
                            .put("answer", sdpWire("answer", sess.activeMids))
                            .put("tracks", tracks),
                    )
                }
                "sfuPull" -> {
                    val sess = sessions[sid]
                    val tracks = payload.optJSONArray("tracks")
                    if (sess == null || tracks == null) {
                        sendError(requestId, op, sid, "invalid")
                        return
                    }
                    val results = JSONArray()
                    var addedCount = 0
                    for (i in 0 until tracks.length()) {
                        val t = tracks.optJSONObject(i) ?: continue
                        val pub = t.optString("sessionId", "")
                        val name = t.optString("trackName", "mic")
                        val user = publishers[pub] ?: "?"
                        val spec = trackErrors[pub]
                        if (spec != null) {
                            val parts = spec.split(":", limit = 2)
                            results.put(
                                JSONObject()
                                    .put("username", user)
                                    .put("sessionId", pub)
                                    .put("trackName", name)
                                    .put("mid", JSONObject.NULL)
                                    .put("errorCode", parts[0])
                                    .put("errorDescription", parts.getOrNull(1) ?: JSONObject.NULL),
                            )
                            continue
                        }
                        while (sess.activeMids.contains(sess.nextMid.toString())) sess.nextMid++
                        val mid = (sess.nextMid++).toString()
                        sess.activeMids.add(mid)
                        sess.pulled[pub] = mid
                        addedCount++
                        results.put(
                            JSONObject()
                                .put("username", user)
                                .put("sessionId", pub)
                                .put("trackName", name)
                                .put("mid", mid)
                                .put("errorCode", JSONObject.NULL)
                                .put("errorDescription", JSONObject.NULL),
                        )
                    }
                    reply(
                        JSONObject()
                            .put("requestId", requestId)
                            .put("op", op)
                            .put("ok", true)
                            .put("sessionId", sid)
                            .put("requiresImmediateRenegotiation", addedCount > 0)
                            .put("offer", if (addedCount > 0) sdpWire("offer", sess.activeMids) else JSONObject.NULL)
                            .put("tracks", results),
                    )
                }
                "sfuRenegotiate" -> {
                    val sess = sessions[sid]
                    if (sess == null || payload.optJSONObject("answer") == null) {
                        sendError(requestId, op, sid, "invalid")
                        return
                    }
                    reply(
                        JSONObject()
                            .put("requestId", requestId)
                            .put("op", op)
                            .put("ok", true)
                            .put("sessionId", sid),
                    )
                }
                "sfuClose" -> {
                    val sess = sessions[sid]
                    val midsArr = payload.optJSONArray("mids")
                    if (sess == null || midsArr == null) {
                        sendError(requestId, op, sid, "invalid")
                        return
                    }
                    val mids = buildList {
                        for (i in 0 until midsArr.length()) add(midsArr.optString(i))
                    }
                    val toRemove = sess.pulled.entries.filter { it.value in mids }.map { it.key }
                    for (k in toRemove) sess.pulled.remove(k)

                    val tracks = JSONArray()
                    for (m in mids) {
                        tracks.put(
                            JSONObject()
                                .put("mid", m)
                                .put("trackName", JSONObject.NULL)
                                .put("errorCode", JSONObject.NULL)
                                .put("errorDescription", JSONObject.NULL),
                        )
                    }

                    if (payload.optBoolean("force", false)) {
                        forceClosed.addAll(mids)
                        val tag = sess.activeMids.firstOrNull()
                        sess.activeMids.removeAll { it in mids && it != tag }
                        reply(
                            JSONObject()
                                .put("requestId", requestId)
                                .put("op", op)
                                .put("ok", true)
                                .put("sessionId", sid)
                                .put("answer", JSONObject.NULL)
                                .put("tracks", tracks),
                        )
                        return
                    }
                    if (payload.optJSONObject("offer") == null) {
                        sendError(requestId, op, sid, "invalid")
                        return
                    }
                    sess.activeMids.removeAll { it in mids }
                    reply(
                        JSONObject()
                            .put("requestId", requestId)
                            .put("op", op)
                            .put("ok", true)
                            .put("sessionId", sid)
                            .put("answer", sdpWire("answer", sess.activeMids))
                            .put("tracks", tracks),
                    )
                }
                "sfuIceRestart" -> {
                    val sess = sessions[sid]
                    if (sess == null || payload.optJSONObject("offer") == null) {
                        sendError(requestId, op, sid, "invalid")
                        return
                    }
                    reply(
                        JSONObject()
                            .put("requestId", requestId)
                            .put("op", op)
                            .put("ok", true)
                            .put("sessionId", sid)
                            .put("answer", sdpWire("answer", sess.activeMids))
                            .put("tracks", JSONArray()),
                    )
                }
                "sfuResume" -> {
                    reply(
                        JSONObject()
                            .put("requestId", requestId)
                            .put("op", op)
                            .put("ok", true)
                            .put("sessionId", sid),
                    )
                }
                else -> { // sfuLeave
                    reply(
                        JSONObject()
                            .put("requestId", requestId)
                            .put("op", op)
                            .put("ok", true),
                    )
                }
            }
        } finally {
            busy--
        }
    }

    private fun sdpWire(type: String, mids: List<String>): JSONObject {
        val sb = StringBuilder()
        sb.append("v=0\r\n")
        sb.append("o=- 1 1 IN IP4 127.0.0.1\r\n")
        sb.append("s=-\r\n")
        sb.append("t=0 0\r\n")
        if (mids.isNotEmpty()) {
            sb.append("a=group:BUNDLE ").append(mids.joinToString(" ")).append("\r\n")
        }
        for (m in mids) {
            sb.append("m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n")
            sb.append("a=mid:").append(m).append("\r\n")
        }
        return JSONObject().put("type", type).put("sdp", sb.toString())
    }

    companion object {
        fun opOf(event: String): String = when (event) {
            "sfuSession" -> "session"
            "sfuPush" -> "push"
            "sfuPull" -> "pull"
            "sfuRenegotiate" -> "renegotiate"
            "sfuClose" -> "close"
            "sfuIceRestart" -> "iceRestart"
            "sfuResume" -> "resume"
            else -> "leave"
        }
    }
}
