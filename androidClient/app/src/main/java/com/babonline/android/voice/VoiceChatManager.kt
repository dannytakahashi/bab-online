package com.babonline.android.voice

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.SystemClock
import androidx.core.content.ContextCompat
import com.babonline.android.store.BabAppStore
import com.babonline.android.store.VoicePeerUi
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject
import org.webrtc.AudioSource
import org.webrtc.AudioTrack
import org.webrtc.DataChannel
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.MediaStream
import org.webrtc.PeerConnection
import org.webrtc.PeerConnectionFactory
import org.webrtc.RtpReceiver
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription
import org.webrtc.audio.JavaAudioDeviceModule

/**
 * Full P2P WebRTC Voice Manager for BAB Online (table, casual/family lobby, spectators, tournament P2P lobby).
 * Implements:
 * - Muted-at-start (`localAudioTrack.enabled = false` added to every PC, zero SDP renegotiation on unmute)
 * - Mic permission requested only on first manual unmute (mute wins if tapped during prompt)
 * - Session mute persistence (`sessionUnmuted` kept for process lifetime, cleared on sign-out)
 * - Glare tie-breaker (`mySocketId < peerSocketId` keeps own offer)
 * - 20s connect timeout + 1-restart tie-breaker + 15s wait -> unavailable
 * - Per-peer 0..200% volume (`setVolume`) and independent per-peer mute (`setEnabled`) persisted by username
 * - Adaptive 100ms / 200ms speaking-level polling (`threshold = 0.005`, `hold = 400ms`)
 * - 30s "No voice alone" grace timer & audio router ownership by open calls
 */
class VoiceChatManager(
    private val context: Context,
    private val scope: CoroutineScope,
    private val store: BabAppStore,
    private val getMySocketId: () -> String?,
    private val getMyUsername: () -> String?,
    private val emitOffer: (targetSocketId: String, type: String, sdp: String, username: String?) -> Unit,
    private val emitAnswer: (targetSocketId: String, type: String, sdp: String) -> Unit,
    private val emitIceCandidate: (targetSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int?) -> Unit,
    private val emitGetIceServers: (requestId: String) -> Unit,
    private val emitSfu: (event: String, payload: JSONObject) -> Unit = { _, _ -> },
    private val onVoiceDuckChanged: (Boolean) -> Unit = {},
    private val requestMicPermission: () -> Unit,
) : SfuVoiceOwner {
    private data class PeerEntry(
        var socketId: String,
        var username: String,
        var viaSocketId: String?,
        var pc: PeerConnection?,
        var remoteAudioTrack: AudioTrack? = null,
        var isSpectator: Boolean = false,
        var makingOffer: Boolean = false,
        var answered: Boolean = false,
        var isUnavailable: Boolean = false,
        var restarts: Int = 0,
        var connectTimer: Job? = null,
        var waitRestartTimer: Job? = null,
        var lastSpeakingAtMs: Long = 0L,
    )

    private data class BufferedOffer(
        val fromSocketId: String,
        val type: String,
        val sdp: String,
        val username: String?,
    )

    private val audioRouter = AndroidAudioRouter(context)
    private val iceStore = IceServerStore(
        scope = scope,
        emitRequest = emitGetIceServers,
        onServersRefreshed = { fresh -> applyRefreshedIceServers(fresh) },
    )

    private var factory: PeerConnectionFactory? = null
    private var audioSource: AudioSource? = null
    private var localAudioTrack: AudioTrack? = null

    private var wanted: Boolean = false
    private var isActive: Boolean = false
    private var isInitializing: Boolean = false
    private var startGeneration: Int = 0
    private var isSelfMuted: Boolean = true
    private var sessionUnmuted: Boolean = false
    private var micGranted: Boolean = false
    private var micPermissionDenied: Boolean = false
    private var micRequestInFlight: Boolean = false
    private var unmuteAfterPrompt: Boolean = false
    private var isBackgrounded: Boolean = false

    var casualVoiceGameId: String? = null
    private val tournamentPeers = mutableMapOf<String, String>() // socketId -> username

    private val peers = linkedMapOf<String, PeerEntry>()
    private val pendingPeers = linkedMapOf<String, String>() // socketId -> username
    private val pendingOffers = linkedMapOf<String, BufferedOffer>()
    private val pendingCandidates = mutableMapOf<String, MutableList<IceCandidate>>()

    // Persisted by username across reconnects until sign-out
    private val savedVolumes = mutableMapOf<String, Float>()
    private val savedMutes = mutableMapOf<String, Boolean>()

    private var graceJob: Job? = null
    private var releaseAudioJob: Job? = null
    private var speakingPollJob: Job? = null
    private var selfLastSpeakingAtMs: Long = 0L
    private val statsInFlight = mutableSetOf<String>()

    // Cloudflare SFU voice transport (tournament lobby room when VOICE_SFU=tournament)
    private val sfuTracks = linkedMapOf<String, AudioTrack>()
    private val sfuLastSpeakingAtMs = mutableMapOf<String, Long>()
    private var lastDucked = false

    val sfu: SfuVoice = SfuVoice(
        scope = scope,
        owner = this,
        send = emitSfu,
    )

    private val networkCallback: ConnectivityManager.NetworkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = reportNetworkPath()
        override fun onLost(network: Network) = reportNetworkPath()
        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = reportNetworkPath()
    }

    init {
        runCatching {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            cm?.registerDefaultNetworkCallback(networkCallback)
        }
    }

    private fun reportNetworkPath() {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        val net = cm.activeNetwork
        val caps = net?.let { cm.getNetworkCapabilities(it) }
        val satisfied = caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        val sig = if (caps == null) {
            "none"
        } else {
            buildList {
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) add("wifi")
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) add("cell")
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) add("eth")
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) add("vpn")
            }.joinToString("+").ifEmpty { "other" }
        }
        scope.launch { sfu.networkPath(satisfied, sig) }
    }

    // ---- SfuVoiceOwner ----

    override val sfuVoiceRunning: Boolean get() = isActive
    override val sfuVoiceStarting: Boolean get() = isInitializing
    override val sfuWantsToPublish: Boolean get() = !isSelfMuted && micGranted && !micPermissionDenied
    override val sfuLocalTrack: AudioTrack? get() = localAudioTrack
    override fun sfuEnsureFactory(): PeerConnectionFactory? = ensureFactory()

    override fun sfuPeerConnectionOpened() {
        releaseAudioJob?.cancel()
        audioRouter.claim()
    }

    override fun sfuPeerConnectionClosed() {
        if (peers.values.none { it.pc != null } && !sfu.holdsSession) {
            releaseAudioJob?.cancel()
            releaseAudioJob = scope.launch {
                delay(50L)
                if (peers.values.none { it.pc != null } && !sfu.holdsSession) {
                    audioRouter.release()
                }
            }
        }
    }

    override fun sfuTrackPulled(username: String, track: AudioTrack) {
        sfuTracks[username] = track
        val key = username.lowercase()
        val vol = savedVolumes[key] ?: 1.0f
        val muted = savedMutes[key] ?: false
        track.setVolume(vol.toDouble())
        track.setEnabled(!muted)
        publishUi()
    }

    override fun sfuTrackDropped(username: String) {
        sfuTracks.remove(username)
        sfuLastSpeakingAtMs.remove(username)
        publishUi()
    }

    override fun sfuRoomChanged() {
        if (sfu.isWaiting) {
            val cap = sfu.waitingCap
            val label = if (cap != null) "Voice is full ($cap people)" else "Voice is full"
            store.updateVoice {
                it.copy(
                    voiceFullNotice = label,
                    voiceFullHint = "You'll join voice when someone leaves it.",
                )
            }
        } else if (sfu.isAdmitted) {
            store.updateVoice { it.copy(voiceFullNotice = null, voiceFullHint = null) }
            if (wanted) updateCompany(sfu.memberNames.isNotEmpty())
        }
        publishUi()
    }

    fun onSfuRoster(obj: JSONObject) {
        val roster = SfuRoster.from(obj) ?: return
        sfu.applyRoster(roster)
    }

    fun onSfuMember(obj: JSONObject) {
        val ev = SfuMemberEvent.from(obj) ?: return
        sfu.applyMember(ev)
    }

    fun onSfuReply(obj: JSONObject) {
        sfu.handleReply(obj)
    }

    fun onSocketConnectedChanged(connected: Boolean) {
        sfu.socketChanged(connected)
    }

    private fun ensureFactory(): PeerConnectionFactory? {
        factory?.let { return it }
        return runCatching {
            PeerConnectionFactory.initialize(
                PeerConnectionFactory.InitializationOptions.builder(context.applicationContext)
                    .setEnableInternalTracer(false)
                    .createInitializationOptions()
            )
            val adm = JavaAudioDeviceModule.builder(context.applicationContext)
                .setUseHardwareAcousticEchoCanceler(true)
                .setUseHardwareNoiseSuppressor(true)
                .createAudioDeviceModule()
            val f = PeerConnectionFactory.builder()
                .setAudioDeviceModule(adm)
                .createPeerConnectionFactory()
            adm.release()
            factory = f
            f
        }.getOrNull()
    }

    fun setWanted(want: Boolean, hasCompany: Boolean?) {
        wanted = want
        if (!want) {
            shutdown()
            return
        }
        updateCompany(hasCompany)
    }

    fun updateCompany(hasCompany: Boolean?) {
        if (!wanted) return
        when (hasCompany) {
            true -> {
                graceJob?.cancel()
                graceJob = null
                if (!isActive && !isInitializing) {
                    initialize()
                }
            }
            false -> {
                if (isActive && graceJob == null) {
                    graceJob = scope.launch {
                        delay(30_000L)
                        graceJob = null
                        if (wanted) suspend()
                    }
                }
            }
            null -> { /* hold */ }
        }
    }

    fun ensureStarted() {
        wanted = true
        graceJob?.cancel()
        graceJob = null
        if (!isActive && !isInitializing) {
            initialize()
        }
    }

    fun initialize() {
        if (isActive || isInitializing) return
        isInitializing = true
        val gen = ++startGeneration
        val hasPerm = ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        micGranted = hasPerm
        isSelfMuted = !(sessionUnmuted && hasPerm)
        if (hasPerm) micPermissionDenied = false

        scope.launch {
            val f = ensureFactory()
            if (f == null || gen != startGeneration) {
                isInitializing = false
                publishUi()
                return@launch
            }
            val src = f.createAudioSource(MediaConstraints())
            val track = f.createAudioTrack("audio0", src)
            track.setEnabled(!isSelfMuted && !isBackgrounded)
            audioSource = src
            localAudioTrack = track
            sfu.localTrackReplaced(track)

            iceStore.ensure(getMyUsername())
            if (gen != startGeneration) {
                isInitializing = false
                return@launch
            }

            isInitializing = false
            isActive = true
            sfu.voiceStarted()
            publishUi()
            flushBufferedSignaling()
            startSpeakingPoll()
        }
    }

    private fun flushBufferedSignaling() {
        val offersToProcess = pendingOffers.values.toList()
        val offerIds = offersToProcess.map { it.fromSocketId }.toSet()
        pendingOffers.clear()

        for (offer in offersToProcess) {
            handleOfferInternal(offer.fromSocketId, offer.type, offer.sdp, offer.username)
        }

        val peersToConnect = pendingPeers.entries.toList()
        pendingPeers.clear()
        for ((sid, uname) in peersToConnect) {
            if (sid !in offerIds) {
                connectToPeer(sid, uname)
            }
        }
    }

    fun onVoicePeerList(peerPairs: List<Pair<String, String>>, isTournamentLobby: Boolean = false) {
        sfu.meshOrGone("voicePeerList")
        for ((sid, uname) in peerPairs) {
            if (isTournamentLobby) tournamentPeers[sid] = uname
            if (!isActive) {
                pendingPeers[sid] = uname
                if (wanted && isTournamentLobby) ensureStarted()
            } else {
                connectToPeer(sid, uname)
            }
        }
    }

    fun onVoicePeerJoined(socketId: String, username: String, isTournamentLobby: Boolean = false) {
        sfu.meshOrGone("voicePeerJoined")
        if (isTournamentLobby) {
            tournamentPeers[socketId] = username
            if (wanted) updateCompany(true)
        }
        // Replace stale/dead calls to same username on older socket IDs
        val existing = peers.values.firstOrNull {
            it.socketId != socketId && it.username.equals(username, ignoreCase = true)
        }
        if (existing != null) {
            val iceState = existing.pc?.iceConnectionState()
            val flowing = iceState == PeerConnection.IceConnectionState.CONNECTED ||
                iceState == PeerConnection.IceConnectionState.COMPLETED
            if (flowing) {
                rekeyPeer(existing.socketId, socketId)
            } else {
                closePeer(existing.socketId, keepEntry = false)
            }
        }
    }

    fun onVoicePeerLeft(socketId: String) {
        tournamentPeers.remove(socketId)
        pendingPeers.remove(socketId)
        pendingOffers.remove(socketId)
        pendingCandidates.remove(socketId)
        closePeer(socketId, keepEntry = false)
        if (wanted && tournamentPeers.isEmpty() && store.screen.value == com.babonline.android.store.AppScreen.TOURNAMENT_LOBBY) {
            updateCompany(false)
        }
    }

    fun onVoiceOffer(fromSocketId: String, type: String, sdp: String, username: String?) {
        if (!isActive) {
            pendingOffers[fromSocketId] = BufferedOffer(fromSocketId, type, sdp, username)
            if (wanted && !isInitializing) {
                initialize()
            }
            return
        }
        handleOfferInternal(fromSocketId, type, sdp, username)
    }

    private fun handleOfferInternal(fromSocketId: String, type: String, sdp: String, username: String?) {
        val mySid = getMySocketId()
        val existing = peers[fromSocketId]
        if (existing != null && existing.pc != null && !existing.answered) {
            val sigState = existing.pc?.signalingState()
            if (existing.makingOffer || sigState == PeerConnection.SignalingState.HAVE_LOCAL_OFFER) {
                // Glare tie-breaker: lower socketId wins and keeps its offer
                if (mySid != null && mySid < fromSocketId) {
                    return
                }
                closePeer(fromSocketId, keepEntry = false)
            }
        }

        // Replace any older calls to the same username
        if (!username.isNullOrBlank()) {
            peers.values
                .filter { it.socketId != fromSocketId && it.username.equals(username, ignoreCase = true) }
                .map { it.socketId }
                .forEach { closePeer(it, keepEntry = false) }
        }

        scope.launch {
            val servers = iceStore.ensure(getMyUsername())
            val entry = createPeerConnection(fromSocketId, username ?: "Player", servers) ?: return@launch
            val pc = entry.pc ?: return@launch
            val sdpType = SessionDescription.Type.fromCanonicalForm(type) ?: SessionDescription.Type.OFFER
            pc.setRemoteDescription(
                SimpleSdpObserver(
                    onSuccess = {
                        drainBufferedCandidates(fromSocketId, pc)
                        val constraints = MediaConstraints().apply {
                            mandatory.add(MediaConstraints.KeyValuePair("OfferToReceiveAudio", "true"))
                            mandatory.add(MediaConstraints.KeyValuePair("OfferToReceiveVideo", "false"))
                        }
                        pc.createAnswer(
                            SimpleSdpObserver(
                                onCreate = { answer ->
                                    pc.setLocalDescription(
                                        SimpleSdpObserver(
                                            onSuccess = {
                                                entry.answered = true
                                                emitAnswer(fromSocketId, answer.type.canonicalForm(), answer.description)
                                            }
                                        ),
                                        answer,
                                    )
                                }
                            ),
                            constraints,
                        )
                    }
                ),
                SessionDescription(sdpType, sdp),
            )
        }
    }

    fun onVoiceAnswer(fromSocketId: String, type: String, sdp: String) {
        val entry = peers[fromSocketId] ?: return
        val pc = entry.pc ?: return
        val sdpType = SessionDescription.Type.fromCanonicalForm(type) ?: SessionDescription.Type.ANSWER
        pc.setRemoteDescription(
            SimpleSdpObserver(
                onSuccess = {
                    entry.makingOffer = false
                    entry.answered = true
                    drainBufferedCandidates(fromSocketId, pc)
                }
            ),
            SessionDescription(sdpType, sdp),
        )
    }

    fun onVoiceIceCandidate(fromSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int?) {
        val ice = IceCandidate(sdpMid ?: "", sdpMLineIndex ?: 0, candidate)
        val pc = peers[fromSocketId]?.pc
        if (pc != null && pc.remoteDescription != null) {
            pc.addIceCandidate(ice)
        } else if (peers.containsKey(fromSocketId) || pendingOffers.containsKey(fromSocketId)) {
            val list = pendingCandidates.getOrPut(fromSocketId) { mutableListOf() }
            if (list.size < 100) list.add(ice)
        }
    }

    fun onVoiceIceServers(payload: JSONObject) {
        iceStore.handleServerReply(payload)
    }

    private fun connectToPeer(socketId: String, username: String, isRestart: Boolean = false) {
        val mySid = getMySocketId()
        if (socketId == mySid) return

        val existing = peers[socketId]
        if (existing != null && !isRestart) {
            val stale = existing.viaSocketId != mySid ||
                existing.isUnavailable ||
                existing.pc == null ||
                existing.pc?.signalingState() == PeerConnection.SignalingState.CLOSED ||
                existing.pc?.iceConnectionState() == PeerConnection.IceConnectionState.FAILED
            if (!stale) return
            closePeer(socketId, keepEntry = false)
        }

        // One call per player check
        if (!isRestart) {
            val oldByUser = peers.values.firstOrNull {
                it.socketId != socketId && it.username.equals(username, ignoreCase = true)
            }
            if (oldByUser != null) {
                val state = oldByUser.pc?.iceConnectionState()
                if (state == PeerConnection.IceConnectionState.CONNECTED || state == PeerConnection.IceConnectionState.COMPLETED) {
                    rekeyPeer(oldByUser.socketId, socketId)
                    return
                } else {
                    closePeer(oldByUser.socketId, keepEntry = false)
                }
            }
        }

        scope.launch {
            val servers = iceStore.ensure(getMyUsername())
            val entry = createPeerConnection(socketId, username, servers) ?: return@launch
            val pc = entry.pc ?: return@launch
            entry.makingOffer = true
            val constraints = MediaConstraints().apply {
                mandatory.add(MediaConstraints.KeyValuePair("OfferToReceiveAudio", "true"))
                mandatory.add(MediaConstraints.KeyValuePair("OfferToReceiveVideo", "false"))
            }
            pc.createOffer(
                SimpleSdpObserver(
                    onCreate = { offer ->
                        pc.setLocalDescription(
                            SimpleSdpObserver(
                                onSuccess = {
                                    emitOffer(socketId, offer.type.canonicalForm(), offer.description, getMyUsername())
                                }
                            ),
                            offer,
                        )
                    }
                ),
                constraints,
            )
        }
    }

    private fun createPeerConnection(
        socketId: String,
        username: String,
        iceServers: List<PeerConnection.IceServer>,
    ): PeerEntry? {
        val f = factory ?: return null
        val rtcConfig = PeerConnection.RTCConfiguration(iceServers).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
            continualGatheringPolicy = PeerConnection.ContinualGatheringPolicy.GATHER_CONTINUALLY
        }

        val entry = peers[socketId]?.apply {
            this.username = username
            this.viaSocketId = getMySocketId()
            this.isUnavailable = false
        } ?: PeerEntry(
            socketId = socketId,
            username = username,
            viaSocketId = getMySocketId(),
            pc = null,
            isSpectator = isSpectatorUsername(username),
        )

        val pc = f.createPeerConnection(
            rtcConfig,
            object : PeerConnection.Observer {
                override fun onIceCandidate(candidate: IceCandidate) {
                    emitIceCandidate(entry.socketId, candidate.sdp, candidate.sdpMid, candidate.sdpMLineIndex)
                }

                override fun onIceConnectionChange(newState: PeerConnection.IceConnectionState) {
                    scope.launch {
                        when (newState) {
                            PeerConnection.IceConnectionState.CONNECTED,
                            PeerConnection.IceConnectionState.COMPLETED,
                            -> {
                                entry.connectTimer?.cancel()
                                entry.connectTimer = null
                                entry.waitRestartTimer?.cancel()
                                entry.waitRestartTimer = null
                                entry.isUnavailable = false
                                publishUi()
                            }
                            PeerConnection.IceConnectionState.FAILED -> handlePeerFailure(entry)
                            else -> {}
                        }
                    }
                }

                override fun onTrack(transceiver: org.webrtc.RtpTransceiver?) {
                    val track = transceiver?.receiver?.track() as? AudioTrack ?: return
                    scope.launch {
                        entry.remoteAudioTrack = track
                        applySavedAudioPrefs(entry)
                        publishUi()
                    }
                }

                override fun onAddStream(stream: MediaStream?) {
                    val track = stream?.audioTracks?.firstOrNull() ?: return
                    scope.launch {
                        entry.remoteAudioTrack = track
                        applySavedAudioPrefs(entry)
                        publishUi()
                    }
                }

                override fun onSignalingChange(state: PeerConnection.SignalingState?) {}
                override fun onIceConnectionReceivingChange(receiving: Boolean) {}
                override fun onIceGatheringChange(state: PeerConnection.IceGatheringState?) {}
                override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>?) {}
                override fun onRemoveStream(stream: MediaStream?) {}
                override fun onDataChannel(dc: DataChannel?) {}
                override fun onRenegotiationNeeded() {}
                override fun onAddTrack(receiver: RtpReceiver?, streams: Array<out MediaStream>?) {}
            }
        ) ?: return null

        // Always add local audio track (muted or unmuted) before offer/answer -> zero renegotiation on unmute
        localAudioTrack?.let { pc.addTrack(it, listOf("stream0")) }

        entry.pc = pc
        peers[socketId] = entry
        releaseAudioJob?.cancel()
        audioRouter.claim()

        // 20s connect timeout
        entry.connectTimer?.cancel()
        entry.connectTimer = scope.launch {
            delay(20_000L)
            handlePeerFailure(entry)
        }
        publishUi()
        return entry
    }

    private fun handlePeerFailure(entry: PeerEntry) {
        if (entry.isUnavailable || entry.waitRestartTimer != null) return
        if (entry.restarts >= 1) {
            markUnavailable(entry)
            return
        }
        entry.restarts += 1
        val mySid = getMySocketId()
        if (mySid != null && mySid < entry.socketId) {
            // Lower socketId restarts as offerer
            entry.pc?.close()
            entry.pc = null
            connectToPeer(entry.socketId, entry.username, isRestart = true)
        } else {
            // Higher socketId waits 15s for peer's restart offer
            entry.waitRestartTimer = scope.launch {
                delay(15_000L)
                entry.waitRestartTimer = null
                val st = entry.pc?.iceConnectionState()
                if (st != PeerConnection.IceConnectionState.CONNECTED &&
                    st != PeerConnection.IceConnectionState.COMPLETED
                ) {
                    markUnavailable(entry)
                }
            }
        }
    }

    private fun markUnavailable(entry: PeerEntry) {
        entry.connectTimer?.cancel()
        entry.waitRestartTimer?.cancel()
        entry.pc?.close()
        entry.pc = null
        entry.remoteAudioTrack = null
        entry.isUnavailable = true
        entry.lastSpeakingAtMs = 0L
        publishUi()
    }

    private fun rekeyPeer(oldId: String, newId: String) {
        val entry = peers.remove(oldId) ?: return
        entry.socketId = newId
        entry.viaSocketId = getMySocketId()
        peers[newId] = entry
        publishUi()
    }

    private fun drainBufferedCandidates(socketId: String, pc: PeerConnection) {
        val buffered = pendingCandidates.remove(socketId) ?: return
        for (c in buffered) {
            pc.addIceCandidate(c)
        }
    }

    private fun applyRefreshedIceServers(servers: List<PeerConnection.IceServer>) {
        val cfg = PeerConnection.RTCConfiguration(servers).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
        }
        peers.values.forEach { entry ->
            runCatching { entry.pc?.setConfiguration(cfg) }
        }
    }

    private fun applySavedAudioPrefs(entry: PeerEntry) {
        val key = entry.username.lowercase()
        val vol = savedVolumes[key] ?: 1.0f
        val muted = savedMutes[key] ?: false
        entry.remoteAudioTrack?.setVolume(vol.toDouble())
        entry.remoteAudioTrack?.setEnabled(!muted)
    }

    fun toggleSelfMute() {
        if (!isSelfMuted) {
            // Manual mute always wins (even if mic prompt is in flight)
            unmuteAfterPrompt = false
            isSelfMuted = true
            sessionUnmuted = false
            localAudioTrack?.setEnabled(false)
            selfLastSpeakingAtMs = 0L
            publishUi()
            return
        }

        if (micRequestInFlight) {
            unmuteAfterPrompt = false
            isSelfMuted = true
            sessionUnmuted = false
            publishUi()
            return
        }

        val hasPerm = ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        if (hasPerm) {
            micGranted = true
            micPermissionDenied = false
            isSelfMuted = false
            sessionUnmuted = true
            localAudioTrack?.setEnabled(!isBackgrounded)
            sfu.publishWanted()
            publishUi()
        } else {
            unmuteAfterPrompt = true
            micRequestInFlight = true
            requestMicPermission()
        }
    }

    fun onMicPermissionResult(granted: Boolean) {
        micRequestInFlight = false
        if (granted) {
            micGranted = true
            micPermissionDenied = false
            if (unmuteAfterPrompt && isActive) {
                isSelfMuted = false
                sessionUnmuted = true
                localAudioTrack?.setEnabled(!isBackgrounded)
                sfu.publishWanted()
            }
        } else {
            micGranted = false
            micPermissionDenied = true
            isSelfMuted = true
            sessionUnmuted = false
            store.showToast("Microphone access denied. You can still listen.", isError = false)
        }
        unmuteAfterPrompt = false
        publishUi()
    }

    fun setPeerVolume(username: String, volume: Float) {
        val clamped = volume.coerceIn(0f, 2f)
        savedVolumes[username.lowercase()] = clamped
        peers.values.filter { it.username.equals(username, ignoreCase = true) }.forEach {
            it.remoteAudioTrack?.setVolume(clamped.toDouble())
        }
        sfuTracks.entries.filter { it.key.equals(username, ignoreCase = true) }.forEach {
            it.value.setVolume(clamped.toDouble())
        }
        publishUi()
    }

    fun togglePeerMute(username: String) {
        val key = username.lowercase()
        val nextMuted = !(savedMutes[key] ?: false)
        savedMutes[key] = nextMuted
        peers.values.filter { it.username.equals(username, ignoreCase = true) }.forEach {
            it.remoteAudioTrack?.setEnabled(!nextMuted)
        }
        sfuTracks.entries.filter { it.key.equals(username, ignoreCase = true) }.forEach {
            it.value.setEnabled(!nextMuted)
        }
        publishUi()
    }

    fun onBackgroundChanged(backgrounded: Boolean) {
        isBackgrounded = backgrounded
        localAudioTrack?.setEnabled(!isSelfMuted && !backgrounded)
        if (backgrounded) selfLastSpeakingAtMs = 0L
        sfu.onBackgroundChanged(backgrounded)
        publishUi()
    }

    fun changeRoom(sfuTournamentId: String? = null) {
        closeAllPeers()
        if (sfuTournamentId != null) {
            sfu.awaitRoster(sfuTournamentId)
        } else {
            sfu.meshOrGone("room change")
        }
        tournamentPeers.clear()
        pendingPeers.clear()
        pendingOffers.clear()
        pendingCandidates.clear()
        store.updateVoice { it.copy(voiceFullNotice = null, voiceFullHint = null) }
        publishUi()
    }

    fun suspend() {
        startGeneration++
        isInitializing = false
        isActive = false
        graceJob?.cancel()
        graceJob = null
        speakingPollJob?.cancel()
        speakingPollJob = null
        sfu.leave("voice suspended")
        closeAllPeers()
        localAudioTrack?.dispose()
        localAudioTrack = null
        audioSource?.dispose()
        audioSource = null
        audioRouter.release()
        publishUi()
    }

    fun shutdown() {
        wanted = false
        casualVoiceGameId = null
        tournamentPeers.clear()
        pendingPeers.clear()
        pendingOffers.clear()
        pendingCandidates.clear()
        sfu.leave("voice shutdown")
        sfu.forgetRoom()
        iceStore.clear()
        suspend()
        store.updateVoice { it.copy(voiceFullNotice = null, voiceFullHint = null) }
    }

    fun forgetSessionOnSignOut() {
        sessionUnmuted = false
        savedVolumes.clear()
        savedMutes.clear()
        shutdown()
    }

    private fun closePeer(socketId: String, keepEntry: Boolean) {
        val entry = if (keepEntry) peers[socketId] else peers.remove(socketId)
        entry?.connectTimer?.cancel()
        entry?.waitRestartTimer?.cancel()
        entry?.pc?.close()
        entry?.pc = null
        entry?.remoteAudioTrack = null
        statsInFlight.remove(socketId)
        if (peers.values.none { it.pc != null }) {
            releaseAudioJob?.cancel()
            releaseAudioJob = scope.launch {
                delay(50L)
                if (peers.values.none { it.pc != null }) {
                    audioRouter.release()
                }
            }
        }
        publishUi()
    }

    private fun closeAllPeers() {
        peers.values.forEach { entry ->
            entry.connectTimer?.cancel()
            entry.waitRestartTimer?.cancel()
            entry.pc?.close()
        }
        peers.clear()
        statsInFlight.clear()
        audioRouter.release()
    }

    private fun startSpeakingPoll() {
        speakingPollJob?.cancel()
        speakingPollJob = scope.launch {
            while (isActive) {
                val intervalMs = if (peers.size > 8) 200L else 100L
                pollSpeakingLevels()
                delay(intervalMs)
            }
        }
    }

    private fun pollSpeakingLevels() {
        val now = SystemClock.elapsedRealtime()
        val snapshot = peers.values.toList()
        val lowestEntry = snapshot.minByOrNull { it.socketId }

        for (entry in snapshot) {
            val pc = entry.pc ?: continue
            if (!statsInFlight.add(entry.socketId)) continue
            pc.getStats { report ->
                scope.launch {
                    statsInFlight.remove(entry.socketId)
                    var remoteLevel = 0.0
                    var selfLevel = 0.0
                    for (stat in report.statsMap.values) {
                        val kind = stat.members["kind"] as? String ?: stat.members["mediaType"] as? String
                        if (kind != "audio") continue
                        val level = (stat.members["audioLevel"] as? Number)?.toDouble() ?: continue
                        when (stat.type) {
                            "inbound-rtp" -> if (level > remoteLevel) remoteLevel = level
                            "media-source", "outbound-rtp" -> if (entry == lowestEntry && level > selfLevel) selfLevel = level
                        }
                    }
                    if (remoteLevel >= SPEAKING_THRESHOLD) {
                        entry.lastSpeakingAtMs = SystemClock.elapsedRealtime()
                    }
                    if (entry == lowestEntry) {
                        if (!isSelfMuted && !isBackgrounded && selfLevel >= SPEAKING_THRESHOLD) {
                            selfLastSpeakingAtMs = SystemClock.elapsedRealtime()
                        } else if (isSelfMuted || isBackgrounded) {
                            selfLastSpeakingAtMs = 0L
                        }
                    }
                    publishUi(now = SystemClock.elapsedRealtime())
                }
            }
        }
        if (snapshot.isEmpty() && !sfu.holdsSession || isSelfMuted || isBackgrounded) {
            if (selfLastSpeakingAtMs != 0L) {
                selfLastSpeakingAtMs = 0L
                publishUi(now)
            }
        }

        // SFU downlink stall + speaking levels
        if (sfu.holdsSession) {
            sfu.pollStats(
                onPeerAudioLevel = { uname, level ->
                    if (level >= SPEAKING_THRESHOLD) {
                        sfuLastSpeakingAtMs[uname] = SystemClock.elapsedRealtime()
                    }
                    publishUi(now = SystemClock.elapsedRealtime())
                },
                onSelfAudioLevel = { level ->
                    if (!isSelfMuted && !isBackgrounded && level >= SPEAKING_THRESHOLD) {
                        selfLastSpeakingAtMs = SystemClock.elapsedRealtime()
                    } else if (isSelfMuted || isBackgrounded) {
                        selfLastSpeakingAtMs = 0L
                    }
                    publishUi(now = SystemClock.elapsedRealtime())
                },
            )
        }
    }

    private fun isSpectatorUsername(username: String): Boolean {
        val table = store.table.value
        return table.spectators.any { it.username.equals(username, ignoreCase = true) }
    }

    private fun publishUi(now: Long = SystemClock.elapsedRealtime()) {
        val meshUi = peers.values.sortedBy { it.socketId }.map { e ->
            val key = e.username.lowercase()
            VoicePeerUi(
                socketId = e.socketId,
                username = e.username,
                isSpectator = isSpectatorUsername(e.username) || e.isSpectator,
                isSpeaking = !e.isUnavailable && (now - e.lastSpeakingAtMs) < SPEAKING_HOLD_MS,
                isMuted = savedMutes[key] ?: false,
                volume = savedVolumes[key] ?: 1.0f,
                isUnavailable = e.isUnavailable,
            )
        }
        val meshNames = meshUi.map { it.username.lowercase() }.toSet()
        val sfuUi = if (sfu.isAdmitted) {
            sfu.memberNames.sorted().filterNot { it.lowercase() in meshNames }.map { uname ->
                val key = uname.lowercase()
                val lastSpeak = sfuLastSpeakingAtMs[uname] ?: 0L
                VoicePeerUi(
                    socketId = "sfu:$uname",
                    username = uname,
                    isSpectator = false,
                    isSpeaking = (now - lastSpeak) < SPEAKING_HOLD_MS,
                    isMuted = savedMutes[key] ?: false,
                    volume = savedVolumes[key] ?: 1.0f,
                    isUnavailable = false,
                )
            }
        } else {
            emptyList()
        }
        val peerUi = meshUi + sfuUi
        val selfSpeaking = !isSelfMuted && !micPermissionDenied && !isBackgrounded &&
            (now - selfLastSpeakingAtMs) < SPEAKING_HOLD_MS

        val anySpeaking = selfSpeaking || peerUi.any { it.isSpeaking }
        if (anySpeaking != lastDucked) {
            lastDucked = anySpeaking
            onVoiceDuckChanged(anySpeaking)
        }

        store.updateVoice { cur ->
            cur.copy(
                isActive = isActive || wanted,
                isSelfMuted = isSelfMuted,
                isListenOnly = micPermissionDenied,
                isSelfSpeaking = selfSpeaking,
                peers = peerUi,
            )
        }
    }

    private class SimpleSdpObserver(
        private val onCreate: ((SessionDescription) -> Unit)? = null,
        private val onSuccess: (() -> Unit)? = null,
    ) : SdpObserver {
        override fun onCreateSuccess(desc: SessionDescription?) {
            if (desc != null) onCreate?.invoke(desc)
        }
        override fun onSetSuccess() {
            onSuccess?.invoke()
        }
        override fun onCreateFailure(error: String?) {}
        override fun onSetFailure(error: String?) {}
    }

    companion object {
        private const val SPEAKING_THRESHOLD = 0.005
        private const val SPEAKING_HOLD_MS = 400L
    }
}
