package com.babonline.android.push

import com.babonline.android.store.PushUiState
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import kotlin.coroutines.resume

interface PushStorage {
    fun loadNewGamePushEnabled(): Boolean
    fun saveNewGamePushEnabled(enabled: Boolean)
    fun loadPushToken(): String?
    fun savePushToken(token: String?)
    fun loadPendingOffPushToken(): String? = null
    fun savePendingOffPushToken(token: String?) {}
}

interface PushTokenProvider {
    val isAvailable: Boolean
    suspend fun fetchToken(): String?
}

/**
 * Production FCM token provider backed by [FirebaseMessaging.getInstance].
 * Wraps token retrieval in [withTimeoutOrNull] (default 15 s) so a stalled Play Services call
 * never leaves the Settings switch permanently disabled.
 * In debug builds without Firebase config, an optional launch-extra test token can be
 * supplied via [debugTokenOverride] so local emulator verification works without keys.
 */
class FcmPushTokenProvider(
    private val firebaseInitialized: Boolean,
    @Volatile var debugTokenOverride: String? = null,
    private val timeoutMs: Long = DEFAULT_TOKEN_TIMEOUT_MS,
    private val rawTokenFetcher: (suspend () -> String?)? = null,
) : PushTokenProvider {
    override val isAvailable: Boolean
        get() = firebaseInitialized || !debugTokenOverride.isNullOrBlank()

    override suspend fun fetchToken(): String? {
        if (!firebaseInitialized) {
            return debugTokenOverride?.trim()?.takeIf { it.isNotEmpty() }
        }
        return withTimeoutOrNull(timeoutMs) {
            if (rawTokenFetcher != null) {
                rawTokenFetcher.invoke()?.trim()?.takeIf { it.isNotEmpty() }
            } else {
                suspendCancellableCoroutine { cont ->
                    runCatching {
                        FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                            if (!cont.isActive) return@addOnCompleteListener
                            val token = if (task.isSuccessful) task.result?.trim()?.takeIf { it.isNotEmpty() } else null
                            cont.resume(token)
                        }
                    }.onFailure {
                        if (cont.isActive) cont.resume(null)
                    }
                }
            }
        }
    }

    companion object {
        const val DEFAULT_TOKEN_TIMEOUT_MS = 15_000L
    }
}

data class PushTestOutcome(
    val message: String,
    val isSent: Boolean,
)

/**
 * Manages the per-device "Notify me when someone starts a game" switch, its
 * `c2s setPushDevice` / `s2c pushDevice` registration lifecycle, and the
 * `c2s testPush` / `s2c testPushResult` self-test button:
 * - OFF by default, stored per device.
 * - Turning ON fetches the FCM token (with a 15 s timeout) and sends `{ platform: "android", token, on: true }`.
 * - While ON, re-sends on every signed-in connect and on `onNewToken`.
 * - Before turning OFF, signing out, or switching accounts, sends `{ platform: "android", token, on: false }`
 *   for the current token (persisting an owed off if disconnected or forced-logged-out).
 * - When `pushDevice.caps` includes `"testPush"`, enables "Send a test notification" while the switch is on.
 */
class PushRegistrationController(
    private val scope: CoroutineScope,
    private val storage: PushStorage,
    private val tokenProvider: PushTokenProvider,
    private val emitSetPushDevice: (token: String, on: Boolean) -> Boolean,
    private val isSignedInConnected: () -> Boolean,
    private val hasNotificationPermission: () -> Boolean = { true },
    private val areNotificationsAndChannelEnabled: () -> Boolean = hasNotificationPermission,
    private val emitTestPush: (token: String, id: Int) -> Boolean = { _, _ -> false },
    private val tokenTimeoutMs: Long = FcmPushTokenProvider.DEFAULT_TOKEN_TIMEOUT_MS,
    private val testTimeoutMs: Long = DEFAULT_TEST_TIMEOUT_MS,
    private val onStateChanged: (PushUiState) -> Unit,
    private val onFailureMessage: (String) -> Unit = {},
) {
    private var opGen: Long = 0L
    private var testSerial: Int = 0
    private var testTimeoutJob: Job? = null
    private var state = PushUiState(
        isAvailable = tokenProvider.isAvailable,
        enabled = storage.loadNewGamePushEnabled(),
        currentToken = storage.loadPushToken(),
    )

    val currentState: PushUiState get() = state

    init {
        onStateChanged(state)
    }

    private fun update(transform: (PushUiState) -> PushUiState) {
        state = transform(state)
        onStateChanged(state)
    }

    private fun resetTestState(cur: PushUiState): PushUiState {
        testSerial += 1
        testTimeoutJob?.cancel()
        testTimeoutJob = null
        return cur.copy(
            testBusy = false,
            testResultMessage = null,
            testResultIsSent = false,
            testResultNeedsSettings = false,
        )
    }

    fun refreshAvailabilityAndPermission() {
        val available = tokenProvider.isAvailable
        val permOk = hasNotificationPermission()
        val channelOk = areNotificationsAndChannelEnabled()
        update { cur ->
            cur.copy(
                isAvailable = available,
                permissionDenied = if (permOk) false else cur.permissionDenied,
                testResultNeedsSettings = if (channelOk) false else cur.testResultNeedsSettings,
            )
        }
    }

    /** Called when OS notification permission is denied (or disabled in OS settings). */
    fun onPermissionDenied() {
        opGen += 1
        val prevToken = state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken()
        if ((state.enabled || state.lastRegisteredToken != null) && !prevToken.isNullOrBlank()) {
            storage.savePendingOffPushToken(prevToken)
            if (isSignedInConnected()) {
                emitSetPushDevice(prevToken, false)
            }
        }
        storage.saveNewGamePushEnabled(false)
        update { cur ->
            resetTestState(cur).copy(
                isAvailable = tokenProvider.isAvailable,
                enabled = false,
                busy = false,
                permissionDenied = true,
                lastRegisteredToken = null,
            )
        }
    }

    /** Called once OS permission is confirmed granted and the player toggled the switch ON. */
    fun enableAfterPermissionGranted() {
        if (!tokenProvider.isAvailable) {
            storage.saveNewGamePushEnabled(false)
            update { it.copy(isAvailable = false, enabled = false, busy = false) }
            return
        }
        val myGen = ++opGen
        storage.saveNewGamePushEnabled(true)
        update { cur ->
            resetTestState(cur).copy(
                isAvailable = true,
                enabled = true,
                busy = true,
                permissionDenied = false,
            )
        }
        scope.launch {
            val token = withTimeoutOrNull(tokenTimeoutMs) {
                tokenProvider.fetchToken()?.trim()?.takeIf { it.isNotEmpty() }
            }
            if (myGen != opGen) return@launch
            if (token == null) {
                storage.saveNewGamePushEnabled(false)
                update { it.copy(enabled = false, busy = false) }
                onFailureMessage("Couldn't register for notifications. Try again.")
                return@launch
            }
            val oldToken = state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken()
            storage.savePushToken(token)
            if (storage.loadPendingOffPushToken() == token) {
                storage.savePendingOffPushToken(null)
            }
            update { it.copy(currentToken = token, busy = false) }
            if (isSignedInConnected()) {
                if (!oldToken.isNullOrBlank() && oldToken != token) {
                    storage.savePendingOffPushToken(oldToken)
                    emitSetPushDevice(oldToken, false)
                }
                emitSetPushDevice(token, true)
            }
        }
    }

    /** Called when the player turns the switch OFF in Settings. Sends `{ on: false }` first. */
    fun disable() {
        opGen += 1
        val token = state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken()
        if (!token.isNullOrBlank()) {
            storage.savePendingOffPushToken(token)
            if (isSignedInConnected()) {
                emitSetPushDevice(token, false)
            }
        }
        storage.saveNewGamePushEnabled(false)
        update { cur ->
            resetTestState(cur).copy(
                isAvailable = tokenProvider.isAvailable,
                enabled = false,
                busy = false,
                permissionDenied = false,
                lastRegisteredToken = null,
            )
        }
    }

    /**
     * Called on every signed-in connect (`signIn`, `signUp`, `restoreSession`).
     * Re-sends `{ platform: "android", token, on: true }` while the per-device switch is on,
     * and flushes any owed `{ on: false }` left over from an offline toggle or forced logout.
     */
    fun onSignedInConnect() {
        val available = tokenProvider.isAvailable
        val enabled = storage.loadNewGamePushEnabled()
        update { it.copy(isAvailable = available, enabled = enabled) }
        val pendingOff = storage.loadPendingOffPushToken()
        if (!available || !enabled) {
            if (!pendingOff.isNullOrBlank() && isSignedInConnected()) {
                emitSetPushDevice(pendingOff, false)
            }
            return
        }
        if (!hasNotificationPermission()) {
            // Permission was revoked in OS settings while away: unregister token and turn switch off.
            val prevToken = state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken() ?: pendingOff
            if (!prevToken.isNullOrBlank()) {
                storage.savePendingOffPushToken(prevToken)
                if (isSignedInConnected()) {
                    emitSetPushDevice(prevToken, false)
                }
            }
            storage.saveNewGamePushEnabled(false)
            update { cur -> resetTestState(cur).copy(enabled = false, busy = false, lastRegisteredToken = null) }
            return
        }
        val myGen = ++opGen
        scope.launch {
            val fetched = withTimeoutOrNull(tokenTimeoutMs) {
                tokenProvider.fetchToken()?.trim()?.takeIf { it.isNotEmpty() }
            }
            if (myGen != opGen) return@launch
            if (!storage.loadNewGamePushEnabled() || !isSignedInConnected()) return@launch
            val oldToken = state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken()
            val token = fetched ?: oldToken ?: return@launch
            storage.savePushToken(token)
            if (pendingOff == token) {
                storage.savePendingOffPushToken(null)
            } else if (!pendingOff.isNullOrBlank()) {
                emitSetPushDevice(pendingOff, false)
            }
            update { it.copy(currentToken = token, busy = false) }
            if (!oldToken.isNullOrBlank() && oldToken != token && oldToken != pendingOff) {
                storage.savePendingOffPushToken(oldToken)
                emitSetPushDevice(oldToken, false)
            }
            emitSetPushDevice(token, true)
        }
    }

    /** Called from [BabFirebaseMessagingService.onNewToken]. */
    fun onNewToken(rawToken: String) {
        val newToken = rawToken.trim()
        if (newToken.isEmpty()) return
        val oldToken = state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken()
        storage.savePushToken(newToken)
        update { it.copy(currentToken = newToken) }
        if (!storage.loadNewGamePushEnabled() || !tokenProvider.isAvailable) return
        if (!hasNotificationPermission() || !isSignedInConnected()) return
        if (!oldToken.isNullOrBlank() && oldToken != newToken) {
            emitSetPushDevice(oldToken, false)
        }
        emitSetPushDevice(newToken, true)
    }

    /**
     * Called BEFORE signing out or switching accounts. Sends `{ on: false }` for the current token
     * while preserving the per-device switch setting. Returns `true` if an unregister frame was sent.
     */
    fun unregisterBeforeSessionEnd(): Boolean {
        opGen += 1
        val token = state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken()
        val hasDevice = (state.enabled || state.lastRegisteredToken != null) && !token.isNullOrBlank()
        if (hasDevice) {
            storage.savePendingOffPushToken(token)
        }
        val sent = if (hasDevice && isSignedInConnected()) {
            emitSetPushDevice(token!!, false)
        } else {
            false
        }
        update { cur -> resetTestState(cur).copy(busy = false, lastRegisteredToken = null, serverCanTest = false) }
        return sent
    }

    /** Called on `s2c forceLogout` so an owed `{ on: false }` is flushed on next signed-in connect if needed. */
    fun onServerForcedLogout() {
        opGen += 1
        val token = state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken()
        if ((state.enabled || state.lastRegisteredToken != null) && !token.isNullOrBlank()) {
            storage.savePendingOffPushToken(token)
        }
        update { cur -> resetTestState(cur).copy(busy = false, lastRegisteredToken = null, serverCanTest = false) }
    }

    /** Called on `s2c pushDevice { on, refused?, caps? }`. */
    fun onPushDeviceAck(
        on: Boolean,
        refused: String?,
        caps: Set<String> = emptySet(),
    ) {
        if (!on && refused == null) {
            storage.savePendingOffPushToken(null)
        }
        update { cur ->
            val nextRegistered = when {
                on && refused == null -> cur.currentToken ?: storage.loadPushToken()
                !on && refused == null -> null
                else -> cur.lastRegisteredToken
            }
            cur.copy(
                lastAckOn = on,
                lastRegisteredToken = nextRegistered,
                serverCanTest = CAP_TEST_PUSH in caps,
            )
        }
    }

    /**
     * Triggered by the Settings "Send a test notification" button.
     * Checks OS notification enablement + `new_games` channel importance first, then verifies
     * a registered token and active signed-in session, then emits `c2s testPush { token, id }`
     * and waits up to [testTimeoutMs] (20 s) for `s2c testPushResult`.
     */
    fun sendTestNotification() {
        if (!state.enabled || state.testBusy) return
        testTimeoutJob?.cancel()
        testTimeoutJob = null
        val serial = ++testSerial

        if (!areNotificationsAndChannelEnabled()) {
            finishTest(
                message = TEST_NOTIFICATIONS_OFF_LINE,
                isSent = false,
                needsSettings = true,
            )
            return
        }

        val token = (state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken())
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
        if (token == null) {
            finishTest(
                message = TEST_NO_DEVICE_LINE,
                isSent = false,
                needsSettings = false,
            )
            return
        }

        if (!isSignedInConnected() || !emitTestPush(token, serial)) {
            finishTest(
                message = TEST_REFUSED_GENERIC_LINE,
                isSent = false,
                needsSettings = false,
            )
            return
        }

        update { cur ->
            cur.copy(
                testBusy = true,
                testResultMessage = null,
                testResultIsSent = false,
                testResultNeedsSettings = false,
            )
        }
        testTimeoutJob = scope.launch {
            delay(testTimeoutMs)
            if (state.testBusy && testSerial == serial) {
                finishTest(
                    message = TEST_TIMEOUT_LINE,
                    isSent = false,
                    needsSettings = false,
                )
            }
        }
    }

    /** Called on `s2c testPushResult`. Ignores stale answers whose `id` doesn't match the current press. */
    fun onTestPushResult(payload: JSONObject) {
        if (!state.testBusy) return
        if (payload.has("id") && !payload.isNull("id")) {
            val responseId = payload.optInt("id", -1)
            if (responseId != testSerial) return
        }
        testTimeoutJob?.cancel()
        testTimeoutJob = null
        val outcome = formatTestPushResult(payload)
        finishTest(
            message = outcome.message,
            isSent = outcome.isSent,
            needsSettings = false,
        )
    }

    private fun finishTest(
        message: String,
        isSent: Boolean,
        needsSettings: Boolean,
    ) {
        testTimeoutJob?.cancel()
        testTimeoutJob = null
        update { cur ->
            cur.copy(
                testBusy = false,
                testResultMessage = message,
                testResultIsSent = isSent,
                testResultNeedsSettings = needsSettings,
                testResultSeq = cur.testResultSeq + 1L,
            )
        }
    }

    companion object {
        const val PLATFORM_ANDROID = "android"
        const val CAP_TEST_PUSH = "testPush"
        const val DEFAULT_TEST_TIMEOUT_MS = 20_000L
        const val PERMISSION_DENIED_LINE = "Allow notifications for BAB Online in Settings to get these."

        const val TEST_NOTIFICATIONS_OFF_LINE = "Notifications are off for BAB Online in Android Settings."
        const val TEST_SENT_LINE = "Sent. It should arrive in a few seconds."
        const val TEST_NO_DEVICE_LINE = "This phone isn't registered for notifications yet: turn the switch off and on again."
        const val TEST_FAILED_LINE = "The server couldn't get it to Google. Try again later."
        const val TEST_SERVER_OFF_LINE = "Game notifications are off on the server."
        const val TEST_NOT_CONFIGURED_LINE = "The server can't send notifications to this phone yet."
        const val TEST_RATE_LIMITED_LINE = "Wait a minute before sending another test."
        const val TEST_REFUSED_GENERIC_LINE = "Couldn't send a test right now. Try again in a moment."
        const val TEST_TIMEOUT_LINE = "The server didn't answer. Try again in a moment."

        fun formatTestPushResult(payload: JSONObject): PushTestOutcome {
            return when (payload.optString("result", "")) {
                "tried" -> {
                    val devices = payload.optJSONArray("devices")
                    if (devices == null || devices.length() == 0) {
                        return PushTestOutcome(TEST_NO_DEVICE_LINE, isSent = false)
                    }
                    for (i in 0 until devices.length()) {
                        val dev = devices.optJSONObject(i) ?: continue
                        if (dev.optString("outcome", "") == "sent") {
                            return PushTestOutcome(TEST_SENT_LINE, isSent = true)
                        }
                    }
                    val first = devices.optJSONObject(0)
                    when (first?.optString("outcome", "")) {
                        "rejected" -> {
                            val reason = first.optString("reason", "")
                                .takeIf { it.isNotBlank() && !first.isNull("reason") }
                                ?: "unknown"
                            PushTestOutcome("Google refused it ($reason).", isSent = false)
                        }
                        "noSender" -> PushTestOutcome(TEST_NOT_CONFIGURED_LINE, isSent = false)
                        "failed" -> PushTestOutcome(TEST_FAILED_LINE, isSent = false)
                        else -> PushTestOutcome(TEST_FAILED_LINE, isSent = false)
                    }
                }
                "noDevice" -> PushTestOutcome(TEST_NO_DEVICE_LINE, isSent = false)
                "off" -> PushTestOutcome(TEST_SERVER_OFF_LINE, isSent = false)
                "notConfigured" -> PushTestOutcome(TEST_NOT_CONFIGURED_LINE, isSent = false)
                "refused" -> {
                    val refused = payload.optString("refused", "")
                    if (refused == "Try again in a minute") {
                        PushTestOutcome(TEST_RATE_LIMITED_LINE, isSent = false)
                    } else {
                        PushTestOutcome(TEST_REFUSED_GENERIC_LINE, isSent = false)
                    }
                }
                else -> PushTestOutcome(TEST_REFUSED_GENERIC_LINE, isSent = false)
            }
        }
    }
}
