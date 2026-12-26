package com.babonline.android.voice

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.SystemClock
import android.util.Log
import androidx.core.content.ContextCompat
import com.babonline.android.BuildConfig
import com.babonline.android.model.GamePhase
import com.babonline.android.store.AppScreen
import com.babonline.android.store.BabAppStore
import com.babonline.android.store.VoicePeerUi
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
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
class VoiceChatManager internal constructor(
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
    private val requestMicPermission: () -> Boolean,
    private val onReportError: (kind: String, message: String) -> Unit = { _, _ -> },
    sfuPcFactory: SfuPeerConnectionFactory? = null,
    sfuNowMs: () -> Long = { SystemClock.elapsedRealtime() },
) : SfuVoiceOwner, VoiceController {
    constructor(
        context: Context,
        scope: CoroutineScope,
        store: BabAppStore,
        getMySocketId: () -> String?,
        getMyUsername: () -> String?,
        emitOffer: (targetSocketId: String, type: String, sdp: String, username: String?) -> Unit,
        emitAnswer: (targetSocketId: String, type: String, sdp: String) -> Unit,
        emitIceCandidate: (targetSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int?) -> Unit,
        emitGetIceServers: (requestId: String) -> Unit,
        emitSfu: (event: String, payload: JSONObject) -> Unit = { _, _ -> },
        onVoiceDuckChanged: (Boolean) -> Unit = {},
        requestMicPermission: () -> Boolean,
        onReportError: (kind: String, message: String) -> Unit = { _, _ -> },
    ) : this(
        context = context,
        scope = scope,
        store = store,
        getMySocketId = getMySocketId,
        getMyUsername = getMyUsername,
        emitOffer = emitOffer,
        emitAnswer = emitAnswer,
        emitIceCandidate = emitIceCandidate,
        emitGetIceServers = emitGetIceServers,
        emitSfu = emitSfu,
        onVoiceDuckChanged = onVoiceDuckChanged,
        requestMicPermission = requestMicPermission,
        onReportError = onReportError,
        sfuPcFactory = null,
    )
    private data class PeerEntry(
        var socketId: String,
        var username: String,
        var viaSocketId: String?,
        var pc: PeerConnection?,
        var remoteAudioTrack: AudioTrack? = null,
        var remoteReceiver: RtpReceiver? = null,
        var isSpectator: Boolean = false,
        var makingOffer: Boolean = false,
        var answered: Boolean = false,
        var isUnavailable: Boolean = false,
        var restarts: Int = 0,
        var connectTimer: Job? = null,
        var waitRestartTimer: Job? = null,
        var rekeyVerifyJob: Job? = null,
        var lastSpeakingAtMs: Long = 0L,
    )

    private data class BufferedOffer(
        val fromSocketId: String,
        val type: String,
        val sdp: String,
        val username: String?,
    )

    private var hasAudioFocus: Boolean = true
    private var permanentFocusLost: Boolean = false
    private var hadActiveCallAtBackground: Boolean = false
    private var lastSfuNoticeTournamentId: String? = null
    private var awaitingTournamentRoomSignal: Boolean = false
    private val audioRouter = AndroidAudioRouter(
        context = context,
        onFocusChanged = { focus, permanentLoss ->
            scope.launch {
                hasAudioFocus = focus
                if (!focus && permanentLoss) {
                    permanentFocusLost = true
                    // Reflect permanent focus loss immediately & forget sessionUnmuted so the next table does not
                    // unmute unexpectedly (r3-voice-loss-mic-looks-live, r4-voice-4).
                    isSelfMuted = true
                    sessionUnmuted = false
                    selfLastSpeakingAtMs = 0L
                    runCatching { localAudioTrack?.setEnabled(false) }
                } else if (focus) {
                    permanentFocusLost = false
                }
                applyOutputSuppression()
                publishUi()
            }
        },
        onRouteError = { msg -> onReportError("voiceRoute", msg) },
    )
    private var networkCallbackRegistered: Boolean = false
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
    override val hasActiveSession: Boolean get() = isActive
    private var isInitializing: Boolean = false
    private var startGeneration: Int = 0
    private var isSelfMuted: Boolean = true
    private var sessionUnmuted: Boolean = false
    private var micGranted: Boolean = false
    private var micPermissionDenied: Boolean = false
    private var micRequestInFlight: Boolean = false
    private var unmuteAfterPrompt: Boolean = false
    private var isBackgrounded: Boolean = false

    override var voiceSettingsGameId: String? = null
    private var roleNoneBlocked: Boolean = false
    private val tournamentPeers = mutableMapOf<String, String>() // socketId -> username

    private val peers = linkedMapOf<String, PeerEntry>()
    private val pendingPeers = linkedMapOf<String, String>() // socketId -> username
    private val pendingOffers = linkedMapOf<String, BufferedOffer>()
    private val pendingCandidates = mutableMapOf<String, MutableList<IceCandidate>>()

    // Persisted by username across reconnects until sign-out
    private val savedVolumes = mutableMapOf<String, Float>()
    private val savedMutes = mutableMapOf<String, Boolean>()

    // Same room (docs/claude/voice.md): people sitting in my physical room are not played here. Outlives
    // shutdown / suspend / changeRoom (SameRoomSync's state, the server's filtered group, governs); never
    // written into savedMutes, so leaving the group gives back the manual choice.
    private var sameRoom: SameRoomView? = null

    private var graceJob: Job? = null
    private var releaseAudioJob: Job? = null
    private var speakingPollJob: Job? = null
    private var selfLastSpeakingAtMs: Long = 0L
    private val statsInFlight = mutableSetOf<String>()

    // Cloudflare SFU voice transport (tournament lobby and tournament tables when VOICE_SFU=tournament)
    private val sfuTracks = linkedMapOf<String, AudioTrack>()
    private val sfuLastSpeakingAtMs = mutableMapOf<String, Long>()
    private var lastDucked = false

    val sfu: SfuVoice = if (sfuPcFactory != null) {
        SfuVoice(
            parentScope = scope,
            owner = this,
            send = emitSfu,
            nowMs = sfuNowMs,
            pcFactory = sfuPcFactory,
            onUnhandledException = { t ->
                onReportError("sfu", t.message ?: t::class.java.simpleName)
            },
        )
    } else {
        SfuVoice(
            scope = scope,
            owner = this,
            send = emitSfu,
            nowMs = sfuNowMs,
            onUnhandledException = { t ->
                onReportError("sfu", t.message ?: t::class.java.simpleName)
            },
        )
    }

    override val sfuTableGameId: String? get() = sfu.tableGameId
    override val sfuMemberNames: List<String> get() = sfu.memberNames
    override val sfuRoom: SfuRoomKey? get() = sfu.room
    override val hasMeshPeers: Boolean get() = peers.values.any { !it.isUnavailable }

    private val networkCallback: ConnectivityManager.NetworkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = reportNetworkPath()
        override fun onLost(network: Network) = reportNetworkPath()
        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = reportNetworkPath()
    }

    init {
        runCatching {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            if (cm != null) {
                cm.registerDefaultNetworkCallback(networkCallback)
                networkCallbackRegistered = true
            }
        }
        // The update screen ends voice. updateRequired's own shutdown() runs before the notice is set, so a room
        // screen still looks like a restore then.
        scope.launch {
            store.connection.map { it.updateRequired != null }.distinctUntilChanged().collect { gated ->
                if (gated) shutdown()
            }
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

    private fun claimAudioFocus(fromUserTap: Boolean = false) {
        releaseAudioJob?.cancel()
        if (isBackgrounded) return
        // Do not steal focus back from the user's music on new peer connections or foreground return;
        // require an explicit tap (resumeAudioFocus) or leaving the room (shutdown resets permanentFocusLost).
        if (permanentFocusLost && !fromUserTap) return
        val granted = audioRouter.claim()
        hasAudioFocus = granted
        if (granted) permanentFocusLost = false
        applyOutputSuppression()
        publishUi()
    }

    private fun releaseAudioFocus(resetPermanentLoss: Boolean = false) {
        audioRouter.release()
        if (resetPermanentLoss) {
            hasAudioFocus = true
            permanentFocusLost = false
        }
    }

    fun resumeAudioFocus() {
        if (isBackgrounded) return
        if (peers.values.any { it.pc != null } || sfu.holdsSession) {
            claimAudioFocus(fromUserTap = true)
        } else {
            hasAudioFocus = true
            permanentFocusLost = false
            applyOutputSuppression()
            publishUi()
        }
    }

    override fun sfuPeerConnectionOpened() {
        claimAudioFocus()
    }

    override fun sfuPeerConnectionClosed() {
        if (peers.values.none { it.pc != null } && !sfu.holdsSession) {
            releaseAudioJob?.cancel()
            releaseAudioJob = scope.launch {
                delay(50L)
                if (peers.values.none { it.pc != null } && !sfu.holdsSession) {
                    releaseAudioFocus()
                }
            }
        }
    }

    override fun sfuTrackPulled(username: String, track: AudioTrack) {
        sfuTracks[username] = track
        val vol = savedVolumes[username.lowercase()] ?: 1.0f
        runCatching {
            track.setVolume(vol.toDouble())
            track.setEnabled(playbackEnabled(username))
        }
        publishUi()
    }

    override fun sfuTrackDropped(username: String) {
        sfuTracks.remove(username)
        sfuLastSpeakingAtMs.remove(username)
        publishUi()
    }

    override fun sfuRoomChanged() {
        val isLobbyRoom = sfu.room?.gameId == null
        when {
            sfu.isWaiting -> {
                if (isLobbyRoom && store.screen.value == AppScreen.TOURNAMENT_LOBBY) {
                    val cap = sfu.waitingCap
                    val label = if (cap != null) "Voice is full ($cap people)" else "Voice is full"
                    store.updateVoice {
                        it.copy(
                            voiceFullNotice = label,
                            voiceFullHint = "You'll join voice when someone leaves it.",
                        )
                    }
                }
                if (wanted && !roleNoneBlocked) updateCompany(false)
            }
            sfu.status is SfuVoice.Status.Out -> {
                if (isLobbyRoom) {
                    store.updateVoice { it.copy(voiceFullNotice = null, voiceFullHint = null) }
                }
                if (wanted && !roleNoneBlocked) updateCompany(false)
            }
            sfu.isAdmitted -> {
                if (isLobbyRoom) {
                    store.updateVoice { it.copy(voiceFullNotice = null, voiceFullHint = null) }
                }
                if (wanted && !roleNoneBlocked) updateCompany(sfu.memberNames.isNotEmpty())
            }
        }
        publishUi()
    }

    private fun closeMeshCallsForSfu() {
        pendingPeers.clear()
        pendingOffers.clear()
        pendingCandidates.clear()
        tournamentPeers.clear()
        if (peers.isNotEmpty()) {
            closeAllPeers(releaseAudio = false)
            // Release audio focus & communication mode if no SFU session opens afterwards.
            sfuPeerConnectionClosed()
            publishUi()
        }
    }

    override fun onTournamentVoiceStatusMeshOrGone(reason: String) {
        awaitingTournamentRoomSignal = false
        store.updateVoice { it.copy(tournamentSfuNotice = null) }
        sfu.meshOrGone(reason)
        // r6-sfu-mesh-alone: if server switched to mesh (VOICE_SFU=off) and nobody else is here, start idle grace.
        if (wanted && !roleNoneBlocked && peers.isEmpty() && tournamentPeers.isEmpty()) {
            updateCompany(false)
        }
        publishUi()
    }

    override fun onSfuRoster(payload: JSONObject) {
        awaitingTournamentRoomSignal = false
        val roster = SfuRoster.from(payload) ?: return
        if (roster.gameId == null) {
            store.updateVoice { it.copy(tournamentSfuNotice = null) }
        }
        sfu.applyRoster(roster)
        if (roster.status == SfuRoster.Status.ADMITTED) {
            closeMeshCallsForSfu()
        }
    }

    override fun onSfuMember(payload: JSONObject) {
        val ev = SfuMemberEvent.from(payload) ?: return
        sfu.applyMember(ev)
    }

    override fun onSfuReply(payload: JSONObject) {
        sfu.handleReply(payload)
    }

    override fun onSocketConnectedChanged(connected: Boolean) {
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

    override fun setWanted(wanted: Boolean, hasCompany: Boolean?) {
        this.wanted = wanted
        if (!wanted) {
            roleNoneBlocked = false
            // Keep any already-received SFU table roster (which arrives right before voiceSettings
            // when entering as a watcher): only suspend active media/calls here; leaving the room
            // calls shutdown() or changeRoom() to forget the room.
            if (isActive || isInitializing || peers.isNotEmpty() || sfu.holdsSession) {
                suspend()
            } else {
                publishUi()
            }
            return
        }
        if (roleNoneBlocked) {
            publishUi()
            return
        }
        val effectiveCompany = hasCompany ?: when {
            sfu.isAdmitted -> sfu.memberNames.isNotEmpty()
            sfu.isWaiting || sfu.status is SfuVoice.Status.Out -> false
            else -> null
        }
        updateCompany(effectiveCompany)
        publishUi()
    }

    override fun setRoleNoneBlocked(blocked: Boolean) {
        roleNoneBlocked = blocked
        if (blocked) {
            // Stop voice and hide the mic with no notice, remembering that voice is wanted
            // so role "player" after /active restarts it.
            suspend()
        }
    }

    fun updateCompany(hasCompany: Boolean?) {
        if (!wanted || roleNoneBlocked) return
        when (hasCompany) {
            true -> {
                graceJob?.cancel()
                graceJob = null
                if (!isActive && !isInitializing) {
                    initialize()
                }
            }
            false -> {
                if ((isActive || isInitializing) && graceJob == null) {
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

    override fun ensureStarted() {
        wanted = true
        if (roleNoneBlocked) return
        awaitingTournamentRoomSignal = false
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

    override fun onVoicePeerList(peers: List<Pair<String, String>>, isTournamentLobby: Boolean) {
        awaitingTournamentRoomSignal = false
        if (isTournamentLobby) store.updateVoice { it.copy(tournamentSfuNotice = null) }
        sfu.meshOrGone("voicePeerList")
        if (isTournamentLobby && peers.isEmpty() && this.peers.isEmpty() && tournamentPeers.isEmpty() && wanted) {
            updateCompany(false)
        }
        for ((sid, uname) in peers) {
            if (isTournamentLobby) tournamentPeers[sid] = uname
            if (!isActive) {
                pendingPeers[sid] = uname
                if (wanted && isTournamentLobby) ensureStarted()
            } else {
                connectToPeer(sid, uname)
            }
        }
        // Someone is here: cancels the grace a tournamentVoiceStatus, an SFU->mesh `out`, or a lone stretch armed.
        if (peers.isNotEmpty() && wanted && !roleNoneBlocked) {
            if (isTournamentLobby) {
                updateCompany(true)
            } else if (isActive) {
                graceJob?.cancel()
                graceJob = null
            }
        }
        publishUi()
    }

    override fun onVoicePeerJoined(socketId: String, username: String, isTournamentLobby: Boolean) {
        awaitingTournamentRoomSignal = false
        sfu.meshOrGone("voicePeerJoined")
        if (isTournamentLobby) {
            tournamentPeers[socketId] = username
            if (wanted && !roleNoneBlocked) updateCompany(true)
        } else if (isActive && wanted && !roleNoneBlocked) {
            graceJob?.cancel()
            graceJob = null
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

    override fun onVoicePeerLeft(socketId: String) {
        tournamentPeers.remove(socketId)
        pendingPeers.remove(socketId)
        pendingOffers.remove(socketId)
        pendingCandidates.remove(socketId)
        closePeer(socketId, keepEntry = false)
        if (wanted && tournamentPeers.isEmpty() && store.screen.value == AppScreen.TOURNAMENT_LOBBY) {
            updateCompany(false)
        }
    }

    override fun onVoiceOffer(fromSocketId: String, type: String, sdp: String, username: String?) {
        if (!isActive) {
            pendingOffers[fromSocketId] = BufferedOffer(fromSocketId, type, sdp, username)
            if (wanted && !roleNoneBlocked && !isInitializing) {
                initialize()
            }
            return
        }
        handleOfferInternal(fromSocketId, type, sdp, username)
    }

    private fun handleOfferInternal(fromSocketId: String, type: String, sdp: String, username: String?) {
        val mySid = getMySocketId()
        val existing = peers[fromSocketId]
        if (existing != null && existing.pc != null) {
            if (!existing.answered) {
                val sigState = existing.pc?.signalingState()
                if (existing.makingOffer || sigState == PeerConnection.SignalingState.HAVE_LOCAL_OFFER) {
                    // Glare tie-breaker: lower socketId wins and keeps its offer
                    if (mySid != null && mySid < fromSocketId) {
                        return
                    }
                }
            }
            // Always close & dispose any existing PeerConnection before building a replacement call.
            closePeer(fromSocketId, keepEntry = false)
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

    override fun onVoiceAnswer(fromSocketId: String, type: String, sdp: String) {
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

    override fun onVoiceIceCandidate(fromSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int?) {
        val ice = IceCandidate(sdpMid ?: "", sdpMLineIndex ?: 0, candidate)
        val pc = peers[fromSocketId]?.pc
        if (pc != null && pc.remoteDescription != null) {
            pc.addIceCandidate(ice)
        } else if (peers.containsKey(fromSocketId) || pendingOffers.containsKey(fromSocketId)) {
            val list = pendingCandidates.getOrPut(fromSocketId) { mutableListOf() }
            if (list.size < 100) list.add(ice)
        }
    }

    override fun onVoiceIceServers(payload: JSONObject) {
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

    private fun buildRtcConfig(iceServers: List<PeerConnection.IceServer>): PeerConnection.RTCConfiguration =
        PeerConnection.RTCConfiguration(iceServers).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
            continualGatheringPolicy = PeerConnection.ContinualGatheringPolicy.GATHER_CONTINUALLY
        }

    private fun disposePc(pc: PeerConnection?) {
        if (pc == null) return
        runCatching { pc.close() }
        runCatching { pc.dispose() }
    }

    private fun createPeerConnection(
        socketId: String,
        username: String,
        iceServers: List<PeerConnection.IceServer>,
    ): PeerEntry? {
        val f = factory ?: return null
        val rtcConfig = buildRtcConfig(iceServers)

        val existing = peers[socketId]
        if (existing?.pc != null) {
            disposePc(existing.pc)
            existing.pc = null
            existing.remoteAudioTrack = null
            existing.remoteReceiver = null
        }

        val entry = existing?.apply {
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

        var createdPc: PeerConnection? = null
        val pc = f.createPeerConnection(
            rtcConfig,
            object : PeerConnection.Observer {
                override fun onIceCandidate(candidate: IceCandidate) {
                    scope.launch {
                        if (peers[entry.socketId]?.pc !== createdPc) return@launch
                        emitIceCandidate(entry.socketId, candidate.sdp, candidate.sdpMid, candidate.sdpMLineIndex)
                    }
                }

                override fun onIceConnectionChange(newState: PeerConnection.IceConnectionState) {
                    scope.launch {
                        if (peers[entry.socketId]?.pc !== createdPc) return@launch
                        when (newState) {
                            PeerConnection.IceConnectionState.CONNECTED,
                            PeerConnection.IceConnectionState.COMPLETED,
                            -> {
                                entry.connectTimer?.cancel()
                                entry.connectTimer = null
                                entry.waitRestartTimer?.cancel()
                                entry.waitRestartTimer = null
                                entry.restarts = 0
                                entry.isUnavailable = false
                                publishUi()
                            }
                            PeerConnection.IceConnectionState.FAILED -> handlePeerFailure(entry)
                            else -> {}
                        }
                    }
                }

                override fun onTrack(transceiver: org.webrtc.RtpTransceiver?) {
                    val receiver = transceiver?.receiver
                    val track = receiver?.track() as? AudioTrack ?: return
                    // Silent until the main hop applies playbackEnabled: a muted or Same room peer never plays.
                    runCatching { track.setEnabled(false) }
                    scope.launch {
                        if (peers[entry.socketId]?.pc !== createdPc) return@launch
                        entry.remoteReceiver = receiver
                        entry.remoteAudioTrack = track
                        applySavedAudioPrefs(entry)
                        publishUi()
                    }
                }

                override fun onAddStream(stream: MediaStream?) {
                    val track = stream?.audioTracks?.firstOrNull() ?: return
                    runCatching { track.setEnabled(false) }
                    scope.launch {
                        if (peers[entry.socketId]?.pc !== createdPc) return@launch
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
        createdPc = pc

        // Always add local audio track (muted or unmuted) before offer/answer -> zero renegotiation on unmute
        localAudioTrack?.let { pc.addTrack(it, listOf("stream0")) }

        entry.pc = pc
        peers[socketId] = entry
        claimAudioFocus()

        // 20s connect timeout
        entry.connectTimer?.cancel()
        entry.connectTimer = scope.launch {
            delay(20_000L)
            if (peers[entry.socketId]?.pc === createdPc) {
                handlePeerFailure(entry)
            }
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
            disposePc(entry.pc)
            entry.pc = null
            entry.remoteAudioTrack = null
            entry.remoteReceiver = null
            connectToPeer(entry.socketId, entry.username, isRestart = true)
        } else {
            // Higher socketId waits 15s for peer's restart offer
            val expectedPc = entry.pc
            entry.waitRestartTimer = scope.launch {
                delay(15_000L)
                entry.waitRestartTimer = null
                if (peers[entry.socketId]?.pc !== expectedPc) return@launch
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
        entry.rekeyVerifyJob?.cancel()
        disposePc(entry.pc)
        entry.pc = null
        entry.remoteAudioTrack = null
        entry.remoteReceiver = null
        entry.isUnavailable = true
        entry.lastSpeakingAtMs = 0L
        if (!hasMeshPeers && !sfu.isAdmitted && !sfu.isWaiting) {
            val table = store.table.value
            if (store.screen.value == AppScreen.GAME &&
                table.tournamentId != null &&
                table.phase == GamePhase.ENDED
            ) {
                sfuPeerConnectionClosed()
                updateCompany(false)
            }
        }
        publishUi()
    }

    private fun rekeyPeer(oldId: String, newId: String) {
        val entry = peers.remove(oldId) ?: return
        entry.socketId = newId
        entry.viaSocketId = getMySocketId()
        peers[newId] = entry
        verifyMovedCall(entry)
        publishUi()
    }

    /**
     * Verifies a re-keyed call is still alive after 4s (mirrors iOS `verifyMovedCall` + `isFlowing`):
     * considers the call flowing if EITHER inbound audio packets grow OR succeeded candidate-pair
     * transport receipts (bytes + STUN requests/responses) grow over up to 5.5s, so muted peers
     * sending only STUN consent pings / RTCP are never torn down (`voice-verify-muted-peer`).
     */
    private fun verifyMovedCall(entry: PeerEntry) {
        val pc = entry.pc ?: return
        entry.rekeyVerifyJob?.cancel()
        entry.rekeyVerifyJob = scope.launch {
            delay(4_000L)
            if (!isActive || peers[entry.socketId]?.pc !== pc) return@launch
            val before = readCallFlowCounters(pc)
            if (before.packets == null && before.transport == null) return@launch
            var waited = 0L
            var flowing = false
            while (waited < 5_500L) {
                delay(1_000L)
                waited += 1_000L
                if (!isActive || peers[entry.socketId]?.pc !== pc) return@launch
                val now = readCallFlowCounters(pc)
                if (now.packets != null && now.packets > (before.packets ?: 0L)) {
                    flowing = true
                    break
                }
                if (now.transport != null && before.transport != null && now.transport > before.transport) {
                    flowing = true
                    break
                }
            }
            if (!flowing && isActive && peers[entry.socketId]?.pc === pc) {
                val sid = entry.socketId
                val uname = entry.username
                closePeer(sid, keepEntry = false)
                connectToPeer(sid, uname)
            }
        }
    }

    private data class CallFlowCounters(
        val packets: Long?,
        val transport: Long?,
    )

    private suspend fun readCallFlowCounters(pc: PeerConnection): CallFlowCounters {
        val deferred = kotlinx.coroutines.CompletableDeferred<CallFlowCounters>()
        runCatching {
            pc.getStats { report ->
                var packets: Long? = null
                var transport: Long? = null
                for (stat in report.statsMap.values) {
                    when (stat.type) {
                        "inbound-rtp" -> {
                            val p = (stat.members["packetsReceived"] as? Number)?.toLong()
                            if (p != null) packets = (packets ?: 0L) + p
                        }
                        "candidate-pair" -> {
                            val state = stat.members["state"] as? String
                            val nominated = stat.members["nominated"] as? Boolean
                            if (state == "succeeded" || nominated == true) {
                                val bytes = (stat.members["bytesReceived"] as? Number)?.toLong() ?: 0L
                                val reqs = (stat.members["requestsReceived"] as? Number)?.toLong() ?: 0L
                                val resps = (stat.members["responsesReceived"] as? Number)?.toLong() ?: 0L
                                transport = (transport ?: 0L) + bytes + reqs + resps
                            }
                        }
                    }
                }
                deferred.complete(CallFlowCounters(packets = packets, transport = transport))
            }
        }.onFailure { deferred.complete(CallFlowCounters(null, null)) }
        return kotlinx.coroutines.withTimeoutOrNull(1_500L) { deferred.await() }
            ?: CallFlowCounters(null, null)
    }

    private fun drainBufferedCandidates(socketId: String, pc: PeerConnection) {
        val buffered = pendingCandidates.remove(socketId) ?: return
        for (c in buffered) {
            pc.addIceCandidate(c)
        }
    }

    private fun applyRefreshedIceServers(servers: List<PeerConnection.IceServer>) {
        val cfg = buildRtcConfig(servers)
        peers.values.forEach { entry ->
            runCatching { entry.pc?.setConfiguration(cfg) }
        }
    }

    /**
     * Whether this person's audio plays here: not muted by hand, not in my Same room group, and the app in the
     * foreground with audio focus. Every remote track's `setEnabled` goes through this one rule.
     */
    private fun playbackEnabled(username: String): Boolean =
        !(savedMutes[username.lowercase()] ?: false) &&
            sameRoom?.isSameRoom(username) != true &&
            !isBackgrounded && hasAudioFocus

    private fun applySavedAudioPrefs(entry: PeerEntry) {
        val vol = savedVolumes[entry.username.lowercase()] ?: 1.0f
        runCatching {
            entry.remoteAudioTrack?.setVolume(vol.toDouble())
            entry.remoteAudioTrack?.setEnabled(playbackEnabled(entry.username))
        }
    }

    private fun applyOutputSuppression() {
        peers.values.forEach { entry ->
            runCatching { entry.remoteAudioTrack?.setEnabled(playbackEnabled(entry.username)) }
        }
        sfuTracks.entries.forEach { (uname, track) ->
            runCatching { track.setEnabled(playbackEnabled(uname)) }
        }
        runCatching { localAudioTrack?.setEnabled(!isSelfMuted && !isBackgrounded && hasAudioFocus) }
    }

    override fun setSameRoom(view: SameRoomView?) {
        sameRoom = view
        applyOutputSuppression()
        publishUi()
    }

    fun toggleSelfMute() {
        // When voice is paused after permanent AUDIOFOCUS_LOSS (e.g. music started), tapping resumes
        // listening without auto-unmuting a muted player (r4-voice-3 / r3-voice-loss-mic-looks-live).
        if (permanentFocusLost && !hasAudioFocus) {
            resumeAudioFocus()
            return
        }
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
            if (!hasAudioFocus && !isBackgrounded && (peers.values.any { it.pc != null } || sfu.holdsSession)) {
                claimAudioFocus()
            }
            localAudioTrack?.setEnabled(!isBackgrounded && hasAudioFocus)
            sfu.publishWanted()
            publishUi()
        } else {
            unmuteAfterPrompt = true
            micRequestInFlight = true
            val launched = requestMicPermission()
            if (!launched) {
                micRequestInFlight = false
                unmuteAfterPrompt = false
                store.showToast("Microphone prompt unavailable right now.", isError = true)
            }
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
                if (!hasAudioFocus && !isBackgrounded && (peers.values.any { it.pc != null } || sfu.holdsSession)) {
                    claimAudioFocus()
                }
                localAudioTrack?.setEnabled(!isBackgrounded && hasAudioFocus)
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
            runCatching { it.remoteAudioTrack?.setVolume(clamped.toDouble()) }
        }
        sfuTracks.entries.filter { it.key.equals(username, ignoreCase = true) }.forEach {
            runCatching { it.value.setVolume(clamped.toDouble()) }
        }
        publishUi()
    }

    fun togglePeerMute(username: String) {
        val key = username.lowercase()
        val nextMuted = !(savedMutes[key] ?: false)
        savedMutes[key] = nextMuted
        // an unmute never plays someone in my Same room group
        peers.values.filter { it.username.equals(username, ignoreCase = true) }.forEach {
            runCatching { it.remoteAudioTrack?.setEnabled(playbackEnabled(it.username)) }
        }
        sfuTracks.entries.filter { it.key.equals(username, ignoreCase = true) }.forEach {
            runCatching { it.value.setEnabled(playbackEnabled(it.key)) }
        }
        publishUi()
    }

    override fun onBackgroundChanged(backgrounded: Boolean) {
        isBackgrounded = backgrounded
        if (backgrounded) {
            hadActiveCallAtBackground = isActive || peers.values.any { it.pc != null } || sfu.holdsSession
            selfLastSpeakingAtMs = 0L
            applyOutputSuppression()
            // Match iOS: no background audio playback or focus hold while app is backgrounded.
            // Preserve permanentFocusLost across background/foreground so returning doesn't pause user music.
            releaseAudioFocus(resetPermanentLoss = false)
        } else {
            val hadCall = hadActiveCallAtBackground
            hadActiveCallAtBackground = false
            val hasOpenRoom = wanted || isActive || peers.values.any { it.pc != null } || sfu.holdsSession
            when (
                VoiceFocusPolicy.onForeground(
                    hadCallAtBackground = hadCall,
                    hasOpenRoom = hasOpenRoom,
                    permanentFocusLost = permanentFocusLost,
                    otherMusicActive = audioRouter.isOtherMusicActive(),
                    musicPausedByVoice = audioRouter.pausedMusic,
                )
            ) {
                VoiceFocusPolicy.ForegroundAction.CLEAR_PERMANENT_LOSS -> {
                    permanentFocusLost = false
                    hasAudioFocus = true
                    applyOutputSuppression()
                }
                VoiceFocusPolicy.ForegroundAction.ENTER_PERMANENT_LOSS -> {
                    permanentFocusLost = true
                    hasAudioFocus = false
                    sessionUnmuted = false
                    isSelfMuted = true
                    runCatching { localAudioTrack?.setEnabled(false) }
                    applyOutputSuppression()
                }
                VoiceFocusPolicy.ForegroundAction.RECLAIM_IF_CALL_ACTIVE -> {
                    if (peers.values.any { it.pc != null } || sfu.holdsSession) {
                        claimAudioFocus()
                    } else {
                        hasAudioFocus = true
                        applyOutputSuppression()
                    }
                }
                VoiceFocusPolicy.ForegroundAction.KEEP_SILENCED -> Unit
            }
        }
        sfu.onBackgroundChanged(backgrounded)
        publishUi()
    }

    override fun changeRoom(sfuTournamentId: String?) {
        roleNoneBlocked = false
        graceJob?.cancel()
        graceJob = null
        val clearSfuNotice = sfuTournamentId != null &&
            lastSfuNoticeTournamentId != null &&
            sfuTournamentId != lastSfuNoticeTournamentId
        if (sfuTournamentId != null) {
            lastSfuNoticeTournamentId = sfuTournamentId
            sfu.awaitRoster(SfuRoomKey(sfuTournamentId, gameId = null))
            // When sfuVoice is disabled and server runs VOICE_SFU=tournament, no mesh peers will arrive in the lobby;
            // tear down table voice and hide the mic until tournamentVoiceStatus / voicePeerList confirms mesh lobby voice (r3-voice-sfu-room-dead-mic).
            if ("sfuVoice" !in com.babonline.android.contract.SocketEvents.CLIENT_CAPS) {
                awaitingTournamentRoomSignal = true
                suspend()
            } else {
                awaitingTournamentRoomSignal = false
                closeAllPeers(releaseAudio = !sfu.holdsSession)
            }
        } else {
            awaitingTournamentRoomSignal = false
            sfu.meshOrGone("room change")
            closeAllPeers(releaseAudio = !sfu.holdsSession)
        }
        tournamentPeers.clear()
        pendingPeers.clear()
        pendingOffers.clear()
        pendingCandidates.clear()
        // r5-voice-sfu-notice-lost: keep tournamentSfuNotice across round tables (sfuTournamentId == null);
        // only clear it on shutdown(), SFU/mesh roster confirmation, or switching to a different tournament.
        store.updateVoice {
            it.copy(
                voiceFullNotice = null,
                voiceFullHint = null,
                tournamentSfuNotice = if (clearSfuNotice) null else it.tournamentSfuNotice,
            )
        }
        publishUi()
    }

    override fun enterWatch() {
        wanted = false
        roleNoneBlocked = false
        voiceSettingsGameId = null
        changeRoom()
        suspend()
    }

    override fun respectating(gameId: String) {
        if (sfu.needsRoster && sfu.room?.gameId == gameId) return
        shutdown()
    }

    override fun tableRejoined(tournamentId: String?, gameId: String?) {
        val tid = tournamentId ?: return
        val gid = gameId ?: return
        val key = SfuRoomKey(tid, gid)
        if (sfu.needsRoster && sfu.room == key) {
            sfu.awaitRoster(key)
        }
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
        closeAllPeers(releaseAudio = true)
        runCatching { localAudioTrack?.dispose() }
        localAudioTrack = null
        runCatching { audioSource?.dispose() }
        audioSource = null
        // Preserve permanentFocusLost across suspend (e.g. last peer leaving) so returning peers don't pause music (r5-voice-focus-reset).
        releaseAudioFocus(resetPermanentLoss = false)
        publishUi()
    }

    override fun shutdown() {
        wanted = false
        roleNoneBlocked = false
        // A microphone prompt still open belongs to the voice that just ended: its answer must not unmute anything
        // later, and the mic must work if no answer ever comes.
        micRequestInFlight = false
        unmuteAfterPrompt = false
        awaitingTournamentRoomSignal = false
        lastSfuNoticeTournamentId = null
        voiceSettingsGameId = null
        tournamentPeers.clear()
        pendingPeers.clear()
        pendingOffers.clear()
        pendingCandidates.clear()
        sfu.leave("voice shutdown")
        sfu.forgetRoom()
        iceStore.clear()
        suspend()
        // Clear permanentFocusLost once no room is open so stopping music later allows the next table/lobby to start
        // normally. Still on a room's screen this is a restore (a spectator's rejoin) or the first step of leaving:
        // the restored voice must not stop the music the player chose, and leaving shuts down again on its screen.
        val leaving = store.connection.value.updateRequired != null || store.screen.value !in ROOM_SCREENS
        releaseAudioFocus(resetPermanentLoss = leaving)
        if (leaving) {
            // A restore can also run while away: music started there must still win on return.
            hadActiveCallAtBackground = false
            audioRouter.forgetPausedMusic()
        }
        store.updateVoice { it.copy(voiceFullNotice = null, voiceFullHint = null, tournamentSfuNotice = null) }
    }

    fun destroy() {
        shutdown()
        if (networkCallbackRegistered) {
            networkCallbackRegistered = false
            runCatching {
                val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                cm?.unregisterNetworkCallback(networkCallback)
            }
        }
        runCatching { factory?.dispose() }
        factory = null
    }

    override fun forgetSessionOnSignOut() {
        sessionUnmuted = false
        permanentFocusLost = false
        hasAudioFocus = true
        savedVolumes.clear()
        savedMutes.clear()
        sameRoom = null
        shutdown()
    }

    private fun closePeer(socketId: String, keepEntry: Boolean) {
        val entry = if (keepEntry) peers[socketId] else peers.remove(socketId)
        entry?.connectTimer?.cancel()
        entry?.waitRestartTimer?.cancel()
        entry?.rekeyVerifyJob?.cancel()
        disposePc(entry?.pc)
        entry?.pc = null
        entry?.remoteAudioTrack = null
        entry?.remoteReceiver = null
        statsInFlight.remove(socketId)
        if (peers.values.none { it.pc != null } && !sfu.holdsSession) {
            releaseAudioJob?.cancel()
            releaseAudioJob = scope.launch {
                delay(50L)
                if (peers.values.none { it.pc != null } && !sfu.holdsSession) {
                    releaseAudioFocus()
                }
            }
        }
        publishUi()
    }

    private fun closeAllPeers(releaseAudio: Boolean = true) {
        peers.values.forEach { entry ->
            entry.connectTimer?.cancel()
            entry.waitRestartTimer?.cancel()
            entry.rekeyVerifyJob?.cancel()
            disposePc(entry.pc)
        }
        peers.clear()
        statsInFlight.clear()
        if (releaseAudio && !sfu.holdsSession) {
            releaseAudioFocus()
        }
    }

    private fun startSpeakingPoll() {
        speakingPollJob?.cancel()
        speakingPollJob = scope.launch {
            while (isActive) {
                // Slow stats poll to 200ms past 8 mesh peers OR past 8 SFU pulls (r5-sfu-stats-rate)
                val intervalMs = if (peers.size > 8 || sfu.pulledUsernames().size > 8) 200L else 100L
                pollSpeakingLevels()
                delay(intervalMs)
                publishUi()
            }
        }
    }

    private fun pollSpeakingLevels() {
        val snapshot = peers.values.toList()
        val lowestEntry = snapshot.minByOrNull { it.socketId }

        for (entry in snapshot) {
            val pc = entry.pc ?: continue
            if (!statsInFlight.add(entry.socketId)) continue
            val receiver = entry.remoteReceiver
            if (receiver != null && entry != lowestEntry) {
                // Receiver-scoped stats avoid fetching full PeerConnection reports per peer.
                runCatching {
                    pc.getStats(receiver) { report ->
                        scope.launch {
                            statsInFlight.remove(entry.socketId)
                            var remoteLevel = 0.0
                            for (stat in report.statsMap.values) {
                                val kind = stat.members["kind"] as? String ?: stat.members["mediaType"] as? String
                                if (kind != "audio") continue
                                val level = (stat.members["audioLevel"] as? Number)?.toDouble() ?: continue
                                if (stat.type == "inbound-rtp" && level > remoteLevel) remoteLevel = level
                            }
                            if (remoteLevel >= SPEAKING_THRESHOLD) {
                                entry.lastSpeakingAtMs = SystemClock.elapsedRealtime()
                            }
                        }
                    }
                }.onFailure { statsInFlight.remove(entry.socketId) }
            } else {
                // Only one call (lowestEntry) queries full stats when needed for local media-source self-level.
                runCatching {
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
                        }
                    }
                }.onFailure { statsInFlight.remove(entry.socketId) }
            }
        }
        if ((snapshot.isEmpty() && !sfu.holdsSession) || isSelfMuted || isBackgrounded) {
            selfLastSpeakingAtMs = 0L
        }

        // SFU downlink stall + speaking levels (batched into the tick's single publishUi)
        if (sfu.holdsSession) {
            sfu.pollStats(
                onPeerAudioLevel = { uname, level ->
                    if (level >= SPEAKING_THRESHOLD) {
                        sfuLastSpeakingAtMs[uname] = SystemClock.elapsedRealtime()
                    }
                },
                onSelfAudioLevel = { level ->
                    if (!isSelfMuted && !isBackgrounded && level >= SPEAKING_THRESHOLD) {
                        selfLastSpeakingAtMs = SystemClock.elapsedRealtime()
                    } else if (isSelfMuted || isBackgrounded) {
                        selfLastSpeakingAtMs = 0L
                    }
                },
            )
        }
    }

    private fun isSpectatorUsername(username: String): Boolean {
        val table = store.table.value
        return table.spectators.any { it.username.equals(username, ignoreCase = true) }
    }

    private fun publishUi(now: Long = SystemClock.elapsedRealtime()) {
        val same = sameRoom
        val sameRoomAvailable = same?.available == true
        val isSame = { u: String -> same?.isSameRoom(u) == true }
        // only for a name the server knows in my room, or someone grouped (never a "Player" fallback)
        val sameRoomButton = { u: String -> sameRoomAvailable && (same?.inRoom(u) == true || isSame(u)) }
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
                isSameRoom = isSame(e.username),
                sameRoomCapable = same?.capableOf(e.username),
                sameRoomButton = sameRoomButton(e.username),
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
                    isSpectator = sfu.room?.gameId != null && isSpectatorUsername(uname),
                    isSpeaking = (now - lastSpeak) < SPEAKING_HOLD_MS,
                    isMuted = savedMutes[key] ?: false,
                    volume = savedVolumes[key] ?: 1.0f,
                    isUnavailable = false,
                    isSameRoom = isSame(uname),
                    sameRoomCapable = same?.capableOf(uname),
                    sameRoomButton = sameRoomButton(uname),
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
                // Only show the mic button when a voice session is actually running (real human company / peers, r4-voice-1).
                isActive = isActive && !awaitingTournamentRoomSignal,
                isSelfMuted = isSelfMuted,
                isListenOnly = micPermissionDenied,
                isSelfSpeaking = selfSpeaking,
                isFocusLost = permanentFocusLost && !hasAudioFocus,
                peers = peerUi,
                sameRoomAvailable = sameRoomAvailable,
            )
        }
        if (BuildConfig.DEBUG) logPlaybackProbe()
    }

    private var lastPlaybackProbe: String? = null

    /**
     * Debug builds only: one logcat line (tag `BabVoiceProbe`) each time what plays here changes, so a live check
     * reads playback from state, never by listening: per call its ICE state and whether the remote track is
     * enabled, per SFU pull the same, plus the Same room group as applied.
     */
    private fun logPlaybackProbe() {
        runCatching {
            if (!Log.isLoggable(PROBE_TAG, Log.INFO)) return
            val same = sameRoom
            val mesh = peers.values.sortedBy { it.username.lowercase() }.joinToString(",") { e ->
                val track = e.remoteAudioTrack
                val on = track?.let { t -> runCatching { t.enabled() }.getOrNull() }
                "{\"u\":${JSONObject.quote(e.username)},\"ice\":\"${e.pc?.iceConnectionState()}\",\"track\":${track != null}," +
                    "\"enabled\":$on,\"same\":${same?.isSameRoom(e.username) == true}}"
            }
            val pulls = sfuTracks.entries.sortedBy { it.key.lowercase() }.joinToString(",") { (u, t) ->
                "{\"u\":${JSONObject.quote(u)},\"enabled\":${runCatching { t.enabled() }.getOrNull()}," +
                    "\"same\":${same?.isSameRoom(u) == true}}"
            }
            val line = "{\"mesh\":[$mesh],\"sfu\":[$pulls],\"available\":${same?.available == true}," +
                "\"focus\":$hasAudioFocus,\"bg\":$isBackgrounded}"
            if (line != lastPlaybackProbe) {
                lastPlaybackProbe = line
                Log.i(PROBE_TAG, line)
            }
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
        private const val PROBE_TAG = "BabVoiceProbe"
        private val ROOM_SCREENS = setOf(AppScreen.GAME_LOBBY, AppScreen.TOURNAMENT_LOBBY, AppScreen.GAME)
    }
}

/**
 * Pure audio-focus decision logic for foreground transitions (M12 / r5-voice-focus-reset / r6-sfu-focus-cold).
 *
 * - Never enters permanent focus loss on cold start or when no voice session was open at background.
 * - Enters permanent focus loss when returning to an active call/session while another app is playing music the user
 *   started while away. Music our own claim had paused resumes by itself when the background gives focus back: that
 *   is no choice of the user's, so voice takes focus again.
 * - Clears permanent focus loss once no voice room is open so future rooms do not start silenced after music stops.
 */
internal object VoiceFocusPolicy {
    enum class ForegroundAction {
        CLEAR_PERMANENT_LOSS,
        ENTER_PERMANENT_LOSS,
        RECLAIM_IF_CALL_ACTIVE,
        KEEP_SILENCED,
    }

    fun onForeground(
        hadCallAtBackground: Boolean,
        hasOpenRoom: Boolean,
        permanentFocusLost: Boolean,
        otherMusicActive: Boolean,
        musicPausedByVoice: Boolean,
    ): ForegroundAction = when {
        !hasOpenRoom -> ForegroundAction.CLEAR_PERMANENT_LOSS
        !permanentFocusLost && hadCallAtBackground && otherMusicActive && !musicPausedByVoice ->
            ForegroundAction.ENTER_PERMANENT_LOSS
        !permanentFocusLost -> ForegroundAction.RECLAIM_IF_CALL_ACTIVE
        else -> ForegroundAction.KEEP_SILENCED
    }
}
