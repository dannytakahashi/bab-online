package com.babonline.android.network

import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.StatsScope
import com.babonline.android.platform.CredentialStorage
import com.babonline.android.platform.StoredCredentials
import com.babonline.android.platform.StoredUpdateRequired
import com.babonline.android.store.AppScreen
import com.babonline.android.store.BabAppStore
import com.babonline.android.store.UpdateRequiredNotice
import com.babonline.android.voice.VoiceController
import io.socket.client.Socket
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Deterministic JVM tests for the Android Upgrade Gate (`updateRequired`, rules 2–11).
 * Drives the real [SocketService] through a fake [SocketTransport] and virtual coroutine clock.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class UpdateGateTest {

    private class FakeSocket(override val id: String) : SocketTransport {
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

        fun drop() {
            isConnected = false
            fire(Socket.EVENT_DISCONNECT)
        }
        fun reconnect() {
            isConnected = true
            fire(Socket.EVENT_CONNECT)
        }
        fun fire(event: String, vararg args: Any?) {
            listeners[event]?.toList()?.forEach { it.invoke(args) }
        }
    }

    private class FakeCreds(
        var creds: StoredCredentials? = null,
        var savedGate: StoredUpdateRequired? = null,
        var pendingCrash: String? = null,
    ) : CredentialStorage {
        override fun loadCredentials(): StoredCredentials? = creds
        override fun loadSavedUsername(): String? = creds?.username
        override fun saveCredentials(username: String, sessionToken: String) {
            creds = StoredCredentials(username, sessionToken)
        }
        override fun clearSessionToken(keepUsername: Boolean) {
            creds = null
        }
        override fun loadStatsScope(): StatsScope = StatsScope.HUMAN
        override fun saveStatsScope(scope: StatsScope) {}
        override fun savePendingCrashReport(report: String?) { pendingCrash = report }
        override fun loadPendingCrashReport(): String? = pendingCrash
        override fun saveUpdateRequired(notice: StoredUpdateRequired?) { savedGate = notice }
        override fun loadUpdateRequired(): StoredUpdateRequired? = savedGate
    }

    private class SpyVoice : VoiceController {
        override var casualVoiceGameId: String? = null
        override var hasActiveSession: Boolean = true
        var shutdownCalls = 0
        var setWantedTrueCalls = 0
        var ensureStartedCalls = 0
        var sfuRosterCalls = 0

        override fun onSocketConnectedChanged(connected: Boolean) {}
        override fun onBackgroundChanged(backgrounded: Boolean) {}
        override fun setWanted(wanted: Boolean, hasCompany: Boolean?) {
            if (wanted) setWantedTrueCalls++ else shutdown()
        }
        override fun ensureStarted() { ensureStartedCalls++ }
        override fun changeRoom(sfuTournamentId: String?) {}
        override fun shutdown() {
            shutdownCalls++
            hasActiveSession = false
        }
        override fun forgetSessionOnSignOut() { shutdown() }
        override fun onVoicePeerList(peers: List<Pair<String, String>>, isTournamentLobby: Boolean) {}
        override fun onVoicePeerJoined(socketId: String, username: String, isTournamentLobby: Boolean) {}
        override fun onVoicePeerLeft(socketId: String) {}
        override fun onVoiceOffer(fromSocketId: String, type: String, sdp: String, username: String?) {}
        override fun onVoiceAnswer(fromSocketId: String, type: String, sdp: String) {}
        override fun onVoiceIceCandidate(fromSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int?) {}
        override fun onVoiceIceServers(payload: JSONObject) {}
        override fun onTournamentVoiceStatusMeshOrGone(reason: String) {}
        override fun onSfuRoster(payload: JSONObject) { sfuRosterCalls++ }
        override fun onSfuMember(payload: JSONObject) {}
        override fun onSfuReply(payload: JSONObject) {}
    }

    private class Harness(
        val scope: TestScope,
        val creds: FakeCreds = FakeCreds(StoredCredentials("ann", "tok-1")),
        val appVersionCode: Int = 1,
    ) {
        val store = BabAppStore()
        val voice = SpyVoice()
        val sockets = mutableListOf<FakeSocket>()
        val sock: FakeSocket get() = sockets.last()
        val service = SocketService(
            scope = scope.backgroundScope,
            store = store,
            credentials = creds,
            sound = null,
            haptics = null,
            nowElapsedMs = { scope.testScheduler.currentTime },
            socketFactory = { FakeSocket("s-${sockets.size + 1}").also { sockets.add(it) } },
            appVersionCode = appVersionCode,
        ).also { it.voice = voice }
    }

    @Test
    fun messageAndUrlSanitizationEnforceRules2And3() {
        val fromNull = UpdateRequiredNotice.sanitize(null, null, versionCode = 3)
        assertEquals(UpdateRequiredNotice.DEFAULT_MESSAGE, fromNull.message)
        assertEquals(UpdateRequiredNotice.DEFAULT_URL, fromNull.url)
        assertEquals(3, fromNull.versionCode)

        val fromBlank = UpdateRequiredNotice.sanitize("   ", "", versionCode = 3)
        assertEquals(UpdateRequiredNotice.DEFAULT_MESSAGE, fromBlank.message)
        assertEquals(UpdateRequiredNotice.DEFAULT_URL, fromBlank.url)

        val fromEvil = UpdateRequiredNotice.sanitize("  Please update  ", "https://evil.example/phish", versionCode = 3)
        assertEquals("Please update", fromEvil.message)
        assertEquals(UpdateRequiredNotice.DEFAULT_URL, fromEvil.url)

        val longMsg = "x".repeat(700)
        val trimmed = UpdateRequiredNotice.sanitize(longMsg, "https://play.google.com/store/apps/details?id=com.babonline.android", 3)
        assertEquals(500, trimmed.message.length)
        assertEquals("https://play.google.com/store/apps/details?id=com.babonline.android", trimmed.url)
    }

    @Test
    fun tenMinutesOfGatedServerPushesStayOnOneSocketKeepCredsStopVoiceAndEmitOnlyHelloAndRestore() = runTest {
        val creds = FakeCreds(
            creds = StoredCredentials("ann", "tok-1"),
            pendingCrash = """{"kind":"crash","message":"saved crash"}""",
        )
        val h = Harness(this, creds = creds, appVersionCode = 1)
        h.store.showToast("pre-existing toast")
        h.store.setRestartAlert("pre-existing restart")
        h.service.connect()
        runCurrent()
        assertEquals(1, h.sockets.size)

        // 0.3s: signInResponse failure
        advanceTimeBy(300)
        runCurrent()
        h.sock.fire(SocketEvents.Server.SIGN_IN_RESPONSE, JSONObject().put("success", false).put("message", "Update required"))
        runCurrent()

        // 2.0s: updateRequired + mainRoomJoined
        advanceTimeBy(1_700)
        runCurrent()
        h.sock.fire(
            SocketEvents.Server.UPDATE_REQUIRED,
            JSONObject()
                .put("message", "Update required. Please update BAB Online in Google Play. You'll stay signed in.")
                .put("url", "https://play.google.com/store/apps/details?id=com.babonline.android"),
        )
        h.sock.fire(SocketEvents.Server.MAIN_ROOM_JOINED, JSONObject().put("lobbies", JSONArray()))
        runCurrent()

        assertNotNull("updateRequired set", h.store.connection.value.updateRequired)
        assertNotNull("updateRequired persisted outside token store", creds.savedGate)
        assertTrue("voice shut down immediately on updateRequired", h.voice.shutdownCalls >= 1)
        assertNull("toasts cleared", h.store.toast.value)
        assertNull("restart alerts cleared", h.store.restartAlert.value)
        assertNull("sign-in error line cleared", h.store.auth.value.errorMessage)

        // Simulate 10 full minutes of Section 1 pushes, foreground returns, and server replies
        for (minute in 1..10) {
            for (tick in 1..10) {
                advanceTimeBy(6_000)
                runCurrent()
                h.sock.fire(SocketEvents.Server.SIGN_IN_RESPONSE, JSONObject().put("success", false).put("message", "Update required"))
            }
            h.sock.fire(
                SocketEvents.Server.UPDATE_REQUIRED,
                JSONObject().put("message", "Update required. Please update BAB Online in Google Play."),
            )
            h.sock.fire(SocketEvents.Server.LEFT_GAME, JSONObject())
            h.sock.fire(SocketEvents.Server.LEFT_LOBBY, JSONObject())
            h.sock.fire(SocketEvents.Server.TOURNAMENT_LEFT, JSONObject())
            h.sock.fire(SocketEvents.Server.DELETE_ACCOUNT_RESPONSE, JSONObject().put("success", false).put("message", "Update required"))
            h.sock.fire(SocketEvents.Server.CHANGE_PASSWORD_RESPONSE, JSONObject().put("success", false).put("message", "Update required"))
            h.service.onEnterBackground()
            advanceTimeBy(30_000)
            h.service.onEnterForeground()
            h.service.refreshVoiceCompany()
            runCurrent()
        }

        // Rule 5: single socket, zero reconnect loop over 10+ minutes!
        assertEquals("socketFactory must be called only ONCE across 10+ minutes of gated pushes", 1, h.sockets.size)
        // Rule 4: credentials untouched!
        assertEquals(StoredCredentials("ann", "tok-1"), creds.creds)
        // Rule 5: nothing emitted except clientHello and one restoreSession!
        assertEquals(
            listOf(SocketEvents.Client.CLIENT_HELLO, SocketEvents.Client.RESTORE_SESSION),
            h.sock.emitted.map { it.first },
        )
        // Rule 6: voice never restarted while gated!
        assertEquals(0, h.voice.setWantedTrueCalls)
        assertEquals(0, h.voice.ensureStartedCalls)
        // Rule 10: no alerts, toasts, or sign-in errors accumulated!
        assertNull(h.store.toast.value)
        assertNull(h.store.restartAlert.value)
        assertNull(h.store.auth.value.errorMessage)
        // Rule 11: pending crash report kept (NOT flushed to gated server)!
        assertNotNull("Pending crash report must be preserved while gated", creds.pendingCrash)
    }

    @Test
    fun savedNoticeRestoresOfflineForSameVersionCodeAndClearsForNewerVersionCode() = runTest {
        val saved = StoredUpdateRequired("Please update.", UpdateRequiredNotice.DEFAULT_URL, versionCode = 5)

        // Cold start on SAME versionCode (5) -> shown immediately before connect (even offline!)
        val credsSame = FakeCreds(StoredCredentials("ann", "tok-1"), savedGate = saved)
        val hSame = Harness(this, creds = credsSame, appVersionCode = 5)
        assertNotNull("Saved notice must appear immediately offline on same versionCode", hSame.store.connection.value.updateRequired)
        assertEquals("Please update.", hSame.store.connection.value.updateRequired!!.message)

        // Cold start on NEWER versionCode (6) -> deleted immediately, starts normally
        val credsNew = FakeCreds(StoredCredentials("ann", "tok-1"), savedGate = saved)
        val hNew = Harness(this, creds = credsNew, appVersionCode = 6)
        assertNull("Saved notice must be cleared after upgrade to newer versionCode", hNew.store.connection.value.updateRequired)
        assertNull("Persisted notice deleted on newer versionCode", credsNew.savedGate)
        assertEquals("Saved session preserved across upgrade", StoredCredentials("ann", "tok-1"), credsNew.creds)
    }

    @Test
    fun everyAcceptedConditionClearsGateAndFlushesCrashReportWhileNonAcceptedDoNot() = runTest {
        // 1. restoreSessionResponse {success: true} clears gate and flushes crash report
        val c1 = FakeCreds(
            creds = StoredCredentials("ann", "tok-1"),
            savedGate = StoredUpdateRequired("Old", UpdateRequiredNotice.DEFAULT_URL, 1),
            pendingCrash = """{"kind":"crash","message":"boom"}""",
        )
        val h1 = Harness(this, creds = c1, appVersionCode = 1)
        h1.service.connect()
        runCurrent()
        // Mere connect & disconnect must NOT clear
        assertNotNull(h1.store.connection.value.updateRequired)
        h1.sock.drop()
        runCurrent()
        assertNotNull(h1.store.connection.value.updateRequired)
        h1.sock.reconnect()
        runCurrent()
        assertNotNull(h1.store.connection.value.updateRequired)

        // restoreSessionResponse {success: true} -> accepted!
        h1.sock.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject().put("success", true).put("username", "ann"),
        )
        runCurrent()
        assertNull("Gate cleared on restoreSessionResponse(success=true)", h1.store.connection.value.updateRequired)
        assertNull("Saved gate cleared", c1.savedGate)
        assertNull("Crash report flushed once accepted", c1.pendingCrash)
        assertTrue("clientError emitted after acceptance", h1.sock.emitted.any { it.first == SocketEvents.Client.CLIENT_ERROR })

        // 2. restoreSessionResponse {success: false, retryable: true} clears gate
        val c2 = FakeCreds(
            creds = StoredCredentials("ann", "tok-1"),
            savedGate = StoredUpdateRequired("Old", UpdateRequiredNotice.DEFAULT_URL, 1),
        )
        val h2 = Harness(this, creds = c2, appVersionCode = 1)
        h2.service.connect()
        runCurrent()
        h2.sock.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject().put("success", false).put("retryable", true),
        )
        runCurrent()
        assertNull("Gate cleared on retryable restoreSessionResponse", h2.store.connection.value.updateRequired)
        assertNull(c2.savedGate)

        // 3. signInResponse {success: true} clears gate
        val c3 = FakeCreds(creds = null, savedGate = StoredUpdateRequired("Old", UpdateRequiredNotice.DEFAULT_URL, 1))
        val h3 = Harness(this, creds = c3, appVersionCode = 1)
        h3.service.connect()
        runCurrent()
        h3.sock.fire(
            SocketEvents.Server.SIGN_IN_RESPONSE,
            JSONObject().put("success", true).put("username", "ann").put("sessionToken", "tok-2"),
        )
        runCurrent()
        assertNull("Gate cleared on signInResponse(success=true)", h3.store.connection.value.updateRequired)
        assertNull(c3.savedGate)

        // 4. signUpResponse {success: true} clears gate
        val c4 = FakeCreds(creds = null, savedGate = StoredUpdateRequired("Old", UpdateRequiredNotice.DEFAULT_URL, 1))
        val h4 = Harness(this, creds = c4, appVersionCode = 1)
        h4.service.connect()
        runCurrent()
        h4.sock.fire(
            SocketEvents.Server.SIGN_UP_RESPONSE,
            JSONObject().put("success", true).put("username", "ann").put("sessionToken", "tok-3"),
        )
        runCurrent()
        assertNull("Gate cleared on signUpResponse(success=true)", h4.store.connection.value.updateRequired)
        assertNull(c4.savedGate)

        // 5. No saved session: 10s connected with NO updateRequired clears gate and flushes crash report!
        val c5 = FakeCreds(
            creds = null,
            savedGate = StoredUpdateRequired("Old", UpdateRequiredNotice.DEFAULT_URL, 1),
            pendingCrash = """{"kind":"crash","message":"saved"}""",
        )
        val h5 = Harness(this, creds = c5, appVersionCode = 1)
        h5.service.connect()
        runCurrent()
        advanceTimeBy(9_999)
        runCurrent()
        assertNotNull("Gate stays up before 10s", h5.store.connection.value.updateRequired)
        advanceTimeBy(1)
        runCurrent()
        assertNull("Gate clears after 10s connected with no updateRequired", h5.store.connection.value.updateRequired)
        assertNull(c5.savedGate)
        assertNull("Crash report flushed at 10s acceptance", c5.pendingCrash)
        assertEquals(AppScreen.SIGN_IN, h5.store.screen.value)
    }
}
