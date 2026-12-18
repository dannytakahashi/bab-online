package com.babonline.android.push

import com.babonline.android.store.PushUiState
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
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
 * In debug builds without Firebase config, an optional launch-extra test token can be
 * supplied via [debugTokenOverride] so local emulator verification works without keys.
 */
class FcmPushTokenProvider(
    private val firebaseInitialized: Boolean,
    @Volatile var debugTokenOverride: String? = null,
) : PushTokenProvider {
    override val isAvailable: Boolean
        get() = firebaseInitialized || !debugTokenOverride.isNullOrBlank()

    override suspend fun fetchToken(): String? {
        if (!firebaseInitialized) {
            return debugTokenOverride?.trim()?.takeIf { it.isNotEmpty() }
        }
        return suspendCancellableCoroutine { cont ->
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

/**
 * Manages the per-device "Notify me when someone starts a game" switch and its
 * `c2s setPushDevice` / `s2c pushDevice` registration lifecycle:
 * - OFF by default, stored per device.
 * - Turning ON fetches the FCM token and sends `{ platform: "android", token, on: true }`.
 * - While ON, re-sends on every signed-in connect and on `onNewToken`.
 * - Before turning OFF, signing out, or switching accounts, sends `{ platform: "android", token, on: false }`
 *   for the current token.
 */
class PushRegistrationController(
    private val scope: CoroutineScope,
    private val storage: PushStorage,
    private val tokenProvider: PushTokenProvider,
    private val emitSetPushDevice: (token: String, on: Boolean) -> Boolean,
    private val isSignedInConnected: () -> Boolean,
    private val hasNotificationPermission: () -> Boolean = { true },
    private val onStateChanged: (PushUiState) -> Unit,
    private val onFailureMessage: (String) -> Unit = {},
) {
    private var opGen: Long = 0L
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

    fun refreshAvailabilityAndPermission() {
        val available = tokenProvider.isAvailable
        val permOk = hasNotificationPermission()
        update { cur ->
            cur.copy(
                isAvailable = available,
                permissionDenied = if (permOk) false else cur.permissionDenied,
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
        update {
            it.copy(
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
        update {
            it.copy(
                isAvailable = true,
                enabled = true,
                busy = true,
                permissionDenied = false,
            )
        }
        scope.launch {
            val token = tokenProvider.fetchToken()?.trim()?.takeIf { it.isNotEmpty() }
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
        update {
            it.copy(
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
            update { it.copy(enabled = false, busy = false, lastRegisteredToken = null) }
            return
        }
        val myGen = ++opGen
        scope.launch {
            val fetched = tokenProvider.fetchToken()?.trim()?.takeIf { it.isNotEmpty() }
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
        update { it.copy(busy = false, lastRegisteredToken = null) }
        return sent
    }

    /** Called on `s2c forceLogout` so an owed `{ on: false }` is flushed on next signed-in connect if needed. */
    fun onServerForcedLogout() {
        opGen += 1
        val token = state.lastRegisteredToken ?: state.currentToken ?: storage.loadPushToken()
        if ((state.enabled || state.lastRegisteredToken != null) && !token.isNullOrBlank()) {
            storage.savePendingOffPushToken(token)
        }
        update { it.copy(busy = false, lastRegisteredToken = null) }
    }

    /** Called on `s2c pushDevice { on, refused? }`. */
    fun onPushDeviceAck(on: Boolean, refused: String?) {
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
            )
        }
    }

    companion object {
        const val PLATFORM_ANDROID = "android"
        const val PERMISSION_DENIED_LINE = "Allow notifications for BAB Online in Settings to get these."
    }
}
