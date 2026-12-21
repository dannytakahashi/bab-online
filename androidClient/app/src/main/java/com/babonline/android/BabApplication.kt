package com.babonline.android

import android.app.Application
import android.os.Build
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import com.babonline.android.contract.SocketEvents
import com.babonline.android.store.AppScreen
import com.babonline.android.network.SocketService
import com.babonline.android.platform.CredentialStore
import com.babonline.android.platform.HapticManager
import com.babonline.android.platform.SoundManager
import com.babonline.android.push.FcmPushTokenProvider
import com.babonline.android.push.GamePushAskController
import com.babonline.android.push.PushConfig
import com.babonline.android.push.PushRegistrationController
import com.babonline.android.store.BabAppStore
import com.babonline.android.voice.VoiceChatManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * Process-scoped holder for BAB Online's session, socket, voice, audio, and stores.
 * Keeps live sessions, lobbies, tournaments, and tables alive across any Activity recreation
 * and registers a single ProcessLifecycleOwner observer for the app process.
 */
class BabApplication : Application() {
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    lateinit var store: BabAppStore
        private set
    lateinit var credentials: CredentialStore
        private set
    lateinit var sound: SoundManager
        private set
    lateinit var haptics: HapticManager
        private set
    lateinit var socketService: SocketService
        private set
    lateinit var voiceManager: VoiceChatManager
        private set
    lateinit var pushTokenProvider: FcmPushTokenProvider
        private set
    lateinit var pushAskController: GamePushAskController
        private set
    lateinit var pushController: PushRegistrationController
        private set

    private var micPermissionOwner: Any? = null
    @Volatile
    private var micPermissionRequester: (() -> Boolean)? = null
    private var notificationPermissionOwner: Any? = null
    @Volatile
    private var notificationPermissionRequester: (() -> Boolean)? = null

    /** [requester] returns whether the prompt was really shown, so voice never waits for an answer that cannot come. */
    fun attachMicPermissionRequester(owner: Any, requester: () -> Boolean) {
        micPermissionOwner = owner
        micPermissionRequester = requester
    }

    fun detachMicPermissionRequester(owner: Any) {
        if (micPermissionOwner === owner) {
            micPermissionOwner = null
            micPermissionRequester = null
        }
    }

    fun attachNotificationPermissionRequester(owner: Any, requester: () -> Boolean) {
        notificationPermissionOwner = owner
        notificationPermissionRequester = requester
    }

    fun detachNotificationPermissionRequester(owner: Any) {
        if (notificationPermissionOwner === owner) {
            notificationPermissionOwner = null
            notificationPermissionRequester = null
        }
    }

    fun onNewPushToken(token: String) {
        appScope.launch {
            if (::pushController.isInitialized) {
                pushController.onNewToken(token)
            }
        }
    }

    fun setDebugPushTokenOverride(token: String?) {
        if (!BuildConfig.DEBUG || !::pushTokenProvider.isInitialized) return
        pushTokenProvider.debugTokenOverride = token?.trim()?.takeIf { it.isNotEmpty() }
        pushController.refreshAvailabilityAndPermission()
    }

    fun onToggleNewGamePush(turnOn: Boolean) {
        if (!turnOn) {
            pushController.disable()
            return
        }
        if (!pushTokenProvider.isAvailable) return
        if (PushConfig.hasNotificationPermission(applicationContext)) {
            pushController.enableAfterPermissionGranted()
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val asked = notificationPermissionRequester?.invoke() == true
            if (!asked) {
                pushController.onPermissionDenied()
            }
        } else {
            pushController.onPermissionDenied()
        }
    }

    private var connectedOnce = false

    private val processObserver = object : DefaultLifecycleObserver {
        override fun onStart(owner: LifecycleOwner) {
            if (::pushController.isInitialized) {
                pushController.refreshAvailabilityAndPermission()
            }
            socketService.onEnterForeground()
        }

        override fun onStop(owner: LifecycleOwner) {
            socketService.onEnterBackground()
        }
    }

    override fun onCreate() {
        super.onCreate()
        store = BabAppStore()
        credentials = CredentialStore(applicationContext)
        // No sound or vibration under the update screen, whatever asks for it.
        val isUpdateGated = { store.connection.value.updateRequired != null }
        sound = SoundManager(applicationContext, isSilenced = isUpdateGated).apply {
            enabled = credentials.loadSoundEnabled()
            volume = credentials.loadSoundVolume()
        }
        haptics = HapticManager(applicationContext, isSilenced = isUpdateGated).apply {
            vibrateOnTurn = credentials.loadVibrateOnTurn()
        }
        store.updateSoundPrefs {
            it.copy(
                soundEnabled = sound.enabled,
                volume = sound.volume,
                vibrateOnTurn = haptics.vibrateOnTurn,
            )
        }
        store.updateProfile {
            it.copy(scope = credentials.loadStatsScope())
        }

        socketService = SocketService(
            scope = appScope,
            store = store,
            credentials = credentials,
            sound = sound,
            haptics = haptics,
        )

        PushConfig.createNotificationChannel(applicationContext)
        val firebaseReady = PushConfig.ensureFirebaseInitialized(applicationContext)
        pushTokenProvider = FcmPushTokenProvider(firebaseInitialized = firebaseReady)
        pushAskController = GamePushAskController(
            scope = appScope,
            storage = credentials,
            onTurnOnPush = { onToggleNewGamePush(true) },
        )
        pushController = PushRegistrationController(
            scope = appScope,
            storage = credentials,
            tokenProvider = pushTokenProvider,
            emitSetPushDevice = { token, on -> socketService.emitSetPushDevice(token, on) },
            isSignedInConnected = {
                val c = store.connection.value
                c.isConnected && c.isSessionReady && store.auth.value.isSignedIn && c.updateRequired == null
            },
            hasNotificationPermission = { PushConfig.hasNotificationPermission(applicationContext) },
            areNotificationsAndChannelEnabled = { PushConfig.areNewGameNotificationsEnabled(applicationContext) },
            emitTestPush = { token, id -> socketService.emitTestPush(token, id) },
            onStateChanged = { next ->
                store.updatePush { next }
                pushAskController.onPushStateChanged(next)
            },
            onFailureMessage = { msg -> store.showToast(msg, isError = true) },
        )
        socketService.onSignedInConnectPush = { pushController.onSignedInConnect() }
        socketService.onPushDeviceAck = { on, refused, caps -> pushController.onPushDeviceAck(on, refused, caps) }
        socketService.onTestPushResult = { payload -> pushController.onTestPushResult(payload) }
        socketService.unregisterPushBeforeSessionEnd = { pushController.unregisterBeforeSessionEnd() }
        socketService.onForcedLogoutPush = { pushController.onServerForcedLogout() }

        voiceManager = VoiceChatManager(
            context = applicationContext,
            scope = appScope,
            store = store,
            getMySocketId = { socketService.currentSocketId },
            getMyUsername = { store.auth.value.username },
            emitOffer = { target, type, sdp, username ->
                socketService.emit(
                    SocketEvents.Client.VOICE_OFFER,
                    JSONObject().apply {
                        put("targetSocketId", target)
                        put("offer", JSONObject().put("type", type).put("sdp", sdp))
                        if (username != null) put("username", username)
                    },
                )
            },
            emitAnswer = { target, type, sdp ->
                socketService.emit(
                    SocketEvents.Client.VOICE_ANSWER,
                    JSONObject().apply {
                        put("targetSocketId", target)
                        put("answer", JSONObject().put("type", type).put("sdp", sdp))
                    },
                )
            },
            emitIceCandidate = { target, candidate, sdpMid, sdpMLineIndex ->
                socketService.emit(
                    SocketEvents.Client.VOICE_ICE_CANDIDATE,
                    JSONObject().apply {
                        put("targetSocketId", target)
                        put(
                            "candidate",
                            JSONObject().apply {
                                put("candidate", candidate)
                                if (sdpMid != null) put("sdpMid", sdpMid)
                                if (sdpMLineIndex != null) put("sdpMLineIndex", sdpMLineIndex)
                            },
                        )
                    },
                )
            },
            emitGetIceServers = { reqId ->
                socketService.emit(SocketEvents.Client.GET_VOICE_ICE_SERVERS, JSONObject().put("requestId", reqId))
            },
            emitSfu = { event, payload ->
                socketService.emit(event, payload)
            },
            onVoiceDuckChanged = { ducked ->
                sound.setVoiceDucking(ducked)
            },
            requestMicPermission = {
                micPermissionRequester?.invoke() ?: false
            },
            onReportError = { kind, msg ->
                socketService.errorReporter.report(kind = kind, message = msg, page = store.screen.value.name.lowercase())
            },
        )
        socketService.voice = voiceManager
        if (store.connection.value.updateRequired != null) {
            voiceManager.shutdown()
        }
        socketService.errorReporter.installUncaughtHandler()
        // Defense in depth (M3): shut down voice whenever the app lands on a screen with no voice UI.
        installVoiceScreenShutdownGuard(appScope, store.screen) { voiceManager.shutdown() }
        ProcessLifecycleOwner.get().lifecycle.addObserver(processObserver)
    }

    companion object {
        internal fun installVoiceScreenShutdownGuard(
            scope: CoroutineScope,
            screenFlow: kotlinx.coroutines.flow.StateFlow<AppScreen>,
            onShutdown: () -> Unit,
        ) {
            scope.launch {
                screenFlow.collect { screen ->
                    if (screen == AppScreen.MAIN_ROOM || screen == AppScreen.SIGN_IN || screen == AppScreen.REGISTER) {
                        onShutdown()
                    }
                }
            }
        }
    }

    fun ensureConnected(forceNewServerUrl: Boolean = false) {
        if (!connectedOnce) {
            connectedOnce = true
            socketService.connect()
        } else if (forceNewServerUrl) {
            socketService.forceReconnect()
        }
    }
}
