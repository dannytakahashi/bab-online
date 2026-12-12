package com.babonline.android.network

import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.EarnedBadge
import com.babonline.android.model.LobbyMember
import com.babonline.android.model.LobbyState
import com.babonline.android.model.StatsScope
import com.babonline.android.model.TableState
import com.babonline.android.model.TournamentState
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
        var peerListCalls = 0
        var peerJoinedCalls = 0
        var tournamentStatusCalls = 0
        val socketUp = mutableListOf<Boolean>()
        var isGated: () -> Boolean = { false }
        var toldUpWhileGated = false
        var onShutdown: () -> Unit = {}
        val startCalls: List<Int>
            get() = listOf(setWantedTrueCalls, ensureStartedCalls, sfuRosterCalls, peerListCalls, peerJoinedCalls, tournamentStatusCalls)

        override fun onSocketConnectedChanged(connected: Boolean) {
            socketUp.add(connected)
            if (connected && isGated()) toldUpWhileGated = true
        }
        override fun onBackgroundChanged(backgrounded: Boolean) {}
        override fun setWanted(wanted: Boolean, hasCompany: Boolean?) {
            if (wanted) setWantedTrueCalls++ else shutdown()
        }
        override fun ensureStarted() { ensureStartedCalls++ }
        override fun changeRoom(sfuTournamentId: String?) {}
        override fun shutdown() {
            shutdownCalls++
            hasActiveSession = false
            onShutdown()
        }
        override fun forgetSessionOnSignOut() { shutdown() }
        override fun onVoicePeerList(peers: List<Pair<String, String>>, isTournamentLobby: Boolean) { peerListCalls++ }
        override fun onVoicePeerJoined(socketId: String, username: String, isTournamentLobby: Boolean) { peerJoinedCalls++ }
        override fun onVoicePeerLeft(socketId: String) {}
        override fun onVoiceOffer(fromSocketId: String, type: String, sdp: String, username: String?) {}
        override fun onVoiceAnswer(fromSocketId: String, type: String, sdp: String) {}
        override fun onVoiceIceCandidate(fromSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int?) {}
        override fun onVoiceIceServers(payload: JSONObject) {}
        override fun onTournamentVoiceStatusMeshOrGone(reason: String) { tournamentStatusCalls++ }
        override fun onSfuRoster(payload: JSONObject) { sfuRosterCalls++ }
        override fun onSfuMember(payload: JSONObject) {}
        override fun onSfuReply(payload: JSONObject) {}
        override fun setSameRoom(view: com.babonline.android.voice.SameRoomView?) {}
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

        init { voice.isGated = { notice != null } }

        val notice: UpdateRequiredNotice? get() = store.connection.value.updateRequired
        val emittedNames: List<String> get() = sock.emitted.map { it.first }

        fun fire(event: String, payload: JSONObject = JSONObject()) {
            sock.fire(event, payload)
            scope.runCurrent()
        }

        /** Connected, and past the server's 2 s push. */
        fun gate() {
            service.connect()
            scope.advanceTimeBy(2_000)
            fire(SocketEvents.Server.UPDATE_REQUIRED, JSONObject().put("message", "Update").put("url", PLAY_URL))
        }
    }

    private val savedNotice = StoredUpdateRequired("Old", UpdateRequiredNotice.DEFAULT_URL, 1)
    private val helloAndRestore = listOf(SocketEvents.Client.CLIENT_HELLO, SocketEvents.Client.RESTORE_SESSION)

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

    // ---------- Rules 2 and 3: untrusted text, through the handler ----------

    @Test
    fun defaultMessageAndUrlAreTheSpecifiedText() {
        assertEquals("Update required. Please update BAB Online in Google Play.", UpdateRequiredNotice.DEFAULT_MESSAGE)
        assertEquals(PLAY_URL, UpdateRequiredNotice.DEFAULT_URL)
    }

    @Test
    fun handlerReplacesAMissingNullOrBlankMessage() = runTest {
        val bad = listOf(
            JSONObject(),
            JSONObject().put("message", JSONObject.NULL).put("url", JSONObject.NULL),
            JSONObject().put("message", "").put("url", ""),
            JSONObject().put("message", "  \n ").put("url", "  "),
            JSONObject().put("message", 7).put("url", 7),
            JSONObject().put("message", JSONObject().put("a", 1)).put("url", JSONArray()),
        )
        for (payload in bad) {
            val h = Harness(this)
            h.service.connect()
            h.fire(SocketEvents.Server.UPDATE_REQUIRED, payload)
            assertEquals("$payload", "Update required. Please update BAB Online in Google Play.", h.notice?.message)
            assertEquals("$payload", PLAY_URL, h.notice?.url)
        }
    }

    @Test
    fun handlerAndSavedNoticeOnlyKeepAPlayStoreAppUrl() = runTest {
        val hostile = listOf(
            "https://play.google.com/",
            "https://play.google.com/store/account",
            "https://play.google.com/store/apps/dev?id=1",
            "https://play.google.com/store/apps/dev?id=1234567890123456789",
            "https://play.google.com/store/apps/details/../../account?id=com.babonline.android",
            "https://play.google.com/store/apps/details",
            "https://play.google.com/store/apps/details?id=",
            "https://play.google.com.evil.invalid/store/apps/details?id=com.babonline.android",
            "https://play.google.com@evil.invalid/store/apps/details?id=com.babonline.android",
            "https://user:x@play.google.com/store/apps/details?id=com.babonline.android",
            "https://evil.invalid/?u=https://play.google.com/store/apps/details?id=com.babonline.android",
            "http://play.google.com/store/apps/details?id=com.babonline.android",
            "market://details?id=com.babonline.android",
            "intent://evil.invalid#Intent;scheme=https;end",
            "javascript:alert(1)",
        )
        for (url in hostile) {
            val h = Harness(this)
            h.service.connect()
            h.fire(SocketEvents.Server.UPDATE_REQUIRED, JSONObject().put("message", "Update").put("url", url))
            assertEquals(url, PLAY_URL, h.notice?.url)
            assertEquals(url, PLAY_URL, h.creds.savedGate?.url)

            val restarted = Harness(this, FakeCreds(savedGate = StoredUpdateRequired("  ", url, 1)))
            assertEquals("saved $url", PLAY_URL, restarted.notice?.url)
            assertEquals(UpdateRequiredNotice.DEFAULT_MESSAGE, restarted.notice?.message)
        }
        val h = Harness(this)
        h.service.connect()
        h.fire(SocketEvents.Server.UPDATE_REQUIRED, JSONObject().put("message", " Hi ").put("url", "$PLAY_URL&hl=en"))
        assertEquals("Hi", h.notice?.message)
        assertEquals("$PLAY_URL&hl=en", h.notice?.url)
    }

    @Test
    fun aLaterNoticeReplacesTheFirstAndShutsVoiceDownAgain() = runTest {
        val h = Harness(this)
        var coveredAtFirstShutdown: Boolean? = null
        h.voice.onShutdown = { if (coveredAtFirstShutdown == null) coveredAtFirstShutdown = h.notice != null }
        h.gate()
        assertEquals("voice stops before the screen is drawn", false, coveredAtFirstShutdown)
        val before = h.voice.shutdownCalls
        h.fire(SocketEvents.Server.UPDATE_REQUIRED, JSONObject().put("message", "Second").put("url", PLAY_URL))
        assertEquals("Second", h.notice?.message)
        assertEquals("Second", h.creds.savedGate?.message)
        assertEquals(before + 1, h.voice.shutdownCalls)
    }

    // ---------- Rule 4 ----------

    @Test
    fun noReplyOfAGatedServerSignsOutOrTouchesTheSavedSession() = runTest {
        // Signed in, but the token cannot be read back: the gated reconnect must not sign the player out.
        val h = Harness(this, FakeCreds(creds = null, savedGate = savedNotice))
        h.store.updateAuth { it.copy(username = "ann", isSignedIn = true) }
        h.store.setScreen(AppScreen.MAIN_ROOM)
        h.service.connect()
        runCurrent()
        assertTrue(h.store.auth.value.isSignedIn)

        val kept = Harness(this)
        kept.gate()
        for (event in listOf(
            SocketEvents.Server.SIGN_IN_RESPONSE,
            SocketEvents.Server.SIGN_UP_RESPONSE,
            SocketEvents.Server.DELETE_ACCOUNT_RESPONSE,
            SocketEvents.Server.CHANGE_PASSWORD_RESPONSE,
        )) {
            kept.fire(event, JSONObject().put("success", false).put("message", "Update"))
        }
        assertEquals(StoredCredentials("ann", "tok-1"), kept.creds.creds)
        assertNotNull(kept.notice)
    }

    // ---------- Rule 5 ----------

    @Test
    fun gatedColdStartSendsOneRestorePerConnectionAndNeverRebuildsTheSocket() = runTest {
        val h = Harness(this, FakeCreds(StoredCredentials("ann", "tok-1"), savedGate = savedNotice))
        h.service.connect()
        runCurrent()
        assertEquals(helloAndRestore, h.emittedNames)
        val restore = h.sock.emitted.last().second!!
        assertEquals("ann", restore.getString("username"))
        assertEquals("tok-1", restore.getString("sessionToken"))

        advanceTimeBy(2_000)
        for (minute in 1..10) {
            h.fire(SocketEvents.Server.UPDATE_REQUIRED, JSONObject().put("message", "Update").put("url", PLAY_URL))
            advanceTimeBy(60_000)
        }
        assertEquals(helloAndRestore, h.emittedNames)

        h.sock.drop()
        runCurrent()
        h.sock.reconnect()
        advanceTimeBy(2_000)
        h.fire(SocketEvents.Server.UPDATE_REQUIRED, JSONObject().put("message", "Update").put("url", PLAY_URL))
        advanceTimeBy(600_000)
        runCurrent()
        assertEquals(helloAndRestore + helloAndRestore, h.emittedNames)
        assertEquals(1, h.sockets.size)
        assertNotNull(h.notice)
    }

    @Test
    fun noTimerFromBeforeOrDuringTheNoticeRebuildsTheSocket() = runTest {
        // serverShutdown just before the notice: its 8 s reconnect goes; during the notice it arms none.
        val shutdown = Harness(this)
        shutdown.service.connect()
        runCurrent()
        shutdown.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        shutdown.fire(SocketEvents.Server.SERVER_SHUTDOWN)
        assertTrue(shutdown.store.connection.value.serverShuttingDown)
        shutdown.fire(SocketEvents.Server.UPDATE_REQUIRED)
        assertFalse(shutdown.store.connection.value.serverShuttingDown)
        shutdown.fire(SocketEvents.Server.SERVER_SHUTDOWN)
        assertFalse(shutdown.store.connection.value.serverShuttingDown)
        advanceTimeBy(60_000)
        runCurrent()
        assertEquals(1, shutdown.sockets.size)

        // The rejoin watchdog of a seat being restored.
        val rejoin = Harness(this)
        rejoin.service.connect()
        runCurrent()
        rejoin.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject().put("success", true).put("username", "ann").put("activeGameId", "g1"),
        )
        rejoin.fire(SocketEvents.Server.UPDATE_REQUIRED)
        advanceTimeBy(60_000)
        runCurrent()
        assertEquals(1, rejoin.sockets.size)

        // The foreground probe.
        val probe = Harness(this)
        probe.service.connect()
        runCurrent()
        probe.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        probe.service.onEnterBackground()
        advanceTimeBy(30_000)
        probe.service.onEnterForeground()
        assertTrue(probe.store.connection.value.isForegroundProbing)
        probe.fire(SocketEvents.Server.UPDATE_REQUIRED)
        assertFalse(probe.store.connection.value.isForegroundProbing)
        advanceTimeBy(60_000)
        runCurrent()
        assertEquals(1, probe.sockets.size)

        // The lobby and tournament rejoin timeouts leave their screens alone.
        for (tournament in listOf(false, true)) {
            val room = Harness(this)
            if (tournament) {
                room.store.updateTournament { TournamentState(tournamentId = "t1") }
                room.store.setScreen(AppScreen.TOURNAMENT_LOBBY)
            } else {
                room.store.updateLobby { LobbyState(lobbyId = "l1") }
                room.store.setScreen(AppScreen.GAME_LOBBY)
            }
            val screen = room.store.screen.value
            room.service.connect()
            runCurrent()
            room.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
            assertEquals(screen, room.store.screen.value)
            room.fire(SocketEvents.Server.UPDATE_REQUIRED)
            advanceTimeBy(60_000)
            runCurrent()
            assertEquals(screen, room.store.screen.value)
        }
    }

    @Test
    fun gatedReturnToTheForegroundReconnectsOnlyWhenTheSocketIsDown() = runTest {
        val h = Harness(this)
        h.gate()
        h.service.onEnterBackground()
        advanceTimeBy(60_000)
        h.service.onEnterForeground()
        assertEquals(1, h.sockets.size)

        h.service.onEnterBackground()
        h.sock.isConnected = false
        h.service.onEnterForeground()
        runCurrent()
        assertEquals(2, h.sockets.size)
        assertEquals(helloAndRestore, h.emittedNames)
    }

    // ---------- Rule 6 ----------

    /** Everything the server or a screen could start voice with, on each of the three voice screens. */
    private fun fireVoiceStarters(h: Harness) {
        val peer = JSONObject().put("socketId", "s9").put("username", "bob")
        h.store.updateAuth { it.copy(username = "ann", isSignedIn = true) }

        h.store.updateLobby {
            LobbyState(lobbyId = "l1", members = listOf(LobbyMember("s1", "ann"), LobbyMember("s9", "bob")))
        }
        h.store.setScreen(AppScreen.GAME_LOBBY)
        h.fire(SocketEvents.Server.LOBBY_PLAYER_JOINED, JSONObject().put("lobbyId", "l1"))
        h.service.refreshVoiceCompany()

        h.store.updateTable { TableState(gameId = "g1", viewerRole = "entrant") }
        h.store.setScreen(AppScreen.GAME)
        for (role in listOf("player", "spectator")) {
            h.fire(SocketEvents.Server.VOICE_SETTINGS, JSONObject().put("gameId", "g1").put("role", role))
        }
        h.service.refreshVoiceCompany()
        h.fire(SocketEvents.Server.VOICE_PEER_LIST, JSONObject().put("peers", JSONArray().put(peer)))
        h.fire(SocketEvents.Server.VOICE_PEER_JOINED, peer)

        h.store.updateTournament { TournamentState(tournamentId = "t1") }
        h.store.setScreen(AppScreen.TOURNAMENT_LOBBY)
        h.service.refreshVoiceCompany()
        h.fire(SocketEvents.Server.SFU_ROSTER, JSONObject().put("tournamentId", "t1"))
        h.fire(SocketEvents.Server.TOURNAMENT_VOICE_STATUS, JSONObject().put("admitted", true))
    }

    @Test
    fun nothingStartsVoiceWhileGatedAndEverythingDoesAfterwards() = runTest {
        val h = Harness(this)
        h.gate()
        fireVoiceStarters(h)
        assertEquals(listOf(0, 0, 0, 0, 0, 0), h.voice.startCalls)
        assertNull("no casual voice room chosen while gated", h.voice.casualVoiceGameId)

        h.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        fireVoiceStarters(h)
        assertTrue("${h.voice.startCalls}", h.voice.startCalls.all { it > 0 })
    }

    @Test
    fun voiceIsToldTheSocketIsUpOnceTheGateIsLiftedAndNotBefore() = runTest {
        val accepting = listOf(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE to JSONObject().put("success", true).put("username", "ann"),
            SocketEvents.Server.RESTORE_SESSION_RESPONSE to JSONObject().put("success", false).put("retryable", true),
            SocketEvents.Server.RESTORE_SESSION_RESPONSE to JSONObject().put("success", false),
            SocketEvents.Server.SIGN_IN_RESPONSE to
                JSONObject().put("success", true).put("username", "ann").put("sessionToken", "tok-2"),
            SocketEvents.Server.SIGN_UP_RESPONSE to
                JSONObject().put("success", true).put("username", "ann").put("sessionToken", "tok-2"),
            null,
        )
        for (reply in accepting) {
            val h = Harness(this)
            h.gate()
            assertEquals(listOf(true), h.voice.socketUp)
            h.sock.drop()
            runCurrent()
            h.sock.reconnect()
            runCurrent()
            assertEquals("still gated", listOf(true, false), h.voice.socketUp)
            if (reply != null) h.fire(reply.first, reply.second) else advanceTimeBy(10_000)
            runCurrent()
            assertNull("$reply", h.notice)
            assertEquals("$reply", listOf(true, false, true), h.voice.socketUp)
            assertFalse("$reply", h.voice.toldUpWhileGated)
        }
    }

    // ---------- Rule 7 ----------

    @Test
    fun noticeSavedByTheHandlerComesBackForThisBuildOnly() = runTest {
        val creds = FakeCreds(StoredCredentials("ann", "tok-1"))
        val first = Harness(this, creds, appVersionCode = 7)
        first.service.connect()
        first.fire(SocketEvents.Server.UPDATE_REQUIRED, JSONObject().put("message", "Please update").put("url", PLAY_URL))
        assertEquals(StoredUpdateRequired("Please update", PLAY_URL, 7), creds.savedGate)

        val restarted = Harness(this, creds, appVersionCode = 7)
        assertEquals("Please update", restarted.notice?.message)
        assertEquals(7, restarted.notice?.versionCode)

        for (other in listOf(6, 8)) {
            val saved = FakeCreds(creds.creds, savedGate = creds.savedGate)
            assertNull("build $other", Harness(this, saved, appVersionCode = other).notice)
            assertNull("build $other", saved.savedGate)
        }
    }

    // ---------- Rule 8 ----------

    @Test
    fun aRefusedRestoreLiftsTheGateAndShowsSignIn() = runTest {
        val h = Harness(this, FakeCreds(StoredCredentials("ann", "tok-1"), savedGate = savedNotice))
        h.store.updateAuth { it.copy(username = "ann", isSignedIn = true) }
        h.store.setScreen(AppScreen.MAIN_ROOM)
        h.service.connect()
        runCurrent()
        h.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", false))
        assertNull(h.notice)
        assertNull(h.creds.savedGate)
        assertNull("the token is refused, so it goes as on any connect", h.creds.creds)
        assertEquals(AppScreen.SIGN_IN, h.store.screen.value)
    }

    @Test
    fun unansweredRestoreStartsOverWithItsWatchdogWhenTheTenSecondRuleLiftsTheGate() = runTest {
        val h = Harness(this, FakeCreds(StoredCredentials("ann", "tok-1"), savedGate = savedNotice))
        h.service.connect()
        advanceTimeBy(9_999)
        runCurrent()
        assertEquals(helloAndRestore, h.emittedNames)
        advanceTimeBy(1)
        runCurrent()
        assertNull(h.notice)
        assertEquals(helloAndRestore + SocketEvents.Client.RESTORE_SESSION, h.emittedNames.filter { it != SocketEvents.Client.CLIENT_ERROR })
        advanceTimeBy(4_999)
        runCurrent()
        assertEquals(1, h.sockets.size)
        advanceTimeBy(1)
        runCurrent()
        assertEquals("restore watchdog", 2, h.sockets.size)
        assertEquals(helloAndRestore, h.emittedNames.take(2))

        // Answered in time: no reconnect.
        val answered = Harness(this, FakeCreds(StoredCredentials("ann", "tok-1"), savedGate = savedNotice))
        answered.service.connect()
        advanceTimeBy(11_000)
        answered.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        advanceTimeBy(60_000)
        runCurrent()
        assertEquals(1, answered.sockets.size)
        assertTrue(answered.store.connection.value.isSessionReady)

        // Gated after all: the watchdog goes again.
        val gatedAgain = Harness(this, FakeCreds(StoredCredentials("ann", "tok-1"), savedGate = savedNotice))
        gatedAgain.service.connect()
        advanceTimeBy(11_000)
        gatedAgain.fire(SocketEvents.Server.UPDATE_REQUIRED)
        advanceTimeBy(60_000)
        runCurrent()
        assertEquals(1, gatedAgain.sockets.size)
    }

    @Test
    fun tenSecondRuleSignsOutAPlayerWhoseTokenCannotBeReadAndResendsNothingOnAnOrdinaryConnection() = runTest {
        val lost = Harness(this, FakeCreds(creds = null, savedGate = savedNotice))
        lost.store.updateAuth { it.copy(username = "ann", isSignedIn = true) }
        lost.store.setScreen(AppScreen.MAIN_ROOM)
        lost.service.connect()
        advanceTimeBy(9_999)
        assertTrue(lost.store.auth.value.isSignedIn)
        advanceTimeBy(1)
        runCurrent()
        assertFalse(lost.store.auth.value.isSignedIn)
        assertEquals(AppScreen.SIGN_IN, lost.store.screen.value)
        assertEquals("Session couldn't be restored. Please sign in again.", lost.store.toast.value?.message)

        val ordinary = Harness(this)
        ordinary.service.connect()
        runCurrent()
        ordinary.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        advanceTimeBy(60_000)
        runCurrent()
        assertEquals(1, ordinary.emittedNames.count { it == SocketEvents.Client.RESTORE_SESSION })
        assertEquals(listOf(true), ordinary.voice.socketUp)

        // Never gated and unanswered: the watchdog's own 5, 10, 20 s, nothing sent in between.
        val unanswered = Harness(this)
        unanswered.service.connect()
        advanceTimeBy(5_000 + 10_000 + 19_000)
        runCurrent()
        assertEquals(3, unanswered.sockets.size)
        assertEquals(1, unanswered.emittedNames.count { it == SocketEvents.Client.RESTORE_SESSION })
    }

    @Test
    fun tenSecondTimerDoesNotSurviveADropAndAFailedSignUpDoesNotAccept() = runTest {
        val h = Harness(this, FakeCreds(creds = null, savedGate = savedNotice))
        h.service.connect()
        advanceTimeBy(6_000)
        h.sock.drop()
        runCurrent()
        h.sock.reconnect()
        runCurrent()
        advanceTimeBy(6_000)
        runCurrent()
        assertNotNull("12 s after the first connect, 6 s after the second", h.notice)
        h.fire(SocketEvents.Server.SIGN_UP_RESPONSE, JSONObject().put("success", false))
        assertNotNull(h.notice)
        advanceTimeBy(4_000)
        runCurrent()
        assertNull(h.notice)
    }

    @Test
    fun aNoticeFromAnOlderSocketDoesNotComeBack() = runTest {
        val h = Harness(this)
        h.service.connect()
        runCurrent()
        // Read from the wire, not yet handled, when the connection is replaced.
        h.sock.fire(SocketEvents.Server.UPDATE_REQUIRED, JSONObject().put("message", "Old").put("url", PLAY_URL))
        h.service.forceReconnect()
        runCurrent()
        assertEquals(2, h.sockets.size)
        assertNull(h.notice)
        assertNull(h.creds.savedGate)
    }

    // ---------- Rule 10 ----------

    @Test
    fun theNoticeClearsWhatWasShownAndNothingIsShownOrQueuedUnderIt() = runTest {
        val badge = EarnedBadge("b1", "Badge", "d")
        val h = Harness(this)
        h.service.connect()
        runCurrent()
        h.store.showToast("before")
        h.store.setRestartAlert("before")
        h.store.enqueueBadges(listOf(badge))
        h.store.updateSafety { it.copy(feedbackMessage = "before") }
        h.store.updateAuth { it.copy(passwordResetNotice = "before", errorMessage = "before", isLoading = true, restoreRetrying = true) }
        h.store.updateConnection { it.copy(justReconnected = true) }
        h.fire(SocketEvents.Server.UPDATE_REQUIRED)
        assertNull(h.store.toast.value)
        assertNull(h.store.restartAlert.value)
        assertTrue(h.store.badgeQueue.value.isEmpty())
        assertNull(h.store.safety.value.feedbackMessage)
        with(h.store.auth.value) {
            assertNull(passwordResetNotice)
            assertNull(errorMessage)
            assertFalse(isLoading)
            assertFalse(restoreRetrying)
        }
        assertFalse(h.store.connection.value.justReconnected)

        h.fire(SocketEvents.Server.SESSION_SUPERSEDED, JSONObject().put("reason", "newerConnection"))
        assertNull("toast", h.store.toast.value)
        h.fire(
            SocketEvents.Server.BADGES_AWARDED,
            JSONObject().put("badges", JSONArray().put(JSONObject().put("id", "b2").put("name", "Two").put("description", "d"))),
        )
        assertTrue("badge", h.store.badgeQueue.value.isEmpty())
        h.store.setRestartAlert("restarted")
        assertNull("restart alert", h.store.restartAlert.value)

        h.store.updateAuth { it.copy(username = "ann", isSignedIn = true) }
        h.sock.drop()
        runCurrent()
        h.sock.reconnect()
        runCurrent()
        assertFalse("reconnected banner", h.store.connection.value.justReconnected)

        // The same three afterwards, so the silence above was the gate's.
        h.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        assertNull(h.store.toast.value)
        assertNull(h.store.restartAlert.value)
        assertTrue(h.store.badgeQueue.value.isEmpty())
        h.fire(SocketEvents.Server.SESSION_SUPERSEDED, JSONObject().put("reason", "newerConnection"))
        assertNotNull(h.store.toast.value)
        h.fire(
            SocketEvents.Server.BADGES_AWARDED,
            JSONObject().put("badges", JSONArray().put(JSONObject().put("id", "b2").put("name", "Two").put("description", "d"))),
        )
        assertEquals(1, h.store.badgeQueue.value.size)
        h.store.setRestartAlert("restarted")
        assertEquals("restarted", h.store.restartAlert.value)
    }

    @Test
    fun aFailedSignInOrSignUpUnderTheNoticeOnlyStopsTheSpinner() = runTest {
        for (event in listOf(SocketEvents.Server.SIGN_IN_RESPONSE, SocketEvents.Server.SIGN_UP_RESPONSE)) {
            val h = Harness(this)
            h.gate()
            h.store.updateAuth { it.copy(isLoading = true) }
            h.fire(event, JSONObject().put("success", false).put("message", "Update required"))
            assertFalse(event, h.store.auth.value.isLoading)
            assertNull(event, h.store.auth.value.errorMessage)
            assertNull(event, h.store.toast.value)
            assertNotNull(event, h.notice)
        }
    }

    // ---------- Rule 11 ----------

    @Test
    fun aReportMadeUnderTheNoticeWaitsForTheAcceptedConnection() = runTest {
        val h = Harness(this)
        h.gate()
        h.service.errorReporter.report("voice", "failed")
        assertEquals(helloAndRestore, h.emittedNames)
        h.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        assertEquals(1, h.emittedNames.count { it == SocketEvents.Client.CLIENT_ERROR })
        h.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        assertEquals(1, h.emittedNames.count { it == SocketEvents.Client.CLIENT_ERROR })
    }

    private companion object {
        const val PLAY_URL = "https://play.google.com/store/apps/details?id=com.babonline.android"
    }
}
