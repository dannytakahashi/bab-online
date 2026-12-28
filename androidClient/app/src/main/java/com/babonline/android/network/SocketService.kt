package com.babonline.android.network

import android.os.SystemClock
import com.babonline.android.BuildConfig
import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.*
import com.babonline.android.platform.CredentialStorage
import com.babonline.android.platform.HapticManager
import com.babonline.android.platform.SoundManager
import com.babonline.android.platform.StoredUpdateRequired
import com.babonline.android.platform.TurnCueKey
import com.babonline.android.push.NewGameTapRouter
import com.babonline.android.push.PushRegistrationController
import com.babonline.android.store.*
import com.babonline.android.voice.SfuPolicy
import com.babonline.android.voice.SfuRoomKey
import com.babonline.android.voice.VoiceCompany
import com.babonline.android.voice.SameRoomSync
import com.babonline.android.voice.VoiceController
import io.socket.client.IO
import io.socket.client.Socket
import io.socket.engineio.client.EngineIOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.OkHttpClient
import org.json.JSONArray
import org.json.JSONObject
import java.io.EOFException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.URI
import java.net.UnknownHostException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLException

/**
 * Full Socket.IO v4 client and application controller for BAB Online.
 * Mirrors iOS `SocketService`, `EventRouter`, `AuthSocketHandler`, `LobbySocketHandler`,
 * `GameSocketHandler`, `TournamentSocketHandler`, `ProfileSocketHandler`, `AdminApi`, and `LobbyReturn`.
 */
class SocketService(
    private val scope: CoroutineScope,
    val store: BabAppStore,
    private val credentials: CredentialStorage,
    val sound: SoundManager? = null,
    val haptics: HapticManager? = null,
    private val nowElapsedMs: () -> Long = { SystemClock.elapsedRealtime() },
    private val socketFactory: (() -> SocketTransport)? = null,
    private val appVersionCode: Int = BuildConfig.VERSION_CODE,
) {
    var voice: VoiceController? = null
    private val isUpdateGated: Boolean get() = store.connection.value.updateRequired != null

    /** Push notification lifecycle callbacks wired by [BabApplication] (or tests). */
    var onSignedInConnectPush: (() -> Unit)? = null
    var onPushDeviceAck: ((on: Boolean, refused: String?, caps: Set<String>) -> Unit)? = null
    var onTestPushResult: ((JSONObject) -> Unit)? = null
    var unregisterPushBeforeSessionEnd: (() -> Boolean)? = null
    var onForcedLogoutPush: (() -> Unit)? = null
    private var pendingTapSettleJob: Job? = null

    /** Tap routing for "new game" push notifications (launch extras `kind=newGame`, `lobbyId`). */
    val newGameTapRouter = NewGameTapRouter(
        nowElapsedMs = nowElapsedMs,
        onJoinLobby = { lobbyId -> joinLobby(lobbyId) },
        onShowNotOpen = { message -> store.showToast(message, isError = false) },
        onShowAlreadyStarted = { message, watchGameId ->
            val action = watchGameId?.let { gid ->
                ToastAction(label = "Watch") { joinAsSpectator(gid) }
            }
            store.showToast(message, isError = false, action = action)
        },
    )

    /** Same room (docs/claude/voice.md): lives as long as the app, reset at sign-out. */
    val sameRoom = SameRoomSync(
        scope = scope,
        store = store,
        emit = { event, payload -> emit(event, payload) },
        socketId = { socket?.id },
        isConnected = { socket?.connected() == true && store.connection.value.isConnected && !isUpdateGated },
        voiceRunning = { store.voice.value.isActive },
        applyToVoice = { view -> voice?.setSameRoom(view) },
        now = nowElapsedMs,
    )

    init {
        // Hints wait for voice: shown once it runs, dropped when it stops.
        scope.launch {
            store.voice.map { it.isActive }.distinctUntilChanged().drop(1).collect { running ->
                sameRoom.onVoiceRunningChanged(running)
            }
        }
    }
    val errorReporter = ErrorReporter(
        credentialStore = credentials,
        emitError = { emit(SocketEvents.Client.CLIENT_ERROR, it) },
        isConnected = { store.connection.value.isConnected && !isUpdateGated },
    )

    private var okHttpClient: OkHttpClient? = null
    internal fun buildOkHttpClient(): OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(35, TimeUnit.SECONDS)
        .pingInterval(15, TimeUnit.SECONDS)
        .addInterceptor { chain ->
            val req = chain.request().newBuilder()
                .header("User-Agent", ServerConfig.userAgent)
                .build()
            chain.proceed(req)
        }
        .build()

    internal fun createSocketOptions(http: OkHttpClient): IO.Options = IO.Options().apply {
        reconnection = true
        reconnectionAttempts = Int.MAX_VALUE
        reconnectionDelay = 1000
        reconnectionDelayMax = 5000
        timeout = 10_000
        transports = arrayOf("polling", "websocket")
        callFactory = http
        webSocketFactory = GracefulCloseWebSocketFactory(http)
    }

    private var socket: SocketTransport? = null
    private var connectionsOpened: Int = 0
    private var connectStartedAtElapsedMs: Long = 0L
    private val seqGate = SeqGate<JSONObject>()

    // Watchdogs & reconnect state
    private var restoreWatchdogJob: Job? = null
    private var restoreWatchdogWaitMs: Long = 5_000L
    private var restoreRetryJob: Job? = null
    private var restoreRetrySocketId: String? = null
    private var restoreRetryWaitMs: Long = 1_000L
    private var shutdownReconnectJob: Job? = null
    private var rejoinWatchdogJob: Job? = null
    private var fgProbeJob: Job? = null
    private var fgProbeRequestId: String? = null
    private var fgProbeCounter = AtomicInteger(0)
    private var acceptGateJob: Job? = null
    private var connectionAccepted: Boolean = false
    private var ackTimeoutJob: Job? = null
    private var takeBackTimeoutJob: Job? = null
    private var ackCounter = AtomicInteger(0)
    private var lobbyRejoinTimeoutJob: Job? = null
    private var tournamentRejoinTimeoutJob: Job? = null
    private var lobbyReturnFallbackJob: Job? = null
    private var deleteAccountTimeoutJob: Job? = null
    private var signOutFlushJob: Job? = null
    private var pendingSignOutPushAck: CompletableDeferred<Unit>? = null
    private var searchDebounceJob: Job? = null
    private var searchTimeoutJob: Job? = null
    private val restartNotice = RestartNoticeTracker()
    private var abandonedLobbyRejoinId: String? = null
    private var abandonedTournamentRejoinId: String? = null
    private var pendingSpectateRejoinGameId: String? = null
    private var voiceFullNotifiedGameId: String? = null
    private var voiceRoleNoneGameId: String? = null

    // Over-the-shoulder watch choices & auto-watch tracking per gameId (iOS Shoulder.swift)
    private val watchChoices = mutableMapOf<String, Int?>() // absent = auto; null = Table view; Int = seat
    private val watchSelectedByGame = mutableMapOf<String, Int>()
    private val watchOwnSeatByGame = mutableMapOf<String, Int>()
    private val welcomeLoggedGameIds = mutableSetOf<String>()

    // SignIn & ChangePassword AsTypedRetry
    private var pendingSignInRawPassword: String? = null
    private var pendingSignInUsername: String? = null
    private var pendingChangePwCurrentRaw: String? = null
    private var pendingChangePwNext: String? = null

    // Admin request matching
    private val adminReqCounter = AtomicInteger(0)
    private val pendingAdminCalls = mutableMapOf<String, CompletableDeferred<JSONObject>>()

    // Log drawer open state (used for unread counter)
    @Volatile var isGameLogOpen: Boolean = false

    // Background keep-alive tracking
    private var backgroundedAtElapsedMs: Long? = null

    val currentSocketId: String? get() = socket?.id
    internal val activeOkHttpClient: OkHttpClient? get() = okHttpClient

    init {
        store.gameHistory.sendList = { before ->
            val payload = JSONObject().apply {
                if (before != null) put("before", before)
            }
            emit(SocketEvents.Client.GET_GAME_HISTORY, payload)
        }
        store.gameHistory.sendDetail = { gameId ->
            emit(SocketEvents.Client.GET_GAME_DETAIL, JSONObject().put("gameId", gameId))
        }
        store.gameHistory.isReady = {
            val c = store.connection.value
            c.isConnected && c.isSessionReady
        }
        store.gameHistory.schedule = { delayMs, block ->
            val job = scope.launch {
                delay(delayMs)
                block()
            }
            val cancel: () -> Unit = { job.cancel() }
            cancel
        }
        // Upgrade Gate rule 7: restore persisted update notice on cold start if same versionCode,
        // or delete it once a newer build is installed.
        credentials.loadUpdateRequired()?.let { saved ->
            if (saved.versionCode == appVersionCode) {
                val notice = UpdateRequiredNotice.sanitize(saved.message, saved.url, appVersionCode)
                store.updateConnection { it.copy(updateRequired = notice) }
                store.clearNonUpdateAlerts()
            } else {
                credentials.saveUpdateRequired(null)
            }
        }
    }

    fun connect() {
        if (socket != null) return
        buildNewSocket()
    }

    fun forceReconnect() {
        retireSocket()
        store.updateConnection {
            it.copy(
                isConnected = false,
                isSessionReady = false,
                isForegroundProbing = false,
            )
        }
        buildNewSocket()
    }

    fun disconnect() {
        retireSocket()
        cancelAllWatchdogs()
        restoreWatchdogWaitMs = 5_000L
        restoreRetryWaitMs = 1_000L
        store.updateConnection {
            it.copy(
                isConnected = false,
                isSessionReady = false,
                isForegroundProbing = false,
            )
        }
    }

    private fun retireSocket() {
        fgProbeJob?.cancel()
        fgProbeJob = null
        fgProbeRequestId = null
        signOutFlushJob?.cancel()
        signOutFlushJob = null
        pendingSignOutPushAck?.complete(Unit)
        pendingSignOutPushAck = null
        acceptGateJob?.cancel()
        acceptGateJob = null
        connectionAccepted = false
        restoreWatchdogJob?.cancel()
        restoreWatchdogJob = null
        shutdownReconnectJob?.cancel()
        shutdownReconnectJob = null
        rejoinWatchdogJob?.cancel()
        rejoinWatchdogJob = null
        stopRestoreRetry()
        sound?.syncBidClock(null, "retire")
        voice?.onSocketConnectedChanged(false)
        failPendingAdminCalls("offline", "Connection lost")
        val old = socket
        socket = null
        if (old != null) {
            old.off()
            old.disconnect()
            old.close()
        }
        // Retire the previous OkHttpClient off the main thread: closing an idle TLS socket in
        // connectionPool.evictAll() writes to the network and throws NetworkOnMainThreadException on HTTPS (B1).
        // Building a fresh OkHttpClient per socket also prevents hung HTTP/2 connections from being reused (M4).
        val oldHttp = okHttpClient
        okHttpClient = null
        if (oldHttp != null) {
            retireHttpClient(oldHttp)
        }
    }

    internal var onRetireHttpThreadForTest: ((Thread) -> Unit)? = null

    internal fun retireHttpClient(oldHttp: OkHttpClient, onEvict: () -> Unit = { oldHttp.connectionPool.evictAll() }) {
        oldHttp.dispatcher.cancelAll()
        oldHttp.dispatcher.executorService.execute {
            onRetireHttpThreadForTest?.invoke(Thread.currentThread())
            runCatching { onEvict() }
            runCatching { oldHttp.dispatcher.executorService.shutdown() }
        }
    }

    private fun stopRestoreRetry() {
        restoreRetryJob?.cancel()
        restoreRetryJob = null
        restoreRetrySocketId = null
    }

    private fun failPendingAdminCalls(error: String, message: String) {
        if (pendingAdminCalls.isEmpty()) return
        val reply = JSONObject().put("ok", false).put("error", error).put("message", message)
        pendingAdminCalls.values.forEach { it.complete(reply) }
        pendingAdminCalls.clear()
    }

    private fun buildNewSocket() {
        connectionsOpened += 1
        connectStartedAtElapsedMs = nowElapsedMs()
        val connGen = connectionsOpened
        val s: SocketTransport = socketFactory?.invoke() ?: run {
            val http = buildOkHttpClient().also { okHttpClient = it }
            val opts = createSocketOptions(http)
            SocketIoTransport(IO.socket(URI.create(ServerConfig.baseUrl), opts))
        }
        socket = s
        registerListeners(s, connGen)
        s.connect()
    }

    private fun cancelAllWatchdogs() {
        restoreWatchdogJob?.cancel()
        restoreRetryJob?.cancel()
        shutdownReconnectJob?.cancel()
        rejoinWatchdogJob?.cancel()
        fgProbeJob?.cancel()
        ackTimeoutJob?.cancel()
        clearTakeBack()
        lobbyRejoinTimeoutJob?.cancel()
        tournamentRejoinTimeoutJob?.cancel()
        lobbyReturnFallbackJob?.cancel()
        pendingTapSettleJob?.cancel()
        pendingTapSettleJob = null
    }

    // ---------- Foreground / Background Presence ----------

    fun onEnterBackground() {
        backgroundedAtElapsedMs = nowElapsedMs()
        fgProbeJob?.cancel()
        fgProbeJob = null
        fgProbeRequestId = null
        store.updateConnection { it.copy(isForegroundProbing = false) }
        sound?.onForegroundChanged(false, store.table.value.bidClock)
        haptics?.isForeground = false
        voice?.onBackgroundChanged(true)
    }

    fun onEnterForeground() {
        val bgAt = backgroundedAtElapsedMs
        backgroundedAtElapsedMs = null
        // A bid clock left over from the table must not start its tune under the update screen.
        sound?.onForegroundChanged(true, store.table.value.bidClock.takeUnless { isUpdateGated })
        haptics?.isForeground = true
        voice?.onBackgroundChanged(false)

        // First ON_START on cold launch: connect() was just initiated by MainActivity.onCreate().
        if (bgAt == null) {
            schedulePendingTapCheck()
            return
        }

        val elapsedBg = nowElapsedMs() - bgAt
        val conn = store.connection.value
        val s = socket

        // Upgrade Gate rule 5: while gated, stay on the one connected socket; only reconnect if socket is down.
        if (isUpdateGated) {
            if (s == null || !s.connected()) {
                forceReconnect()
            }
            return
        }

        if (elapsedBg < 25_000L) {
            // Within keep-alive window: only rebuild if not connected and no fresh attempt is in flight.
            val freshAttemptInFlight = s != null && (nowElapsedMs() - connectStartedAtElapsedMs) < 10_000L
            if ((s == null || !s.connected() || !conn.isConnected) && !freshAttemptInFlight) {
                forceReconnect()
            } else {
                schedulePendingTapCheck()
            }
            return
        }

        // Past keep-alive window: probe liveness if connected & session ready, else rebuild immediately
        if (s == null || !s.connected() || !conn.isConnected || !conn.isSessionReady) {
            forceReconnect()
            return
        }

        val probeId = "fg-${fgProbeCounter.incrementAndGet()}"
        fgProbeRequestId = probeId
        pendingTapSettleJob?.cancel()
        pendingTapSettleJob = null
        store.updateConnection { it.copy(isForegroundProbing = true) }
        emit(
            SocketEvents.Client.REQUEST_SNAPSHOT,
            JSONObject().apply {
                put("requestId", probeId)
                put("log", false)
                put("customPics", false)
            },
        )
        fgProbeJob?.cancel()
        fgProbeJob = scope.launch {
            delay(1_500L)
            if (fgProbeRequestId == probeId) {
                fgProbeRequestId = null
                forceReconnect()
            }
        }
    }

    // ---------- Socket Listeners ----------

    private fun registerListeners(s: SocketTransport, connGen: Int) {
        s.on(Socket.EVENT_CONNECT) {
            scope.launch {
                if (connGen != connectionsOpened) return@launch
                shutdownReconnectJob?.cancel()
                shutdownReconnectJob = null
                acceptGateJob?.cancel()
                acceptGateJob = null
                connectionAccepted = false
                val gated = isUpdateGated
                val wasDisconnected = !gated && !store.connection.value.isConnected && store.auth.value.isSignedIn
                restartNotice.onReconnected()
                store.updateConnection {
                    it.copy(
                        isConnected = true,
                        isSessionReady = false,
                        isForegroundProbing = false,
                        serverShuttingDown = false,
                        justReconnected = wasDisconnected,
                    )
                }
                if (!gated) {
                    voice?.onSocketConnectedChanged(true)
                }
                if (wasDisconnected) {
                    launch {
                        delay(2_000L)
                        store.updateConnection { it.copy(justReconnected = false) }
                    }
                }
                // 1. Always send clientHello first
                emit(SocketEvents.Client.CLIENT_HELLO, SocketEvents.buildClientHelloPayload())

                // 2. Restore saved session if present; if signed in with no recoverable token, return cleanly to Sign In
                restoreSavedSession(connGen)
                // 3. Upgrade Gate rules 8 & 11: hold crash report flush until the connection is accepted
                // (restoreSessionResponse, auth success, or 10s connected without updateRequired).
                acceptGateJob = scope.launch {
                    delay(10_000L)
                    if (connGen == connectionsOpened && store.connection.value.isConnected) {
                        val wasGated = isUpdateGated
                        markConnectionAccepted(connGen)
                        // Still gated here means this connection's restoreSession was never answered, and it
                        // was sent without a watchdog: start over as on an ordinary connect.
                        if (wasGated) restoreSavedSession(connGen)
                    }
                }
            }
        }

        s.on(Socket.EVENT_DISCONNECT) {
            scope.launch {
                if (connGen != connectionsOpened) return@launch
                fgProbeJob?.cancel()
                fgProbeRequestId = null
                acceptGateJob?.cancel()
                acceptGateJob = null
                connectionAccepted = false
                restoreWatchdogJob?.cancel()
                shutdownReconnectJob?.cancel()
                shutdownReconnectJob = null
                rejoinWatchdogJob?.cancel()
                rejoinWatchdogJob = null
                stopRestoreRetry()
                // A held /active is gone with the socket: the button is live again after the reconnect
                clearTakeBack()
                sound?.syncBidClock(null, "disconnect")
                store.updateConnection {
                    it.copy(isConnected = false, isSessionReady = false, isForegroundProbing = false)
                }
                voice?.onSocketConnectedChanged(false)
                sameRoom.onDisconnected()
                newGameTapRouter.onDisconnected()
                failPendingAdminCalls("offline", "Connection lost")
            }
        }

        s.on(Socket.EVENT_CONNECT_ERROR) { args ->
            scope.launch {
                if (connGen != connectionsOpened) return@launch
                val detail = classifyConnectError(args.firstOrNull()) ?: return@launch
                errorReporter.report("socket", detail, page = store.screen.value.name.lowercase())
            }
        }

        // Auth & System
        onJson(s, connGen, SocketEvents.Server.SIGN_IN_RESPONSE) { handleSignInResponse(it, connGen) }
        onJson(s, connGen, SocketEvents.Server.SIGN_UP_RESPONSE) { handleSignUpResponse(it, connGen) }
        onJson(s, connGen, SocketEvents.Server.RESTORE_SESSION_RESPONSE) { handleRestoreSessionResponse(it, connGen) }
        onAny(s, connGen, SocketEvents.Server.FORCE_LOGOUT) { handleForceLogout() }
        onJson(s, connGen, SocketEvents.Server.SESSION_SUPERSEDED) { handleSessionSuperseded(it) }
        onJson(s, connGen, SocketEvents.Server.DELETE_ACCOUNT_RESPONSE) { handleDeleteAccountResponse(it) }
        onJson(s, connGen, SocketEvents.Server.CHANGE_PASSWORD_RESPONSE) { handleChangePasswordResponse(it) }
        onJson(s, connGen, SocketEvents.Server.UPDATE_REQUIRED) { obj ->
            // Upgrade Gate rules 2, 3, 5, 6, 7, 10: cancel watchdogs, stop voice/sound/haptics at once,
            // sanitize & persist notice outside token store, and suppress all other alerts/banners.
            acceptGateJob?.cancel()
            acceptGateJob = null
            cancelAllWatchdogs()
            stopRestoreRetry()
            fgProbeRequestId = null
            voice?.shutdown()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            haptics?.resetTurnCueHistory()
            val rawMsg = if (obj.has("message") && !obj.isNull("message")) obj.opt("message") else null
            val rawUrl = if (obj.has("url") && !obj.isNull("url")) obj.opt("url") else null
            val notice = UpdateRequiredNotice.sanitize(rawMsg, rawUrl, appVersionCode)
            credentials.saveUpdateRequired(StoredUpdateRequired(notice.message, notice.url, appVersionCode))
            store.updateConnection {
                it.copy(
                    updateRequired = notice,
                    serverShuttingDown = false,
                    isForegroundProbing = false,
                    justReconnected = false,
                )
            }
            newGameTapRouter.clearAll()
            store.clearNonUpdateAlerts()
        }
        onJson(s, connGen, SocketEvents.Server.SERVER_SHUTDOWN) {
            if (isUpdateGated) return@onJson
            val table = store.table.value
            val tourn = store.tournament.value
            val place = RestartNoticeTracker.placeFor(
                screen = store.screen.value,
                isPureSpectator = table.isPureSpectator,
                phase = table.phase,
                inTournament = table.tournamentId != null ||
                    (store.screen.value == AppScreen.TOURNAMENT_LOBBY && tourn.tournamentId != null),
                tournamentComplete = tourn.phase == "complete",
            )
            restartNotice.shutdown(place, nowElapsedMs())
            store.updateConnection { it.copy(serverShuttingDown = true) }
            // Second line of defense behind onClosing (M1): if still connected 8s after serverShutdown, force reconnect.
            shutdownReconnectJob?.cancel()
            shutdownReconnectJob = scope.launch {
                delay(8_000L)
                if (connGen == connectionsOpened && store.connection.value.isConnected) {
                    forceReconnect()
                }
            }
        }
        onJson(s, connGen, SocketEvents.Server.SERVER_ERROR) { handleServerError(it) }

        // Safety
        onJson(s, connGen, SocketEvents.Server.REPORT_USER_RESPONSE) { obj ->
            val ok = obj.optBoolean("success", false)
            val msg = obj.optString("message", if (ok) "Report submitted. Thank you." else "Failed to submit report.")
            store.updateSafety { it.copy(feedbackMessage = msg) }
        }
        onJson(s, connGen, SocketEvents.Server.BLOCK_LIST_UPDATED) { obj ->
            val ok = obj.optBoolean("success", false)
            if (ok) {
                val arr = obj.optJSONArray("blockedUsers")
                val set = if (arr != null) (0 until arr.length()).map { arr.optString(it, "") }.filter { it.isNotEmpty() }.toSet() else emptySet()
                val silent = obj.optBoolean("silent", false)
                store.updateSafety {
                    it.copy(
                        blockedUsers = set,
                        feedbackMessage = if (silent) it.feedbackMessage else "Block list updated.",
                    )
                }
            } else {
                store.updateSafety { it.copy(feedbackMessage = obj.optString("message", "Could not update block list.")) }
            }
        }

        // Main Room
        onJson(s, connGen, SocketEvents.Server.MAIN_ROOM_JOINED) { handleMainRoomJoined(it) }
        onJson(s, connGen, SocketEvents.Server.MAIN_ROOM_MESSAGE) { obj ->
            val line = SocketParsers.parseChatLine(obj) ?: return@onJson
            store.updateMainRoom { it.copy(messages = (it.messages + line).takeLast(200)) }
        }
        onJson(s, connGen, SocketEvents.Server.MAIN_ROOM_PLAYER_JOINED) { handleOnlineUsersUpdate(it) }
        onJson(s, connGen, SocketEvents.Server.MAIN_ROOM_PLAYER_LEFT) { handleOnlineUsersUpdate(it) }
        onJson(s, connGen, SocketEvents.Server.LOBBIES_UPDATED) { handleLobbiesUpdated(it) }

        // Lobby
        onJson(s, connGen, SocketEvents.Server.LOBBY_CREATED) { handleLobbyCreated(it) }
        onJson(s, connGen, SocketEvents.Server.LOBBY_RETURN) { handleLobbyReturn(it) }
        onJson(s, connGen, SocketEvents.Server.LOBBY_PLAYER_JOINED) { handleLobbyUpdate(it) }
        onJson(s, connGen, SocketEvents.Server.LOBBY_PLAYER_LEFT) { handleLobbyUpdate(it) }
        onJson(s, connGen, SocketEvents.Server.PLAYER_READY_UPDATE) { handleLobbyUpdate(it) }
        onJson(s, connGen, SocketEvents.Server.LOBBY_MESSAGE) { obj ->
            val line = SocketParsers.parseChatLine(obj) ?: return@onJson
            store.updateLobby { it.copy(messages = (it.messages + line).takeLast(200)) }
        }
        onAny(s, connGen, SocketEvents.Server.LEFT_LOBBY) { handleLeftLobby() }
        onJson(s, connGen, SocketEvents.Server.ALL_PLAYERS_READY) { obj ->
            val gid = obj.optString("gameId", "")
            val mode = GameMode.fromWire(obj.optString("mode", "classic"))
            seqGate.reset()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            haptics?.resetTurnCueHistory()
            store.updateTable { prev ->
                // Preserve tournament context when `allPlayersReady` follows `tournamentGameAssignment`
                // for the same game (server sends them in that order on every tournament round start).
                val keepTournament = gid.isNotEmpty() && prev.gameId == gid && prev.tournamentId != null
                if (!keepTournament) {
                    // Entering a casual game: clear any stale tournament state so restarts never misreport a tournament ending (r5-net-2).
                    store.updateTournament { TournamentState() }
                }
                TableState(
                    gameId = gid.ifEmpty { null },
                    mode = mode,
                    viewerRole = "entrant",
                    tournamentId = if (keepTournament) prev.tournamentId else null,
                    tournamentName = if (keepTournament) prev.tournamentName else null,
                    tournamentRound = if (keepTournament) prev.tournamentRound else null,
                    tournamentTotalRounds = if (keepTournament) prev.tournamentTotalRounds else null,
                )
            }
            store.updateLobby { LobbyState(carriesVoice = true) }
            store.setScreen(AppScreen.GAME)
            refreshVoiceCompany()
        }

        // Snapshot carriers & unsequenced table events
        onJson(s, connGen, SocketEvents.Server.REJOIN_SUCCESS) { handleSnapshotCarrier(it, isRejoin = true) }
        onJson(s, connGen, SocketEvents.Server.RESTORE_PLAYER_STATE) { handleSnapshotCarrier(it, isRejoin = true) }
        onJson(s, connGen, SocketEvents.Server.ACTION_REJECTED) { handleActionRejected(it) }
        onJson(s, connGen, SocketEvents.Server.STATE_SNAPSHOT) { handleStateSnapshot(it) }
        onJson(s, connGen, SocketEvents.Server.REJOIN_FAILED) { obj ->
            rejoinWatchdogJob?.cancel()
            rejoinWatchdogJob = null
            val reason = obj.optString("reason", "Could not rejoin game.")
            // Only ignore duplicate-rejoin refusals ("Already connected") when already seated at the live table.
            // Real losses ("Game no longer exists", "Not a player in this game") must still surface restart alerts and leave.
            if (store.screen.value == AppScreen.GAME &&
                store.table.value.gameId != null &&
                reason.equals("Already connected", ignoreCase = true)
            ) {
                return@onJson
            }
            val tableTid = store.table.value.tournamentId
            val isTournamentRestore = store.table.value.gameId == null &&
                store.screen.value == AppScreen.TOURNAMENT_LOBBY &&
                store.tournament.value.tournamentId != null
            val tid = tableTid ?: if (isTournamentRestore) store.tournament.value.tournamentId else null
            if (tid != null && reason.equals("Game no longer exists", ignoreCase = true)) {
                // The tournament may have survived while this table ended/was dropped (r3-network-1):
                // return to the tournament lobby instead of dropping the player into Main Room.
                seqGate.reset()
                sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
                haptics?.resetTurnCueHistory()
                voiceFullNotifiedGameId = null
                voiceRoleNoneGameId = null
                voice?.voiceSettingsGameId = null
                store.updateTable { TableState() }
                voice?.changeRoom(sfuTournamentId = tid)
                store.setScreen(AppScreen.TOURNAMENT_LOBBY)
                emit(SocketEvents.Client.RETURN_TO_TOURNAMENT, JSONObject())
                refreshVoiceCompany()
                return@onJson
            }
            seqGate.reset()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            haptics?.resetTurnCueHistory()
            val restartMsg = restartNotice.lost(nowElapsedMs())
            if (restartMsg != null) {
                store.setRestartAlert(restartMsg)
            }
            // Match iOS (F32): do not toast raw server reason on cold-start rejoinFailed when not a server restart.
            store.updateTable { TableState() }
            voice?.shutdown()
            store.setScreen(AppScreen.MAIN_ROOM)
            emitJoinMainRoom()
        }
        onAny(s, connGen, SocketEvents.Server.LEFT_GAME) {
            val tid = store.table.value.tournamentId
            seqGate.reset()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            haptics?.resetTurnCueHistory()
            voiceFullNotifiedGameId = null
            voiceRoleNoneGameId = null
            voice?.voiceSettingsGameId = null
            store.updateTable { TableState() }
            if (tid != null) {
                // Tournament members (seated or spectating another table) stay in the tournament.
                voice?.changeRoom(sfuTournamentId = tid)
                store.setScreen(AppScreen.TOURNAMENT_LOBBY)
                emit(SocketEvents.Client.RETURN_TO_TOURNAMENT, JSONObject())
                refreshVoiceCompany()
            } else {
                voice?.shutdown()
                store.setScreen(AppScreen.MAIN_ROOM)
                emitJoinMainRoom()
            }
        }

        // Sequenced & hybrid table events
        val tableEvents = listOf(
            SocketEvents.Server.START_DRAW,
            SocketEvents.Server.YOU_DREW,
            SocketEvents.Server.PLAYER_DREW,
            SocketEvents.Server.POSITION_UPDATE,
            SocketEvents.Server.TEAMS_ANNOUNCED,
            SocketEvents.Server.CREATE_UI,
            SocketEvents.Server.GAME_START,
            SocketEvents.Server.BID_RECEIVED,
            SocketEvents.Server.DONE_BIDDING,
            SocketEvents.Server.UPDATE_TURN,
            SocketEvents.Server.RAINBOW,
            SocketEvents.Server.DESTROY_HANDS,
            SocketEvents.Server.CARD_PLAYED,
            SocketEvents.Server.TRICK_COMPLETE,
            SocketEvents.Server.HAND_COMPLETE,
            SocketEvents.Server.GAME_END,
            SocketEvents.Server.ABORT_GAME,
            SocketEvents.Server.CHAT_MESSAGE,
            SocketEvents.Server.GAME_LOG_ENTRY,
            SocketEvents.Server.SPECTATOR_JOINED,
            SocketEvents.Server.PLAYER_DISCONNECTED,
            SocketEvents.Server.PLAYER_RECONNECTED,
            SocketEvents.Server.RESIGNATION_AVAILABLE,
            SocketEvents.Server.PLAYER_RESIGNED,
            SocketEvents.Server.PLAYER_LAZY_MODE,
            SocketEvents.Server.PLAYER_ACTIVE_MODE,
            SocketEvents.Server.SPECTATORS_UPDATED,
            SocketEvents.Server.BID_CLOCK,
            SocketEvents.Server.SEAT_LEFT,
            SocketEvents.Server.WATCH_HAND_REFUSED,
            SocketEvents.Server.ASSIST_HINT,
            SocketEvents.Server.ASSIST_STATE,
        )
        for (ev in tableEvents) {
            onJson(s, connGen, ev) { obj -> routeTableEvent(ev, obj) }
        }

        // Profile, Stats, Leaderboard, Records, Badges
        onJson(s, connGen, SocketEvents.Server.PROFILE_RESPONSE) { handleProfileResponse(it, isOwn = true) }
        onJson(s, connGen, SocketEvents.Server.PLAYER_PROFILE_RESPONSE) { handleProfileResponse(it, isOwn = false) }
        onJson(s, connGen, SocketEvents.Server.PROFILE_PIC_UPDATE_RESPONSE) { obj ->
            val ok = obj.optBoolean("success", false)
            val pic = obj.optInt("profilePic", -1)
            store.updateProfile {
                it.copy(
                    picSaving = false,
                    picNotice = if (ok) "Avatar updated." else obj.optString("message", "Could not update avatar."),
                    ownProfile = if (ok && pic in 1..82) it.ownProfile?.copy(stockPic = pic, avatarUrl = null) else it.ownProfile,
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.PROFILE_PIC_UPLOAD_RESPONSE) { obj ->
            val ok = obj.optBoolean("success", false)
            val url = obj.optString("avatarUrl", "").takeIf { it.isNotEmpty() }
            store.updateProfile {
                it.copy(
                    picSaving = false,
                    picNotice = if (ok) "Photo uploaded." else obj.optString("message", "Could not upload photo."),
                    ownProfile = if (ok && url != null) it.ownProfile?.copy(avatarUrl = url) else it.ownProfile,
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.SEARCH_PLAYERS_RESPONSE) { handleSearchPlayersResponse(it) }
        onJson(s, connGen, SocketEvents.Server.PLAYER_CARDS_RESPONSE) { handlePlayerCardsResponse(it) }
        onJson(s, connGen, SocketEvents.Server.LEADERBOARD_RESPONSE) { handleLeaderboardResponse(it) }
        onJson(s, connGen, SocketEvents.Server.RECORDS_RESPONSE) { handleRecordsResponse(it) }
        onJson(s, connGen, SocketEvents.Server.BADGES_AWARDED) { obj ->
            val badges = SocketParsers.parseBadges(obj.optJSONArray("badges"))
            if (badges.isNotEmpty()) store.enqueueBadges(badges)
        }
        onJson(s, connGen, SocketEvents.Server.GAME_HISTORY_RESPONSE) { obj ->
            store.gameHistory.applyListResponse(obj)
        }
        onJson(s, connGen, SocketEvents.Server.GAME_DETAIL_RESPONSE) { obj ->
            store.gameHistory.applyDetailResponse(obj)
        }

        // Tournament & Cut for a Buck
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_CREATED) { handleTournamentEntered(it) }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_JOINED) { handleTournamentEntered(it) }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_PLAYER_JOINED) { obj ->
            store.updateTournament { cur ->
                cur.copy(
                    players = SocketParsers.parseTournamentPlayers(obj.optJSONArray("players")) ?: cur.players,
                    scoreboard = SocketParsers.parseTournamentScoreboard(obj.optJSONArray("scoreboard")) ?: cur.scoreboard,
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_PLAYER_LEFT) { handleTournamentPlayerLeft(it) }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_READY_UPDATE) { obj ->
            store.updateTournament { cur ->
                cur.copy(
                    players = SocketParsers.parseTournamentPlayers(obj.optJSONArray("players")) ?: cur.players,
                    readyDeadlinePassed = if (obj.has("readyDeadlinePassed")) obj.optBoolean("readyDeadlinePassed", false) else cur.readyDeadlinePassed,
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_SETTINGS_UPDATED) { obj ->
            store.updateTournament { cur ->
                // name: only when the host renamed it (absent from a change of rounds)
                val renamed = (obj.opt("name") as? String)?.takeIf { it.isNotEmpty() }
                cur.copy(totalRounds = obj.optInt("totalRounds", cur.totalRounds), name = renamed ?: cur.name)
            }
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_MESSAGE) { obj ->
            val line = SocketParsers.parseChatLine(obj) ?: return@onJson
            if (line.isSystem && line.message.contains("Update the app to use voice", ignoreCase = true)) {
                store.updateVoice { it.copy(tournamentSfuNotice = line.message) }
            }
            store.updateTournament { it.copy(messages = (it.messages + line).takeLast(200)) }
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_ROUND_START) { obj ->
            store.updateTournament { cur ->
                cur.copy(
                    phase = "round_active",
                    currentRound = obj.optInt("roundNumber", cur.currentRound + 1),
                    totalRounds = obj.optInt("totalRounds", cur.totalRounds),
                    readyDeadlinePassed = false,
                    activeGames = emptyList(),
                    pairings = SocketParsers.parseTournamentPairings(obj.optJSONArray("pairings")) ?: cur.pairings,
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_GAMES) { obj ->
            store.updateTournament { cur ->
                cur.copy(
                    activeGames = SocketParsers.parseTournamentActiveGames(obj.optJSONArray("activeGames")) ?: cur.activeGames,
                    pairings = SocketParsers.parseTournamentPairings(obj.optJSONArray("pairings")) ?: cur.pairings,
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_GAME_ASSIGNMENT) { obj ->
            val gid = obj.optString("gameId", "")
            val tid = obj.optString("tournamentId", store.tournament.value.tournamentId ?: "")
            val round = obj.optInt("roundNumber", store.tournament.value.currentRound)
            voiceFullNotifiedGameId = null
            voiceRoleNoneGameId = null
            voice?.voiceSettingsGameId = null
            voice?.changeRoom()
            seqGate.reset()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            haptics?.resetTurnCueHistory()
            store.updateTable {
                TableState(
                    gameId = gid.ifEmpty { null },
                    viewerRole = "entrant",
                    tournamentId = tid.ifEmpty { null },
                    tournamentName = store.tournament.value.name,
                    tournamentRound = round,
                    tournamentTotalRounds = store.tournament.value.totalRounds,
                )
            }
            store.setScreen(AppScreen.GAME)
            refreshVoiceCompany()
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_GAME_COMPLETE) { obj ->
            store.updateTournament { cur ->
                cur.copy(
                    activeGames = SocketParsers.parseTournamentActiveGames(obj.optJSONArray("activeGames")) ?: cur.activeGames,
                    scoreboard = SocketParsers.parseTournamentScoreboard(obj.optJSONArray("scoreboard")) ?: cur.scoreboard,
                    currentRound = obj.optInt("currentRound", cur.currentRound),
                    totalRounds = obj.optInt("totalRounds", cur.totalRounds),
                    pairings = SocketParsers.parseTournamentPairings(obj.optJSONArray("pairings")) ?: cur.pairings,
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_ROUND_COMPLETE) { obj ->
            store.updateTournament { cur ->
                cur.copy(
                    phase = "between_rounds",
                    readyDeadlinePassed = false,
                    players = cur.players.map { it.copy(ready = false) },
                    scoreboard = SocketParsers.parseTournamentScoreboard(obj.optJSONArray("scoreboard")) ?: cur.scoreboard,
                    currentRound = obj.optInt("currentRound", cur.currentRound),
                    totalRounds = obj.optInt("totalRounds", cur.totalRounds),
                    pairings = SocketParsers.parseTournamentPairings(obj.optJSONArray("pairings")) ?: cur.pairings,
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_COMPLETE) { obj ->
            val winners = obj.optJSONArray("winners")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList()
            val cutRes = obj.optJSONObject("cutForABuck")?.let { c ->
                CutResult(
                    winner = c.optString("winner", ""),
                    participants = c.optJSONArray("participants")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList(),
                    rounds = c.optInt("rounds", 0),
                )
            }
            store.updateTournament { cur ->
                cur.copy(
                    phase = "complete",
                    readyDeadlinePassed = false,
                    scoreboard = SocketParsers.parseTournamentScoreboard(obj.optJSONArray("scoreboard")) ?: cur.scoreboard,
                    winners = winners,
                    cutResult = cutRes ?: cur.cutResult,
                    pairings = SocketParsers.parseTournamentPairings(obj.optJSONArray("pairings")) ?: cur.pairings,
                )
            }
        }
        onAny(s, connGen, SocketEvents.Server.TOURNAMENT_LEFT) {
            abandonedTournamentRejoinId = null
            tournamentRejoinTimeoutJob?.cancel()
            rejoinWatchdogJob?.cancel()
            rejoinWatchdogJob = null
            store.updateTournament { TournamentState() }
            voice?.shutdown()
            restartNotice.lost(nowElapsedMs())?.let { store.setRestartAlert(it) }
            if (store.screen.value == AppScreen.TOURNAMENT_LOBBY) {
                store.setScreen(AppScreen.MAIN_ROOM)
                emitJoinMainRoom()
            }
        }
        onAny(s, connGen, SocketEvents.Server.TOURNAMENT_CANCELLED) {
            rejoinWatchdogJob?.cancel()
            rejoinWatchdogJob = null
            seqGate.reset()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            haptics?.resetTurnCueHistory()
            store.updateTournament { TournamentState() }
            voice?.shutdown()
            store.showToast("The host ended the tournament", isError = false)
            if (store.screen.value == AppScreen.TOURNAMENT_LOBBY || store.screen.value == AppScreen.GAME) {
                store.updateTable { TableState() }
                store.setScreen(AppScreen.MAIN_ROOM)
                emitJoinMainRoom()
            }
        }

        // Cut for a Buck
        onJson(s, connGen, SocketEvents.Server.CUT_FOR_A_BUCK_START) { handleCutStart(it) }
        onJson(s, connGen, SocketEvents.Server.CUT_FOR_A_BUCK_ROUND) { handleCutRound(it) }
        onJson(s, connGen, SocketEvents.Server.CUT_FOR_A_BUCK_DREW) { handleCutDrew(it) }
        onJson(s, connGen, SocketEvents.Server.CUT_FOR_A_BUCK_LEFT) { handleCutLeft(it) }
        onJson(s, connGen, SocketEvents.Server.CUT_FOR_A_BUCK_REVEAL) { handleCutReveal(it) }
        onJson(s, connGen, SocketEvents.Server.CUT_FOR_A_BUCK_WINNER) { handleCutWinner(it) }

        // Voice P2P WebRTC
        onJson(s, connGen, SocketEvents.Server.VOICE_PEER_LIST) { obj ->
            if (isUpdateGated) return@onJson
            val arr = obj.optJSONArray("peers") ?: return@onJson
            val list = (0 until arr.length()).mapNotNull { i ->
                val p = arr.optJSONObject(i) ?: return@mapNotNull null
                val sid = p.optString("socketId", "")
                if (sid.isEmpty()) null else sid to p.optString("username", "Player")
            }
            voice?.onVoicePeerList(list, isTournamentLobby = store.screen.value == AppScreen.TOURNAMENT_LOBBY)
            sameRoom.sync()
            if (store.screen.value == AppScreen.GAME) refreshVoiceCompany()
        }
        onJson(s, connGen, SocketEvents.Server.VOICE_PEER_JOINED) { obj ->
            if (isUpdateGated) return@onJson
            val sid = obj.optString("socketId", "")
            if (sid.isNotEmpty()) {
                voice?.onVoicePeerJoined(sid, obj.optString("username", "Player"), isTournamentLobby = store.screen.value == AppScreen.TOURNAMENT_LOBBY)
                sameRoom.sync()
                if (store.screen.value == AppScreen.GAME) refreshVoiceCompany()
            }
        }
        onJson(s, connGen, SocketEvents.Server.VOICE_PEER_LEFT) { obj ->
            val seq = if (obj.has("seq") && !obj.isNull("seq")) obj.optInt("seq") else null
            if (seq != null && store.screen.value == AppScreen.GAME) {
                routeTableEvent(SocketEvents.Server.VOICE_PEER_LEFT, obj)
            } else {
                val sid = obj.optString("socketId", "")
                if (sid.isNotEmpty()) {
                    voice?.onVoicePeerLeft(sid)
                    if (store.screen.value == AppScreen.GAME && store.table.value.phase == GamePhase.ENDED) {
                        refreshVoiceCompany()
                    }
                }
            }
        }
        onJson(s, connGen, SocketEvents.Server.VOICE_OFFER) { obj ->
            val from = obj.optString("fromSocketId", "")
            val offer = obj.optJSONObject("offer") ?: return@onJson
            if (from.isNotEmpty()) {
                voice?.onVoiceOffer(
                    fromSocketId = from,
                    type = offer.optString("type", "offer"),
                    sdp = offer.optString("sdp", ""),
                    username = obj.optString("username", "").takeIf { it.isNotEmpty() },
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.VOICE_ANSWER) { obj ->
            val from = obj.optString("fromSocketId", "")
            val ans = obj.optJSONObject("answer") ?: return@onJson
            if (from.isNotEmpty()) {
                voice?.onVoiceAnswer(from, ans.optString("type", "answer"), ans.optString("sdp", ""))
            }
        }
        onJson(s, connGen, SocketEvents.Server.VOICE_ICE_CANDIDATE) { obj ->
            val from = obj.optString("fromSocketId", "")
            val cand = obj.optJSONObject("candidate") ?: return@onJson
            if (from.isNotEmpty()) {
                voice?.onVoiceIceCandidate(
                    fromSocketId = from,
                    candidate = cand.optString("candidate", ""),
                    sdpMid = cand.optString("sdpMid", "").takeIf { !cand.isNull("sdpMid") },
                    sdpMLineIndex = if (cand.has("sdpMLineIndex") && !cand.isNull("sdpMLineIndex")) cand.optInt("sdpMLineIndex") else null,
                )
            }
        }
        onJson(s, connGen, SocketEvents.Server.VOICE_ICE_SERVERS) { obj ->
            voice?.onVoiceIceServers(obj)
        }
        onJson(s, connGen, SocketEvents.Server.VOICE_SETTINGS) { obj ->
            if (isUpdateGated) return@onJson
            val gid = obj.optString("gameId", "")
            val table = store.table.value
            if (gid != table.gameId) return@onJson
            when (obj.optString("role", "")) {
                "spectator" -> {
                    voiceRoleNoneGameId = null
                    voice?.setRoleNoneBlocked(false)
                    voice?.voiceSettingsGameId = gid
                    store.updateVoice { it.copy(voiceFullNotice = null, voiceFullHint = null) }
                    refreshVoiceCompany()
                }
                "none" -> {
                    if (table.isPureSpectator) {
                        if (voice?.voiceSettingsGameId == gid) voice?.voiceSettingsGameId = null
                        voiceRoleNoneGameId = null
                        voice?.setWanted(false, false)
                        store.updateVoice { it.copy(voiceFullNotice = "Voice is full (8 people)", voiceFullHint = null) }
                        if (voiceFullNotifiedGameId != gid) {
                            voiceFullNotifiedGameId = gid
                            store.showToast(NoticeText.VOICE_FULL, isError = false)
                        }
                    } else {
                        // Seat owner watching a bot play their seat (/lazy) on a direct-call table:
                        // no notice; stop voice and hide mic while remembering voice is wanted for /active.
                        voiceRoleNoneGameId = gid
                        voice?.setRoleNoneBlocked(true)
                    }
                }
                "player" -> {
                    voiceRoleNoneGameId = null
                    voice?.setRoleNoneBlocked(false)
                    voice?.voiceSettingsGameId = gid
                    store.updateVoice { it.copy(voiceFullNotice = null, voiceFullHint = null) }
                    refreshVoiceCompany()
                }
            }
        }
        onJson(s, connGen, SocketEvents.Server.TOURNAMENT_VOICE_STATUS) { obj ->
            if (isUpdateGated) return@onJson
            voice?.onTournamentVoiceStatusMeshOrGone("tournamentVoiceStatus")
            val admitted = obj.optBoolean("admitted", true)
            val cap = obj.optInt("cap", 20)
            store.updateTournament { it.copy(voiceStatusFull = !admitted, voiceCap = cap) }
            if (!admitted) {
                store.updateVoice {
                    it.copy(
                        voiceFullNotice = "Voice is full ($cap people)",
                        voiceFullHint = "You'll join voice when someone leaves it.",
                    )
                }
            } else {
                store.updateVoice { it.copy(voiceFullNotice = null, voiceFullHint = null) }
                refreshVoiceCompany()
            }
        }

        // Voice SFU (Cloudflare Calls, tournament lobby and tournament tables)
        onJson(s, connGen, SocketEvents.Server.SFU_ROSTER) { obj ->
            if (isUpdateGated) return@onJson
            val tid = SfuPolicy.nonEmpty(obj, "tournamentId") ?: return@onJson
            val gid = SfuPolicy.nonEmpty(obj, "gameId")
            val status = obj.optString("status", "")
            if (gid != null) {
                val matchesTable = store.screen.value == AppScreen.GAME && store.table.value.gameId == gid
                if (status == "out") {
                    voice?.onSfuRoster(obj)
                    if (matchesTable) refreshVoiceCompany()
                    return@onJson
                }
                if (!matchesTable) return@onJson
                voice?.onSfuRoster(obj)
                sameRoom.sync()
                refreshVoiceCompany()
            } else {
                val matchesLobby = store.screen.value == AppScreen.TOURNAMENT_LOBBY &&
                    store.tournament.value.tournamentId == tid
                if (status == "out") {
                    voice?.onSfuRoster(obj)
                    return@onJson
                }
                if (!matchesLobby) return@onJson
                voice?.onSfuRoster(obj)
                sameRoom.sync()
            }
        }
        onJson(s, connGen, SocketEvents.Server.SFU_MEMBER) { obj ->
            val tid = SfuPolicy.nonEmpty(obj, "tournamentId") ?: return@onJson
            val gid = SfuPolicy.nonEmpty(obj, "gameId")
            val matches = if (gid != null) {
                store.screen.value == AppScreen.GAME && store.table.value.gameId == gid
            } else {
                store.screen.value == AppScreen.TOURNAMENT_LOBBY && store.tournament.value.tournamentId == tid
            }
            if (!matches) return@onJson
            voice?.onSfuMember(obj)
            if (!isUpdateGated && voice?.sfuRoom == SfuRoomKey(tid, gid)) {
                sameRoom.onSfuMember(obj)
            }
            if (gid != null) refreshVoiceCompany()
        }
        onJson(s, connGen, SocketEvents.Server.SFU_REPLY) { obj ->
            voice?.onSfuReply(obj)
        }

        // Same room (private, unsequenced; cap sameRoom; docs/claude/voice.md "Same room")
        onJson(s, connGen, SocketEvents.Server.VOICE_SAME_ROOM) { obj ->
            if (isUpdateGated) return@onJson
            sameRoom.onVoiceSameRoom(obj)
        }
        onJson(s, connGen, SocketEvents.Server.VOICE_SAME_ROOM_HINT) { obj ->
            if (isUpdateGated) return@onJson
            val username = obj.opt("username") as? String ?: return@onJson
            sameRoom.onVoiceSameRoomHint(username)
        }

        // Game notifications (push; private, unsequenced)
        onJson(s, connGen, SocketEvents.Server.PUSH_DEVICE) { obj ->
            val on = obj.optBoolean("on", false)
            val refused = obj.optString("refused", "").takeIf { it.isNotEmpty() && !obj.isNull("refused") }
            val capsArr = obj.optJSONArray("caps")
            val caps = if (capsArr != null) {
                (0 until capsArr.length())
                    .mapNotNull { i -> capsArr.optString(i, "").takeIf { it.isNotEmpty() } }
                    .toSet()
            } else {
                emptySet()
            }
            onPushDeviceAck?.invoke(on, refused, caps)
            pendingSignOutPushAck?.complete(Unit)
        }
        onJson(s, connGen, SocketEvents.Server.TEST_PUSH_RESULT) { obj ->
            if (isUpdateGated) return@onJson
            onTestPushResult?.invoke(obj)
        }

        // Admin
        onJson(s, connGen, SocketEvents.Server.ADMIN_RESPONSE) { obj ->
            val reqId = obj.optString("requestId", "")
            if (obj.optString("error", "") == "forbidden") {
                store.updateAuth { it.copy(isAdmin = false) }
                store.updateAdmin { it.copy(isOpen = false) }
            }
            pendingAdminCalls.remove(reqId)?.complete(obj)
        }
    }

    private fun onJson(s: SocketTransport, connGen: Int, event: String, block: (JSONObject) -> Unit) {
        s.on(event) { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            scope.launch {
                if (connGen != connectionsOpened) return@launch
                block(obj)
            }
        }
    }

    private fun onAny(s: SocketTransport, connGen: Int, event: String, block: (Array<out Any?>) -> Unit) {
        s.on(event) { args ->
            scope.launch {
                if (connGen != connectionsOpened) return@launch
                block(args)
            }
        }
    }

    // ---------- Auth & Restore Handlers ----------

    private fun markConnectionAccepted(connGen: Int) {
        if (connGen != connectionsOpened) return
        acceptGateJob?.cancel()
        acceptGateJob = null
        val firstAccept = !connectionAccepted
        connectionAccepted = true
        if (isUpdateGated) {
            credentials.saveUpdateRequired(null)
            store.updateConnection { it.copy(updateRequired = null) }
            // EVENT_CONNECT kept this from voice while gated; without it tournament voice stays paused.
            if (store.connection.value.isConnected) voice?.onSocketConnectedChanged(true)
        }
        if (firstAccept) {
            errorReporter.flushPending()
        }
    }

    /** Restores the saved session; signed in with no recoverable token returns cleanly to Sign In. */
    private fun restoreSavedSession(connGen: Int) {
        val saved = credentials.loadCredentials()
        if (saved != null) {
            sendRestoreSession(saved.username, saved.sessionToken, connGen)
        } else if (store.auth.value.isSignedIn && !isUpdateGated) {
            forgetVoiceOnSignOut()
            store.resetForSignOut()
            store.showToast("Session couldn't be restored. Please sign in again.", isError = true)
        }
    }

    private fun sendRestoreSession(username: String, token: String, connGen: Int) {
        emit(
            SocketEvents.Client.RESTORE_SESSION,
            JSONObject().put("username", username).put("sessionToken", token),
        )
        restoreWatchdogJob?.cancel()
        restoreWatchdogJob = null
        // Upgrade Gate rule 5: do not arm restore watchdog while gated (no reconnect loop).
        if (isUpdateGated) return
        val wait = restoreWatchdogWaitMs
        restoreWatchdogJob = scope.launch {
            delay(wait)
            if (connGen == connectionsOpened &&
                !isUpdateGated &&
                store.connection.value.isConnected &&
                !store.connection.value.isSessionReady
            ) {
                restoreWatchdogWaitMs = (restoreWatchdogWaitMs * 2).coerceAtMost(30_000L)
                errorReporter.report("restoreUnanswered", "Restore unanswered after ${wait}ms")
                forceReconnect()
            }
        }
    }

    private fun handleSignInResponse(obj: JSONObject, connGen: Int) {
        val ok = obj.optBoolean("success", false)
        if (ok) {
            markConnectionAccepted(connGen)
            stopRestoreRetry()
            pendingSignInRawPassword = null
            pendingSignInUsername = null
            val username = obj.optString("username", "")
            val token = obj.optString("sessionToken", "")
            if (username.isNotEmpty() && token.isNotEmpty()) {
                credentials.saveCredentials(username, token)
            }
            applyAuthSuccess(obj, username)
        } else {
            // Upgrade Gate rule 10: ignore signInResponse failures while gated except stopping spinner.
            if (isUpdateGated) {
                pendingSignInRawPassword = null
                pendingSignInUsername = null
                store.updateAuth { it.copy(isLoading = false) }
                return
            }
            val msg = obj.optString("message", "Sign in failed.")
            // Legacy AsTypedRetry: if trimmed password failed with wrong password and raw had edge whitespace
            val rawPw = pendingSignInRawPassword
            val rawUser = pendingSignInUsername
            pendingSignInRawPassword = null
            pendingSignInUsername = null
            if (rawPw != null && rawUser != null && rawPw != rawPw.trim() &&
                (msg.contains("password", ignoreCase = true) || msg.contains("invalid", ignoreCase = true))
            ) {
                emit(SocketEvents.Client.SIGN_IN, JSONObject().put("username", rawUser).put("password", rawPw))
                return
            }
            store.updateAuth { it.copy(isLoading = false, errorMessage = msg) }
        }
    }

    private fun handleSignUpResponse(obj: JSONObject, connGen: Int) {
        val ok = obj.optBoolean("success", false)
        if (ok) {
            markConnectionAccepted(connGen)
            stopRestoreRetry()
            val username = obj.optString("username", "")
            val token = obj.optString("sessionToken", "")
            if (username.isNotEmpty() && token.isNotEmpty()) {
                credentials.saveCredentials(username, token)
            }
            applyAuthSuccess(obj, username)
        } else {
            if (isUpdateGated) {
                store.updateAuth { it.copy(isLoading = false) }
                return
            }
            store.updateAuth { it.copy(isLoading = false, errorMessage = obj.optString("message", "Registration failed.")) }
        }
    }

    private fun handleRestoreSessionResponse(obj: JSONObject, connGen: Int) {
        // Upgrade Gate rule 8: ANY restoreSessionResponse (success, failure, or retryable) proves the socket is not gated.
        markConnectionAccepted(connGen)
        restoreWatchdogJob?.cancel()
        restoreWatchdogJob = null
        val ok = obj.optBoolean("success", false)
        if (ok) {
            stopRestoreRetry()
            restoreRetryWaitMs = 1_000L
            restoreWatchdogWaitMs = 5_000L
            val username = obj.optString("username", credentials.loadSavedUsername() ?: "")
            applyAuthSuccess(obj, username, isRestore = true)
        } else if (obj.optBoolean("retryable", false)) {
            store.updateAuth { it.copy(restoreRetrying = true) }
            val saved = credentials.loadCredentials() ?: return
            val wait = restoreRetryWaitMs
            restoreRetryWaitMs = (restoreRetryWaitMs * 2).coerceAtMost(30_000L)
            val retrySocketId = currentSocketId
            stopRestoreRetry()
            restoreRetrySocketId = retrySocketId
            restoreRetryJob = scope.launch {
                delay(wait)
                // Re-check stored session (matching iOS scheduleRestoreRetry): do NOT gate on !isSignedIn,
                // because reconnects of an already-signed-in session keep isSignedIn = true.
                val latestSaved = credentials.loadCredentials() ?: return@launch
                if (connGen == connectionsOpened &&
                    store.connection.value.isConnected &&
                    !store.connection.value.isSessionReady &&
                    (retrySocketId == null || currentSocketId == retrySocketId)
                ) {
                    sendRestoreSession(latestSaved.username, latestSaved.sessionToken, connGen)
                }
            }
        } else {
            stopRestoreRetry()
            restartNotice.lost(nowElapsedMs())?.let { store.setRestartAlert(it) }
            credentials.clearSessionToken(keepUsername = true)
            forgetVoiceOnSignOut()
            store.resetForSignOut()
        }
    }

    private fun applyAuthSuccess(obj: JSONObject, username: String, isRestore: Boolean = false) {
        stopRestoreRetry()
        val blockedArr = obj.optJSONArray("blockedUsers")
        val blocked = if (blockedArr != null) {
            (0 until blockedArr.length()).map { blockedArr.optString(it, "") }.filter { it.isNotEmpty() }.toSet()
        } else emptySet()

        val pwReset = NoticeText.passwordResetText(obj.optJSONObject("passwordReset"))

        store.updateAuth {
            it.copy(
                username = username,
                isSignedIn = true,
                isAdmin = obj.optBoolean("isAdmin", false),
                isLoading = false,
                errorMessage = null,
                restoreRetrying = false,
                passwordResetNotice = pwReset ?: it.passwordResetNotice,
            )
        }
        store.updateSafety { it.copy(blockedUsers = blocked) }

        val activeGameId = obj.optString("activeGameId", "").takeIf { it.isNotEmpty() }
        val activeTournamentId = obj.optString("activeTournamentId", "").takeIf { it.isNotEmpty() }

        // On restore, clear any Play Again kept lobby (server auto-claims via joinMainRoom)
        if (isRestore && store.lobby.value.returnFromGameId != null) {
            store.updateLobby { LobbyState() }
        }

        val dest = RestoreRoute.compute(
            activeGameId = activeGameId,
            activeTournamentId = activeTournamentId,
            currentScreen = store.screen.value,
            table = store.table.value,
            lobby = store.lobby.value,
            tournament = store.tournament.value,
        )
        newGameTapRouter.onAuthDestination(dest)

        when (dest) {
            is RestoreDestination.RejoinGame -> {
                val saved = credentials.loadCredentials()
                emit(
                    SocketEvents.Client.REJOIN_GAME,
                    JSONObject().apply {
                        put("gameId", dest.gameId)
                        put("username", username)
                        if (saved != null) put("sessionToken", saved.sessionToken)
                    },
                )
                armRejoinWatchdog()
            }
            is RestoreDestination.RejoinTournament -> {
                emit(SocketEvents.Client.JOIN_TOURNAMENT, JSONObject().put("tournamentId", dest.tournamentId))
                armRejoinWatchdog()
            }
            is RestoreDestination.RespectateGame -> {
                voice?.respectating(dest.gameId)
                pendingSpectateRejoinGameId = dest.gameId
                emit(SocketEvents.Client.JOIN_AS_SPECTATOR, JSONObject().put("gameId", dest.gameId))
            }
            is RestoreDestination.RejoinTournamentLobby -> {
                store.updateTournament { it.copy(rejoiningTournamentId = dest.tournamentId) }
                emit(SocketEvents.Client.JOIN_TOURNAMENT, JSONObject().put("tournamentId", dest.tournamentId))
                armTournamentRejoinTimeout(dest.tournamentId)
            }
            is RestoreDestination.RejoinGameLobby -> {
                store.updateLobby { it.copy(rejoiningLobbyId = dest.lobbyId) }
                emit(SocketEvents.Client.JOIN_LOBBY, JSONObject().put("lobbyId", dest.lobbyId))
                armLobbyRejoinTimeout(dest.lobbyId)
            }
            RestoreDestination.MainRoom -> {
                restartNotice.lost(nowElapsedMs())?.let { store.setRestartAlert(it) }
                voice?.shutdown()
                store.setScreen(AppScreen.MAIN_ROOM)
                emitJoinMainRoom()
            }
        }

        // Session gate opens AFTER follow-up emit is queued
        store.updateConnection { it.copy(isSessionReady = true) }
        store.gameHistory.sessionRestored()
        retryOfflineProfileQueries()
        onSignedInConnectPush?.invoke()
    }

    private fun armRejoinWatchdog() {
        val gen = connectionsOpened
        rejoinWatchdogJob?.cancel()
        rejoinWatchdogJob = scope.launch {
            delay(12_000L)
            if (gen == connectionsOpened && store.connection.value.isConnected) {
                forceReconnect()
            }
        }
    }

    private fun retryOfflineProfileQueries() {
        val p = store.profile.value
        if (p.leaderboardError == OFFLINE_RECONNECT_MSG) fetchLeaderboard(p.scope)
        if (p.recordsError == OFFLINE_RECONNECT_MSG) fetchRecords(p.scope)
        if (p.viewedProfileUsername != null && p.viewedProfileError == OFFLINE_RECONNECT_MSG) {
            fetchPlayerProfile(p.viewedProfileUsername, p.scope)
        }
        if (p.ownProfileError == OFFLINE_RECONNECT_MSG) fetchOwnProfile(p.scope)
    }

    private fun handleForceLogout() {
        stopRestoreRetry()
        pendingTapSettleJob?.cancel()
        pendingTapSettleJob = null
        onForcedLogoutPush?.invoke()
        newGameTapRouter.onSignedOut()
        credentials.clearSessionToken(keepUsername = true)
        forgetVoiceOnSignOut()
        sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
        seqGate.reset()
        store.resetForSignOut()
        store.showToast(NoticeText.SIGNED_OUT, isError = true)
        forceReconnect()
    }

    private fun handleSessionSuperseded(obj: JSONObject) {
        val reason = obj.optString("reason", "")
        store.showToast(
            if (reason == "newerConnection") "Session active in another tab or device." else "Session superseded.",
            isError = true,
        )
    }

    private fun handleDeleteAccountResponse(obj: JSONObject) {
        deleteAccountTimeoutJob?.cancel()
        deleteAccountTimeoutJob = null
        if (obj.optBoolean("success", false)) {
            stopRestoreRetry()
            newGameTapRouter.onSignedOut()
            credentials.clearSessionToken(keepUsername = false)
            forgetVoiceOnSignOut()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            seqGate.reset()
            store.resetForSignOut()
            store.showToast("Account deleted.", isError = false)
            // Server calls socket.disconnect(true) ~500ms later; rebuild cleanly so Sign In / Register stay live.
            forceReconnect()
        } else {
            store.updateAuth {
                it.copy(
                    deleteAccountBusy = false,
                    deleteAccountError = obj.optString("message", "Could not delete account."),
                )
            }
        }
    }

    private fun handleChangePasswordResponse(obj: JSONObject) {
        val ok = obj.optBoolean("success", false)
        val msg = obj.optString("message", if (ok) "Password changed." else "Could not change password.")
        if (!ok && pendingChangePwCurrentRaw != null && pendingChangePwNext != null &&
            pendingChangePwCurrentRaw != pendingChangePwCurrentRaw!!.trim() &&
            msg.contains("current", ignoreCase = true)
        ) {
            val raw = pendingChangePwCurrentRaw!!
            val next = pendingChangePwNext!!
            pendingChangePwCurrentRaw = null
            pendingChangePwNext = null
            emit(SocketEvents.Client.CHANGE_PASSWORD, JSONObject().put("current", raw).put("next", next))
            return
        }
        pendingChangePwCurrentRaw = null
        pendingChangePwNext = null
        store.updateAuth {
            it.copy(
                changePasswordBusy = false,
                changePasswordResult = msg,
                changePasswordSuccess = ok,
            )
        }
    }

    private fun handleServerError(obj: JSONObject) {
        val code = obj.optString("code", "").ifEmpty { obj.optString("type", "") }
        val rawMessage = obj.optString("message", "")
        val handler = obj.optString("handler", "")
        val notice = NoticeText.serverError(obj)

        if (store.gameHistory.applyServerError(obj)) return

        // Swallow late refusal of an already-abandoned lobby/tournament rejoin
        if (handler == SocketEvents.Client.JOIN_LOBBY && abandonedLobbyRejoinId != null) {
            abandonedLobbyRejoinId = null
            return
        }
        if (handler == SocketEvents.Client.JOIN_TOURNAMENT && abandonedTournamentRejoinId != null) {
            abandonedTournamentRejoinId = null
            return
        }

        // Claim lobby rejoin failure
        if (handler == SocketEvents.Client.JOIN_LOBBY && store.lobby.value.rejoiningLobbyId != null) {
            lobbyRejoinTimeoutJob?.cancel()
            store.updateLobby { LobbyState() }
            voice?.shutdown()
            store.setScreen(AppScreen.MAIN_ROOM)
            emitJoinMainRoom()
            val restartMsg = restartNotice.lost(nowElapsedMs())
            if (restartMsg != null) {
                store.setRestartAlert(restartMsg)
            } else {
                store.showToast(RestoreRoute.lobbyRefusedMessage(rawMessage), isError = true)
            }
            return
        }

        // Claim push-notification joinLobby failure
        if (handler == SocketEvents.Client.JOIN_LOBBY &&
            newGameTapRouter.onJoinLobbyError(obj, store.mainRoom.value.inProgressGames)
        ) {
            return
        }

        // Claim tournament rejoin failure
        if (handler == SocketEvents.Client.JOIN_TOURNAMENT &&
            (store.tournament.value.rejoiningTournamentId != null || rejoinWatchdogJob != null)
        ) {
            tournamentRejoinTimeoutJob?.cancel()
            rejoinWatchdogJob?.cancel()
            rejoinWatchdogJob = null
            store.updateTournament { TournamentState() }
            voice?.shutdown()
            store.setScreen(AppScreen.MAIN_ROOM)
            emitJoinMainRoom()
            val restartMsg = restartNotice.lost(nowElapsedMs())
            if (restartMsg != null) {
                store.setRestartAlert(restartMsg)
            } else {
                store.showToast(RestoreRoute.tournamentRefusedMessage(rawMessage), isError = true)
            }
            return
        }

        // Claim spectate rejoin failure (casual or tournament table)
        if (handler == SocketEvents.Client.JOIN_AS_SPECTATOR && pendingSpectateRejoinGameId != null) {
            val expectedGameId = pendingSpectateRejoinGameId
            pendingSpectateRejoinGameId = null
            val currentTable = store.table.value
            if (store.screen.value != AppScreen.GAME || currentTable.gameId != expectedGameId) {
                return
            }
            val tid = currentTable.tournamentId
            seqGate.reset()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            haptics?.resetTurnCueHistory()
            voiceFullNotifiedGameId = null
            voiceRoleNoneGameId = null
            voice?.voiceSettingsGameId = null
            store.updateTable { TableState() }
            if (tid != null) {
                voice?.changeRoom(sfuTournamentId = tid)
                store.setScreen(AppScreen.TOURNAMENT_LOBBY)
                emit(SocketEvents.Client.RETURN_TO_TOURNAMENT, JSONObject())
                refreshVoiceCompany()
            } else {
                voice?.shutdown()
                store.setScreen(AppScreen.MAIN_ROOM)
                emitJoinMainRoom()
            }
            val restartMsg = restartNotice.lost(nowElapsedMs())
            if (restartMsg != null) {
                store.setRestartAlert(restartMsg)
            } else {
                store.showToast("The game ended while you were offline", isError = false)
            }
            return
        }

        // Delete account refusal / rate limit
        if (handler == SocketEvents.Client.DELETE_ACCOUNT) {
            deleteAccountTimeoutJob?.cancel()
            deleteAccountTimeoutJob = null
            store.updateAuth { it.copy(deleteAccountBusy = false, deleteAccountError = notice.message) }
            return
        }

        // Rate-limited / failed stats, search, admin
        if (handler == SocketEvents.Client.GET_LEADERBOARD) {
            store.updateProfile {
                it.copy(
                    leaderboardLoading = false,
                    leaderboardError = notice.message,
                    leaderboardRateLimited = code == "rateLimit" || code == "RATE_LIMIT_ERROR",
                )
            }
            return
        }
        if (handler == SocketEvents.Client.GET_RECORDS) {
            store.updateProfile {
                it.copy(
                    recordsLoading = false,
                    recordsError = notice.message,
                    recordsRateLimited = code == "rateLimit" || code == "RATE_LIMIT_ERROR",
                )
            }
            return
        }
        if (handler == SocketEvents.Client.SEARCH_PLAYERS) {
            searchTimeoutJob?.cancel()
            store.updateProfile {
                it.copy(
                    searchLoading = false,
                    searchError = notice.message,
                    searchRateLimited = code == "rateLimit" || code == "RATE_LIMIT_ERROR",
                )
            }
            return
        }
        if (handler == SocketEvents.Client.ADMIN_REQUEST) {
            val errCode = if (code == "rateLimit" || code == "RATE_LIMIT_ERROR") "rate_limited" else code.ifEmpty { "invalid" }
            failPendingAdminCalls(errCode, notice.message)
            return
        }

        // A refused /active (or any chat refusal while it is pending): the button can be tapped again.
        // A paused table holds it to the resume instead (HELD_LINE): keep waiting, with no time limit
        if (handler == SocketEvents.Client.CHAT_MESSAGE) {
            if (rawMessage == TAKE_BACK_HELD_LINE) holdTakeBack() else clearTakeBack()
        }

        // Table action error -> resync snapshot
        if (handler == SocketEvents.Client.PLAY_CARD || handler == SocketEvents.Client.PLAYER_BID) {
            ackTimeoutJob?.cancel()
            store.updateTable { it.copy(pending = null) }
            haptics?.error()
            emitRequestSnapshot("err-${ackCounter.incrementAndGet()}")
        } else if (handler == SocketEvents.Client.REQUEST_SNAPSHOT) {
            flushAfterSnapshotFailure()
        }

        store.showToast(notice.message, isError = notice.isError)
    }

    // ---------- Main Room & Lobby Handlers ----------

    private fun handleMainRoomJoined(obj: JSONObject) {
        abandonedLobbyRejoinId = null
        abandonedTournamentRejoinId = null
        val msgs = SocketParsers.parseChatList(obj.optJSONArray("messages") ?: obj.optJSONArray("recentMessages"))
        val lobbies = obj.optJSONArray("lobbies")?.let { arr ->
            (0 until arr.length()).mapNotNull { SocketParsers.parseLobbySummary(arr.optJSONObject(it)) }
        } ?: emptyList()
        val games = obj.optJSONArray("inProgressGames")?.let { arr ->
            (0 until arr.length()).mapNotNull { SocketParsers.parseInProgressGame(arr.optJSONObject(it)) }
        } ?: emptyList()
        val tournaments = obj.optJSONArray("tournaments")?.let { arr ->
            (0 until arr.length()).mapNotNull { SocketParsers.parseTournamentSummary(arr.optJSONObject(it)) }
        } ?: emptyList()
        val onlineUsers = obj.optJSONArray("onlineUsers")?.let { arr ->
            (0 until arr.length()).map { arr.optString(it, "") }.filter { it.isNotEmpty() }
        } ?: emptyList()

        store.updateMainRoom {
            it.copy(
                messages = msgs,
                lobbies = lobbies,
                inProgressGames = games,
                tournaments = tournaments,
                onlineCount = obj.optInt("onlineCount", onlineUsers.size),
                onlineUsers = onlineUsers,
            )
        }
        newGameTapRouter.observeMainRoomLobbies(lobbies)
        pendingTapSettleJob?.cancel()
        pendingTapSettleJob = null
        newGameTapRouter.onEnteredMainRoom(
            isUpdateGated = isUpdateGated,
            isSignedIn = store.auth.value.isSignedIn,
            canSendMainRoomActions = store.connection.value.canSendMainRoomActions,
            screen = store.screen.value,
            isForegroundProbing = store.connection.value.isForegroundProbing,
        )
    }

    private fun handleOnlineUsersUpdate(obj: JSONObject) {
        val onlineUsers = obj.optJSONArray("onlineUsers")?.let { arr ->
            (0 until arr.length()).map { arr.optString(it, "") }.filter { it.isNotEmpty() }
        } ?: store.mainRoom.value.onlineUsers
        store.updateMainRoom {
            it.copy(
                onlineCount = obj.optInt("onlineCount", onlineUsers.size),
                onlineUsers = onlineUsers,
            )
        }
    }

    private fun handleLobbiesUpdated(obj: JSONObject) {
        val lobbies = obj.optJSONArray("lobbies")?.let { arr ->
            (0 until arr.length()).mapNotNull { SocketParsers.parseLobbySummary(arr.optJSONObject(it)) }
        } ?: store.mainRoom.value.lobbies
        val games = obj.optJSONArray("inProgressGames")?.let { arr ->
            (0 until arr.length()).mapNotNull { SocketParsers.parseInProgressGame(arr.optJSONObject(it)) }
        } ?: store.mainRoom.value.inProgressGames
        val tournaments = obj.optJSONArray("tournaments")?.let { arr ->
            (0 until arr.length()).mapNotNull { SocketParsers.parseTournamentSummary(arr.optJSONObject(it)) }
        } ?: store.mainRoom.value.tournaments

        store.updateMainRoom {
            it.copy(lobbies = lobbies, inProgressGames = games, tournaments = tournaments)
        }
        newGameTapRouter.observeMainRoomLobbies(lobbies)
    }

    private fun handleLobbyCreated(obj: JSONObject) {
        val lobbyId = obj.optString("lobbyId", "")
        if (abandonedLobbyRejoinId != null && abandonedLobbyRejoinId == lobbyId) {
            abandonedLobbyRejoinId = null
            return
        }
        lobbyRejoinTimeoutJob?.cancel()
        newGameTapRouter.onJoinSucceeded()
        applyLobbyPayload(obj, keepReturnId = false)
        store.setScreen(AppScreen.GAME_LOBBY)
        refreshVoiceCompany()
    }

    private fun handleLobbyReturn(obj: JSONObject) {
        val lastGameId = obj.optJSONObject("lastGame")?.optString("gameId", "")
        val currentScreen = store.screen.value
        val table = store.table.value

        if (currentScreen == AppScreen.GAME && lastGameId != null && lastGameId == table.gameId) {
            applyLobbyPayload(obj, keepReturnId = true, returnFromGameId = lastGameId)
            if (table.phase != GamePhase.ENDED) {
                // gameEnd hasn't applied yet (e.g. behind seq gap): 5s fallback enters lobby
                lobbyReturnFallbackJob?.cancel()
                lobbyReturnFallbackJob = scope.launch {
                    delay(5_000L)
                    if (store.screen.value == AppScreen.GAME && store.table.value.phase != GamePhase.ENDED &&
                        store.lobby.value.returnFromGameId == lastGameId
                    ) {
                        enterKeptPlayAgainLobby()
                    }
                }
            }
        } else if (currentScreen == AppScreen.MAIN_ROOM || currentScreen == AppScreen.GAME_LOBBY) {
            applyLobbyPayload(obj, keepReturnId = false)
            store.setScreen(AppScreen.GAME_LOBBY)
            emit(SocketEvents.Client.LOBBY_RETURN_SEEN, JSONObject())
            refreshVoiceCompany()
        } else {
            emit(SocketEvents.Client.LEAVE_LOBBY, JSONObject())
        }
    }

    fun enterKeptPlayAgainLobby() {
        lobbyReturnFallbackJob?.cancel()
        val lob = store.lobby.value
        val name = lob.name.ifEmpty { "Game Lobby" }
        val me = store.auth.value.username
        val myMember = lob.members.firstOrNull { it.username.equals(me, ignoreCase = true) }
        val isExtra = myMember != null && !myMember.playing

        store.updateLobby { it.copy(returnFromGameId = null, carriesVoice = true) }
        seqGate.reset()
        sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
        haptics?.resetTurnCueHistory()
        store.updateTable { TableState() }
        voice?.voiceSettingsGameId = null
        voiceRoleNoneGameId = null
        store.setScreen(AppScreen.GAME_LOBBY)
        emit(SocketEvents.Client.LOBBY_RETURN_SEEN, JSONObject())
        refreshVoiceCompany()

        val msg = if (isExtra) {
            "Back in “$name”. The table is full; you'll watch this one."
        } else {
            "Back in “$name”. Tap Ready to play again."
        }
        store.showToast(msg, isError = false)
    }

    private fun handleLobbyUpdate(obj: JSONObject) {
        val current = store.lobby.value
        if (current.lobbyId == null) return
        applyLobbyPayload(obj, keepReturnId = true, returnFromGameId = current.returnFromGameId)
        refreshVoiceCompany()
    }

    private fun applyLobbyPayload(
        obj: JSONObject,
        keepReturnId: Boolean,
        returnFromGameId: String? = null,
    ) {
        val members = SocketParsers.parseLobbyMembers(obj)
        val expected = obj.optJSONArray("expected")?.let { arr ->
            (0 until arr.length()).map { arr.optString(it, "") }.filter { it.isNotEmpty() }
        }
        val settings = obj.optJSONObject("settings")
        val messages = obj.optJSONArray("messages")?.let { SocketParsers.parseChatList(it) }

        store.updateLobby { cur ->
            val mode = if (obj.has("mode")) GameMode.fromWire(obj.optString("mode", "classic")) else cur.mode
            val carriesFullLobbyState = settings != null || obj.has("members") || (obj.has("lobbyId") && !keepReturnId)
            val nextRotate = when {
                obj.has("rotatePartners") -> obj.optBoolean("rotatePartners", false)
                carriesFullLobbyState -> false // Server omits rotatePartners when off
                else -> cur.rotatePartners
            }
            cur.copy(
                lobbyId = obj.optString("lobbyId", cur.lobbyId ?: ""),
                name = obj.optString("name", cur.name),
                mode = mode,
                capacity = if (obj.has("capacity")) obj.optInt("capacity", mode.seatCount) else cur.capacity,
                host = if (obj.has("host")) obj.optString("host", "").takeIf { it.isNotEmpty() } else cur.host,
                hasSettings = cur.hasSettings || settings != null || obj.has("members"),
                spectatorsCanTalk = settings?.optBoolean("spectatorsCanTalk", true) ?: cur.spectatorsCanTalk,
                rotatePartners = nextRotate,
                members = members,
                expected = expected ?: if (obj.has("members")) emptyList() else cur.expected,
                messages = messages ?: cur.messages,
                rejoiningLobbyId = null,
                returnFromGameId = if (keepReturnId) returnFromGameId else null,
            )
        }
        if (obj.has("lobbyId") && !keepReturnId) {
            restartNotice.survived()
        }
    }

    private fun handleLeftLobby() {
        lobbyRejoinTimeoutJob?.cancel()
        if (store.screen.value == AppScreen.GAME && store.lobby.value.returnFromGameId != null) {
            // Keep results screen up; Return to Lobby will go to Main Room
            store.updateLobby { LobbyState() }
            return
        }
        store.updateLobby { LobbyState() }
        if (store.screen.value == AppScreen.GAME_LOBBY) {
            voice?.shutdown()
            store.setScreen(AppScreen.MAIN_ROOM)
            emitJoinMainRoom()
        }
    }

    private fun armLobbyRejoinTimeout(lobbyId: String) {
        lobbyRejoinTimeoutJob?.cancel()
        lobbyRejoinTimeoutJob = scope.launch {
            delay(15_000L)
            if (store.lobby.value.rejoiningLobbyId == lobbyId && store.connection.value.isConnected) {
                abandonLobbyRejoin("Couldn't get back into the lobby")
            }
        }
    }

    fun abandonLobbyRejoin(toastMessage: String? = null) {
        lobbyRejoinTimeoutJob?.cancel()
        abandonedLobbyRejoinId = store.lobby.value.rejoiningLobbyId ?: store.lobby.value.lobbyId
        store.updateLobby { LobbyState() }
        voice?.shutdown()
        store.setScreen(AppScreen.MAIN_ROOM)
        emitJoinMainRoom()
        if (toastMessage != null) store.showToast(toastMessage, isError = true)
    }

    private fun armTournamentRejoinTimeout(tournamentId: String) {
        tournamentRejoinTimeoutJob?.cancel()
        tournamentRejoinTimeoutJob = scope.launch {
            delay(15_000L)
            if (store.tournament.value.rejoiningTournamentId == tournamentId && store.connection.value.isConnected) {
                abandonTournamentRejoin("Couldn't get back into the tournament")
            }
        }
    }

    fun abandonTournamentRejoin(toastMessage: String? = null) {
        tournamentRejoinTimeoutJob?.cancel()
        rejoinWatchdogJob?.cancel()
        rejoinWatchdogJob = null
        if (toastMessage == null) {
            // User-initiated leave while rejoining: do not misattribute the resulting tournamentLeft to a restart (r3-network-2).
            restartNotice.survived()
        }
        abandonedTournamentRejoinId = store.tournament.value.rejoiningTournamentId ?: store.tournament.value.tournamentId
        store.updateTournament { TournamentState() }
        voice?.shutdown()
        store.setScreen(AppScreen.MAIN_ROOM)
        emit(SocketEvents.Client.LEAVE_TOURNAMENT, JSONObject())
        emitJoinMainRoom()
        if (toastMessage != null) store.showToast(toastMessage, isError = true)
    }

    // ---------- Table & Snapshot Handlers ----------

    private fun handleSnapshotCarrier(obj: JSONObject, isRejoin: Boolean, fromSpectatorJoined: Boolean = false) {
        rejoinWatchdogJob?.cancel()
        rejoinWatchdogJob = null
        val snap = SocketParsers.parseSnapshot(obj.optJSONObject("snapshot"))
        if (snap == null || !snap.isSupported) {
            handleBadSnapshot("Unsupported table snapshot")
            return
        }
        if (isRejoin || fromSpectatorJoined) {
            restartNotice.survived()
        }
        val gyb = SocketParsers.parseGybOverlay(obj.optJSONObject("gyb"))
        sound?.cancelPendingForSnapshotOrReset(hardStopTune = false)
        val result = TableReducer.applySnapshot(
            current = store.table.value,
            snapshot = snap,
            gyb = gyb,
            nowElapsedMs = nowElapsedMs(),
        )
        val prevScreen = store.screen.value
        val prevGameId = store.table.value.gameId
        val sameGame = prevScreen == AppScreen.GAME && prevGameId != null && prevGameId == snap.gameId
        if (fromSpectatorJoined) {
            // Preserve a family-lobby extra's active lobby voice session until voiceSettings arrives.
            if (snap.tournament == null && prevScreen == AppScreen.GAME_LOBBY && voice?.hasActiveSession == true) {
                voice?.voiceSettingsGameId = snap.gameId
                store.updateLobby { LobbyState(carriesVoice = true) }
            } else if (!sameGame) {
                voiceFullNotifiedGameId = null
                voiceRoleNoneGameId = null
                voice?.enterWatch()
            } else {
                voice?.tableRejoined(snap.tournament?.tournamentId, snap.gameId)
            }
        } else if (isRejoin) {
            if (!sameGame) {
                voiceFullNotifiedGameId = null
                voiceRoleNoneGameId = null
                voice?.voiceSettingsGameId = null
                voice?.changeRoom()
            } else {
                voice?.tableRejoined(snap.tournament?.tournamentId, snap.gameId)
            }
        }
        store.updateTable { result.state }
        val replay = seqGate.onSnapshotApplied(snap.seq)
        dispatchCues(result.cues)
        replayBufferedEvents(replay)

        if (isRejoin || store.screen.value != AppScreen.GAME) {
            pendingSpectateRejoinGameId = null
            store.setScreen(AppScreen.GAME)
        }
        syncAutoWatchAfterFullState(result.state, snap.viewer.shoulder?.position, isWatchReply = false)
        refreshVoiceCompany()
    }

    private fun handleActionRejected(obj: JSONObject) {
        ackTimeoutJob?.cancel()
        haptics?.error()
        val reason = obj.optString("reason", "Action rejected")
        val friendly = when (reason) {
            "not_your_turn" -> "Not your turn"
            "illegal_card" -> "Illegal card play"
            "invalid_bid" -> "Invalid bid"
            "already_bid" -> "Already bid"
            "already_played" -> "Already played"
            else -> reason.replace('_', ' ').replaceFirstChar { it.uppercase() }
        }
        store.showToast(friendly, isError = true)
        handleSnapshotCarrier(obj, isRejoin = false)
    }

    private fun handleStateSnapshot(obj: JSONObject) {
        val reqId = obj.optString("requestId", "").takeIf { it.isNotEmpty() }

        // Resolve foreground probe timer first
        val wasFgProbe = reqId != null && reqId == fgProbeRequestId
        if (wasFgProbe) {
            fgProbeRequestId = null
            fgProbeJob?.cancel()
            fgProbeJob = null
            store.updateConnection { it.copy(isForegroundProbing = false) }
            if (obj.isNull("snapshot") || !obj.has("snapshot")) {
                if (store.screen.value == AppScreen.MAIN_ROOM) {
                    emitJoinMainRoom()
                    return
                }
                if (store.screen.value != AppScreen.GAME) {
                    dispatchPendingTapIfReady()
                    return
                }
                // On GAME with null snapshot from fg-probe: fall through to lost() + table exit if not ended
            } else {
                dispatchPendingTapIfReady()
            }
        }

        val snapObj = obj.optJSONObject("snapshot")
        if (snapObj == null) {
            flushAfterSnapshotFailure()
            if (store.screen.value == AppScreen.GAME) {
                restartNotice.lost(nowElapsedMs())?.let { store.setRestartAlert(it) }
                val t = store.table.value
                if (t.phase != GamePhase.ENDED && (wasFgProbe || t.unreadableReason != null)) {
                    val tid = t.tournamentId
                    seqGate.reset()
                    sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
                    haptics?.resetTurnCueHistory()
                    store.updateTable { TableState() }
                    if (tid != null) {
                        voice?.changeRoom(sfuTournamentId = tid)
                        store.setScreen(AppScreen.TOURNAMENT_LOBBY)
                        emit(SocketEvents.Client.RETURN_TO_TOURNAMENT, JSONObject())
                    } else {
                        voice?.shutdown()
                        store.setScreen(AppScreen.MAIN_ROOM)
                        emitJoinMainRoom()
                    }
                }
            }
            return
        }

        val snap = SocketParsers.parseSnapshot(snapObj)
        if (snap == null || !snap.isSupported) {
            handleBadSnapshot("Could not decode table snapshot")
            return
        }

        if (wasFgProbe) {
            restartNotice.survived()
        }
        val gyb = SocketParsers.parseGybOverlay(obj.optJSONObject("gyb"))
        sound?.cancelPendingForSnapshotOrReset(hardStopTune = false)
        val result = TableReducer.applySnapshot(
            current = store.table.value,
            snapshot = snap,
            gyb = gyb,
            requestId = reqId,
            nowElapsedMs = nowElapsedMs(),
        )
        val nextTable = if (reqId == "leave-verify") {
            result.state.copy(leaveOutcomeVerified = true)
        } else {
            result.state
        }
        store.updateTable { nextTable }
        val replay = seqGate.onSnapshotApplied(snap.seq)
        dispatchCues(result.cues)
        replayBufferedEvents(replay)
        val isWatchReply = obj.optString("reason", "") == "watchHand"
        syncAutoWatchAfterFullState(nextTable, snap.viewer.shoulder?.position, isWatchReply = isWatchReply)
        refreshVoiceCompany()
    }

    private fun handleBadSnapshot(reason: String) {
        val retries = store.table.value.snapshotRetryCount
        if (retries < 2) {
            store.updateTable { it.copy(snapshotRetryCount = retries + 1, unreadableReason = "Reloading the table…") }
            val backoff = if (retries == 0) 1_000L else 3_000L
            scope.launch {
                delay(backoff)
                emitRequestSnapshot("retry-${retries + 1}")
            }
        } else {
            store.updateTable { it.copy(unreadableReason = reason) }
        }
    }

    private fun routeTableEvent(eventName: String, obj: JSONObject) {
        // Disambiguate spectatorJoined fullState vs room notice
        if (eventName == SocketEvents.Server.SPECTATOR_JOINED && obj.has("snapshot")) {
            newGameTapRouter.onJoinSucceeded()
            handleSnapshotCarrier(obj, isRejoin = true, fromSpectatorJoined = true)
            return
        }

        val seq = if (eventName in SocketEvents.SEQ_EVENTS && obj.has("seq") && !obj.isNull("seq")) {
            obj.optInt("seq")
        } else null

        val envelope = SequencedEnvelope(eventName, seq, obj)
        when (val decision = seqGate.classifyAndRecord(envelope)) {
            SeqDecision.Apply -> applyTableEvent(eventName, obj, catchUp = false)
            SeqDecision.Drop -> return
            is SeqDecision.Gap -> {
                if (decision.requestResync && decision.requestId != null) {
                    errorReporter.report("seqGap", "Seq gap on $eventName (seq=$seq, last=${seqGate.lastSeq})", page = "game")
                    emitRequestSnapshot(decision.requestId)
                }
            }
        }
    }

    private fun replayBufferedEvents(events: List<SequencedEnvelope<JSONObject>>) {
        for (env in events) {
            when (val decision = seqGate.classifyAndRecord(env)) {
                SeqDecision.Apply -> applyTableEvent(env.eventName, env.payload, catchUp = true)
                SeqDecision.Drop -> Unit
                is SeqDecision.Gap -> {
                    if (decision.requestResync && decision.requestId != null) {
                        emitRequestSnapshot(decision.requestId)
                    }
                }
            }
        }
    }

    private fun flushAfterSnapshotFailure() {
        val events = seqGate.flushBufferedOnFailure()
        for (env in events) {
            if (seqGate.acceptFlushed(env)) {
                applyTableEvent(env.eventName, env.payload, catchUp = true)
            }
        }
    }

    private fun applyTableEvent(eventName: String, obj: JSONObject, catchUp: Boolean) {
        val current = store.table.value
        val result: ReduceResult = when (eventName) {
            SocketEvents.Server.START_DRAW -> {
                val teamsArr = obj.optJSONArray("teams")
                val plannedTeams = if (teamsArr != null) {
                    (0 until teamsArr.length()).map { i ->
                        val teamArr = teamsArr.optJSONArray(i)
                        if (teamArr != null) {
                            (0 until teamArr.length()).mapNotNull { j ->
                                val m = teamArr.optJSONObject(j) ?: return@mapNotNull null
                                PlannedTeamMember(m.optString("username", ""), m.optBoolean("isBot", false))
                            }
                        } else emptyList()
                    }
                } else null
                TableReducer.onStartDraw(current, plannedTeams, obj.optBoolean("rotate", false))
            }

            SocketEvents.Server.YOU_DREW -> {
                val card = SocketParsers.parseCard(obj.optJSONObject("card")) ?: return
                TableReducer.onYouDrew(current, card, obj.optInt("drawOrder", 1))
            }

            SocketEvents.Server.PLAYER_DREW -> {
                val card = SocketParsers.parseCard(obj.optJSONObject("card")) ?: return
                TableReducer.onPlayerDrew(current, obj.optString("username", ""), card, obj.optInt("drawOrder", 1), catchUp)
            }

            SocketEvents.Server.POSITION_UPDATE -> {
                val positions = obj.optJSONArray("positions") ?: return
                val sockets = obj.optJSONArray("sockets")
                val usernames = obj.optJSONArray("usernames")
                val pics = obj.optJSONArray("pics")
                val isBots = obj.optJSONArray("isBot")
                val nativeBots = obj.optJSONArray("nativeBot")
                val owners = obj.optJSONArray("owners")
                val avatarUrls = obj.optJSONObject("avatarUrls")

                val seats = (0 until positions.length()).map { i ->
                    val pos = positions.optInt(i, i + 1)
                    val sid = sockets?.optString(i, "")
                    val uObj = usernames?.optJSONObject(i)
                    val uname = uObj?.optString("username", "") ?: usernames?.optString(i, "") ?: ""
                    val pic = (pics?.opt(i) as? Number)?.toInt()
                    val isBot = isBots?.optBoolean(i, false) == true || sid?.startsWith("bot:") == true
                    val isNative = nativeBots?.optBoolean(i, isBot) ?: isBot
                    val owner = owners?.optString(i, "")?.takeIf { it.isNotEmpty() && it != "null" } ?: if (!isBot) uname else null
                    val url = avatarUrls?.optString(pos.toString(), "")?.takeIf { it.isNotEmpty() }
                    SeatInfo(
                        position = pos,
                        username = uname,
                        stockPic = pic,
                        avatarUrl = url,
                        ownerUsername = owner,
                        controller = if (isNative) "bot" else "human",
                        isBot = isBot,
                        isNativeBot = isNative,
                        socketId = sid,
                    )
                }
                TableReducer.onPositionUpdate(current, seats, store.auth.value.username)
            }

            SocketEvents.Server.TEAMS_ANNOUNCED -> {
                val t1 = obj.optJSONArray("team1")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList()
                val t2 = obj.optJSONArray("team2")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList()
                TableReducer.onTeamsAnnounced(current, t1, t2, System.currentTimeMillis())
            }

            SocketEvents.Server.GAME_START -> {
                val trump = SocketParsers.parseCard(obj.optJSONObject("trump")) ?: return
                val hand = SocketParsers.parseCardList(obj.optJSONArray("hand"))
                val hsiObj = obj.optJSONObject("hsiValues")
                val hsiMap = mutableMapOf<Int, Double>()
                if (hsiObj != null) {
                    val keys = hsiObj.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        k.toIntOrNull()?.let { pos -> hsiMap[pos] = hsiObj.optDouble(k, 0.0) }
                    }
                }
                val avatarUrls = obj.optJSONObject("avatarUrls")
                val pInfo = obj.optJSONArray("playerInfo")?.let { arr ->
                    (0 until arr.length()).mapNotNull { i ->
                        val p = arr.optJSONObject(i) ?: return@mapNotNull null
                        val pos = p.optInt("position", i + 1)
                        SeatInfo(
                            position = pos,
                            username = p.optString("username", ""),
                            stockPic = (p.opt("pic") as? Number)?.toInt(),
                            avatarUrl = avatarUrls?.optString(pos.toString(), "")?.takeIf { it.isNotEmpty() },
                        )
                    }
                } ?: emptyList()
                val gybScores = obj.optJSONObject("gyb")?.optJSONArray("scores")?.let { a -> (0 until a.length()).map { a.optInt(it, 0) } }
                val shoulderObj = obj.optJSONObject("shoulder")
                val shoulder = shoulderObj?.let { s ->
                    SnapshotShoulder(
                        position = s.optInt("position", 1),
                        hand = SocketParsers.parseCardList(s.optJSONArray("hand")),
                        hsi = if (s.has("hsi") && !s.isNull("hsi")) s.optDouble("hsi") else null,
                    )
                }
                val pos = if (obj.has("position") && !obj.isNull("position")) obj.optInt("position") else null
                TableReducer.onGameStart(
                    state = current,
                    gameId = obj.optString("gameId", current.gameId ?: ""),
                    hand = hand,
                    trump = trump,
                    score1 = obj.optInt("score1", current.score.team1),
                    score2 = obj.optInt("score2", current.score.team2),
                    dealer = obj.optInt("dealer", 1),
                    position = pos,
                    currentHand = obj.optInt("currentHand", 1),
                    hsiByPosition = hsiMap,
                    playerInfo = pInfo,
                    gybScores = gybScores,
                    shoulder = shoulder,
                    catchUp = catchUp,
                )
            }

            SocketEvents.Server.BID_RECEIVED -> {
                val bidVal = obj.opt("bid")?.toString() ?: return
                val pos = obj.optInt("position", 1)
                val arr = obj.optJSONArray("bidArray")?.let { a ->
                    (0 until a.length()).map { idx -> if (a.isNull(idx)) null else a.opt(idx)?.toString() }
                }
                if (current.myPosition == pos) ackTimeoutJob?.cancel()
                TableReducer.onBidReceived(current, pos, bidVal, arr, catchUp)
            }

            SocketEvents.Server.DONE_BIDDING -> {
                val bids = obj.optJSONArray("bids")?.let { a ->
                    (0 until a.length()).map { idx -> if (a.isNull(idx)) null else a.opt(idx)?.toString() }
                } ?: emptyList()
                val tb = obj.optJSONObject("teamBids")
                val mult = obj.optJSONObject("mults")
                val forbidden = obj.optJSONObject("gyb")?.optJSONObject("forbidden")?.let { f ->
                    ForbiddenBidInfo(f.optInt("position", 1), f.optInt("bid", 0))
                }
                TableReducer.onDoneBidding(
                    state = current,
                    bids = bids,
                    lead = obj.optInt("lead", 1),
                    teamBids = TeamPair(tb?.optInt("team1", 0) ?: 0, tb?.optInt("team2", 0) ?: 0),
                    mults = TeamPair(mult?.optInt("team1", 1) ?: 1, mult?.optInt("team2", 1) ?: 1),
                    gybForbidden = forbidden,
                    catchUp = catchUp,
                )
            }

            SocketEvents.Server.DESTROY_HANDS -> TableReducer.onDestroyHands(current)

            SocketEvents.Server.UPDATE_TURN -> TableReducer.onUpdateTurn(current, obj.optInt("currentTurn", 1), catchUp)

            SocketEvents.Server.CARD_PLAYED -> {
                val card = SocketParsers.parseCard(obj.optJSONObject("card")) ?: return
                val pos = obj.optInt("position", 1)
                if (current.myPosition == pos) {
                    ackTimeoutJob?.cancel()
                    // Mismatch check
                    val pendingCard = current.pending?.card
                    if (pendingCard != null && pendingCard != card) {
                        emitRequestSnapshot("mismatch-${ackCounter.incrementAndGet()}")
                    }
                }
                TableReducer.onCardPlayed(current, card, pos, obj.optBoolean("trumpBroken", false), catchUp)
            }

            SocketEvents.Server.TRICK_COMPLETE -> TableReducer.onTrickComplete(current, obj.optInt("winner", 1), catchUp)

            SocketEvents.Server.HAND_COMPLETE -> {
                val sc = obj.optJSONObject("score")
                val gyb = obj.optJSONObject("gyb")
                val gybScores = gyb?.optJSONArray("scores")?.let { a -> (0 until a.length()).map { a.optInt(it, 0) } }
                val gybMade = gyb?.optJSONArray("made")?.let { a -> (0 until a.length()).map { a.optInt(it, 0) } }
                TableReducer.onHandComplete(
                    state = current,
                    score = TeamPair(sc?.optInt("team1", 0) ?: 0, sc?.optInt("team2", 0) ?: 0),
                    team1Tricks = obj.optInt("team1Tricks", 0),
                    team2Tricks = obj.optInt("team2Tricks", 0),
                    gybScores = gybScores,
                    gybMade = gybMade,
                    scorecardRow = SocketParsers.parseScorecardHand(obj.optJSONObject("scorecardRow")),
                    catchUp = catchUp,
                )
            }

            SocketEvents.Server.GAME_END -> {
                val sc = obj.optJSONObject("score")
                val statsObj = obj.optJSONObject("playerStats")
                val statsList = mutableListOf<PlayerEndStats>()
                if (statsObj != null) {
                    for (pos in 1..current.seatCount) {
                        val s = statsObj.optJSONObject(pos.toString()) ?: continue
                        statsList.add(
                            PlayerEndStats(
                                position = pos,
                                username = s.optString("username", current.seats[pos]?.username ?: "Seat $pos"),
                                totalBids = s.optInt("totalBids", 0),
                                totalTricks = s.optInt("totalTricks", 0),
                                setsCaused = s.optInt("setsCaused", 0),
                                totalHsi = s.optDouble("totalHSI", 0.0),
                                avgHsi = s.optDouble("avgHSI", 0.0),
                            )
                        )
                    }
                }
                val gyb = obj.optJSONObject("gyb")
                val gybScores = gyb?.optJSONArray("scores")?.let { a -> (0 until a.length()).map { a.optInt(it, 0) } }
                val gybMade = gyb?.optJSONArray("made")?.let { a -> (0 until a.length()).map { a.optInt(it, 0) } }
                val gybWinners = gyb?.optJSONArray("winners")?.let { a -> (0 until a.length()).map { a.optInt(it, 1) } }
                val scorecard = obj.optJSONArray("scorecard")?.let { arr ->
                    (0 until arr.length()).mapNotNull { SocketParsers.parseScorecardHand(arr.optJSONObject(it)) }
                } ?: emptyList()

                val endData = GameEndData(
                    score = TeamPair(sc?.optInt("team1", 0) ?: 0, sc?.optInt("team2", 0) ?: 0),
                    playerStats = statsList,
                    tournamentId = obj.optString("tournamentId", "").takeIf { it.isNotEmpty() && it != "null" },
                    gybScores = gybScores,
                    gybMade = gybMade,
                    gybWinners = gybWinners,
                    scorecard = scorecard,
                )
                lobbyReturnFallbackJob?.cancel()
                TableReducer.onGameEnd(current, endData, catchUp)
            }

            SocketEvents.Server.ABORT_GAME -> {
                val reason = obj.optString("reason", "")
                seqGate.reset()
                sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
                haptics?.resetTurnCueHistory()
                val restartMsg = restartNotice.lost(nowElapsedMs())
                if (restartMsg != null) {
                    store.setRestartAlert(restartMsg)
                } else {
                    NoticeText.abortText(reason)?.let { store.showToast(it, isError = false) }
                }
                val tournamentId = current.tournamentId
                if (tournamentId != null) {
                    store.updateTable { TableState() }
                    voice?.changeRoom(sfuTournamentId = tournamentId)
                    store.setScreen(AppScreen.TOURNAMENT_LOBBY)
                    emit(SocketEvents.Client.RETURN_TO_TOURNAMENT, JSONObject())
                    refreshVoiceCompany()
                    return
                } else {
                    store.updateTable { TableState() }
                    voice?.shutdown()
                    store.setScreen(AppScreen.MAIN_ROOM)
                    emitJoinMainRoom()
                    return
                }
            }

            SocketEvents.Server.RAINBOW -> TableReducer.onRainbow(current, obj.optInt("position", 1), catchUp)

            SocketEvents.Server.CHAT_MESSAGE -> {
                val sender = obj.optString("username", "")
                if (sender.isNotEmpty() && sender in store.safety.value.blockedUsers) {
                    ReduceResult(current)
                } else {
                    TableReducer.onChatMessage(
                        state = current,
                        position = if (obj.has("position") && !obj.isNull("position")) obj.optInt("position") else null,
                        username = sender,
                        message = obj.optString("message", ""),
                        isSpectator = obj.optBoolean("isSpectator", false),
                        logOpen = isGameLogOpen,
                        myUsername = store.auth.value.username,
                    )
                }
            }

            SocketEvents.Server.GAME_LOG_ENTRY -> {
                val fault = obj.optJSONObject("fault")?.let { LogFaultInfo(it.optInt("position"), it.optInt("bid"), it.optInt("took")) }
                val help = obj.optJSONObject("help")?.let { LogHelpInfo(it.optInt("position")) }
                val tut = obj.optJSONObject("tutorial")?.let { LogTutorialInfo(it.optInt("position"), it.optBoolean("on")) }
                TableReducer.onGameLogEntry(
                    state = current,
                    message = obj.optString("message", ""),
                    type = obj.optString("type", "system"),
                    fault = fault,
                    help = help,
                    tutorial = tut,
                    logOpen = isGameLogOpen,
                )
            }

            SocketEvents.Server.SPECTATOR_JOINED -> {
                val count = obj.optInt("spectatorCount", current.spectatorCount)
                ReduceResult(current.copy(spectatorCount = count))
            }

            SocketEvents.Server.SPECTATORS_UPDATED -> {
                val gid = obj.optString("gameId", "")
                if (gid.isNotEmpty() && current.gameId != null && gid != current.gameId) {
                    ReduceResult(current)
                } else {
                    val specs = obj.optJSONArray("spectators")?.let { arr ->
                        (0 until arr.length()).mapNotNull { i ->
                            val sp = arr.optJSONObject(i) ?: return@mapNotNull null
                            val picInt = (sp.opt("pic") as? Number)?.toInt()
                            SpectatorEntry(
                                username = sp.optString("username", ""),
                                pic = picInt?.let { JsonPrimitive(it) },
                                avatarUrl = sp.optString("avatarUrl", "").takeIf { it.isNotEmpty() },
                                shoulder = if (sp.has("shoulder") && !sp.isNull("shoulder")) sp.optInt("shoulder") else null,
                            )
                        }
                    } ?: emptyList()
                    ReduceResult(current.copy(spectators = specs, spectatorCount = obj.optInt("count", specs.size)))
                }
            }

            SocketEvents.Server.PLAYER_DISCONNECTED -> {
                val pos = obj.optInt("position", -1)
                val seats = current.seats.toMutableMap()
                seats[pos]?.let { seats[pos] = it.copy(presence = "grace") }
                ReduceResult(current.copy(seats = seats))
            }

            SocketEvents.Server.PLAYER_RECONNECTED -> {
                val pos = obj.optInt("position", -1)
                val seats = current.seats.toMutableMap()
                seats[pos]?.let { seats[pos] = it.copy(presence = "connected", offeredResign = false) }
                ReduceResult(current.copy(seats = seats, disconnectOffers = current.disconnectOffers.filterNot { it.position == pos }))
            }

            SocketEvents.Server.RESIGNATION_AVAILABLE -> {
                val pos = obj.optInt("position", -1)
                val uname = obj.optString("username", current.seats[pos]?.ownerName ?: "Player")
                val idle = obj.optBoolean("idle", false)
                val seats = current.seats.toMutableMap()
                seats[pos]?.let { seats[pos] = it.copy(presence = if (idle) it.presence else "resignable", offeredResign = true) }
                val offer = DisconnectBannerOffer(pos, uname, idle)
                val offers = current.disconnectOffers.filterNot { it.position == pos } + offer
                ReduceResult(current.copy(seats = seats, disconnectOffers = offers))
            }

            SocketEvents.Server.PLAYER_RESIGNED -> {
                val pos = obj.optInt("position", -1)
                val botName = obj.optString("botUsername", "Bot")
                val botPic = (obj.opt("botPic") as? Number)?.toInt()
                val seats = current.seats.toMutableMap()
                seats[pos]?.let {
                    seats[pos] = it.copy(
                        username = botName,
                        ownerUsername = it.ownerUsername ?: it.username.takeIf { u -> u.isNotEmpty() && !it.isNativeBot },
                        stockPic = botPic ?: it.stockPic,
                        avatarUrl = null,
                        controller = "resignBot",
                        presence = "away",
                        isBot = true,
                        offeredResign = false,
                    )
                }
                ReduceResult(current.copy(seats = seats, disconnectOffers = current.disconnectOffers.filterNot { it.position == pos }))
            }

            SocketEvents.Server.PLAYER_LAZY_MODE -> {
                val pos = obj.optInt("position", -1)
                val botName = obj.optString("botUsername", "Bot")
                val botPic = (obj.opt("botPic") as? Number)?.toInt()
                val seats = current.seats.toMutableMap()
                seats[pos]?.let {
                    seats[pos] = it.copy(
                        username = botName,
                        ownerUsername = it.ownerUsername ?: it.username.takeIf { u -> u.isNotEmpty() && !it.isNativeBot },
                        stockPic = botPic ?: it.stockPic,
                        avatarUrl = null,
                        controller = "lazyBot",
                        isBot = true,
                        isLazy = true,
                    )
                }
                val newRole = if (current.myPosition == pos) "lazyWatcher" else current.viewerRole
                ReduceResult(current.copy(seats = seats, viewerRole = newRole))
            }

            SocketEvents.Server.PLAYER_ACTIVE_MODE -> {
                val pos = obj.optInt("position", -1)
                val uname = obj.optString("username", "")
                val pic = (obj.opt("pic") as? Number)?.toInt()
                val url = obj.optString("avatarUrl", "").takeIf { it.isNotEmpty() }
                val seats = current.seats.toMutableMap()
                seats[pos]?.let {
                    val restoredName = uname.ifEmpty { it.ownerUsername ?: it.username }
                    seats[pos] = it.copy(
                        username = restoredName,
                        ownerUsername = restoredName,
                        stockPic = pic ?: it.stockPic,
                        avatarUrl = url,
                        controller = "human",
                        presence = "connected",
                        isBot = false,
                        isLazy = false,
                    )
                }
                val mine = current.myPosition == pos
                val newRole = if (mine) "seat" else current.viewerRole
                if (mine) takeBackTimeoutJob?.cancel()
                val next = current.copy(
                    seats = seats,
                    viewerRole = newRole,
                    takingBackControl = current.takingBackControl && !mine,
                )
                val cues = mutableListOf<TableCue>()
                val wasMyTurn = current.myTurnToBid || current.myTurnToPlay
                val isMyTurn = next.myTurnToBid || next.myTurnToPlay
                if (!catchUp && !wasMyTurn && isMyTurn && next.gameId != null) {
                    val action = if (next.phase == GamePhase.BIDDING) "bid" else "play"
                    cues.add(TableCue.TurnOpened(next.gameId, next.dealSeq, action, next.trickNumber))
                }
                ReduceResult(next, cues)
            }

            SocketEvents.Server.SEAT_LEFT -> {
                val pos = obj.optInt("position", -1)
                val seats = current.seats.toMutableMap()
                seats[pos]?.let { seats[pos] = it.copy(presence = "gone") }
                ReduceResult(current.copy(seats = seats))
            }

            SocketEvents.Server.BID_CLOCK -> {
                val running = obj.optBoolean("running", false)
                if (running) {
                    val clock = BidClockState(
                        position = obj.optInt("position", 1),
                        deadlineElapsedMs = nowElapsedMs() + obj.optLong("inMs", 30_000L),
                        durationMs = obj.optLong("durationMs", 30_000L),
                    )
                    ReduceResult(current.copy(bidClock = clock), listOf(TableCue.BidClockUpdated(clock)))
                } else {
                    val reason = obj.optString("reason", "")
                    val timedOutPos = if (obj.has("position") && !obj.isNull("position")) obj.optInt("position", -1) else current.bidClock?.position ?: -1
                    if (!catchUp &&
                        reason == "timeout" &&
                        timedOutPos == current.myPosition &&
                        !current.isPureSpectator &&
                        !current.isLazy
                    ) {
                        store.showToast("Time ran out: you bid 0", isError = false)
                    }
                    ReduceResult(current.copy(bidClock = null), listOf(TableCue.BidClockUpdated(null, reason)))
                }
            }

            SocketEvents.Server.WATCH_HAND_REFUSED -> {
                val gid = obj.optString("gameId", "").ifEmpty { current.gameId ?: "" }
                val reason = obj.optString("reason", "")
                val ownPos = if (obj.has("ownPosition") && !obj.isNull("ownPosition")) obj.optInt("ownPosition", -1).takeIf { it in 1..current.seatCount } else null
                when (reason) {
                    "own_seat" -> {
                        if (gid.isNotEmpty() && ownPos != null) {
                            watchOwnSeatByGame[gid] = ownPos
                            val explicitTable = watchChoices.containsKey(gid) && watchChoices[gid] == null
                            if (!explicitTable) {
                                watchSelectedByGame[gid] = ownPos
                                emitWatchHandRaw(gid, ownPos)
                            }
                        }
                    }
                    "tournament", "not_spectating" -> {
                        if (gid.isNotEmpty()) watchSelectedByGame.remove(gid)
                        store.updateTable { it.copy(shoulderPosition = null, shoulderHand = emptyList(), shoulderHsi = null) }
                    }
                    "not_dealt", "unavailable" -> {
                        // Will re-request on deal / next snapshot without alarming the spectator.
                    }
                    else -> {
                        store.showToast(obj.optString("message", "Can't watch that hand right now."), isError = false)
                    }
                }
                ReduceResult(current)
            }

            SocketEvents.Server.ASSIST_HINT -> {
                val hint = SocketParsers.parseAssistHint(obj)
                if (AssistRules.isWelcome(hint)) {
                    // Match iOS TutorialRules.hiddenWelcomeText (gap-parity-4): no card with missing Turn off button.
                    val gid = current.gameId ?: ""
                    val nextLog = if (gid.isNotEmpty() && welcomeLoggedGameIds.add(gid)) {
                        current.log + TableLogEntry(
                            id = System.nanoTime(),
                            message = AssistRules.HIDDEN_WELCOME_LOG_LINE,
                            type = "hint",
                        )
                    } else {
                        current.log
                    }
                    ReduceResult(current.copy(log = nextLog.takeLast(500)))
                } else if (hint.kind == "tip") {
                    TableReducer.onTutorialTip(current, hint)
                } else if (hint.kind == "bid" || hint.kind == "card") {
                    val updatedAssistState = if (hint.watchedPosition == null) {
                        current.assistState.copy(
                            uses = hint.uses,
                            freeUses = hint.freeUses,
                            assisted = hint.assisted,
                            unlimited = hint.unlimited,
                        )
                    } else {
                        current.assistState
                    }
                    if (!AssistRules.isLive(hint, current)) {
                        val nextLog = if (hint.watchedPosition == null && hint.source != "tutorial") {
                            (current.log + TableLogEntry(id = System.nanoTime(), message = AssistRules.LATE_LINE, type = "hint")).takeLast(500)
                        } else {
                            current.log
                        }
                        ReduceResult(current.copy(assistState = updatedAssistState, log = nextLog))
                    } else {
                        ReduceResult(current.copy(activeHint = hint, assistState = updatedAssistState))
                    }
                } else {
                    // kind == "status": do not overwrite a live bid/card advice card with a status line like "One moment..." (r4-table-8).
                    val existing = current.activeHint
                    if (existing != null &&
                        (existing.kind == "bid" || existing.kind == "card") &&
                        AssistRules.isLive(existing, current)
                    ) {
                        ReduceResult(current)
                    } else {
                        ReduceResult(current.copy(activeHint = hint))
                    }
                }
            }

            SocketEvents.Server.ASSIST_STATE -> {
                val st = AssistState(
                    tutorial = obj.optBoolean("tutorial", false),
                    auto = obj.optBoolean("auto", false),
                    uses = obj.optInt("uses", 0),
                    freeUses = obj.optInt("freeUses", 3),
                    assisted = obj.optBoolean("assisted", false),
                    unlimited = obj.optBoolean("unlimited", false),
                )
                val clearTut = !st.tutorial
                ReduceResult(
                    current.copy(
                        assistState = st,
                        activeTip = if (clearTut) null else current.activeTip,
                        activeHint = if (clearTut && current.activeHint?.source == "tutorial") null else current.activeHint,
                    )
                )
            }

            SocketEvents.Server.VOICE_PEER_LEFT -> {
                val sid = obj.optString("socketId", "")
                if (sid.isNotEmpty()) voice?.onVoicePeerLeft(sid)
                ReduceResult(current)
            }

            else -> ReduceResult(current)
        }

        store.updateTable { result.state }
        dispatchCues(result.cues)
        if (eventName == SocketEvents.Server.GAME_START && result.state.isPureSpectator) {
            val servedPos = obj.optJSONObject("shoulder")?.optInt("position", -1)?.takeIf { it in 1..result.state.seatCount }
            syncAutoWatchAfterDeal(result.state, servedPos)
        }
        if (eventName in setOf(
                SocketEvents.Server.POSITION_UPDATE,
                SocketEvents.Server.SEAT_LEFT,
                SocketEvents.Server.PLAYER_RESIGNED,
                SocketEvents.Server.SPECTATORS_UPDATED,
                SocketEvents.Server.PLAYER_LAZY_MODE,
                SocketEvents.Server.PLAYER_ACTIVE_MODE,
                SocketEvents.Server.GAME_END,
                SocketEvents.Server.VOICE_PEER_LEFT,
            )
        ) {
            refreshVoiceCompany()
        }
    }

    private fun dispatchCues(cues: List<TableCue>) {
        for (cue in cues) {
            val isStillMyTurn: () -> Boolean = {
                val t = store.table.value
                val cueGameId = (cue as? TableCue.TurnOpened)?.gameId
                store.screen.value == AppScreen.GAME &&
                    t.gameId != null &&
                    (cueGameId == null || t.gameId == cueGameId) &&
                    (t.myTurnToBid || t.myTurnToPlay)
            }
            sound?.handleCue(cue, isStillMyTurn = isStillMyTurn)
            when (cue) {
                is TableCue.TrickWonSound -> if (cue.isOurs) haptics?.success()
                is TableCue.TurnOpened -> {
                    val key = TurnCueKey(cue.gameId, cue.dealSeq, cue.action, cue.trickNo)
                    haptics?.scheduleTurnHaptic(key, isStillMyTurn)
                }
                is TableCue.TurnClosed -> haptics?.cancelPendingTurnHaptic()
                else -> {}
            }
        }
    }

    // ---------- Tournament & Cut Handlers ----------

    private fun handleTournamentEntered(obj: JSONObject) {
        rejoinWatchdogJob?.cancel()
        rejoinWatchdogJob = null
        val tid = obj.optString("tournamentId", "")
        if (abandonedTournamentRejoinId != null && abandonedTournamentRejoinId == tid) {
            abandonedTournamentRejoinId = null
            // The tournament survived the restart; do not let the follow-up tournamentLeft claim it died (r3-network-2).
            restartNotice.survived()
            return
        }
        tournamentRejoinTimeoutJob?.cancel()
        restartNotice.survived()
        voiceFullNotifiedGameId = null
        voiceRoleNoneGameId = null
        voice?.voiceSettingsGameId = null
        voice?.changeRoom(sfuTournamentId = tid.takeIf { it.isNotEmpty() })
        store.updateTournament { cur -> SocketParsers.parseTournamentState(obj, if (cur.tournamentId == tid) cur else TournamentState()) }
        store.setScreen(AppScreen.TOURNAMENT_LOBBY)
        refreshVoiceCompany()
    }

    private fun handleTournamentPlayerLeft(obj: JSONObject) {
        val cur = store.tournament.value
        val newCreator = obj.optString("newCreator", "").takeIf { it.isNotEmpty() && it != "null" }
        val prevCreator = cur.creatorUsername
        store.updateTournament {
            it.copy(
                players = SocketParsers.parseTournamentPlayers(obj.optJSONArray("players")) ?: it.players,
                creatorUsername = newCreator ?: it.creatorUsername,
            )
        }
        if (cur.tournamentId != null && cur.phase != "complete" && newCreator != null && newCreator != prevCreator) {
            val msg = if (newCreator.equals(store.auth.value.username, ignoreCase = true)) {
                "You are now the tournament host"
            } else {
                "$newCreator is now the tournament host"
            }
            store.showToast(msg, isError = false)
        }
    }

    private fun handleCutStart(obj: JSONObject) {
        val cands = obj.optJSONArray("candidates")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList()
        val startsIn = obj.optLong("startsInMs", 2500L)
        store.updateTournament { cur ->
            cur.copy(
                phase = "cut",
                cut = CutForABuckState(
                    active = true,
                    stage = CutStage.GATHER,
                    candidates = cands,
                    participants = emptyList(),
                    alive = emptyList(),
                    deckCount = obj.optInt("deckCount", 54 * maxOf(1, (cands.size + 53) / 54)),
                    startsAtElapsedMs = nowElapsedMs() + startsIn,
                ),
            )
        }
    }

    private fun handleCutRound(obj: JSONObject) {
        val round = obj.optInt("round", 1)
        val participants = obj.optJSONArray("participants")?.let { a -> (0 until a.length()).map { a.optString(it, "") } }
        val alive = obj.optJSONArray("alive")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList()
        val closesIn = obj.optLong("closesInMs", 15_000L)
        val reshuffled = obj.optBoolean("reshuffled", false)
        store.updateTournament { cur ->
            val nextParticipants = participants ?: cur.cut.participants
            cur.copy(
                phase = "cut",
                cut = cur.cut.copy(
                    active = true,
                    stage = CutStage.DRAWING,
                    round = round,
                    participants = nextParticipants,
                    alive = alive.ifEmpty { nextParticipants },
                    deckCount = obj.optInt("deckCount", cur.cut.deckCount),
                    reshuffled = reshuffled,
                    historyByUser = if (reshuffled) emptyMap() else cur.cut.historyByUser,
                    drawnSlotsByUser = emptyMap(),
                    autoDrawnUsers = emptySet(),
                    revealedDraws = emptyList(),
                    eliminatedThisRound = emptySet(),
                    redraw = false,
                    startsAtElapsedMs = null,
                    closesAtElapsedMs = nowElapsedMs() + closesIn,
                ),
            )
        }
    }

    private fun handleCutDrew(obj: JSONObject) {
        val round = obj.optInt("round", -1)
        val uname = obj.optString("username", "")
        if (uname.isEmpty()) return
        val slot = obj.optInt("slot", 0)
        val auto = obj.optBoolean("auto", false)
        sound?.play(com.babonline.android.platform.SoundKind.DRAW, 0.8f)
        store.updateTournament { cur ->
            if (round > 0 && cur.cut.round > 0 && round != cur.cut.round) return@updateTournament cur
            cur.copy(
                cut = cur.cut.copy(
                    drawnSlotsByUser = cur.cut.drawnSlotsByUser + (uname to slot),
                    autoDrawnUsers = if (auto) cur.cut.autoDrawnUsers + uname else cur.cut.autoDrawnUsers - uname,
                ),
            )
        }
    }

    private fun handleCutLeft(obj: JSONObject) {
        val uname = obj.optString("username", "")
        if (uname.isEmpty()) return
        val alive = obj.optJSONArray("alive")?.let { a -> (0 until a.length()).map { a.optString(it, "") } }
        val r = obj.optInt("round", 0)
        store.updateTournament { cur ->
            val outRound = if (r > 0) r else cur.cut.round
            cur.copy(
                cut = cur.cut.copy(
                    alive = alive ?: cur.cut.alive.filterNot { it == uname },
                    eliminatedRounds = cur.cut.eliminatedRounds + (uname to outRound),
                    leftPlayers = cur.cut.leftPlayers + uname,
                    drawnSlotsByUser = cur.cut.drawnSlotsByUser - uname,
                    autoDrawnUsers = cur.cut.autoDrawnUsers - uname,
                ),
            )
        }
    }

    private fun handleCutReveal(obj: JSONObject) {
        val round = obj.optInt("round", 1)
        val draws = obj.optJSONArray("draws")?.let { arr ->
            (0 until arr.length()).mapNotNull { i ->
                val d = arr.optJSONObject(i) ?: return@mapNotNull null
                val card = SocketParsers.parseCard(d.optJSONObject("card")) ?: return@mapNotNull null
                CutDrawReveal(d.optString("username", ""), d.optInt("slot", 0), card)
            }
        } ?: emptyList()
        val eliminated = obj.optJSONArray("eliminated")?.let { a -> (0 until a.length()).map { a.optString(it, "") }.toSet() } ?: emptySet()
        val alive = obj.optJSONArray("alive")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList()
        val nextInMs = if (obj.has("nextInMs") && !obj.isNull("nextInMs")) obj.optLong("nextInMs", -1L).takeIf { it >= 0L } else null

        store.updateTournament { cur ->
            val hist = cur.cut.historyByUser.toMutableMap()
            for (d in draws) {
                hist[d.username] = (hist[d.username] ?: emptyList()) + d.card
            }
            val elimRounds = cur.cut.eliminatedRounds.toMutableMap()
            for (e in eliminated) elimRounds[e] = round
            cur.copy(
                cut = cur.cut.copy(
                    stage = if (alive.size == 1) CutStage.WINNER else CutStage.REVEAL,
                    revealedDraws = draws,
                    lastRevealRound = round,
                    historyByUser = hist,
                    eliminatedThisRound = eliminated,
                    eliminatedRounds = elimRounds,
                    alive = alive,
                    drawnSlotsByUser = emptyMap(),
                    autoDrawnUsers = emptySet(),
                    deckCount = (cur.cut.deckCount - draws.size).coerceAtLeast(0),
                    redraw = obj.optBoolean("redraw", false),
                    closesAtElapsedMs = nextInMs?.let { nowElapsedMs() + it },
                ),
            )
        }
    }

    private fun handleCutWinner(obj: JSONObject) {
        val winner = obj.optString("winner", "")
        val participants = obj.optJSONArray("participants")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList()
        val rounds = obj.optInt("rounds", 1)
        val isMe = winner.equals(store.auth.value.username, ignoreCase = true)
        sound?.play(if (isMe) com.babonline.android.platform.SoundKind.GAME_WON else com.babonline.android.platform.SoundKind.GAME_END, 1.0f)
        store.updateTournament { cur ->
            val elimRounds = cur.cut.eliminatedRounds.toMutableMap()
            for (u in cur.cut.alive) {
                if (!u.equals(winner, ignoreCase = true) && u !in elimRounds) {
                    elimRounds[u] = cur.cut.round
                }
            }
            cur.copy(
                cut = cur.cut.copy(
                    stage = CutStage.WINNER,
                    winner = winner.ifEmpty { cur.cut.winner },
                    participants = participants.ifEmpty { cur.cut.participants },
                    alive = if (winner.isNotEmpty()) listOf(winner) else cur.cut.alive,
                    eliminatedRounds = elimRounds,
                    drawnSlotsByUser = emptyMap(),
                    autoDrawnUsers = emptySet(),
                    closesAtElapsedMs = null,
                ),
                cutResult = CutResult(winner, participants, rounds),
            )
        }
    }

    // ---------- Profile, Leaderboard, Records & Players Handlers ----------

    private fun matchesCurrentScope(obj: JSONObject): Boolean {
        val echoed = obj.optString("scope", "").takeIf { it.isNotEmpty() } ?: return true
        return echoed == store.profile.value.scope.wire
    }

    private fun handleProfileResponse(obj: JSONObject, isOwn: Boolean) {
        val ok = obj.optBoolean("success", false)
        if (ok) {
            if (!matchesCurrentScope(obj)) return
            val data = SocketParsers.parseProfileData(obj)
            store.updateProfile {
                if (isOwn) it.copy(ownProfile = data, ownProfileLoading = false, ownProfileError = null)
                else it.copy(viewedProfile = data, viewedProfileLoading = false, viewedProfileError = null)
            }
        } else {
            val msg = obj.optString("message", "This player has no profile.")
            store.updateProfile {
                if (isOwn) it.copy(ownProfileLoading = false, ownProfileError = msg)
                else it.copy(viewedProfileLoading = false, viewedProfileError = msg)
            }
        }
    }

    private fun handleLeaderboardResponse(obj: JSONObject) {
        if (!matchesCurrentScope(obj)) return
        val rows = SocketParsers.parseLeaderboardResponse(obj)
        if (rows == null) {
            store.updateProfile {
                it.copy(
                    leaderboardLoading = false,
                    leaderboardError = obj.optString("message", "Could not load leaderboard."),
                    leaderboardRateLimited = false,
                )
            }
            return
        }
        store.updateProfile {
            it.copy(
                leaderboard = rows,
                leaderboardLoading = false,
                leaderboardError = null,
                leaderboardRateLimited = false,
            )
        }
    }

    private fun handleRecordsResponse(obj: JSONObject) {
        if (!matchesCurrentScope(obj)) return
        if (!obj.optBoolean("success", false)) {
            store.updateProfile {
                it.copy(
                    recordsLoading = false,
                    recordsError = obj.optString("message", "Could not load records."),
                    recordsRateLimited = false,
                )
            }
            return
        }
        val periods = SocketParsers.parseRecordsResponse(obj)
        store.updateProfile {
            it.copy(
                records = periods,
                recordsLoading = false,
                recordsError = null,
                recordsRateLimited = false,
            )
        }
    }

    private fun handleSearchPlayersResponse(obj: JSONObject) {
        val echoedQuery = obj.optString("query", "").trim()
        val currentQuery = store.profile.value.searchQuery.trim()
        if (echoedQuery.isNotEmpty() && !echoedQuery.equals(currentQuery, ignoreCase = true)) {
            return // Stale reply for an earlier keystroke
        }
        searchTimeoutJob?.cancel()
        if (obj.has("success") && !obj.optBoolean("success", true)) {
            store.updateProfile {
                it.copy(
                    searchLoading = false,
                    searchError = obj.optString("message", "Could not search players."),
                )
            }
            return
        }
        val avatarUrls = obj.optJSONObject("avatarUrls")
        val arr = obj.optJSONArray("players") ?: JSONArray()
        val rows = (0 until arr.length()).mapNotNull { i ->
            val p = arr.optJSONObject(i) ?: return@mapNotNull null
            val uname = p.optString("username", "")
            if (uname.isEmpty()) return@mapNotNull null
            PlayerSearchRow(
                username = uname,
                stockPic = (p.opt("profilePic") as? Number)?.toInt(),
                avatarUrl = avatarUrls?.optString(uname, "")?.takeIf { it.isNotEmpty() },
                online = p.optBoolean("online", false),
                gamesPlayed = p.optInt("gamesPlayed", 0),
            )
        }
        store.updateProfile {
            it.copy(
                searchResults = rows,
                searchLoading = false,
                searchError = null,
                searchRateLimited = false,
            )
        }
    }

    private fun handlePlayerCardsResponse(obj: JSONObject) {
        val avatarUrls = obj.optJSONObject("avatarUrls")
        val arr = obj.optJSONArray("players") ?: JSONArray()
        val map = store.profile.value.onlineCards.toMutableMap()
        for (i in 0 until arr.length()) {
            val p = arr.optJSONObject(i) ?: continue
            val uname = p.optString("username", "")
            if (uname.isEmpty()) continue
            map[uname] = PlayerSearchRow(
                username = uname,
                stockPic = (p.opt("profilePic") as? Number)?.toInt(),
                avatarUrl = avatarUrls?.optString(uname, "")?.takeIf { it.isNotEmpty() },
                online = true,
                gamesPlayed = p.optInt("gamesPlayed", 0),
            )
        }
        store.updateProfile { it.copy(onlineCards = map) }
    }

    // ---------- Voice Company Sync ----------

    /** Signed out: voice's remembered mutes and volumes go, and so does Same room's group. */
    private fun forgetVoiceOnSignOut() {
        sameRoom.reset()
        voice?.forgetSessionOnSignOut()
    }

    fun refreshVoiceCompany() {
        val v = voice ?: return
        // Upgrade Gate rule 6: never start voice while gated.
        if (isUpdateGated) {
            v.shutdown()
            return
        }
        val me = store.auth.value.username
        when (store.screen.value) {
            AppScreen.GAME_LOBBY -> {
                val hasCompany = VoiceCompany.hasCompanyInLobby(store.lobby.value, me)
                v.setWanted(true, hasCompany)
            }
            AppScreen.GAME -> {
                val table = store.table.value
                val sfuMembers = if (table.gameId != null && table.gameId == v.sfuTableGameId) {
                    v.sfuMemberNames
                } else {
                    null
                }
                if (!table.isLazy && voiceRoleNoneGameId != null && voiceRoleNoneGameId == table.gameId) {
                    voiceRoleNoneGameId = null
                    v.setRoleNoneBlocked(false)
                }
                val lazyBlocked = table.isLazy && table.gameId != null && table.gameId == voiceRoleNoneGameId
                val wantVoice = !table.isPureSpectator || (table.gameId != null && table.gameId == v.voiceSettingsGameId)
                val hasCompany = VoiceCompany.hasCompanyAtTable(
                    table = table,
                    lobby = store.lobby.value,
                    myUsername = me,
                    voiceSettingsGameId = v.voiceSettingsGameId,
                    sfuTableMembers = sfuMembers,
                    hasDirectCalls = v.hasMeshPeers,
                )
                if (lazyBlocked) {
                    v.setRoleNoneBlocked(true)
                } else {
                    v.setWanted(wantVoice, hasCompany)
                }
            }
            AppScreen.TOURNAMENT_LOBBY -> {
                val t = store.tournament.value
                if (t.isSpectator) {
                    v.setWanted(false, false)
                } else {
                    v.setWanted(true, null) // Server voicePeerList / SFU roster wakes tournament lobby voice
                }
            }
            else -> v.shutdown()
        }
    }

    // ---------- C2S Emitters ----------

    fun emit(event: String, payload: JSONObject? = null): Boolean {
        val s = socket ?: return false
        // Never buffer offline emits into socket.io-client-java's sendBuffer ahead of clientHello/restoreSession.
        if (!s.connected()) return false
        // Upgrade Gate rule 5: while gated, emit nothing except clientHello and restoreSession.
        if (isUpdateGated &&
            event != SocketEvents.Client.CLIENT_HELLO &&
            event != SocketEvents.Client.RESTORE_SESSION
        ) {
            return false
        }
        if (payload != null) s.emit(event, payload) else s.emit(event)
        return true
    }

    fun onNewGameNotificationTap(kind: String?, lobbyId: String?, host: String? = null): Boolean {
        val handled = newGameTapRouter.onNotificationIntent(
            kind = kind,
            lobbyId = lobbyId,
            isUpdateGated = isUpdateGated,
            isSignedIn = store.auth.value.isSignedIn,
            canSendMainRoomActions = store.connection.value.canSendMainRoomActions,
            screen = store.screen.value,
            host = host,
        )
        if (handled && newGameTapRouter.hasPendingTap) {
            schedulePendingTapCheck()
        }
        return handled
    }

    /** Schedules a settled check (0.75 s) to fire a pending warm tap once foreground probing finishes. */
    private fun schedulePendingTapCheck(delayMs: Long = PENDING_TAP_SETTLE_MS) {
        if (!newGameTapRouter.hasPendingTap) return
        pendingTapSettleJob?.cancel()
        pendingTapSettleJob = scope.launch {
            if (delayMs > 0L) delay(delayMs)
            dispatchPendingTapIfReady()
        }
    }

    /** Fires any pending new-game tap if settled in the main room and not foreground-probing. */
    fun dispatchPendingTapIfReady(): Boolean =
        newGameTapRouter.tryDispatchPending(
            isUpdateGated = isUpdateGated,
            isSignedIn = store.auth.value.isSignedIn,
            canSendMainRoomActions = store.connection.value.canSendMainRoomActions,
            isForegroundProbing = store.connection.value.isForegroundProbing,
            screen = store.screen.value,
        )

    fun emitSetPushDevice(token: String, on: Boolean): Boolean {
        val conn = store.connection.value
        if (isUpdateGated || !conn.isConnected || !conn.isSessionReady || !store.auth.value.isSignedIn) return false
        val trimmed = token.trim()
        if (trimmed.isEmpty() || trimmed.length > 512) return false
        // Android never sends `environment` (Apple-only field in contract/src/c2s.js).
        return emit(
            SocketEvents.Client.SET_PUSH_DEVICE,
            JSONObject()
                .put("platform", PushRegistrationController.PLATFORM_ANDROID)
                .put("token", trimmed)
                .put("on", on),
        )
    }

    fun emitTestPush(token: String, id: Int): Boolean {
        val conn = store.connection.value
        if (isUpdateGated || !conn.isConnected || !conn.isSessionReady || !store.auth.value.isSignedIn) return false
        val trimmed = token.trim()
        if (trimmed.isEmpty() || trimmed.length > 512) return false
        return emit(
            SocketEvents.Client.TEST_PUSH,
            JSONObject()
                .put("token", trimmed)
                .put("id", id),
        )
    }

    fun signIn(username: String, password: String) {
        signOutFlushJob?.cancel()
        signOutFlushJob = null
        pendingSignOutPushAck = null
        val trimmedUser = username.trim()
        val trimmedPw = password.trim()
        if (store.auth.value.isSignedIn &&
            !store.auth.value.username.equals(trimmedUser, ignoreCase = true)
        ) {
            unregisterPushBeforeSessionEnd?.invoke()
        }
        pendingSignInUsername = trimmedUser
        pendingSignInRawPassword = password
        store.updateAuth { it.copy(isLoading = true, errorMessage = null) }
        emit(SocketEvents.Client.SIGN_IN, JSONObject().put("username", trimmedUser).put("password", trimmedPw))
        scope.launch {
            delay(5_000L)
            if (store.auth.value.isLoading && !store.auth.value.isSignedIn) {
                store.updateAuth { it.copy(isLoading = false, errorMessage = "Request timed out. Please try again.") }
            }
        }
    }

    fun signUp(username: String, password: String) {
        signOutFlushJob?.cancel()
        signOutFlushJob = null
        pendingSignOutPushAck = null
        if (store.auth.value.isSignedIn) {
            unregisterPushBeforeSessionEnd?.invoke()
        }
        store.updateAuth { it.copy(isLoading = true, errorMessage = null) }
        emit(SocketEvents.Client.SIGN_UP, JSONObject().put("username", username.trim()).put("password", password.trim()))
        scope.launch {
            delay(5_000L)
            if (store.auth.value.isLoading && !store.auth.value.isSignedIn) {
                store.updateAuth { it.copy(isLoading = false, errorMessage = "Request timed out. Please try again.") }
            }
        }
    }

    fun signOut() {
        val unregistered = unregisterPushBeforeSessionEnd?.invoke() == true
        pendingTapSettleJob?.cancel()
        pendingTapSettleJob = null
        newGameTapRouter.onSignedOut()
        credentials.clearSessionToken(keepUsername = true)
        forgetVoiceOnSignOut()
        sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
        seqGate.reset()
        store.resetForSignOut()
        if (unregistered) {
            val ack = CompletableDeferred<Unit>()
            pendingSignOutPushAck = ack
            signOutFlushJob?.cancel()
            signOutFlushJob = scope.launch {
                kotlinx.coroutines.withTimeoutOrNull(300L) { ack.await() }
                if (pendingSignOutPushAck === ack) {
                    pendingSignOutPushAck = null
                    signOutFlushJob = null
                    forceReconnect()
                }
            }
        } else {
            forceReconnect()
        }
    }

    fun changePassword(currentPw: String, nextPw: String) {
        pendingChangePwCurrentRaw = currentPw
        pendingChangePwNext = nextPw.trim()
        store.updateAuth { it.copy(changePasswordBusy = true, changePasswordResult = null, changePasswordSuccess = null) }
        emit(
            SocketEvents.Client.CHANGE_PASSWORD,
            JSONObject().put("current", currentPw.trim()).put("next", nextPw.trim()),
        )
        scope.launch {
            delay(10_000L)
            if (store.auth.value.changePasswordBusy) {
                store.updateAuth { it.copy(changePasswordBusy = false, changePasswordResult = "Request timed out.", changePasswordSuccess = false) }
            }
        }
    }

    fun deleteAccount(password: String) {
        store.updateAuth { it.copy(deleteAccountBusy = true, deleteAccountError = null) }
        emit(SocketEvents.Client.DELETE_ACCOUNT, JSONObject().put("password", password))
        deleteAccountTimeoutJob?.cancel()
        deleteAccountTimeoutJob = scope.launch {
            delay(5_000L)
            if (store.auth.value.deleteAccountBusy) {
                store.updateAuth {
                    it.copy(deleteAccountBusy = false, deleteAccountError = "Request timed out. Please try again.")
                }
            }
        }
    }

    fun emitJoinMainRoom() = emit(SocketEvents.Client.JOIN_MAIN_ROOM, JSONObject())
    fun sendMainRoomChat(message: String) = emit(SocketEvents.Client.MAIN_ROOM_CHAT, JSONObject().put("message", message.trim()))
    fun createLobby(name: String? = null, mode: GameMode = GameMode.CLASSIC) {
        abandonedLobbyRejoinId = null
        emit(
            SocketEvents.Client.CREATE_LOBBY,
            JSONObject().apply {
                if (!name.isNullOrBlank()) put("name", name.trim())
                if (mode == GameMode.GYB) put("mode", "gyb")
            },
        )
    }
    fun joinLobby(lobbyId: String) {
        abandonedLobbyRejoinId = null
        emit(SocketEvents.Client.JOIN_LOBBY, JSONObject().put("lobbyId", lobbyId))
    }
    fun joinAsSpectator(gameId: String) {
        emit(SocketEvents.Client.JOIN_AS_SPECTATOR, JSONObject().put("gameId", gameId))
    }

    // Lobby actions
    fun leaveLobby() {
        if (store.lobby.value.rejoiningLobbyId != null) {
            abandonLobbyRejoin()
            return
        }
        emit(SocketEvents.Client.LEAVE_LOBBY, JSONObject())
    }
    fun sendLobbyChat(message: String) = emit(SocketEvents.Client.LOBBY_CHAT, JSONObject().put("message", message.trim()))
    fun setLobbyReady(ready: Boolean) = emit(if (ready) SocketEvents.Client.PLAYER_READY else SocketEvents.Client.PLAYER_UNREADY, JSONObject())
    fun addBot(personality: String = listOf("mary", "sharon", "danny", "mike", "zach").random()) =
        emit(SocketEvents.Client.ADD_BOT, JSONObject().put("personality", personality))
    fun removeBot(botSocketId: String) = emit(SocketEvents.Client.REMOVE_BOT, JSONObject().put("botSocketId", botSocketId))
    fun releaseLobbyHold(username: String) = emit(SocketEvents.Client.RELEASE_LOBBY_HOLD, JSONObject().put("username", username))
    fun setRotatePartners(on: Boolean) = emit(SocketEvents.Client.SET_ROTATE_PARTNERS, JSONObject().put("on", on))

    // Game actions
    fun drawCard(num: Int = (0..53).random()) {
        haptics?.lightImpact()
        emit(SocketEvents.Client.DRAW, JSONObject().put("num", num.coerceIn(0, 53)))
    }

    fun submitBid(bid: String) {
        if (!store.connection.value.isConnected) return
        val t = store.table.value
        val pos = t.myPosition ?: return
        if (!t.myTurnToBid) return
        val reqId = "bid-${ackCounter.incrementAndGet()}"
        haptics?.mediumImpact()
        store.updateTable {
            it.copy(pending = PendingSubmission(reqId, "bid", bid = bid, dealSeq = t.dealSeq, trickNo = 0))
        }
        val payload = JSONObject().apply {
            val numeric = bid.toIntOrNull()
            if (numeric != null) put("bid", numeric) else put("bid", bid)
            put("position", pos)
        }
        if (!emit(SocketEvents.Client.PLAYER_BID, payload)) {
            store.updateTable { it.copy(pending = null) }
            return
        }
        armActionAckTimeout(reqId)
    }

    fun playCard(card: Card) {
        if (!store.connection.value.isConnected) return
        val t = store.table.value
        val pos = t.myPosition ?: return
        if (!t.myTurnToPlay) return
        val reqId = "play-${ackCounter.incrementAndGet()}"
        haptics?.lightImpact()
        sound?.playLocalCardTap()
        store.updateTable {
            it.copy(pending = PendingSubmission(reqId, "play", card = card, dealSeq = t.dealSeq, trickNo = t.trickNumber))
        }
        val payload = JSONObject().apply {
            put("card", JSONObject().put("suit", card.suit.wire).put("rank", card.rank.wire))
            put("position", pos)
        }
        if (!emit(SocketEvents.Client.PLAY_CARD, payload)) {
            store.updateTable { it.copy(pending = null) }
            return
        }
        armActionAckTimeout(reqId)
    }

    private fun armActionAckTimeout(reqId: String) {
        ackTimeoutJob?.cancel()
        ackTimeoutJob = scope.launch {
            delay(5_000L)
            val p = store.table.value.pending ?: return@launch
            if (p.reqId != reqId) return@launch
            if (p.attempt < 1) {
                store.updateTable { it.copy(pending = p.copy(attempt = 1)) }
                emitRequestSnapshot("ack-$reqId")
                delay(5_000L)
                if (store.table.value.pending?.reqId == reqId) {
                    store.updateTable { it.copy(pending = null) }
                    haptics?.error()
                }
            } else {
                store.updateTable { it.copy(pending = null) }
                haptics?.error()
            }
        }
    }

    fun requestLeaveVerificationSnapshot() {
        store.updateTable { it.copy(leaveOutcomeVerified = false) }
        emitRequestSnapshot("leave-verify")
    }

    fun sendGameChat(message: String): Boolean {
        val sent = emit(SocketEvents.Client.CHAT_MESSAGE, JSONObject().put("message", message.trim()))
        if (message.trim().equals("/active", ignoreCase = true)) noteTakeBackSent(sent)
        return sent
    }

    /** The "Take back control" button at my seat: exactly a typed `/active` (no event of its own). */
    fun takeBackControl() {
        if (store.table.value.takingBackControl) return
        sendGameChat("/active")
    }

    /**
     * `/active` is on its way: the button shows progress until my seat turns human (playerActiveMode or a
     * snapshot), the server refuses it (serverError for chatMessage) or [TAKE_BACK_TIMEOUT_MS] pass,
     * then it can be tapped again. Not sent (offline): nothing to wait for.
     */
    private fun noteTakeBackSent(sent: Boolean) {
        takeBackTimeoutJob?.cancel()
        if (!sent) {
            store.updateTable { it.copy(takingBackControl = false) }
            if (store.table.value.showTakeBackControl) store.showToast(OFFLINE_RECONNECT_MSG, isError = true)
            return
        }
        if (!store.table.value.showTakeBackControl) return
        store.updateTable { it.copy(takingBackControl = true) }
        takeBackTimeoutJob = scope.launch {
            delay(TAKE_BACK_TIMEOUT_MS)
            store.updateTable { it.copy(takingBackControl = false) }
        }
    }

    /**
     * The server holds the `/active` until the paused table resumes ([TAKE_BACK_HELD_LINE]): keep the
     * progress past [TAKE_BACK_TIMEOUT_MS], so no second `/active` queues behind it. It ends when my seat
     * turns human, the thaw's refusal arrives, the connection drops or the table goes.
     */
    private fun holdTakeBack() {
        if (!store.table.value.takingBackControl) return
        takeBackTimeoutJob?.cancel()
        takeBackTimeoutJob = null
    }

    private fun clearTakeBack() {
        takeBackTimeoutJob?.cancel()
        takeBackTimeoutJob = null
        if (store.table.value.takingBackControl) store.updateTable { it.copy(takingBackControl = false) }
    }
    fun askHelp() = sendGameChat("/help")
    fun toggleTutorial(on: Boolean) = sendGameChat(if (on) "/tutorial on" else "/tutorial off")
    fun leaveGame() = sendGameChat("/leave")
    fun forceResign(position: Int) = emit(SocketEvents.Client.FORCE_RESIGN, JSONObject().put("position", position))
    fun watchHand(position: Int?) {
        val gid = store.table.value.gameId ?: return
        watchChoices[gid] = position
        if (position == null) {
            watchSelectedByGame.remove(gid)
            store.updateTable { it.copy(shoulderPosition = null, shoulderHand = emptyList(), shoulderHsi = null) }
        } else {
            watchSelectedByGame[gid] = position
        }
        emitWatchHandRaw(gid, position)
    }

    private fun emitWatchHandRaw(gameId: String, position: Int?) {
        emit(
            SocketEvents.Client.WATCH_HAND,
            JSONObject().apply {
                put("gameId", gameId)
                put("position", position ?: JSONObject.NULL)
            },
        )
    }

    private fun desiredWatchSeat(table: TableState): Int? {
        val gid = table.gameId ?: return null
        if (!table.isPureSpectator) return null
        if (watchChoices.containsKey(gid) && watchChoices[gid] == null) return null
        val myUser = store.auth.value.username.orEmpty()
        val ownSeat = watchOwnSeatByGame[gid] ?: if (myUser.isNotEmpty()) {
            (1..table.seatCount).firstOrNull { pos ->
                table.seats[pos]?.ownerUsername.equals(myUser, ignoreCase = true)
            }
        } else null
        if (ownSeat != null) return ownSeat
        watchChoices[gid]?.let { return it }
        watchSelectedByGame[gid]?.let { return it }
        val firstHuman = (1..table.seatCount).firstOrNull { pos ->
            val seat = table.seats[pos]
            seat != null && seat.controller != "bot" && seat.presence != "gone" && !seat.ownerUsername.isNullOrEmpty()
        }
        return firstHuman ?: 1
    }

    private fun syncAutoWatchAfterFullState(table: TableState, servedPosition: Int?, isWatchReply: Boolean) {
        val gid = table.gameId ?: return
        if (!table.isPureSpectator) return
        if (isWatchReply) {
            if (servedPosition != null) watchSelectedByGame[gid] = servedPosition else watchSelectedByGame.remove(gid)
            return
        }
        if (servedPosition != null) {
            watchSelectedByGame[gid] = servedPosition
        }
        if (table.trump == null || table.phase == GamePhase.DRAWING || table.phase == GamePhase.ENDED || table.phase == GamePhase.WAITING) {
            return
        }
        val want = desiredWatchSeat(table)
        if (want != null && want != servedPosition) {
            watchSelectedByGame[gid] = want
            emitWatchHandRaw(gid, want)
        }
    }

    private fun syncAutoWatchAfterDeal(table: TableState, servedPosition: Int?) {
        val gid = table.gameId ?: return
        if (!table.isPureSpectator) return
        val want = desiredWatchSeat(table)
        if (want != null && want != servedPosition) {
            watchSelectedByGame[gid] = want
            emitWatchHandRaw(gid, want)
        }
    }
    fun emitRequestSnapshot(requestId: String? = null) {
        emit(
            SocketEvents.Client.REQUEST_SNAPSHOT,
            JSONObject().apply {
                if (requestId != null) put("requestId", requestId)
                put("log", false)
                put("customPics", false)
            },
        )
    }

    fun dismissDisconnectOffer(position: Int) {
        store.updateTable { it.copy(disconnectOffers = it.disconnectOffers.filterNot { o -> o.position == position }) }
    }

    fun returnFromGameEnd() {
        val table = store.table.value
        val keptLobby = store.lobby.value
        if (table.tournamentId != null) {
            seqGate.reset()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            haptics?.resetTurnCueHistory()
            voiceFullNotifiedGameId = null
            voiceRoleNoneGameId = null
            voice?.voiceSettingsGameId = null
            voice?.changeRoom(sfuTournamentId = table.tournamentId)
            store.updateTable { TableState() }
            store.setScreen(AppScreen.TOURNAMENT_LOBBY)
            emit(SocketEvents.Client.RETURN_TO_TOURNAMENT, JSONObject())
            refreshVoiceCompany()
        } else if (table.gameId != null && keptLobby.returnFromGameId == table.gameId) {
            enterKeptPlayAgainLobby()
        } else {
            seqGate.reset()
            sound?.cancelPendingForSnapshotOrReset(hardStopTune = true)
            haptics?.resetTurnCueHistory()
            store.updateTable { TableState() }
            voice?.shutdown()
            store.setScreen(AppScreen.MAIN_ROOM)
            emitJoinMainRoom()
        }
    }

    // Tournament actions
    fun createTournament() {
        abandonedTournamentRejoinId = null
        emit(SocketEvents.Client.CREATE_TOURNAMENT, JSONObject())
    }
    fun joinTournament(tournamentId: String, seat: Boolean = false) {
        abandonedTournamentRejoinId = null
        val payload = JSONObject().put("tournamentId", tournamentId)
        if (seat) payload.put("seat", true)
        emit(SocketEvents.Client.JOIN_TOURNAMENT, payload)
    }
    fun spectateTournament(tournamentId: String) =
        emit(SocketEvents.Client.SPECTATE_TOURNAMENT, JSONObject().put("tournamentId", tournamentId))
    fun spectateTournamentGame(gameId: String) =
        emit(SocketEvents.Client.SPECTATE_TOURNAMENT_GAME, JSONObject().put("gameId", gameId))
    fun leaveTournament() {
        if (store.tournament.value.rejoiningTournamentId != null) {
            abandonTournamentRejoin()
            return
        }
        emit(SocketEvents.Client.LEAVE_TOURNAMENT, JSONObject())
    }
    fun setTournamentReady(ready: Boolean) =
        emit(if (ready) SocketEvents.Client.TOURNAMENT_READY else SocketEvents.Client.TOURNAMENT_UNREADY, JSONObject())
    fun setTournamentRounds(rounds: Int) {
        val clamped = rounds.coerceIn(1, 5)
        store.updateTournament { it.copy(totalRounds = clamped) }
        emit(SocketEvents.Client.SET_TOURNAMENT_ROUNDS, JSONObject().put("totalRounds", clamped))
    }
    /** The host's new name, lobby phase only; the title follows the server's tournamentSettingsUpdated. */
    fun renameTournament(name: String) =
        emit(SocketEvents.Client.RENAME_TOURNAMENT, JSONObject().put("name", name))
    fun beginTournament() = emit(SocketEvents.Client.BEGIN_TOURNAMENT, JSONObject())
    fun beginNextRound() = emit(SocketEvents.Client.BEGIN_NEXT_ROUND, JSONObject())
    fun cancelTournament() = emit(SocketEvents.Client.CANCEL_TOURNAMENT, JSONObject())
    fun sendTournamentChat(message: String) = emit(SocketEvents.Client.TOURNAMENT_CHAT, JSONObject().put("message", message.trim()))
    fun cutForABuckDraw(round: Int, slot: Int? = null) {
        haptics?.lightImpact()
        emit(
            SocketEvents.Client.CUT_FOR_A_BUCK_DRAW,
            JSONObject().apply {
                put("round", round)
                if (slot != null) put("slot", slot)
            },
        )
    }

    // Profile, Stats & Safety
    fun setStatsScope(scope: StatsScope) {
        credentials.saveStatsScope(scope)
        store.updateProfile { it.copy(scope = scope) }
        fetchLeaderboard(scope)
        fetchRecords(scope)
        if (store.profile.value.ownProfile != null) fetchOwnProfile(scope)
        store.profile.value.viewedProfileUsername?.let { fetchPlayerProfile(it, scope) }
    }
    fun fetchOwnProfile(scope: StatsScope = store.profile.value.scope) {
        store.updateProfile { it.copy(ownProfileLoading = true, ownProfileError = null) }
        if (!emit(SocketEvents.Client.GET_PROFILE, JSONObject().put("scope", scope.wire))) {
            store.updateProfile { it.copy(ownProfileLoading = false, ownProfileError = OFFLINE_RECONNECT_MSG) }
        }
    }
    fun fetchPlayerProfile(username: String, scope: StatsScope = store.profile.value.scope) {
        store.updateProfile { cur ->
            val keepCurrent = cur.viewedProfile?.username.equals(username, ignoreCase = true)
            cur.copy(
                viewedProfileUsername = username,
                viewedProfile = if (keepCurrent) cur.viewedProfile else null,
                viewedProfileLoading = true,
                viewedProfileError = null,
            )
        }
        if (!emit(SocketEvents.Client.GET_PLAYER_PROFILE, JSONObject().put("username", username).put("scope", scope.wire))) {
            store.updateProfile {
                it.copy(viewedProfileLoading = false, viewedProfileError = OFFLINE_RECONNECT_MSG)
            }
        }
    }
    fun fetchLeaderboard(scope: StatsScope = store.profile.value.scope) {
        store.updateProfile { it.copy(leaderboardLoading = true, leaderboardError = null, leaderboardRateLimited = false) }
        if (!emit(SocketEvents.Client.GET_LEADERBOARD, JSONObject().put("scope", scope.wire))) {
            store.updateProfile {
                it.copy(leaderboardLoading = false, leaderboardError = OFFLINE_RECONNECT_MSG)
            }
        }
    }
    fun fetchRecords(scope: StatsScope = store.profile.value.scope) {
        store.updateProfile { it.copy(recordsLoading = true, recordsError = null, recordsRateLimited = false) }
        if (!emit(SocketEvents.Client.GET_RECORDS, JSONObject().put("scope", scope.wire))) {
            store.updateProfile {
                it.copy(recordsLoading = false, recordsError = OFFLINE_RECONNECT_MSG)
            }
        }
    }
    fun updateStockAvatar(pic: Int) {
        store.updateProfile { it.copy(picSaving = true, picNotice = null) }
        if (!emit(SocketEvents.Client.UPDATE_PROFILE_PIC, JSONObject().put("profilePic", pic.coerceIn(1, 82)))) {
            store.updateProfile { it.copy(picSaving = false, picNotice = "Not connected. Please try again.") }
        }
    }
    fun uploadCustomAvatar(dataUrl: String) {
        store.updateProfile { it.copy(picSaving = true, picNotice = null) }
        if (!emit(SocketEvents.Client.UPLOAD_PROFILE_PIC, JSONObject().put("imageData", dataUrl))) {
            store.updateProfile { it.copy(picSaving = false, picNotice = "Not connected. Please try again.") }
        }
    }
    fun searchPlayers(query: String) {
        searchDebounceJob?.cancel()
        searchTimeoutJob?.cancel()
        val trimmed = query.trim()
        if (trimmed.isEmpty()) {
            store.updateProfile {
                it.copy(
                    searchQuery = query,
                    searchResults = emptyList(),
                    searchLoading = false,
                    searchError = null,
                    searchRateLimited = false,
                )
            }
            return
        }
        if (!store.connection.value.isConnected) {
            store.updateProfile {
                it.copy(
                    searchQuery = query,
                    searchLoading = false,
                    searchError = "Offline — reconnect to search players.",
                    searchRateLimited = false,
                )
            }
            return
        }
        store.updateProfile {
            it.copy(
                searchQuery = query,
                searchLoading = true,
                searchError = null,
                searchRateLimited = false,
            )
        }
        searchDebounceJob = scope.launch {
            delay(300L)
            if (store.profile.value.searchQuery.trim() != trimmed) return@launch
            emit(SocketEvents.Client.SEARCH_PLAYERS, JSONObject().put("query", trimmed))
            searchTimeoutJob?.cancel()
            searchTimeoutJob = scope.launch {
                delay(10_000L)
                if (store.profile.value.searchLoading && store.profile.value.searchQuery.trim() == trimmed) {
                    store.updateProfile {
                        it.copy(searchLoading = false, searchError = "Search timed out. Try again.")
                    }
                }
            }
        }
    }
    fun fetchPlayerCards(usernames: List<String>) {
        if (usernames.isEmpty()) return
        emit(SocketEvents.Client.PLAYER_CARDS, JSONObject().put("usernames", JSONArray(usernames.take(100))))
    }
    fun reportUser(username: String, reason: String, context: String? = null) {
        emit(
            SocketEvents.Client.REPORT_USER,
            JSONObject().apply {
                put("username", username)
                put("reason", reason.trim().ifEmpty { "No reason given" }.take(500))
                if (!context.isNullOrBlank()) put("context", context.take(1000))
            },
        )
    }
    fun blockUser(username: String) = emit(SocketEvents.Client.BLOCK_USER, JSONObject().put("username", username))
    fun unblockUser(username: String) = emit(SocketEvents.Client.UNBLOCK_USER, JSONObject().put("username", username))

    // Admin RPC
    suspend fun adminCall(action: String, args: JSONObject = JSONObject()): JSONObject {
        if (!store.connection.value.canSendMainRoomActions) {
            return JSONObject().put("ok", false).put("error", "offline").put("message", "Offline")
        }
        val reqId = "adm-${adminReqCounter.incrementAndGet()}"
        val deferred = CompletableDeferred<JSONObject>()
        pendingAdminCalls[reqId] = deferred
        store.updateAdmin { it.copy(busyCount = it.busyCount + 1) }
        emit(
            SocketEvents.Client.ADMIN_REQUEST,
            JSONObject().put("requestId", reqId).put("action", action).put("args", args),
        )
        val reply = kotlinx.coroutines.withTimeoutOrNull(15_000L) { deferred.await() }
            ?: JSONObject().put("ok", false).put("error", "timeout").put("message", "Request timed out")
        pendingAdminCalls.remove(reqId)
        store.updateAdmin { it.copy(busyCount = (it.busyCount - 1).coerceAtLeast(0)) }
        return reply
    }

    companion object {
        const val OFFLINE_RECONNECT_MSG = "Not connected. Reconnecting\u2026"

        /** Settle delay after ON_START / warm notification tap before firing a pending lobby join. */
        const val PENDING_TAP_SETTLE_MS = 750L

        /** How long "Take back control" waits for the seat to turn human before it can be tapped again. */
        const val TAKE_BACK_TIMEOUT_MS = 5_000L

        /** server/socket/seatLifecycle.js HELD_LINE: a paused table runs the seat command at its resume. */
        const val TAKE_BACK_HELD_LINE = "The game is paused. This will happen when it resumes."

        /**
         * Filters out expected network-loss / deploy-gap `connect_error` causes (`gap-deploy-6`)
         * and returns a concise `"<Class>: <message>"` detail only for unexpected errors.
         */
        internal fun classifyConnectError(arg: Any?): String? {
            if (arg == null) return "connect_error"
            if (arg is String) {
                return if (arg.equals("timeout", ignoreCase = true)) null else arg
            }
            if (arg !is Throwable) return arg.toString()

            var cur: Throwable? = arg
            var root: Throwable = arg
            var depth = 0
            while (cur != null && depth < 10) {
                if (isTransientNetworkThrowable(cur)) return null
                if (cur is EngineIOException) {
                    val codeNum = (cur.code as? Number)?.toInt()
                    if (codeNum == 502 || codeNum == 503 || codeNum == 504) return null
                }
                root = cur
                val next = cur.cause
                if (next === cur) break
                cur = next
                depth++
            }
            val msg = root.message?.takeIf { it.isNotBlank() } ?: arg.message?.takeIf { it.isNotBlank() } ?: ""
            if (msg.equals("timeout", ignoreCase = true)) return null
            // Engine.IO "xhr poll error" / "websocket error" with no cause occurs on deploy close / offline drop.
            if (arg is EngineIOException && root === arg &&
                (msg.equals("xhr poll error", ignoreCase = true) || msg.equals("websocket error", ignoreCase = true))
            ) {
                return null
            }
            val cls = root.javaClass.simpleName.ifEmpty { "Error" }
            return if (msg.isNotEmpty()) "$cls: $msg" else cls
        }

        private fun isTransientNetworkThrowable(t: Throwable): Boolean {
            if (t is UnknownHostException ||
                t is ConnectException ||
                t is SocketTimeoutException ||
                t is SocketException ||
                t is SSLException ||
                t is NoRouteToHostException ||
                t is EOFException ||
                t is okhttp3.internal.http2.StreamResetException
            ) {
                return true
            }
            if (t is java.io.IOException) {
                val status = t.message?.trim()?.toIntOrNull()
                if (status != null && status in 502..504) return true
            }
            return false
        }
    }
}
