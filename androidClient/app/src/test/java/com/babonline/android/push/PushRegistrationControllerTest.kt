package com.babonline.android.push

import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.StatsScope
import com.babonline.android.network.SocketService
import com.babonline.android.network.SocketTransport
import com.babonline.android.platform.CredentialStorage
import com.babonline.android.platform.StoredCredentials
import com.babonline.android.store.BabAppStore
import com.babonline.android.store.PushUiState
import io.socket.client.Socket
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PushRegistrationControllerTest {

    private class FakePushStorage(
        private var enabled: Boolean = false,
        private var token: String? = null,
        private var pendingOffToken: String? = null,
    ) : PushStorage {
        override fun loadNewGamePushEnabled(): Boolean = enabled
        override fun saveNewGamePushEnabled(enabled: Boolean) { this.enabled = enabled }
        override fun loadPushToken(): String? = token
        override fun savePushToken(token: String?) { this.token = token }
        override fun loadPendingOffPushToken(): String? = pendingOffToken
        override fun savePendingOffPushToken(token: String?) { this.pendingOffToken = token }
    }

    private class FakeTokenProvider(
        override var isAvailable: Boolean = true,
        var nextToken: String? = "fcm-token-1",
    ) : PushTokenProvider {
        override suspend fun fetchToken(): String? = nextToken
    }

    private class FakeSocketTransport(override val id: String = "sock-1") : SocketTransport {
        var isConnected = false
        private val listeners = mutableMapOf<String, MutableList<(Array<out Any?>) -> Unit>>()
        val emitted = mutableListOf<Pair<String, JSONObject?>>()
        override fun connected(): Boolean = isConnected
        override fun on(event: String, listener: (Array<out Any?>) -> Unit) {
            listeners.getOrPut(event) { mutableListOf() }.add(listener)
        }
        override fun off() { listeners.clear() }
        override fun emit(event: String, vararg args: Any) {
            emitted.add(event to (args.firstOrNull() as? JSONObject))
        }
        override fun connect() {
            isConnected = true
            fire(Socket.EVENT_CONNECT)
        }
        override fun disconnect() { isConnected = false }
        override fun close() { isConnected = false }
        fun fire(event: String, vararg args: Any?) {
            listeners[event]?.toList()?.forEach { it.invoke(args) }
        }
    }

    private class FakeCreds(initial: StoredCredentials? = null) : CredentialStorage {
        private var creds = initial
        private var savedUser = initial?.username
        private var scope = StatsScope.HUMAN
        private var pushOn = false
        private var pushToken: String? = null
        override fun loadCredentials() = creds
        override fun loadSavedUsername() = savedUser
        override fun saveCredentials(username: String, sessionToken: String) {
            creds = StoredCredentials(username, sessionToken)
            savedUser = username
        }
        override fun clearSessionToken(keepUsername: Boolean) {
            creds = null
            if (!keepUsername) savedUser = null
        }
        override fun loadStatsScope() = scope
        override fun saveStatsScope(scope: StatsScope) { this.scope = scope }
        override fun savePendingCrashReport(report: String?) {}
        override fun loadPendingCrashReport(): String? = null
        override fun loadNewGamePushEnabled() = pushOn
        override fun saveNewGamePushEnabled(enabled: Boolean) { pushOn = enabled }
        override fun loadPushToken() = pushToken
        override fun savePushToken(token: String?) { pushToken = token }
    }

    @Test
    fun switchOffByDefaultAndConnectDoesNotRegister() = runTest {
        val storage = FakePushStorage()
        val provider = FakeTokenProvider(isAvailable = true, nextToken = "tok-1")
        val sent = mutableListOf<Pair<String, Boolean>>()
        var latest = PushUiState()

        val controller = PushRegistrationController(
            scope = this,
            storage = storage,
            tokenProvider = provider,
            emitSetPushDevice = { tok, on -> sent.add(tok to on); true },
            isSignedInConnected = { true },
            onStateChanged = { latest = it },
        )

        assertFalse(latest.enabled)
        assertTrue(latest.isAvailable)

        controller.onSignedInConnect()
        runCurrent()
        assertTrue("Switch is OFF by default so connect must not register", sent.isEmpty())
    }

    @Test
    fun turnOnResendOnConnectOnNewTokenAndTurnOff() = runTest {
        val storage = FakePushStorage()
        val provider = FakeTokenProvider(isAvailable = true, nextToken = "fcm-aaa")
        val sent = mutableListOf<Pair<String, Boolean>>()
        var latest = PushUiState()

        val controller = PushRegistrationController(
            scope = this,
            storage = storage,
            tokenProvider = provider,
            emitSetPushDevice = { tok, on -> sent.add(tok to on); true },
            isSignedInConnected = { true },
            onStateChanged = { latest = it },
        )

        // 1. Switch ON -> fetchToken -> setPushDevice { on: true }
        controller.enableAfterPermissionGranted()
        runCurrent()
        assertTrue(latest.enabled)
        assertTrue(storage.loadNewGamePushEnabled())
        assertEquals(listOf("fcm-aaa" to true), sent)
        controller.onPushDeviceAck(on = true, refused = null)
        assertEquals("fcm-aaa", latest.lastRegisteredToken)

        // 2. Re-send on every signed-in connect while ON
        sent.clear()
        controller.onSignedInConnect()
        runCurrent()
        assertEquals(listOf("fcm-aaa" to true), sent)

        // 3. Token rotation via onNewToken -> unregisters old token and registers new token
        sent.clear()
        controller.onNewToken("fcm-bbb")
        assertEquals(listOf("fcm-aaa" to false, "fcm-bbb" to true), sent)
        controller.onPushDeviceAck(on = true, refused = null)
        assertEquals("fcm-bbb", storage.loadPushToken())

        // 4. Switch OFF -> sends { on: false } for current token
        sent.clear()
        controller.disable()
        assertFalse(latest.enabled)
        assertFalse(storage.loadNewGamePushEnabled())
        assertEquals(listOf("fcm-bbb" to false), sent)

        // 5. Further onNewToken while OFF stores token locally but does NOT emit
        sent.clear()
        controller.onNewToken("fcm-ccc")
        assertTrue(sent.isEmpty())
        assertEquals("fcm-ccc", storage.loadPushToken())
    }

    @Test
    fun permissionDeniedRevertsSwitchAndSetsDeniedNote() = runTest {
        val storage = FakePushStorage()
        val provider = FakeTokenProvider(isAvailable = true, nextToken = "fcm-1")
        var latest = PushUiState()

        val controller = PushRegistrationController(
            scope = this,
            storage = storage,
            tokenProvider = provider,
            emitSetPushDevice = { _, _ -> true },
            isSignedInConnected = { true },
            hasNotificationPermission = { false },
            onStateChanged = { latest = it },
        )

        controller.onPermissionDenied()
        assertFalse(latest.enabled)
        assertFalse(storage.loadNewGamePushEnabled())
        assertTrue(latest.permissionDenied)
        assertEquals(
            "Allow notifications for BAB Online in Settings to get these.",
            PushRegistrationController.PERMISSION_DENIED_LINE,
        )
    }

    @Test
    fun signOutAndAccountSwitchUnregisterBeforeEndingSessionAndReRegisterForNextAccount() = runTest {
        val storage = FakePushStorage()
        val provider = FakeTokenProvider(isAvailable = true, nextToken = "fcm-dev-1")
        val sent = mutableListOf<Pair<String, Boolean>>()
        var latest = PushUiState()

        val controller = PushRegistrationController(
            scope = this,
            storage = storage,
            tokenProvider = provider,
            emitSetPushDevice = { tok, on -> sent.add(tok to on); true },
            isSignedInConnected = { true },
            onStateChanged = { latest = it },
        )

        controller.enableAfterPermissionGranted()
        runCurrent()
        controller.onPushDeviceAck(on = true, refused = null)
        sent.clear()

        // Sign out sends { on: false } but preserves per-device switch ON
        val didUnregister = controller.unregisterBeforeSessionEnd()
        assertTrue(didUnregister)
        assertEquals(listOf("fcm-dev-1" to false), sent)
        assertTrue("Per-device switch remains ON across sign-out", storage.loadNewGamePushEnabled())
        assertTrue(latest.enabled)

        // Next account signs in -> re-registers { on: true }
        sent.clear()
        controller.onSignedInConnect()
        runCurrent()
        assertEquals(listOf("fcm-dev-1" to true), sent)
    }

    @Test
    fun unavailableFirebaseLeavesPushDisabledSafely() = runTest {
        val storage = FakePushStorage()
        val provider = FakeTokenProvider(isAvailable = false, nextToken = null)
        val sent = mutableListOf<Pair<String, Boolean>>()
        var latest = PushUiState()

        val controller = PushRegistrationController(
            scope = this,
            storage = storage,
            tokenProvider = provider,
            emitSetPushDevice = { tok, on -> sent.add(tok to on); true },
            isSignedInConnected = { true },
            onStateChanged = { latest = it },
        )

        assertFalse(latest.isAvailable)
        assertFalse(latest.enabled)
        controller.enableAfterPermissionGranted()
        runCurrent()
        assertFalse(latest.enabled)
        assertTrue(sent.isEmpty())
    }

    @Test
    fun socketServiceSendsNewGamePushCapAndExactAndroidPayloadWithoutEnvironment() {
        val dispatcher = StandardTestDispatcher()
        val scope = TestScope(dispatcher)
        val store = BabAppStore()
        val creds = FakeCreds(StoredCredentials("Alex", "sess-1"))
        val transports = mutableListOf<FakeSocketTransport>()
        val service = SocketService(
            scope = scope,
            store = store,
            credentials = creds,
            socketFactory = {
                FakeSocketTransport("s-${transports.size + 1}").also { transports.add(it) }
            },
        )
        val provider = FakeTokenProvider(isAvailable = true, nextToken = "fcm-live-tok")
        val push = PushRegistrationController(
            scope = scope,
            storage = creds,
            tokenProvider = provider,
            emitSetPushDevice = { tok, on -> service.emitSetPushDevice(tok, on) },
            isSignedInConnected = { store.connection.value.isConnected && store.auth.value.isSignedIn },
            onStateChanged = { next -> store.updatePush { next } },
        )
        service.onSignedInConnectPush = { push.onSignedInConnect() }
        service.onPushDeviceAck = { on, refused -> push.onPushDeviceAck(on, refused) }
        service.unregisterPushBeforeSessionEnd = { push.unregisterBeforeSessionEnd() }

        service.connect()
        scope.runCurrent()

        val t1 = transports.first()
        val hello = t1.emitted.first { it.first == SocketEvents.Client.CLIENT_HELLO }.second!!
        val caps = hello.getJSONArray("caps")
        val capList = (0 until caps.length()).map { caps.getString(it) }
        assertTrue("clientHello must advertise newGamePush", "newGamePush" in capList)

        // Sign in via restoreSessionResponse
        t1.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject().put("success", true).put("username", "Alex"),
        )
        scope.runCurrent()

        // Turn switch ON -> emits setPushDevice { platform: "android", token: "fcm-live-tok", on: true } with NO environment
        push.enableAfterPermissionGranted()
        scope.runCurrent()
        val regPayload = t1.emitted.last { it.first == SocketEvents.Client.SET_PUSH_DEVICE }.second!!
        assertEquals("android", regPayload.getString("platform"))
        assertEquals("fcm-live-tok", regPayload.getString("token"))
        assertTrue(regPayload.getBoolean("on"))
        assertFalse("Android setPushDevice must not include environment", regPayload.has("environment"))

        // Server acks pushDevice { on: true }
        t1.fire(SocketEvents.Server.PUSH_DEVICE, JSONObject().put("on", true))
        scope.runCurrent()
        assertEquals(true, store.push.value.lastAckOn)

        // Sign out sends { on: false } BEFORE reconnecting
        service.signOut()
        scope.runCurrent()
        val unregPayload = t1.emitted.last { it.first == SocketEvents.Client.SET_PUSH_DEVICE }.second!!
        assertEquals("android", unregPayload.getString("platform"))
        assertEquals("fcm-live-tok", unregPayload.getString("token"))
        assertFalse(unregPayload.getBoolean("on"))
        assertFalse(unregPayload.has("environment"))

        // Ack completes sign-out flush and triggers clean reconnect
        t1.fire(SocketEvents.Server.PUSH_DEVICE, JSONObject().put("on", false))
        scope.runCurrent()
        assertEquals(2, transports.size)

        // Also verify timeout path if ack never arrives
        scope.advanceTimeBy(400L)
        scope.runCurrent()
        assertNull(store.auth.value.username)
    }

    @Test
    fun offlineDisablePersistsPendingOffAndFlushesOnNextSignedInConnect() = runTest {
        val storage = FakePushStorage(enabled = true, token = "tok-offline")
        val provider = FakeTokenProvider(isAvailable = true, nextToken = "tok-offline")
        val sent = mutableListOf<Pair<String, Boolean>>()
        var connected = false
        val controller = PushRegistrationController(
            scope = this,
            storage = storage,
            tokenProvider = provider,
            emitSetPushDevice = { tok, on -> sent.add(tok to on); true },
            isSignedInConnected = { connected },
            onStateChanged = {},
        )

        // Toggle OFF while disconnected -> nothing emitted yet, but pending-off token is saved
        controller.disable()
        assertTrue(sent.isEmpty())
        assertEquals("tok-offline", storage.loadPendingOffPushToken())

        // Reconnect while still OFF -> flushes { on: false }
        connected = true
        controller.onSignedInConnect()
        runCurrent()
        assertEquals(listOf("tok-offline" to false), sent)

        // Server ack clears pending-off so later reconnects don't re-send
        controller.onPushDeviceAck(on = false, refused = null)
        assertNull(storage.loadPendingOffPushToken())
        sent.clear()
        controller.onSignedInConnect()
        runCurrent()
        assertTrue(sent.isEmpty())
    }

    @Test
    fun forcedLogoutMarksPendingOffAndFlushesWhenSwitchIsTurnedOffBeforeReconnect() = runTest {
        val storage = FakePushStorage(enabled = true, token = "tok-forced")
        val provider = FakeTokenProvider(isAvailable = true, nextToken = "tok-forced")
        val sent = mutableListOf<Pair<String, Boolean>>()
        var connected = true
        val controller = PushRegistrationController(
            scope = this,
            storage = storage,
            tokenProvider = provider,
            emitSetPushDevice = { tok, on -> sent.add(tok to on); true },
            isSignedInConnected = { connected },
            onStateChanged = {},
        )

        controller.onServerForcedLogout()
        assertEquals("tok-forced", storage.loadPendingOffPushToken())

        // If the user reconnects with switch still ON for the same token, it clears pending-off and sends on:true only
        controller.onSignedInConnect()
        runCurrent()
        assertEquals(listOf("tok-forced" to true), sent)
        assertNull(storage.loadPendingOffPushToken())
    }
}
