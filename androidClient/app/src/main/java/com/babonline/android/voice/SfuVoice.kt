package com.babonline.android.voice

import android.os.SystemClock
import android.util.Log
import com.babonline.android.contract.SocketEvents
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import org.webrtc.AudioTrack
import org.webrtc.DataChannel
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.MediaStream
import org.webrtc.MediaStreamTrack
import org.webrtc.PeerConnection
import org.webrtc.PeerConnectionFactory
import org.webrtc.RtpReceiver
import org.webrtc.RtpSender
import org.webrtc.RtpTransceiver
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription

interface SfuVoiceOwner {
    val sfuVoiceRunning: Boolean
    val sfuVoiceStarting: Boolean
    val sfuWantsToPublish: Boolean
    val sfuLocalTrack: AudioTrack?
    fun sfuEnsureFactory(): PeerConnectionFactory?
    fun sfuPeerConnectionOpened()
    fun sfuPeerConnectionClosed()
    fun sfuTrackPulled(username: String, track: AudioTrack)
    fun sfuTrackDropped(username: String)
    fun sfuRoomChanged()
}

/**
 * Cloudflare Calls SFU voice transport for the tournament lobby room (Kotlin port of iOS `SfuVoice.swift`).
 * Follows all 13 steps of the BAB Online SFU client protocol:
 * - Lazy single max-bundle PeerConnection (`stun:stun.cloudflare.com:3478`)
 * - Serialized queue with generation bump on session replacement
 * - Push on first unmute (`sendOnly`, track `"mic"`), batched pulls (<= 64), `sfuRenegotiate`
 * - BUNDLE-tag-safe force-close, negotiated close + rollback/force fallback for other mids
 * - `sfuResume` ahead of queue on socket reconnect or `bootId` change (20s restart hold)
 * - Step 9 ICE restart (< 25s away, <= 2 tries, everConnected) & Step 10 downlink stall detector
 */
class SfuVoice(
    private val scope: CoroutineScope,
    private val owner: SfuVoiceOwner,
    private val send: (event: String, payload: JSONObject) -> Unit,
    private val nowMs: () -> Long = { SystemClock.elapsedRealtime() },
    private val iceServerUrls: List<String> = listOf(SfuPolicy.STUN_SERVER),
) {
    sealed interface Status {
        data object None : Status
        data object Admitted : Status
        data class Waiting(val cap: Int?) : Status
        data object Out : Status
    }

    data class Pull(
        val key: SfuTrackKey,
        val mid: String,
        val transceiver: RtpTransceiver? = null,
        val receiver: RtpReceiver?,
        val track: AudioTrack?,
    )

    private sealed interface CallResult {
        data class Ok(val payload: JSONObject) : CallResult
        data class Err(val error: SfuError) : CallResult
    }

    private data class QueuedJob(
        val gen: Int,
        val name: String,
        val run: suspend () -> Unit,
    )

    private data class Waiter(
        val gen: Int,
        val event: String,
        var sent: Boolean = false,
        var sentAtMs: Long? = null,
        val deferred: CompletableDeferred<CallResult>,
    )

    private data class ParkedRequest(
        val id: String,
        val sendNow: () -> Unit,
    )

    // Room state
    var tournamentId: String? = null; private set
    var bootId: String? = null; private set
    var rev: Int = 0; private set
    var status: Status = Status.None; private set
    private val members = linkedMapOf<String, SfuMemberRecord>()
    var awaitingRoster: Boolean = false; private set
    private var awaitRosterJob: Job? = null

    // Session state
    private var pc: PeerConnection? = null
    var sessionId: String? = null; private set
    private var sessionToken: String? = null
    private var localMid: String? = null
    private var publishedTrackName: String? = null
    private var localTransceiver: RtpTransceiver? = null
    private var sessionGone: Boolean = false
    private val pulls = linkedMapOf<String, Pull>()
    private val midOwners = mutableMapOf<String, String>()
    private val pullsInFlight = mutableSetOf<String>()
    private val pullRetryCount = mutableMapOf<String, Int>()
    private val pullRetryWaiting = mutableSetOf<String>()
    private val refused = mutableMapOf<String, SfuTrackKey>()
    private var holdUntilMs: Long? = null
    private var restartHoldJob: Job? = null
    private var publishing: Boolean = false
    private var sessionAsked: Boolean = false
    private var audioHeld: Boolean = false

    // Recovery state
    private var lostAtMs: Long? = null
    private var everConnected: Boolean = false
    private var disconnectWaitJob: Job? = null
    private var restartTries: Int = 0
    private var recovering: Boolean = false
    private var recoveryPending: Boolean = false
    private var networkSatisfied: Boolean = true
    private var pathSignature: String? = null
    private val stall = SfuStallDetector()
    private var inBackground: Boolean = false
    private var backgroundedAtMs: Long? = null
    private var foregroundedAtMs: Long? = null
    private var lastBackgroundMs: Long = 0L

    // Queue & signaling
    private val jobs = ArrayDeque<QueuedJob>()
    private var draining: Boolean = false
    private var syncQueued: Boolean = false
    private var generation: Int = 0
    private val waiters = mutableMapOf<String, Waiter>()
    private val parked = mutableListOf<ParkedRequest>()
    private var nextRequestId: Int = 0
    private var socketUp: Boolean = true
    private var needsRoster: Boolean = false
    private var resuming: Boolean = false
    private var resumeToken: Int = 0
    private var idleJob: Job? = null
    private val duplicateCloses = mutableSetOf<String>()
    private val connectedWaiters = mutableListOf<CompletableDeferred<Boolean>>()

    val isAdmitted: Boolean get() = status is Status.Admitted
    val isWaiting: Boolean get() = status is Status.Waiting
    val waitingCap: Int? get() = (status as? Status.Waiting)?.cap
    val holdsSession: Boolean get() = sessionId != null
    val memberNames: List<String> get() = members.keys.toList()
    val paused: Boolean get() = !socketUp || needsRoster || awaitingRoster || resuming
    val isConnected: Boolean get() = pc?.connectionState() == PeerConnection.PeerConnectionState.CONNECTED
    val localSender: RtpSender? get() = if (localMid == null) null else localTransceiver?.sender

    fun pulledReceivers(): List<Pair<String, RtpReceiver>> =
        pulls.entries.mapNotNull { (u, p) -> p.receiver?.let { u to it } }.sortedBy { it.first }

    fun pulledUsernames(): Set<String> = pulls.keys.toSet()

    private val pcAlive: Boolean
        get() {
            val p = pc ?: return false
            val st = p.connectionState()
            return st != PeerConnection.PeerConnectionState.FAILED &&
                st != PeerConnection.PeerConnectionState.CLOSED &&
                p.signalingState() != PeerConnection.SignalingState.CLOSED
        }

    private val staleAfterBackground: Boolean
        get() {
            val now = nowMs()
            if (inBackground) {
                val b = backgroundedAtMs ?: return false
                return (now - b) >= SfuPolicy.ICE_RESTART_WINDOW_MS
            }
            val f = foregroundedAtMs ?: return false
            if (now - f >= 10_000L) return false
            return lastBackgroundMs >= SfuPolicy.ICE_RESTART_WINDOW_MS
        }

    private val wantsSession: Boolean
        get() = owner.sfuVoiceRunning && isAdmitted && !awaitingRoster &&
            (owner.sfuWantsToPublish || members.values.any { it.track != null })

    private val lostTransport: Boolean
        get() {
            if (!everConnected) return false
            val st = pc?.connectionState() ?: return false
            return st == PeerConnection.PeerConnectionState.NEW || st == PeerConnection.PeerConnectionState.CONNECTING
        }

    private fun log(msg: String) {
        Log.d(TAG, msg)
    }

    // ---- S2C room events ----

    fun applyRoster(r: SfuRoster) {
        awaitingRoster = false
        awaitRosterJob?.cancel()
        awaitRosterJob = null
        needsRoster = false

        try {
            if (tournamentId != null && tournamentId != r.tournamentId && holdsSession) {
                end(leave = false, why = "another tournament's room")
            }
            tournamentId = r.tournamentId
            val newBoot = bootId != null && bootId != r.bootId
            bootId = r.bootId
            rev = r.rev
            refused.clear()
            duplicateCloses.clear()

            when (r.status) {
                SfuRoster.Status.OUT -> {
                    log("roster: out")
                    end(leave = false, why = "out of the room")
                    status = Status.Out
                    members.clear()
                    owner.sfuRoomChanged()
                    return
                }
                SfuRoster.Status.WAITING -> {
                    log("roster: waiting (cap ${r.cap})")
                    end(leave = false, why = "in line")
                    status = Status.Waiting(r.cap)
                    members.clear()
                    owner.sfuRoomChanged()
                    return
                }
                SfuRoster.Status.ADMITTED -> {
                    status = Status.Admitted
                }
            }

            members.clear()
            for (m in r.members) members[m.username] = m
            log("roster: admitted, ${members.size} member(s), rev ${r.rev}${if (newBoot) ", new bootId" else ""}")

            if (newBoot && holdsSession) {
                val until = nowMs() + SfuPolicy.RESTART_HOLD_MS
                holdUntilMs = until
                restartHoldJob?.cancel()
                restartHoldJob = scope.launch {
                    delay(SfuPolicy.RESTART_HOLD_MS)
                    if (holdUntilMs != null && nowMs() >= holdUntilMs!!) {
                        holdUntilMs = null
                        scheduleSync()
                    }
                }
            }

            val sid = sessionId
            if (sid != null) {
                val mine = r.me?.sessionId
                when {
                    mine == sid -> {
                        if (r.me?.state == SfuMemberRecord.State.RECONNECTING) {
                            if (pcAlive && !staleAfterBackground) {
                                startResume("reconnected socket")
                            } else {
                                renewSession("reconnected with dead PC")
                            }
                        }
                    }
                    mine == null -> {
                        if (newBoot) {
                            if (pcAlive && !staleAfterBackground) {
                                startResume("new bootId")
                            } else {
                                renewSession("new bootId, dead PC")
                            }
                        } else {
                            dropSession(leave = false, why = "dropped by server")
                        }
                    }
                    else -> {
                        if (pcAlive && !staleAfterBackground) {
                            startResume("another session on record")
                        } else {
                            renewSession("another session on record")
                        }
                    }
                }
            }

            owner.sfuRoomChanged()
            scheduleSync()
            armIdle()
        } finally {
            flushParked()
        }
    }

    fun applyMember(e: SfuMemberEvent) {
        if (e.tournamentId != tournamentId || !isAdmitted) return
        val before = members[e.member.username]
        if (e.isLeft) {
            members.remove(e.member.username)
        } else {
            members[e.member.username] = e.member
        }
        rev = maxOf(rev, e.rev)
        if (before?.track != e.member.track || e.isLeft) {
            pullRetryCount.remove(e.member.username)
        }
        if (before?.state != e.member.state) {
            stall.forget(e.member.username)
        }
        refused.clear()
        duplicateCloses.clear()
        owner.sfuRoomChanged()
        scheduleSync()
        armIdle()
    }

    fun awaitRoster(tournamentId: String?) {
        if (tournamentId == null || tournamentId != this.tournamentId) {
            end(leave = false, why = "another tournament")
            forgetRoom()
            return
        }
        awaitingRoster = true
        awaitRosterJob?.cancel()
        awaitRosterJob = scope.launch {
            delay(SfuPolicy.AWAIT_ROSTER_LIMIT_MS)
            if (awaitingRoster) {
                awaitingRoster = false
                end(leave = false, why = "no roster")
                forgetRoom()
            }
        }
    }

    fun meshOrGone(why: String) {
        if (!holdsSession && status is Status.None) return
        end(leave = false, why = why)
        forgetRoom()
    }

    fun forgetRoom() {
        awaitingRoster = false
        awaitRosterJob?.cancel(); awaitRosterJob = null
        needsRoster = false
        flushParked()
        members.clear()
        status = Status.None
        tournamentId = null
        holdUntilMs = null
        restartHoldJob?.cancel(); restartHoldJob = null
        refused.clear()
        owner.sfuRoomChanged()
    }

    fun handleReply(obj: JSONObject) {
        val id = SfuPolicy.nonEmpty(obj, "requestId") ?: return
        val w = waiters.remove(id) ?: return
        if (obj.optBoolean("ok", false)) {
            w.deferred.complete(CallResult.Ok(obj))
        } else {
            val e = SfuError.from(obj.optJSONObject("error"))
            log("${w.event} refused: ${e.code}")
            w.deferred.complete(CallResult.Err(e))
        }
    }

    // ---- VoiceManager lifecycle hooks ----

    fun voiceStarted() {
        disarmIdle()
        for ((u, p) in pulls) {
            p.track?.let { owner.sfuTrackPulled(u, it) }
        }
        scheduleSync()
    }

    fun publishWanted() {
        scheduleSync()
    }

    fun leave(why: String) {
        if (!holdsSession) {
            releaseHeldAudio()
            return
        }
        end(leave = true, why = why)
    }

    fun localTrackReplaced(track: AudioTrack?) {
        val tx = localTransceiver ?: return
        if (!tx.isStopped) {
            runCatching { tx.sender.setTrack(track, false) }
        }
    }

    fun socketChanged(connected: Boolean) {
        if (connected == socketUp) return
        socketUp = connected
        if (connected) {
            flushParked()
            return
        }
        if (holdsSession || status !is Status.None) needsRoster = true
        failSentWaiters(SfuError.SOCKET_LOST)
    }

    fun networkPath(satisfied: Boolean, signature: String) {
        val wasUp = networkSatisfied
        val old = pathSignature
        networkSatisfied = satisfied
        pathSignature = signature
        if (!satisfied || !holdsSession) return
        if (!wasUp) {
            recoveryPending = false
            recover(force = false, why = "network up")
        } else if (old != null && old != signature) {
            recover(force = true, why = "path change")
        }
    }

    fun onBackgroundChanged(backgrounded: Boolean) {
        val now = nowMs()
        if (backgrounded) {
            backgroundedAtMs = now
            inBackground = true
            return
        }
        backgroundedAtMs?.let { lastBackgroundMs = now - it }
        foregroundedAtMs = now
        inBackground = false
        if (!holdsSession) return
        val st = pc?.connectionState() ?: return
        if (recoveryPending || st == PeerConnection.PeerConnectionState.FAILED || st == PeerConnection.PeerConnectionState.DISCONNECTED) {
            recoveryPending = false
            if (lostAtMs == null) lostAtMs = backgroundedAtMs ?: now
            recover(force = false, why = "foreground")
        }
    }

    fun noteInbound(username: String, packets: Long) {
        if (!pulls.containsKey(username)) return
        stall.sample(username, packets, nowMs())
    }

    fun checkStall() {
        if (!holdsSession || recovering) return
        val live = pulls.keys.filter { members[it]?.state == SfuMemberRecord.State.LIVE }.toSet()
        if (live.isEmpty()) return
        if (stall.check(connected = isConnected || lostTransport, pulls = live, nowMs = nowMs())) {
            log("downlink stall detected; triggering recovery")
            recover(force = true, why = "downlink stall")
        }
    }

    private var statsInFlight = false

    /**
     * Reads WebRTC stats from the single SFU PeerConnection to drive:
     * 1) Per-peer speaking rings (by `mid` -> `midOwners`)
     * 2) Self speaking ring (`media-source` / `outbound-rtp`)
     * 3) Step 10 downlink stall detection (`inbound-rtp.packetsReceived`)
     */
    fun pollStats(
        onPeerAudioLevel: (username: String, level: Double) -> Unit,
        onSelfAudioLevel: (level: Double) -> Unit,
    ) {
        val currentPc = pc ?: return
        if (!holdsSession || statsInFlight) return
        statsInFlight = true
        currentPc.getStats { report ->
            scope.launch {
                statsInFlight = false
                if (pc !== currentPc || !holdsSession) return@launch
                var selfLevel = 0.0
                for (stat in report.statsMap.values) {
                    val kind = stat.members["kind"] as? String ?: stat.members["mediaType"] as? String
                    if (kind != "audio") continue
                    when (stat.type) {
                        "inbound-rtp" -> {
                            val mid = stat.members["mid"] as? String
                            val user = mid?.let { midOwners[it] } ?: continue
                            val packets = (stat.members["packetsReceived"] as? Number)?.toLong()
                            if (packets != null) noteInbound(user, packets)
                            val level = (stat.members["audioLevel"] as? Number)?.toDouble()
                            if (level != null) onPeerAudioLevel(user, level)
                        }
                        "media-source", "outbound-rtp" -> {
                            val level = (stat.members["audioLevel"] as? Number)?.toDouble() ?: continue
                            if (level > selfLevel) selfLevel = level
                        }
                    }
                }
                if (localMid != null) onSelfAudioLevel(selfLevel)
                checkStall()
            }
        }
    }

    // ---- Sync & Plan ----

    private fun armIdle() {
        if (!holdsSession || idleJob != null || owner.sfuVoiceRunning || owner.sfuVoiceStarting) return
        idleJob = scope.launch {
            delay(VoiceCompany.GRACE_MS)
            idleJob = null
            if (!holdsSession || owner.sfuVoiceRunning) return@launch
            if (owner.sfuVoiceStarting) {
                armIdle()
                return@launch
            }
            leave("voice not running after room change")
        }
    }

    private fun disarmIdle() {
        idleJob?.cancel()
        idleJob = null
    }

    private fun scheduleSync() {
        if (syncQueued) return
        syncQueued = true
        enqueue("sync") { sync() }
    }

    private suspend fun sync() {
        syncQueued = false
        if (!owner.sfuVoiceRunning || !isAdmitted || awaitingRoster) {
            if (sessionId == null && !sessionAsked) releaseHeldAudio()
            return
        }
        if (sessionId == null) {
            if (!wantsSession || sessionAsked) {
                if (!sessionAsked) releaseHeldAudio()
                return
            }
            newSession("needed")
            return
        }
        val gen = generation
        if (owner.sfuWantsToPublish && localMid == null && !publishing && owner.sfuLocalTrack != null) {
            push(gen)
            if (gen != generation) return
        }
        val holding = holdUntilMs?.let { nowMs() < it } ?: false
        val plan = SfuPlan.reconcile(
            held = pulls.mapValues { it.value.key },
            members = members,
            busy = pullsInFlight + pullRetryWaiting,
            refused = refused,
            holding = holding,
        )
        if (plan.close.isNotEmpty()) {
            closePulls(plan.close, gen)
            if (gen != generation) return
        }
        for (batch in SfuPlan.batches(plan.pull)) {
            pullBatch(batch, gen)
            if (gen != generation) return
        }
    }

    // ---- Session management ----

    fun renewSession(why: String) {
        dropSession(leave = false, why = why, handoff = true)
        if (wantsSession) scheduleSync() else releaseHeldAudio()
    }

    private fun releaseHeldAudio() {
        if (!audioHeld) return
        audioHeld = false
        if (pc == null) owner.sfuPeerConnectionClosed()
    }

    private suspend fun newSession(why: String) {
        if (sessionAsked) return
        sessionAsked = true
        val gen = generation
        try {
            log("new session ($why)")
            val r = call(SocketEvents.Client.SFU_SESSION, JSONObject(), gen)
            if (gen != generation) return
            when (r) {
                is CallResult.Err -> {
                    releaseHeldAudio()
                    failed(r.error, "session")
                }
                is CallResult.Ok -> {
                    val sid = SfuPolicy.nonEmpty(r.payload, "sessionId")
                    val token = SfuPolicy.nonEmpty(r.payload, "sessionToken")
                    if (sid == null || token == null || !isAdmitted) {
                        releaseHeldAudio()
                        return
                    }
                    sessionId = sid
                    sessionToken = token
                    sessionGone = false
                    restartTries = 0
                    lostAtMs = null
                    openPeerConnection()
                    syncQueued = false
                    sync()
                }
            }
        } finally {
            sessionAsked = false
        }
    }

    private val observedTransceivers = linkedMapOf<String, RtpTransceiver>()

    private fun openPeerConnection() {
        closePeerConnection()
        audioHeld = false
        everConnected = false
        val f = owner.sfuEnsureFactory() ?: return
        val iceServers = iceServerUrls.map { PeerConnection.IceServer.builder(it).createIceServer() }
        val config = PeerConnection.RTCConfiguration(iceServers).apply {
            bundlePolicy = PeerConnection.BundlePolicy.MAXBUNDLE
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
        }
        owner.sfuPeerConnectionOpened()
        var createdPc: PeerConnection? = null
        val observer = object : PeerConnection.Observer {
            override fun onConnectionChange(newState: PeerConnection.PeerConnectionState) {
                scope.launch {
                    createdPc?.let { handleConnection(it, newState) }
                }
            }

            override fun onTrack(transceiver: RtpTransceiver?) {
                val tx = transceiver ?: return
                val mid = tx.mid ?: return
                val receiver = tx.receiver
                val track = receiver?.track() as? AudioTrack
                scope.launch {
                    if (pc !== createdPc) return@launch
                    observedTransceivers[mid] = tx
                    val user = midOwners[mid] ?: return@launch
                    val existing = pulls[user]
                    if (existing != null) {
                        pulls[user] = existing.copy(transceiver = tx, receiver = receiver, track = track)
                    }
                    if (track != null) owner.sfuTrackPulled(user, track)
                }
            }

            override fun onSignalingChange(state: PeerConnection.SignalingState?) {}
            override fun onIceConnectionChange(state: PeerConnection.IceConnectionState?) {}
            override fun onIceConnectionReceivingChange(receiving: Boolean) {}
            override fun onIceGatheringChange(state: PeerConnection.IceGatheringState?) {}
            override fun onIceCandidate(candidate: IceCandidate?) {}
            override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>?) {}
            override fun onAddStream(stream: MediaStream?) {}
            override fun onRemoveStream(stream: MediaStream?) {}
            override fun onDataChannel(dc: DataChannel?) {}
            override fun onRenegotiationNeeded() {}
            override fun onAddTrack(receiver: RtpReceiver?, streams: Array<out MediaStream>?) {}
        }
        createdPc = f.createPeerConnection(config, observer)
        pc = createdPc
    }

    private fun closePeerConnection(handoff: Boolean = false) {
        observedTransceivers.clear()
        val current = pc ?: return
        pc = null
        runCatching { current.close() }
        runCatching { current.dispose() }
        if (handoff) audioHeld = true else owner.sfuPeerConnectionClosed()
    }

    private fun end(leave: Boolean, why: String) {
        if (!holdsSession && pc == null && pulls.isEmpty()) {
            bumpGeneration()
            releaseHeldAudio()
            return
        }
        dropSession(leave = leave, why = why)
    }

    private fun dropSession(leave: Boolean, why: String, handoff: Boolean = false) {
        val sid = sessionId
        if (leave && sid != null) {
            nextRequestId++
            val payload = JSONObject()
                .put("requestId", "sfu-android-$nextRequestId")
                .put("sessionId", sid)
            send(SocketEvents.Client.SFU_LEAVE, payload)
        }
        if (holdsSession) log("session ends ($why)")
        bumpGeneration()
        disarmIdle()
        duplicateCloses.clear()
        for (u in pulls.keys.toList()) owner.sfuTrackDropped(u)
        pulls.clear()
        midOwners.clear()
        pullsInFlight.clear()
        pullRetryWaiting.clear()
        pullRetryCount.clear()
        stall.reset()
        // Clear session fields BEFORE closePeerConnection() so holdsSession is already false
        // when owner.sfuPeerConnectionClosed() decides whether to release the audio router.
        sessionId = null
        sessionToken = null
        localMid = null
        publishedTrackName = null
        localTransceiver = null
        closePeerConnection(handoff = handoff)
        if (!handoff) releaseHeldAudio()
        sessionGone = false
        publishing = false
        lostAtMs = null
        restartTries = 0
        recovering = false
        recoveryPending = false
        holdUntilMs = null
        restartHoldJob?.cancel(); restartHoldJob = null
        disconnectWaitJob?.cancel(); disconnectWaitJob = null
    }

    private fun bumpGeneration() {
        generation++
        jobs.clear()
        syncQueued = false
        val old = waiters.values.toList()
        waiters.clear()
        parked.clear()
        for (w in old) w.deferred.complete(CallResult.Err(SfuError.SUPERSEDED))
        val cws = connectedWaiters.toList()
        connectedWaiters.clear()
        for (cw in cws) cw.complete(false)
    }

    // ---- Push (step 4) ----

    private suspend fun push(gen: Int) {
        val currentPc = pc ?: return
        val sid = sessionId ?: return
        val track = owner.sfuLocalTrack ?: return
        if (localMid != null || publishing) return
        publishing = true
        try {
            val init = RtpTransceiver.RtpTransceiverInit(
                RtpTransceiver.RtpTransceiverDirection.SEND_ONLY,
                listOf("stream0"),
            )
            val tx = currentPc.addTransceiver(track, init) ?: return
            localTransceiver = tx
            val offer = currentPc.awaitCreateOffer(MediaConstraints())
            if (gen != generation || pc !== currentPc) return
            if (offer == null || !currentPc.awaitSetLocal(offer) || gen != generation || pc !== currentPc) {
                if (gen == generation && pc === currentPc) abandonPush(tx)
                return
            }
            val mid = tx.mid ?: ""
            val body = JSONObject()
                .put("sessionId", sid)
                .put("offer", wireSdp(offer))
                .put("mid", mid)
                .put("trackName", SfuPolicy.TRACK_NAME)
            val r = call(SocketEvents.Client.SFU_PUSH, body, gen)
            if (gen != generation) return
            when (r) {
                is CallResult.Err -> {
                    abandonPush(tx)
                    failed(r.error, "push")
                }
                is CallResult.Ok -> {
                    val tracks = r.payload.optJSONArray("tracks")
                    if (tracks != null) {
                        for (i in 0 until tracks.length()) {
                            val t = tracks.optJSONObject(i) ?: continue
                            val tMid = SfuPolicy.nonEmpty(t, "mid") ?: mid
                            if (tMid == mid && SfuPolicy.nonEmpty(t, "errorCode") != null) {
                                abandonPush(tx)
                                return
                            }
                        }
                    }
                    val answer = parseSdp(r.payload.optJSONObject("answer"), SessionDescription.Type.ANSWER)
                    if (answer == null || !currentPc.awaitSetRemote(answer) || gen != generation) {
                        if (gen == generation) renewSession("push answer not applied")
                        return
                    }
                    localMid = mid
                    publishedTrackName = SfuPolicy.TRACK_NAME
                    log("published mic on mid $mid")
                }
            }
        } finally {
            publishing = false
        }
    }

    private suspend fun abandonPush(tx: RtpTransceiver) {
        val currentPc = pc
        if (currentPc != null) {
            val state = runCatching { currentPc.signalingState() }.getOrNull()
            if (state == PeerConnection.SignalingState.HAVE_LOCAL_OFFER) {
                runCatching { currentPc.awaitSetLocal(SessionDescription(SessionDescription.Type.ROLLBACK, "")) }
            }
        }
        runCatching { if (!tx.isStopped) tx.stopInternal() }
        if (localTransceiver === tx) localTransceiver = null
    }

    // ---- Pull (step 5) ----

    private suspend fun pullBatch(batch: List<SfuPlan.PullTarget>, gen: Int) {
        val currentPc = pc ?: return
        val sid = sessionId ?: return
        if (batch.isEmpty()) return
        val names = batch.map { it.username }
        pullsInFlight.addAll(names)
        val stale = mutableListOf<String>()
        try {
            val tracksJson = JSONArray()
            for (t in batch) {
                tracksJson.put(JSONObject().put("sessionId", t.key.sessionId).put("trackName", t.key.trackName))
            }
            val r = call(
                SocketEvents.Client.SFU_PULL,
                JSONObject().put("sessionId", sid).put("tracks", tracksJson),
                gen,
            )
            if (gen != generation) return
            if (r is CallResult.Err) {
                failed(r.error, "pull")
                return
            }
            val d = (r as CallResult.Ok).payload
            val resultsArr = d.optJSONArray("tracks")
            val results = buildList {
                if (resultsArr != null) {
                    for (i in 0 until resultsArr.length()) {
                        SfuPulledTrack.from(resultsArr.optJSONObject(i))?.let { add(it) }
                    }
                }
            }
            val opened = mutableListOf<Triple<String, SfuTrackKey, String>>()
            batch.forEachIndexed { idx, asked ->
                val res = results.firstOrNull { it.key == asked.key } ?: results.getOrNull(idx) ?: return@forEachIndexed
                when (res.outcome) {
                    SfuPulledTrack.Outcome.PULLED -> {
                        val mid = res.mid ?: return@forEachIndexed
                        opened.add(Triple(asked.username, asked.key, mid))
                        midOwners[mid] = asked.username
                    }
                    SfuPulledTrack.Outcome.RETRY_LATER -> {
                        schedulePullRetry(asked.username, res.errorCode ?: "")
                    }
                    SfuPulledTrack.Outcome.REFUSED -> {
                        val dupMid = if (res.errorCode == "duplicate") {
                            SfuPulledTrack.duplicateMid(res.errorDescription)
                        } else {
                            null
                        }
                        if (dupMid != null &&
                            pulls.values.none { it.mid == dupMid } &&
                            duplicateCloses.add(asked.username)
                        ) {
                            stale.add(dupMid)
                            if (midOwners[dupMid] == asked.username) midOwners.remove(dupMid)
                        } else {
                            refused[asked.username] = asked.key
                        }
                    }
                }
            }

            val offer = parseSdp(d.optJSONObject("offer"), SessionDescription.Type.OFFER)
            if (offer != null) {
                val remoteOk = currentPc.awaitSetRemote(offer)
                val answer = if (remoteOk && gen == generation) currentPc.awaitCreateAnswer(MediaConstraints()) else null
                val localOk = if (answer != null && gen == generation) currentPc.awaitSetLocal(answer) else false
                if (!remoteOk || answer == null || !localOk || gen != generation) {
                    if (gen == generation) renewSession("SFU offer could not be answered")
                    return
                }
                val rr = call(
                    SocketEvents.Client.SFU_RENEGOTIATE,
                    JSONObject().put("sessionId", sid).put("answer", wireSdp(answer)),
                    gen,
                )
                if (gen != generation) return
                if (rr is CallResult.Err) {
                    failed(rr.error, "renegotiate")
                    if (SfuErrorAction.of(rr.error) == SfuErrorAction.GIVE_UP) {
                        renewSession("renegotiate refused")
                    }
                    return
                }
            }

            // Never call currentPc.transceivers: in stream-webrtc-android, getTransceivers()
            // disposes previously returned RtpTransceiver/RtpReceiver/MediaStreamTrack wrappers!
            // Instead rely strictly on the RtpTransceiver captured from Observer.onTrack(tx).
            for ((user, key, mid) in opened) {
                val tx = observedTransceivers[mid]?.takeUnless { runCatching { it.isStopped }.getOrDefault(false) }
                val existingPull = pulls[user]
                val receiver = tx?.receiver ?: existingPull?.receiver
                val track = (receiver?.track() as? AudioTrack) ?: existingPull?.track
                pulls[user] = Pull(key = key, mid = mid, transceiver = tx ?: existingPull?.transceiver, receiver = receiver, track = track)
                pullRetryCount.remove(user)
                stall.forget(user)
                if (track != null) owner.sfuTrackPulled(user, track)
            }
        } finally {
            if (gen == generation) pullsInFlight.removeAll(names.toSet())
            if (stale.isNotEmpty() && gen == generation) {
                enqueue("close stale mids") {
                    if (gen != generation) return@enqueue
                    val s = sessionId ?: return@enqueue
                    val f = call(
                        SocketEvents.Client.SFU_CLOSE,
                        JSONObject().put("sessionId", s).put("mids", JSONArray(stale)).put("force", true),
                        gen,
                        redo = true,
                    )
                    if (gen != generation) return@enqueue
                    if (f is CallResult.Err) failed(f.error, "close (stale)")
                    scheduleSync()
                }
            }
        }
    }

    private fun schedulePullRetry(username: String, code: String) {
        val n = (pullRetryCount[username] ?: 0) + 1
        pullRetryCount[username] = n
        if (n > SfuPolicy.PULL_RETRIES) {
            members[username]?.track?.let { refused[username] = it }
            return
        }
        pullRetryWaiting.add(username)
        val gen = generation
        scope.launch {
            delay(SfuPolicy.PULL_RETRY_DELAY_MS)
            if (gen != generation) return@launch
            pullRetryWaiting.remove(username)
            scheduleSync()
        }
    }

    // ---- Close (step 6, BUNDLE-tag safe) ----

    private suspend fun closePulls(usernames: List<String>, gen: Int) {
        val currentPc = pc ?: return
        val sid = sessionId ?: return
        val all = usernames.mapNotNull { u -> pulls[u]?.let { u to it } }
        if (all.isEmpty()) return

        val tag = SfuPlan.bundleTag(currentPc.localDescription?.description)
            ?: localMid
            ?: pulls.values.firstOrNull { it.mid.isNotEmpty() }?.mid
        val onTag = all.filter { it.second.mid == tag }
        val held = all.filter { it.second.mid != tag }

        for ((u, p) in all) {
            val tx = p.transceiver ?: observedTransceivers.remove(p.mid)
            if (p.mid != tag) {
                if (tx != null && runCatching { !tx.isStopped }.getOrDefault(false)) {
                    runCatching { tx.stopInternal() }
                }
            }
            observedTransceivers.remove(p.mid)
            pulls.remove(u)
            midOwners.remove(p.mid)
            stall.forget(u)
            owner.sfuTrackDropped(u)
        }

        if (held.isNotEmpty()) {
            closeMids(held.map { it.second.mid }, currentPc, sid, gen)
            if (gen != generation) return
        }
        if (onTag.isNotEmpty()) {
            val f = call(
                SocketEvents.Client.SFU_CLOSE,
                JSONObject()
                    .put("sessionId", sid)
                    .put("mids", JSONArray(onTag.map { it.second.mid }))
                    .put("force", true),
                gen,
                redo = true,
            )
            if (gen == generation && f is CallResult.Err) {
                failed(f.error, "close (force, BUNDLE tag)")
            }
        }
    }

    private suspend fun closeMids(mids: List<String>, currentPc: PeerConnection, sid: String, gen: Int) {
        val offer = currentPc.awaitCreateOffer(MediaConstraints())
        if (gen != generation || pc !== currentPc) return
        if (offer != null && currentPc.awaitSetLocal(offer) && gen == generation && pc === currentPc) {
            val r = call(
                SocketEvents.Client.SFU_CLOSE,
                JSONObject()
                    .put("sessionId", sid)
                    .put("mids", JSONArray(mids))
                    .put("offer", wireSdp(offer)),
                gen,
            )
            if (gen != generation || pc !== currentPc) return
            when (r) {
                is CallResult.Ok -> {
                    val ansObj = r.payload.optJSONObject("answer")
                    if (ansObj == null) return
                    val ans = parseSdp(ansObj, SessionDescription.Type.ANSWER)
                    if (ans != null && currentPc.awaitSetRemote(ans)) return
                }
                is CallResult.Err -> {
                    val action = SfuErrorAction.of(r.error)
                    if (action == SfuErrorAction.NEW_SESSION || action == SfuErrorAction.DROP) {
                        failed(r.error, "close")
                        return
                    }
                }
            }
            if (gen != generation || pc !== currentPc) return
            val sigState = runCatching { currentPc.signalingState() }.getOrNull()
            if (sigState == PeerConnection.SignalingState.HAVE_LOCAL_OFFER) {
                runCatching { currentPc.awaitSetLocal(SessionDescription(SessionDescription.Type.ROLLBACK, "")) }
            }
        }
        if (gen != generation) return
        val f = call(
            SocketEvents.Client.SFU_CLOSE,
            JSONObject().put("sessionId", sid).put("mids", JSONArray(mids)).put("force", true),
            gen,
            redo = true,
        )
        if (gen == generation && f is CallResult.Err) failed(f.error, "close (force)")
    }

    // ---- Resume (steps 11, 12) ----

    private fun startResume(why: String) {
        failSentWaiters(SfuError.SOCKET_REPLACED)
        val token = ++resumeToken
        resuming = true
        scope.launch {
            resume(why, ahead = true)
            if (resumeToken != token) return@launch
            resuming = false
            flushParked()
        }
    }

    private suspend fun resume(why: String, ahead: Boolean = false) {
        val sid = sessionId ?: return
        val token = sessionToken ?: return
        val gen = generation
        log("resume ($why)")
        val pullArr = JSONArray()
        for (p in pulls.values) {
            pullArr.put(
                JSONObject()
                    .put("mid", p.mid)
                    .put("sessionId", p.key.sessionId)
                    .put("trackName", p.key.trackName),
            )
        }
        val body = JSONObject()
            .put("sessionId", sid)
            .put("sessionToken", token)
            .put("trackName", publishedTrackName ?: JSONObject.NULL)
            .put("mid", if (publishedTrackName == null) JSONObject.NULL else (localMid ?: JSONObject.NULL))
            .put("pulls", pullArr)
        val r = call(SocketEvents.Client.SFU_RESUME, body, gen, ahead = ahead)
        if (gen != generation) return
        when (r) {
            is CallResult.Ok -> {
                scheduleSync()
                if (pc != null && everConnected && !isConnected) {
                    recover(force = false, why = "after resume")
                }
            }
            is CallResult.Err -> when (r.error.code) {
                "session_gone", "bad_token", "invalid" -> renewSession("resume refused (${r.error.code})")
                else -> failed(r.error, "resume")
            }
        }
    }

    // ---- Recovery (steps 9, 10) ----

    fun recover(force: Boolean, why: String) {
        if (!holdsSession || pc == null) return
        if (!networkSatisfied || inBackground) {
            recoveryPending = true
            return
        }
        if (recovering) return
        if (!force && isConnected) return
        recovering = true
        enqueue("recover") { runRecovery(force, why) }
    }

    private suspend fun runRecovery(force: Boolean, why: String) {
        val gen = generation
        var attempts = 0
        try {
            while (gen == generation) {
                if ((!force || attempts > 0) && isConnected) return
                attempts++
                val now = nowMs()
                var since = lostAtMs ?: now
                val b = backgroundedAtMs
                val f = foregroundedAtMs
                if (b != null && f != null && (now - f) < 10_000L && b < since) since = b
                val away = (now - since).coerceAtLeast(0L)
                val choice = SfuRecovery.decide(
                    awayMs = away,
                    sessionGone = sessionGone,
                    published = publishedTrackName != null,
                    restartTries = restartTries,
                    everConnected = everConnected,
                )
                when (choice) {
                    SfuRecovery.ICE_RESTART -> {
                        restartTries++
                        if (iceRestart(gen)) {
                            restartTries = 0
                            return
                        }
                    }
                    SfuRecovery.NEW_SESSION -> {
                        renewSession("recovery ($why)")
                        return
                    }
                }
            }
        } finally {
            recovering = false
        }
    }

    private suspend fun iceRestart(gen: Int): Boolean {
        val currentPc = pc ?: return false
        val sid = sessionId ?: return false
        currentPc.restartIce()
        val constraints = MediaConstraints().apply {
            mandatory.add(MediaConstraints.KeyValuePair("IceRestart", "true"))
        }
        val offer = currentPc.awaitCreateOffer(constraints)
        if (gen != generation || pc !== currentPc) return false
        if (offer == null || !currentPc.awaitSetLocal(offer) || gen != generation || pc !== currentPc) return false
        val r = call(
            SocketEvents.Client.SFU_ICE_RESTART,
            JSONObject().put("sessionId", sid).put("offer", wireSdp(offer)),
            gen,
            redo = true,
        )
        if (gen != generation || pc !== currentPc) return false
        return when (r) {
            is CallResult.Err -> {
                val sigState = runCatching { currentPc.signalingState() }.getOrNull()
                if (sigState == PeerConnection.SignalingState.HAVE_LOCAL_OFFER) {
                    runCatching { currentPc.awaitSetLocal(SessionDescription(SessionDescription.Type.ROLLBACK, "")) }
                }
                if (r.error.code == "session_gone") sessionGone = true
                if (r.error.code == "no_local_track") {
                    renewSession("no local track to re-declare")
                    return true
                }
                failed(r.error, "iceRestart")
                false
            }
            is CallResult.Ok -> {
                val answer = parseSdp(r.payload.optJSONObject("answer"), SessionDescription.Type.ANSWER)
                if (answer == null || !currentPc.awaitSetRemote(answer) || gen != generation) return false
                waitConnected(SfuPolicy.ICE_RESTART_CONNECT_WAIT_MS)
            }
        }
    }

    private suspend fun waitConnected(timeoutMs: Long): Boolean {
        if (isConnected) return true
        val def = CompletableDeferred<Boolean>()
        connectedWaiters.add(def)
        val timer = scope.launch {
            delay(timeoutMs)
            if (connectedWaiters.remove(def)) def.complete(isConnected)
        }
        return try {
            def.await()
        } finally {
            timer.cancel()
        }
    }

    private fun handleConnection(changed: PeerConnection, state: PeerConnection.PeerConnectionState) {
        if (changed !== pc) return
        log("connection: $state")
        when (state) {
            PeerConnection.PeerConnectionState.CONNECTED -> {
                lostAtMs = null
                restartTries = 0
                everConnected = true
                disconnectWaitJob?.cancel(); disconnectWaitJob = null
                val ws = connectedWaiters.toList()
                connectedWaiters.clear()
                for (w in ws) w.complete(true)
                scheduleSync()
            }
            PeerConnection.PeerConnectionState.DISCONNECTED -> armDisconnectWait(changed, "disconnected")
            PeerConnection.PeerConnectionState.NEW,
            PeerConnection.PeerConnectionState.CONNECTING,
            -> if (everConnected) armDisconnectWait(changed, state.name.lowercase())
            PeerConnection.PeerConnectionState.FAILED -> {
                if (lostAtMs == null) lostAtMs = nowMs()
                recover(force = false, why = "failed")
            }
            else -> Unit
        }
    }

    private fun armDisconnectWait(changed: PeerConnection, what: String) {
        if (lostAtMs == null) lostAtMs = nowMs()
        disconnectWaitJob?.cancel()
        disconnectWaitJob = scope.launch {
            delay(SfuPolicy.DISCONNECT_WAIT_MS)
            if (pc !== changed) return@launch
            val st = pc?.connectionState() ?: return@launch
            val stillLost = st == PeerConnection.PeerConnectionState.DISCONNECTED ||
                st == PeerConnection.PeerConnectionState.FAILED ||
                (everConnected && (st == PeerConnection.PeerConnectionState.NEW || st == PeerConnection.PeerConnectionState.CONNECTING))
            if (stillLost) recover(force = false, why = "still $what")
        }
    }

    // ---- Errors & request queue ----

    private fun failed(e: SfuError, op: String) {
        when (SfuErrorAction.of(e)) {
            SfuErrorAction.NEW_SESSION -> {
                if (e.code == "session_gone") sessionGone = true
                renewSession("$op: ${e.code}")
            }
            SfuErrorAction.RESUME -> {
                if (pcAlive) enqueue("resume") { resume("not_your_session") }
                else renewSession("not_your_session, dead PC")
            }
            SfuErrorAction.STOP_UNTIL_ROSTER -> {
                end(leave = false, why = "not in room")
                status = Status.None
                owner.sfuRoomChanged()
            }
            else -> Unit
        }
    }

    private fun enqueue(name: String, run: suspend () -> Unit) {
        jobs.addLast(QueuedJob(generation, name, run))
        drain()
    }

    private fun drain() {
        if (draining) return
        draining = true
        scope.launch {
            try {
                while (jobs.isNotEmpty()) {
                    val job = jobs.removeFirst()
                    if (job.gen != generation) continue
                    job.run()
                }
            } finally {
                draining = false
            }
        }
    }

    private suspend fun call(
        event: String,
        payload: JSONObject,
        gen: Int,
        redo: Boolean = false,
        ahead: Boolean = false,
    ): CallResult {
        var attempt = 0
        var redone = 0
        while (true) {
            val r = ask(event, payload, gen, ahead)
            if (gen != generation) return CallResult.Err(SfuError.SUPERSEDED)
            if (r is CallResult.Err && SfuErrorAction.of(r.error) == SfuErrorAction.REDO && redo && redone < 3) {
                redone++
                continue
            }
            val failedPc = pc?.connectionState() == PeerConnection.PeerConnectionState.FAILED
            if (r is CallResult.Err &&
                SfuErrorAction.of(r.error) == SfuErrorAction.RETRY &&
                attempt < SfuPolicy.BACKOFF_MS.size &&
                (!failedPc || event == SocketEvents.Client.SFU_SESSION)
            ) {
                val waitMs = SfuPolicy.backoffDelayMs(attempt, r.error.retryAfterMs)
                attempt++
                delay(waitMs)
                if (gen != generation) return CallResult.Err(SfuError.SUPERSEDED)
                if (pc?.connectionState() == PeerConnection.PeerConnectionState.FAILED &&
                    event != SocketEvents.Client.SFU_SESSION
                ) {
                    return r
                }
                continue
            }
            return r
        }
    }

    private suspend fun ask(
        event: String,
        payload: JSONObject,
        gen: Int,
        ahead: Boolean,
    ): CallResult {
        val id = "sfu-android-${++nextRequestId}"
        val body = JSONObject(payload.toString()).put("requestId", id)
        val def = CompletableDeferred<CallResult>()
        val waiter = Waiter(gen = gen, event = event, deferred = def)
        waiters[id] = waiter

        val sendNow: () -> Unit = {
            if (waiters.containsKey(id)) {
                val sentAt = nowMs()
                waiter.sent = true
                waiter.sentAtMs = sentAt
                send(event, body)
                scope.launch {
                    delay(SfuPolicy.REPLY_TIMEOUT_MS)
                    val cur = waiters[id]
                    if (cur != null && cur.sentAtMs == sentAt) {
                        waiters.remove(id)
                        val crossedBg = inBackground || (foregroundedAtMs?.let { it > sentAt } == true)
                        if (crossedBg) {
                            cur.deferred.complete(CallResult.Err(SfuError.SOCKET_LOST))
                            scheduleSync()
                        } else {
                            cur.deferred.complete(CallResult.Err(SfuError.CLIENT_TIMEOUT))
                        }
                    }
                }
            }
        }

        if (paused && !ahead) {
            parked.add(ParkedRequest(id, sendNow))
        } else {
            sendNow()
        }
        return def.await()
    }

    private fun failSentWaiters(error: SfuError) {
        val sentIds = waiters.filter { it.value.sent }.keys.sorted()
        for (id in sentIds) {
            waiters.remove(id)?.deferred?.complete(CallResult.Err(error))
        }
    }

    private fun flushParked() {
        if (paused || parked.isEmpty()) return
        val ready = parked.toList()
        parked.clear()
        for (p in ready) {
            if (waiters.containsKey(p.id)) p.sendNow()
        }
    }

    // ---- WebRTC suspend helpers ----

    private suspend fun PeerConnection.awaitCreateOffer(constraints: MediaConstraints): SessionDescription? {
        val def = CompletableDeferred<SessionDescription?>()
        createOffer(
            object : SdpObserver {
                override fun onCreateSuccess(desc: SessionDescription?) { def.complete(desc) }
                override fun onSetSuccess() {}
                override fun onCreateFailure(err: String?) { def.complete(null) }
                override fun onSetFailure(err: String?) {}
            },
            constraints,
        )
        return def.await()
    }

    private suspend fun PeerConnection.awaitCreateAnswer(constraints: MediaConstraints): SessionDescription? {
        val def = CompletableDeferred<SessionDescription?>()
        createAnswer(
            object : SdpObserver {
                override fun onCreateSuccess(desc: SessionDescription?) { def.complete(desc) }
                override fun onSetSuccess() {}
                override fun onCreateFailure(err: String?) { def.complete(null) }
                override fun onSetFailure(err: String?) {}
            },
            constraints,
        )
        return def.await()
    }

    private suspend fun PeerConnection.awaitSetLocal(desc: SessionDescription): Boolean {
        val def = CompletableDeferred<Boolean>()
        setLocalDescription(
            object : SdpObserver {
                override fun onCreateSuccess(d: SessionDescription?) {}
                override fun onSetSuccess() { def.complete(true) }
                override fun onCreateFailure(err: String?) {}
                override fun onSetFailure(err: String?) { def.complete(false) }
            },
            desc,
        )
        return def.await()
    }

    private suspend fun PeerConnection.awaitSetRemote(desc: SessionDescription): Boolean {
        val def = CompletableDeferred<Boolean>()
        setRemoteDescription(
            object : SdpObserver {
                override fun onCreateSuccess(d: SessionDescription?) {}
                override fun onSetSuccess() { def.complete(true) }
                override fun onCreateFailure(err: String?) {}
                override fun onSetFailure(err: String?) { def.complete(false) }
            },
            desc,
        )
        return def.await()
    }

    private fun wireSdp(desc: SessionDescription): JSONObject =
        JSONObject().put("type", desc.type.canonicalForm()).put("sdp", desc.description)

    private fun parseSdp(obj: JSONObject?, expected: SessionDescription.Type): SessionDescription? {
        if (obj == null) return null
        val sdp = SfuPolicy.nonEmpty(obj, "sdp") ?: return null
        val type = SessionDescription.Type.fromCanonicalForm(obj.optString("type")) ?: return null
        if (type != expected) return null
        return SessionDescription(type, sdp)
    }

    companion object {
        private const val TAG = "VoiceSFU"
    }
}
