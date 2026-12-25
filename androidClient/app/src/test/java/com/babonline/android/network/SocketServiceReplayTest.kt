package com.babonline.android.network

import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.Card
import com.babonline.android.model.GamePhase
import com.babonline.android.model.Rank
import com.babonline.android.model.StatsScope
import com.babonline.android.model.Suit
import com.babonline.android.platform.CredentialStorage
import com.babonline.android.platform.StoredCredentials
import com.babonline.android.store.AppScreen
import com.babonline.android.store.BabAppStore
import com.babonline.android.voice.SfuPolicy
import com.babonline.android.voice.SfuRoomKey
import com.babonline.android.voice.VoiceController
import io.socket.client.Socket
import io.socket.engineio.client.EngineIOException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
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
import okhttp3.internal.http2.ErrorCode
import okhttp3.internal.http2.StreamResetException
import java.io.File
import java.io.IOException
import java.net.UnknownHostException

/**
 * Deterministic JVM replay tests driving the real [SocketService] through a [FakeSocketTransport]
 * in exact server event order. Covers Blocker #1, `state-1`, `state-2`, `state-5`, `network-4`,
 * `network-5`, `network-7`, #11, #17, #26, #30, #31, #32, #54, and #55.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SocketServiceReplayTest {

    private class FakeSocketTransport(override val id: String) : SocketTransport {
        var isConnected: Boolean = false
        private val listeners = mutableMapOf<String, MutableList<(Array<out Any?>) -> Unit>>()
        val emitted = mutableListOf<Pair<String, JSONObject?>>()

        override fun connected(): Boolean = isConnected

        override fun on(event: String, listener: (Array<out Any?>) -> Unit) {
            listeners.getOrPut(event) { mutableListOf() }.add(listener)
        }

        override fun off() {
            listeners.clear()
        }

        override fun emit(event: String, vararg args: Any) {
            emitted.add(event to (args.firstOrNull() as? JSONObject))
        }

        override fun connect() {
            isConnected = true
            fire(Socket.EVENT_CONNECT)
        }

        override fun disconnect() {
            isConnected = false
        }

        override fun close() {
            isConnected = false
        }

        fun simulateDrop() {
            isConnected = false
            fire(Socket.EVENT_DISCONNECT)
        }

        fun simulateAutoReconnect() {
            isConnected = true
            fire(Socket.EVENT_CONNECT)
        }

        fun fire(event: String, vararg args: Any?) {
            listeners[event]?.toList()?.forEach { it.invoke(args) }
        }
    }

    private class FakeCredentialStorage(
        initialCreds: StoredCredentials? = null,
        private val persistToDiskSucceeds: Boolean = true,
    ) : CredentialStorage {
        private var diskUsername: String? = initialCreds?.username
        private var diskToken: String? = initialCreds?.sessionToken
        private var memCreds: StoredCredentials? = initialCreds
        private var scope: StatsScope = StatsScope.HUMAN
        private var crashReport: String? = null

        override fun loadCredentials(): StoredCredentials? {
            if (diskUsername != null && diskToken != null) {
                return StoredCredentials(diskUsername!!, diskToken!!)
            }
            return memCreds
        }

        override fun loadSavedUsername(): String? = diskUsername ?: memCreds?.username

        override fun saveCredentials(username: String, sessionToken: String) {
            memCreds = StoredCredentials(username, sessionToken)
            diskUsername = username
            diskToken = if (persistToDiskSucceeds) sessionToken else null
        }

        override fun clearSessionToken(keepUsername: Boolean) {
            memCreds = null
            diskToken = null
            if (!keepUsername) diskUsername = null
        }

        override fun loadStatsScope(): StatsScope = scope
        override fun saveStatsScope(scope: StatsScope) { this.scope = scope }
        override fun savePendingCrashReport(report: String?) { crashReport = report }
        override fun loadPendingCrashReport(): String? = crashReport
    }

    private class FakeVoiceController : VoiceController {
        override var voiceSettingsGameId: String? = null
        override var hasActiveSession: Boolean = false
        var shutdownCount: Int = 0
        var forgetSessionCount: Int = 0
        var meshOrGoneCount: Int = 0
        val changeRoomCalls = mutableListOf<String?>()
        val setWantedCalls = mutableListOf<Pair<Boolean, Boolean?>>()

        override fun onSocketConnectedChanged(connected: Boolean) {}
        override fun onBackgroundChanged(backgrounded: Boolean) {}
        override fun setWanted(wanted: Boolean, hasCompany: Boolean?) {
            setWantedCalls.add(wanted to hasCompany)
            if (wanted && hasCompany == true) hasActiveSession = true
            if (!wanted) shutdown()
        }
        override fun ensureStarted() { hasActiveSession = true }
        override fun changeRoom(sfuTournamentId: String?) { changeRoomCalls.add(sfuTournamentId) }
        override fun shutdown() {
            shutdownCount++
            hasActiveSession = false
        }
        override fun forgetSessionOnSignOut() {
            forgetSessionCount++
            shutdown()
        }
        override fun onVoicePeerList(peers: List<Pair<String, String>>, isTournamentLobby: Boolean) {}
        override fun onVoicePeerJoined(socketId: String, username: String, isTournamentLobby: Boolean) {}
        override fun onVoicePeerLeft(socketId: String) {}
        override fun onVoiceOffer(fromSocketId: String, type: String, sdp: String, username: String?) {}
        override fun onVoiceAnswer(fromSocketId: String, type: String, sdp: String) {}
        override fun onVoiceIceCandidate(fromSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int?) {}
        override fun onVoiceIceServers(payload: JSONObject) {}
        override fun onTournamentVoiceStatusMeshOrGone(reason: String) { meshOrGoneCount++ }
        val sfuRosters = mutableListOf<JSONObject>()
        val sfuMembers = mutableListOf<JSONObject>()
        override var sfuRoom: SfuRoomKey? = null
        override fun onSfuRoster(payload: JSONObject) {
            sfuRosters.add(payload)
            val tid = SfuPolicy.nonEmpty(payload, "tournamentId") ?: return
            val gid = SfuPolicy.nonEmpty(payload, "gameId")
            sfuRoom = SfuRoomKey(tid, gid)
        }
        override fun onSfuMember(payload: JSONObject) { sfuMembers.add(payload) }
        override fun onSfuReply(payload: JSONObject) {}
        var sameRoomView: com.babonline.android.voice.SameRoomView? = null
        var sameRoomCalls = 0
        override fun setSameRoom(view: com.babonline.android.voice.SameRoomView?) {
            sameRoomView = view
            sameRoomCalls++
        }
    }

    private class Harness(
        val testScope: TestScope,
        creds: FakeCredentialStorage = FakeCredentialStorage(),
    ) {
        var nowMs: Long = 10_000L
        val store = BabAppStore()
        val credsStorage = creds
        val voice = FakeVoiceController()
        val sockets = mutableListOf<FakeSocketTransport>()
        val latestSocket: FakeSocketTransport get() = sockets.last()
        val service: SocketService = SocketService(
            scope = testScope.backgroundScope,
            store = store,
            credentials = credsStorage,
            sound = null,
            haptics = null,
            nowElapsedMs = { nowMs },
            socketFactory = {
                FakeSocketTransport("sock-${sockets.size + 1}").also { sockets.add(it) }
            },
        ).also { it.voice = voice }

        fun connectAndSignIn(username: String = "ann", blocked: List<String> = emptyList()) {
            service.connect()
            testScope.runCurrent()
            latestSocket.fire(
                SocketEvents.Server.SIGN_IN_RESPONSE,
                JSONObject()
                    .put("success", true)
                    .put("username", username)
                    .put("sessionToken", "tok-1")
                    .put("blockedUsers", JSONArray(blocked)),
            )
            testScope.runCurrent()
            latestSocket.emitted.clear()
        }
    }

    @Test
    fun tournamentLeavePreservesContextAcrossAllPlayersReadyAndReturnsToTournamentLobby() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // Exact server sequence from tournamentHandlers.js:
        // tournamentJoined -> tournamentGameAssignment -> allPlayersReady -> startDraw -> gameStart -> leftGame
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject()
                .put("tournamentId", "t-42")
                .put("name", "Friday Cup")
                .put("phase", "lobby")
                .put("totalRounds", 3)
                .put("currentRound", 1),
        )
        runCurrent()
        assertEquals(AppScreen.TOURNAMENT_LOBBY, h.store.screen.value)

        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_GAME_ASSIGNMENT,
            JSONObject()
                .put("gameId", "g-t1")
                .put("tournamentId", "t-42")
                .put("roundNumber", 1),
        )
        runCurrent()
        assertEquals("t-42", h.store.table.value.tournamentId)

        // Server immediately emits allPlayersReady, startDraw, positionUpdate, and gameStart for the tournament game (`r3-tests-1`)
        h.latestSocket.fire(
            SocketEvents.Server.ALL_PLAYERS_READY,
            JSONObject().put("gameId", "g-t1"),
        )
        h.latestSocket.fire(
            SocketEvents.Server.START_DRAW,
            JSONObject().put("seq", 1),
        )
        h.latestSocket.fire(
            SocketEvents.Server.POSITION_UPDATE,
            JSONObject()
                .put("seq", 2)
                .put("positions", JSONArray(listOf(1, 2, 3, 4)))
                .put("usernames", JSONArray(listOf("ann", "bob", "cat", "dan"))),
        )
        h.latestSocket.fire(
            SocketEvents.Server.GAME_START,
            JSONObject()
                .put("seq", 3)
                .put("gameId", "g-t1")
                .put("position", 1)
                .put("dealer", 1)
                .put("currentHand", 1)
                .put("trump", JSONObject().put("suit", "spades").put("rank", "A"))
                .put("hand", JSONArray().put(JSONObject().put("suit", "hearts").put("rank", "K"))),
        )
        runCurrent()
        assertEquals(AppScreen.GAME, h.store.screen.value)
        assertEquals(GamePhase.BIDDING, h.store.table.value.phase)
        assertEquals("t-42", h.store.table.value.tournamentId)
        assertEquals("Friday Cup", h.store.table.value.tournamentName)
        assertEquals(1, h.store.table.value.tournamentRound)

        // Player leaves the tournament game -> server replies leftGame
        h.latestSocket.emitted.clear()
        h.latestSocket.fire(SocketEvents.Server.LEFT_GAME, JSONObject())
        runCurrent()

        assertEquals(AppScreen.TOURNAMENT_LOBBY, h.store.screen.value)
        val names = h.latestSocket.emitted.map { it.first }
        assertTrue("Expected returnToTournament emit, got $names", SocketEvents.Client.RETURN_TO_TOURNAMENT in names)
        assertFalse("Must NOT emit joinMainRoom for tournament leave", SocketEvents.Client.JOIN_MAIN_ROOM in names)
    }

    @Test
    fun tournamentGameEndReturnGoesBackToTournamentLobby() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-99").put("name", "Cup").put("phase", "round_active").put("currentRound", 2),
        )
        runCurrent()
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_GAME_ASSIGNMENT,
            JSONObject().put("gameId", "g-t2").put("tournamentId", "t-99").put("roundNumber", 2),
        )
        h.latestSocket.fire(
            SocketEvents.Server.ALL_PLAYERS_READY,
            JSONObject().put("gameId", "g-t2"),
        )
        h.latestSocket.fire(SocketEvents.Server.START_DRAW, JSONObject().put("seq", 1))
        h.latestSocket.fire(
            SocketEvents.Server.POSITION_UPDATE,
            JSONObject()
                .put("seq", 2)
                .put("positions", JSONArray(listOf(1, 2, 3, 4)))
                .put("usernames", JSONArray(listOf("ann", "bob", "cat", "dan"))),
        )
        h.latestSocket.fire(
            SocketEvents.Server.GAME_START,
            JSONObject()
                .put("seq", 3)
                .put("gameId", "g-t2")
                .put("position", 1)
                .put("dealer", 1)
                .put("currentHand", 1)
                .put("trump", JSONObject().put("suit", "spades").put("rank", "A"))
                .put("hand", JSONArray().put(JSONObject().put("suit", "hearts").put("rank", "K"))),
        )
        h.latestSocket.fire(
            SocketEvents.Server.GAME_END,
            JSONObject()
                .put("seq", 4)
                .put("score", JSONObject().put("team1", 120).put("team2", 95)),
        )
        runCurrent()
        assertEquals(GamePhase.ENDED, h.store.table.value.phase)
        assertEquals("t-99", h.store.table.value.tournamentId)
        h.latestSocket.emitted.clear()

        h.service.returnFromGameEnd()
        runCurrent()

        assertEquals(AppScreen.TOURNAMENT_LOBBY, h.store.screen.value)
        assertTrue(h.latestSocket.emitted.any { it.first == SocketEvents.Client.RETURN_TO_TOURNAMENT })
        assertFalse(h.latestSocket.emitted.any { it.first == SocketEvents.Client.JOIN_MAIN_ROOM })
    }

    private fun spectatorMidHand(): JSONObject {
        val dir = listOf(File("../contract/fixtures/v2"), File("../../contract/fixtures/v2"), File("../../../contract/fixtures/v2"))
            .firstOrNull { it.isDirectory } ?: error("Could not locate contract/fixtures/v2")
        return JSONObject(File(dir, "spectator-mid-hand.json").readText()).getJSONObject("snapshot")
    }

    /** Back at my seat (position 1) while a lazy bot plays it: contract fixture lazy-at-seat (viewer role lazyWatcher). */
    private fun TestScope.lazyAtSeat(h: Harness): JSONObject {
        h.connectAndSignIn("ann")
        val dir = listOf(File("../contract/fixtures/v2"), File("../../contract/fixtures/v2"), File("../../../contract/fixtures/v2"))
            .firstOrNull { it.isDirectory } ?: error("Could not locate contract/fixtures/v2")
        val snap = JSONObject(File(dir, "lazy-at-seat.json").readText()).getJSONObject("snapshot")
        h.latestSocket.fire(SocketEvents.Server.REJOIN_SUCCESS, JSONObject().put("snapshot", snap))
        runCurrent()
        assertEquals(AppScreen.GAME, h.store.screen.value)
        assertTrue("a bot plays my seat", h.store.table.value.showTakeBackControl)
        h.latestSocket.emitted.clear()
        return snap
    }

    private fun Harness.sentChat(): List<String> = latestSocket.emitted
        .filter { it.first == SocketEvents.Client.CHAT_MESSAGE }
        .map { it.second?.optString("message").orEmpty() }

    /** "Take back control" is exactly a typed /active: one chatMessage, then progress until my seat is human again. */
    @Test
    fun takeBackControlSendsActiveOnceAndEndsWhenTheSeatIsMineAgain() = runTest {
        val h = Harness(this)
        val snap = lazyAtSeat(h)
        h.service.takeBackControl()
        runCurrent()
        assertEquals(listOf("/active"), h.sentChat())
        assertTrue(h.store.table.value.takingBackControl)
        // A second tap while it is on its way sends nothing
        h.service.takeBackControl()
        runCurrent()
        assertEquals(listOf("/active"), h.sentChat())

        h.latestSocket.fire(
            SocketEvents.Server.PLAYER_ACTIVE_MODE,
            JSONObject().put("seq", snap.getInt("seq") + 1).put("position", 1).put("username", "ann"),
        )
        runCurrent()
        val t = h.store.table.value
        assertFalse(t.isLazy)
        assertFalse(t.showTakeBackControl)
        assertFalse(t.takingBackControl)
        assertEquals("seat", t.viewerRole)
    }

    /** Nothing changed within a few seconds: the button can be tapped again. */
    @Test
    fun takeBackControlRecoversWhenNothingHappens() = runTest {
        val h = Harness(this)
        lazyAtSeat(h)
        h.service.takeBackControl()
        runCurrent()
        assertTrue(h.store.table.value.takingBackControl)
        advanceTimeBy(SocketService.TAKE_BACK_TIMEOUT_MS - 100L)
        runCurrent()
        assertTrue("still waiting", h.store.table.value.takingBackControl)
        advanceTimeBy(200L)
        runCurrent()
        assertFalse(h.store.table.value.takingBackControl)
        assertTrue(h.store.table.value.showTakeBackControl)
        h.service.takeBackControl()
        runCurrent()
        assertEquals(listOf("/active", "/active"), h.sentChat())
    }

    /** The server refuses (a chatMessage serverError): the button comes back at once, with the server's words. */
    @Test
    fun takeBackControlRecoversWhenTheServerRefuses() = runTest {
        val h = Harness(this)
        lazyAtSeat(h)
        h.service.takeBackControl()
        runCurrent()
        h.latestSocket.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject().put("code", "rejected").put("message", "Not in lazy mode.").put("handler", "chatMessage"),
        )
        runCurrent()
        assertFalse(h.store.table.value.takingBackControl)
        assertEquals("Not in lazy mode.", h.store.toast.value?.message)
    }

    /**
     * A paused table holds the /active to its resume (seatLifecycle HELD_LINE): the button keeps waiting past
     * the time limit, so a second tap queues no second /active; the resume's answer ends the wait.
     */
    @Test
    fun takeBackControlKeepsWaitingOnAPausedTable() = runTest {
        val h = Harness(this)
        val snap = lazyAtSeat(h)
        h.service.takeBackControl()
        runCurrent()
        h.latestSocket.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject().put("code", "rejected").put("message", SocketService.TAKE_BACK_HELD_LINE).put("handler", "chatMessage"),
        )
        runCurrent()
        assertEquals(SocketService.TAKE_BACK_HELD_LINE, h.store.toast.value?.message)
        advanceTimeBy(SocketService.TAKE_BACK_TIMEOUT_MS * 4)
        runCurrent()
        assertTrue("still waiting for the resume", h.store.table.value.takingBackControl)
        h.service.takeBackControl()
        runCurrent()
        assertEquals(listOf("/active"), h.sentChat())
        // The resume runs it
        h.latestSocket.fire(
            SocketEvents.Server.PLAYER_ACTIVE_MODE,
            JSONObject().put("seq", snap.getInt("seq") + 1).put("position", 1).put("username", "ann"),
        )
        runCurrent()
        assertFalse(h.store.table.value.takingBackControl)
        assertFalse(h.store.table.value.showTakeBackControl)
    }

    /** A held /active ends with the connection: the button is live again (the reconnect's snapshot keeps it so). */
    @Test
    fun takeBackControlHeldEndsWhenTheConnectionDrops() = runTest {
        val h = Harness(this)
        val snap = lazyAtSeat(h)
        h.service.takeBackControl()
        runCurrent()
        h.latestSocket.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject().put("code", "rejected").put("message", SocketService.TAKE_BACK_HELD_LINE).put("handler", "chatMessage"),
        )
        runCurrent()
        h.latestSocket.simulateDrop()
        runCurrent()
        assertFalse(h.store.table.value.takingBackControl)
        h.latestSocket.simulateAutoReconnect()
        h.latestSocket.fire(SocketEvents.Server.STATE_SNAPSHOT, JSONObject().put("snapshot", snap))
        runCurrent()
        assertFalse(h.store.table.value.takingBackControl)
        assertTrue(h.store.table.value.showTakeBackControl)
    }

    /** The held line is the server's own (seatLifecycle.js HELD_LINE). */
    @Test
    fun takeBackHeldLineIsTheServers() {
        val file = listOf(File("../server/socket/seatLifecycle.js"), File("../../server/socket/seatLifecycle.js"), File("../../../server/socket/seatLifecycle.js"))
            .firstOrNull { it.isFile } ?: error("Could not locate server/socket/seatLifecycle.js")
        assertTrue(file.readText().contains("const HELD_LINE = '${SocketService.TAKE_BACK_HELD_LINE}';"))
    }

    /** Typing /active in the chat shows the same progress on the button. */
    @Test
    fun typedActiveShowsTheSameProgress() = runTest {
        val h = Harness(this)
        lazyAtSeat(h)
        h.service.sendGameChat(" /Active ")
        runCurrent()
        assertEquals(listOf("/Active"), h.sentChat())
        assertTrue(h.store.table.value.takingBackControl)
    }

    /** Offline: nothing is sent, so the button does not wait; the player is told the app is reconnecting. */
    @Test
    fun takeBackControlOfflineDoesNotWait() = runTest {
        val h = Harness(this)
        lazyAtSeat(h)
        h.latestSocket.isConnected = false
        h.service.takeBackControl()
        runCurrent()
        assertTrue(h.sentChat().isEmpty())
        assertFalse(h.store.table.value.takingBackControl)
        assertEquals(SocketService.OFFLINE_RECONNECT_MSG, h.store.toast.value?.message)
    }

    /** A resync while /active is on its way and the seat is still bot-played keeps the progress. */
    @Test
    fun snapshotWhileTakingBackKeepsProgress() = runTest {
        val h = Harness(this)
        val snap = lazyAtSeat(h)
        h.service.takeBackControl()
        runCurrent()
        h.latestSocket.fire(SocketEvents.Server.STATE_SNAPSHOT, JSONObject().put("snapshot", snap))
        runCurrent()
        assertTrue(h.store.table.value.takingBackControl)
    }

    /** Signed in as zed, watching a game from the main room (Spectate), then its gameEnd. */
    private fun TestScope.spectateToGameEnd(h: Harness): String {
        h.connectAndSignIn("zed")
        val snap = spectatorMidHand()
        val gameId = snap.getString("gameId")
        h.latestSocket.fire(SocketEvents.Server.SPECTATOR_JOINED, JSONObject().put("gameId", gameId).put("snapshot", snap))
        runCurrent()
        assertEquals(AppScreen.GAME, h.store.screen.value)
        h.latestSocket.fire(
            SocketEvents.Server.GAME_END,
            JSONObject().put("seq", snap.getInt("seq") + 1).put("score", JSONObject().put("team1", 120).put("team2", 95))
                .put("tournamentId", JSONObject.NULL),
        )
        runCurrent()
        assertEquals(GamePhase.ENDED, h.store.table.value.phase)
        h.latestSocket.emitted.clear()
        return gameId
    }

    /**
     * Play again for a pure spectator (server 2026-12-07, playAgain.addSpectators): the same
     * lobbyReturn as a lobby extra (position null) keeps the results; Return enters that lobby.
     */
    @Test
    fun spectatorFromTheMainRoomReturnsIntoTheReopenedLobby() = runTest {
        val h = Harness(this)
        val gameId = spectateToGameEnd(h)
        val member = { u: String, sid: String -> JSONObject().put("socketId", sid).put("username", u).put("ready", false).put("playing", true) }
        val members = JSONArray().put(member("ann", "s-ann")).put(member("bob", "s-bob")).put(member("cat", "s-cat"))
            .put(member("dan", "s-dan")).put(member("zed", h.latestSocket.id).put("playing", false).put("onResults", true))
        h.latestSocket.fire(
            SocketEvents.Server.LOBBY_RETURN,
            JSONObject().put("lobbyId", "R1").put("name", "Family").put("players", JSONArray()).put("members", members)
                .put("host", "ann").put("capacity", 8).put("settings", JSONObject().put("spectatorsCanTalk", true))
                .put("lastGame", JSONObject().put("gameId", gameId).put("position", JSONObject.NULL)),
        )
        runCurrent()
        assertEquals("the results stay", AppScreen.GAME, h.store.screen.value)
        assertEquals(gameId, h.store.lobby.value.returnFromGameId)
        assertTrue(h.latestSocket.emitted.isEmpty())

        h.service.returnFromGameEnd()
        runCurrent()
        assertEquals(AppScreen.GAME_LOBBY, h.store.screen.value)
        val names = h.latestSocket.emitted.map { it.first }
        assertTrue("lobbyReturnSeen expected, got $names", SocketEvents.Client.LOBBY_RETURN_SEEN in names)
        assertFalse(SocketEvents.Client.JOIN_MAIN_ROOM in names)
        assertEquals("R1", h.store.lobby.value.lobbyId)
    }

    /** No lobbyReturn (the lobby was full): Return goes to the main room; the server's toast is information. */
    @Test
    fun spectatorWithoutAReturnGoesToTheMainRoomAndTheFullToastIsInfo() = runTest {
        val h = Harness(this)
        spectateToGameEnd(h)
        h.service.returnFromGameEnd()
        runCurrent()
        assertEquals(AppScreen.MAIN_ROOM, h.store.screen.value)
        assertTrue(h.latestSocket.emitted.any { it.first == SocketEvents.Client.JOIN_MAIN_ROOM })
        h.latestSocket.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject().put("code", "rejected").put("message", "The lobby is full, so you're in the main room.").put("handler", "joinMainRoom"),
        )
        runCurrent()
        val toast = h.store.toast.value
        assertNotNull(toast)
        assertEquals("The lobby is full, so you're in the main room.", toast!!.message)
        assertFalse("information, not a failure", toast.isError)
    }

    @Test
    fun retryableRestoreStillRetriesAfterReconnectWhileSignedIn() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        assertTrue(h.store.auth.value.isSignedIn)

        // Socket drops and auto-reconnects while user is already signed in (`state-1`)
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.emitted.clear()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()

        assertEquals(1, h.latestSocket.emitted.count { it.first == SocketEvents.Client.RESTORE_SESSION })
        assertFalse(h.store.connection.value.isSessionReady)

        // Server answers retryable (DB blip / merge lock)
        h.latestSocket.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject().put("success", false).put("retryable", true).put("message", "Temporary DB error"),
        )
        runCurrent()
        assertTrue(h.store.auth.value.restoreRetrying)

        // After 1s backoff, restoreSession MUST retry even though isSignedIn remained true!
        advanceTimeBy(1_100L)
        runCurrent()
        assertEquals(2, h.latestSocket.emitted.count { it.first == SocketEvents.Client.RESTORE_SESSION })
    }

    @Test
    fun wrongPasswordOnSignInFormDoesNotCancelPendingRestoreRetry() = runTest {
        val creds = FakeCredentialStorage(StoredCredentials("ann", "tok-valid"))
        val h = Harness(this, creds)
        h.service.connect()
        runCurrent()

        // Cold start restore answers retryable
        h.latestSocket.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject().put("success", false).put("retryable", true),
        )
        runCurrent()
        h.latestSocket.emitted.clear()

        // User mistypes password on sign-in form -> server rejects (`network-7`)
        h.latestSocket.fire(
            SocketEvents.Server.SIGN_IN_RESPONSE,
            JSONObject().put("success", false).put("message", "Invalid password"),
        )
        runCurrent()

        // Pending restore retry MUST still fire!
        advanceTimeBy(1_100L)
        runCurrent()
        assertEquals(1, h.latestSocket.emitted.count { it.first == SocketEvents.Client.RESTORE_SESSION })
    }

    @Test
    fun rejoinFailedSwallowsAlreadyConnectedButLeavesAndAlertsOnGameGone() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // Enter active game
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-1"))
        runCurrent()
        assertEquals(AppScreen.GAME, h.store.screen.value)

        // 1. Duplicate rejoin "Already connected" while seated -> stays on GAME (#55)
        h.latestSocket.fire(
            SocketEvents.Server.REJOIN_FAILED,
            JSONObject().put("reason", "Already connected"),
        )
        runCurrent()
        assertEquals(AppScreen.GAME, h.store.screen.value)
        assertEquals("g-1", h.store.table.value.gameId)

        // 2. Server restart + reconnect + "Game no longer exists" -> alerts & leaves to MAIN_ROOM (`state-2`)
        h.latestSocket.fire(SocketEvents.Server.SERVER_SHUTDOWN, JSONObject())
        runCurrent()
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.emitted.clear()

        h.latestSocket.fire(
            SocketEvents.Server.REJOIN_FAILED,
            JSONObject().put("reason", "Game no longer exists"),
        )
        runCurrent()

        assertEquals(AppScreen.MAIN_ROOM, h.store.screen.value)
        assertNull(h.store.table.value.gameId)
        assertNotNull("Restart alert must be shown on lost game", h.store.restartAlert.value)
        assertTrue(h.latestSocket.emitted.any { it.first == SocketEvents.Client.JOIN_MAIN_ROOM })
    }

    @Test
    fun dyingServerTrafficBeforeReconnectDoesNotCancelRestartNotice() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // Join lobby
        h.latestSocket.fire(
            SocketEvents.Server.LOBBY_CREATED,
            JSONObject().put("lobbyId", "lob-1").put("name", "Room 1").put("members", JSONArray()),
        )
        runCurrent()
        assertEquals(AppScreen.GAME_LOBBY, h.store.screen.value)

        // Server announces shutdown, then another player's ready update arrives on the dying server (`state-5`)
        h.latestSocket.fire(SocketEvents.Server.SERVER_SHUTDOWN, JSONObject())
        h.latestSocket.fire(
            SocketEvents.Server.PLAYER_READY_UPDATE,
            JSONObject().put("lobbyId", "lob-1").put("members", JSONArray()),
        )
        runCurrent()

        // Disconnect, reconnect, and restore tries to rejoin lobby -> server refuses ("Lobby not found") -> restart alert MUST still show!
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.emitted.clear()
        h.latestSocket.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject().put("success", true).put("username", "ann"),
        )
        runCurrent()
        assertTrue(h.latestSocket.emitted.any { it.first == SocketEvents.Client.JOIN_LOBBY })

        h.latestSocket.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject().put("handler", SocketEvents.Client.JOIN_LOBBY).put("message", "Lobby not found"),
        )
        runCurrent()

        assertEquals(AppScreen.MAIN_ROOM, h.store.screen.value)
        assertNotNull(h.store.restartAlert.value)
        assertTrue(h.store.restartAlert.value!!.contains("lobby closed", ignoreCase = true))
    }

    @Test
    fun blockedChatFilteredRotatePartnersTurnsOffAndSpectatorPicPreserved() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann", blocked = listOf("troll"))

        // Rotate partners turns ON, then server omits rotatePartners on next update -> turns OFF (#17)
        h.latestSocket.fire(
            SocketEvents.Server.LOBBY_CREATED,
            JSONObject()
                .put("lobbyId", "lob-r")
                .put("name", "Family")
                .put("rotatePartners", true)
                .put("members", JSONArray()),
        )
        runCurrent()
        assertTrue(h.store.lobby.value.rotatePartners)

        h.latestSocket.fire(
            SocketEvents.Server.LOBBY_PLAYER_JOINED,
            JSONObject()
                .put("lobbyId", "lob-r")
                .put("members", JSONArray()),
        )
        runCurrent()
        assertFalse("Absent rotatePartners in lobby update must turn switch off", h.store.lobby.value.rotatePartners)

        // Enter game & test blocked chat (#11) + spectatorsUpdated pic (#30)
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-chat"))
        runCurrent()

        h.latestSocket.fire(
            SocketEvents.Server.CHAT_MESSAGE,
            JSONObject().put("username", "troll").put("message", "spam").put("position", 2),
        )
        h.latestSocket.fire(
            SocketEvents.Server.CHAT_MESSAGE,
            JSONObject().put("username", "bob").put("message", "gl hf").put("position", 3),
        )
        h.latestSocket.fire(
            SocketEvents.Server.SPECTATORS_UPDATED,
            JSONObject()
                .put("gameId", "g-chat")
                .put("count", 1)
                .put(
                    "spectators",
                    JSONArray().put(
                        JSONObject().put("username", "dan").put("pic", 42),
                    ),
                ),
        )
        runCurrent()

        val table = h.store.table.value
        assertEquals(1, table.log.size)
        assertEquals("bob", table.log.first().username)
        assertEquals(1, table.chatBubbles.size)
        assertEquals("bob", table.chatBubbles.first().username)
        assertEquals(1, table.unreadLogCount)
        assertEquals(42, table.spectators.first().stockPic)
    }

    @Test
    fun seqGapFailureFlushAppliesBufferedEventsAndReplaySecondGapRequestsSnapshot() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-seq"))
        runCurrent()

        // Establish seq 1 via updateTurn
        h.latestSocket.fire(
            SocketEvents.Server.UPDATE_TURN,
            JSONObject().put("seq", 1).put("currentTurn", 1),
        )
        runCurrent()
        assertEquals(1, h.store.table.value.currentTurn)
        h.latestSocket.emitted.clear()

        // Gap: seq 3 and seq 5 arrive (seq 2 and 4 missing) -> buffered & 1 requestSnapshot sent
        h.latestSocket.fire(
            SocketEvents.Server.UPDATE_TURN,
            JSONObject().put("seq", 3).put("currentTurn", 2),
        )
        h.latestSocket.fire(
            SocketEvents.Server.UPDATE_TURN,
            JSONObject().put("seq", 5).put("currentTurn", 3),
        )
        runCurrent()
        assertEquals(1, h.latestSocket.emitted.count { it.first == SocketEvents.Client.REQUEST_SNAPSHOT })
        assertEquals(1, h.store.table.value.currentTurn)

        // Case A: snapshot arrives at seq 2 -> replay applies seq 3 (turn -> 2) and hits second gap at seq 5 -> requests second snapshot (#54)!
        val snap2 = JSONObject()
            .put("v", 2)
            .put("gameId", "g-seq")
            .put("seq", 2)
            .put("stage", "BIDDING")
            .put("viewer", JSONObject().put("role", "seat").put("position", 1).put("canAct", false))
            .put("turn", JSONObject().put("position", 1).put("action", "bid"))
            .put("seats", JSONArray())
        h.latestSocket.fire(
            SocketEvents.Server.STATE_SNAPSHOT,
            JSONObject().put("requestId", "gap-1").put("snapshot", snap2),
        )
        runCurrent()
        assertEquals(2, h.store.table.value.currentTurn)
        assertEquals(2, h.latestSocket.emitted.count { it.first == SocketEvents.Client.REQUEST_SNAPSHOT })

        // Case B: second snapshot fails (null) -> flushAfterSnapshotFailure MUST apply buffered seq 5 (turn -> 3) (#26)!
        h.latestSocket.fire(
            SocketEvents.Server.STATE_SNAPSHOT,
            JSONObject().put("requestId", "gap-2").put("snapshot", JSONObject.NULL),
        )
        runCurrent()
        assertEquals(3, h.store.table.value.currentTurn)
    }

    @Test
    fun offlineProfileAndAvatarRequestsDoNotStickLoadingOrSaving() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // Populate a viewed profile for "alice", then go offline
        h.store.updateProfile {
            it.copy(
                viewedProfileUsername = "alice",
                viewedProfile = com.babonline.android.model.PlayerProfileData(username = "alice"),
            )
        }
        h.latestSocket.simulateDrop()
        runCurrent()

        h.service.updateStockAvatar(7)
        h.service.uploadCustomAvatar("data:image/png;base64,AA==")
        h.service.fetchLeaderboard()
        h.service.fetchRecords()
        h.service.fetchOwnProfile()
        h.service.fetchPlayerProfile("bob")

        val p = h.store.profile.value
        assertFalse(p.picSaving)
        assertFalse(p.leaderboardLoading)
        assertNotNull(p.leaderboardError)
        assertFalse(p.recordsLoading)
        assertNotNull(p.recordsError)
        assertFalse(p.ownProfileLoading)
        assertFalse(p.viewedProfileLoading)
        assertNull("Stale profile for alice must be cleared when opening bob", p.viewedProfile)
        assertNotNull(p.viewedProfileError)
    }

    @Test
    fun keystoreDiskFailureStillRestoresViaInMemorySessionWithinProcess() = runTest {
        val creds = FakeCredentialStorage(persistToDiskSucceeds = false)
        val h = Harness(this, creds)
        h.connectAndSignIn("ann")

        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.emitted.clear()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()

        // Even though disk persistence failed, in-memory token allows reconnect restore (`network-4`)
        assertEquals(1, h.latestSocket.emitted.count { it.first == SocketEvents.Client.RESTORE_SESSION })
    }

    @Test
    fun voiceShutsDownOnJoinLobbyRefusalAndMainRoomRestore() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // Enter lobby with active voice (M3)
        h.latestSocket.fire(
            SocketEvents.Server.LOBBY_CREATED,
            JSONObject()
                .put("lobbyId", "lob-v")
                .put("name", "Voice Room")
                .put("members", JSONArray().put(JSONObject().put("username", "ann")).put(JSONObject().put("username", "bob"))),
        )
        runCurrent()
        assertTrue(h.voice.hasActiveSession)
        val shutdownBefore = h.voice.shutdownCount

        // Server restarts, reconnects, restore tries joinLobby -> refused ("Lobby not found")
        h.latestSocket.fire(SocketEvents.Server.SERVER_SHUTDOWN, JSONObject())
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        runCurrent()
        h.latestSocket.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject().put("handler", SocketEvents.Client.JOIN_LOBBY).put("message", "Lobby not found"),
        )
        runCurrent()

        assertEquals(AppScreen.MAIN_ROOM, h.store.screen.value)
        assertTrue("Voice must shut down on joinLobby refusal (M3)", h.voice.shutdownCount > shutdownBefore)
        assertFalse(h.voice.hasActiveSession)

        // Now verify RestoreDestination.MainRoom also shuts down active voice
        h.voice.hasActiveSession = true
        val shutdownBeforeRestore = h.voice.shutdownCount
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        runCurrent()
        assertTrue("Voice must shut down on RestoreDestination.MainRoom (M3)", h.voice.shutdownCount > shutdownBeforeRestore)
    }

    @Test
    fun serverShutdownEightSecondFallbackAndUnansweredRejoinTwelveSecondWatchdogForceNewSocket() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        assertEquals(1, h.sockets.size)
        val firstId = h.latestSocket.id

        // M1 fallback: serverShutdown without disconnect -> after 8s, forceReconnect opens a NEW socket
        h.latestSocket.fire(SocketEvents.Server.SERVER_SHUTDOWN, JSONObject())
        runCurrent()
        advanceTimeBy(8_100L)
        runCurrent()
        assertEquals(2, h.sockets.size)
        assertTrue("New socket must have a new id", h.latestSocket.id != firstId)

        // gap-deploy-4: restore answers activeGameId, rejoinGame goes unanswered -> after 12s, forceReconnect opens a 3rd socket
        h.latestSocket.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject().put("success", true).put("username", "ann").put("activeGameId", "g-parked"),
        )
        runCurrent()
        assertTrue(h.latestSocket.emitted.any { it.first == SocketEvents.Client.REJOIN_GAME })
        advanceTimeBy(12_100L)
        runCurrent()
        assertEquals(3, h.sockets.size)
    }

    @Test
    fun coldStartOnEnterForegroundDoesNotOpenSecondSocket() = runTest {
        val h = Harness(this)
        h.service.connect()
        runCurrent()
        assertEquals(1, h.sockets.size)

        // Cold-start ProcessLifecycleOwner ON_START fires with backgroundedAtElapsedMs == null (`gap-lifecycle-3`)
        h.latestSocket.isConnected = false
        h.service.onEnterForeground()
        runCurrent()
        assertEquals("Cold-start ON_START must not throw away the first handshake", 1, h.sockets.size)
    }

    @Test
    fun tournamentTableRejoinFailedGameNoLongerExistsReturnsToTournamentLobby() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-7").put("name", "Cup").put("phase", "round_active").put("currentRound", 1),
        )
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_GAME_ASSIGNMENT,
            JSONObject().put("gameId", "g-drop").put("tournamentId", "t-7").put("roundNumber", 1),
        )
        runCurrent()
        h.latestSocket.emitted.clear()

        // r3-network-1: tournament survived, table ended/dropped -> rejoinFailed("Game no longer exists")
        h.latestSocket.fire(
            SocketEvents.Server.REJOIN_FAILED,
            JSONObject().put("reason", "Game no longer exists"),
        )
        runCurrent()

        assertEquals(AppScreen.TOURNAMENT_LOBBY, h.store.screen.value)
        assertNull("Must not falsely claim tournament ended", h.store.restartAlert.value)
        assertTrue(h.latestSocket.emitted.any { it.first == SocketEvents.Client.RETURN_TO_TOURNAMENT })
        assertFalse(h.latestSocket.emitted.any { it.first == SocketEvents.Client.JOIN_MAIN_ROOM })
    }

    @Test
    fun abandonedTournamentRejoinDoesNotTriggerRestartAlertOnTournamentLeft() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-ab").put("name", "Cup").put("phase", "lobby"),
        )
        runCurrent()

        // Server restarts; app reconnects and attempts to rejoin tournament lobby
        h.latestSocket.fire(SocketEvents.Server.SERVER_SHUTDOWN, JSONObject())
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        runCurrent()

        // User taps Leave before joinTournament answer arrives (`r3-network-2`)
        h.service.leaveTournament()
        runCurrent()
        // Late tournamentJoined arrives for the abandoned rejoin, followed by tournamentLeft
        h.latestSocket.fire(SocketEvents.Server.TOURNAMENT_JOINED, JSONObject().put("tournamentId", "t-ab").put("name", "Cup"))
        h.latestSocket.fire(SocketEvents.Server.TOURNAMENT_LEFT, JSONObject())
        runCurrent()

        assertEquals(AppScreen.MAIN_ROOM, h.store.screen.value)
        assertNull("Leaving a survived tournament must not show restart alert", h.store.restartAlert.value)
    }

    @Test
    fun tournamentLeftAfterRestartTriggersRestartAlert() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-dead").put("name", "Cup").put("phase", "lobby"),
        )
        runCurrent()
        h.latestSocket.fire(SocketEvents.Server.SERVER_SHUTDOWN, JSONObject())
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.fire(SocketEvents.Server.TOURNAMENT_LEFT, JSONObject())
        runCurrent()

        assertNotNull("TOURNAMENT_LEFT after restart must call lost() and set restartAlert", h.store.restartAlert.value)
    }

    @Test
    fun leaveVerifySnapshotSetsLeaveOutcomeVerifiedAndColdStartRejoinFailedDoesNotToastRawReason() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-lv"))
        runCurrent()

        // `r3-tests-5`: stateSnapshot with requestId = "leave-verify" sets leaveOutcomeVerified = true
        val snap = JSONObject()
            .put("v", 2)
            .put("gameId", "g-lv")
            .put("seq", 1)
            .put("stage", "BIDDING")
            .put("viewer", JSONObject().put("role", "seat").put("position", 1).put("canAct", false))
            .put("turn", JSONObject().put("position", 1).put("action", "bid"))
            .put("seats", JSONArray())
        h.latestSocket.fire(
            SocketEvents.Server.STATE_SNAPSHOT,
            JSONObject().put("requestId", "leave-verify").put("snapshot", snap),
        )
        runCurrent()
        assertTrue("leave-verify snapshot must set leaveOutcomeVerified", h.store.table.value.leaveOutcomeVerified)

        // F32: cold-start rejoinFailed (no prior serverShutdown) must NOT toast raw server reason
        h.store.clearToast(h.store.toast.value?.id ?: 0L)
        h.latestSocket.fire(
            SocketEvents.Server.REJOIN_FAILED,
            JSONObject().put("reason", "Game no longer exists"),
        )
        runCurrent()
        assertEquals(AppScreen.MAIN_ROOM, h.store.screen.value)
        assertNull("Cold-start rejoinFailed must not show raw server error toast (F32)", h.store.toast.value)
    }

    @Test
    fun reconnectWithNoTokenWhileSignedInResetsToSignIn() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        assertTrue(h.store.auth.value.isSignedIn)

        // Token wiped before reconnect (`r3-tests-5`)
        h.credsStorage.clearSessionToken(keepUsername = true)
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()

        assertEquals(AppScreen.SIGN_IN, h.store.screen.value)
        assertFalse(h.store.auth.value.isSignedIn)
        assertTrue(h.voice.forgetSessionCount >= 1)
    }

    @Test
    fun offlineStatsAndProfilesAutoRetryAfterReconnect() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.simulateDrop()
        runCurrent()

        h.service.fetchLeaderboard()
        h.service.fetchRecords()
        h.service.fetchOwnProfile()
        h.service.fetchPlayerProfile("bob")

        assertEquals(SocketService.OFFLINE_RECONNECT_MSG, h.store.profile.value.leaderboardError)
        assertEquals(SocketService.OFFLINE_RECONNECT_MSG, h.store.profile.value.recordsError)
        assertEquals(SocketService.OFFLINE_RECONNECT_MSG, h.store.profile.value.ownProfileError)
        assertEquals(SocketService.OFFLINE_RECONNECT_MSG, h.store.profile.value.viewedProfileError)

        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.emitted.clear()
        h.latestSocket.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        runCurrent()

        val emittedNames = h.latestSocket.emitted.map { it.first }
        assertTrue(SocketEvents.Client.GET_LEADERBOARD in emittedNames)
        assertTrue(SocketEvents.Client.GET_RECORDS in emittedNames)
        assertTrue(SocketEvents.Client.GET_PROFILE in emittedNames)
        assertTrue(SocketEvents.Client.GET_PLAYER_PROFILE in emittedNames)
    }

    @Test
    fun connectErrorSkipsTransientNetworkErrorsAndReportsUnexpectedCause() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.emitted.clear()

        // Transient network drops should NOT be reported (`gap-deploy-6`)
        assertNull(SocketService.classifyConnectError("timeout"))
        assertNull(SocketService.classifyConnectError(EngineIOException("xhr poll error", UnknownHostException("offline"))))
        assertNull(SocketService.classifyConnectError(EngineIOException("xhr poll error")))

        h.latestSocket.fire(
            Socket.EVENT_CONNECT_ERROR,
            EngineIOException("xhr poll error", UnknownHostException("offline")),
        )
        runCurrent()
        assertFalse("Transient network error must not emit clientError", h.latestSocket.emitted.any { it.first == SocketEvents.Client.CLIENT_ERROR })

        // Unexpected non-network error MUST be reported with its unwrapped cause
        h.latestSocket.fire(
            Socket.EVENT_CONNECT_ERROR,
            EngineIOException("wrapper", IllegalStateException("bad handshake")),
        )
        runCurrent()
        val err = h.latestSocket.emitted.firstOrNull { it.first == SocketEvents.Client.CLIENT_ERROR }?.second
        assertNotNull("Unexpected connect_error must emit clientError", err)
        assertEquals("IllegalStateException: bad handshake", err!!.optString("message"))
    }

    @Test
    fun bidClockTimeoutToastsAndCasualSpectatorAutoWatchesAndRespectsTableView() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // 1. Bid clock timeout on my seat (`gap-parity-7`)
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-bc"))
        h.latestSocket.fire(
            SocketEvents.Server.GAME_START,
            JSONObject()
                .put("seq", 1)
                .put("gameId", "g-bc")
                .put("position", 1)
                .put("dealer", 1)
                .put("currentHand", 1)
                .put("trump", JSONObject().put("suit", "spades").put("rank", "A"))
                .put("hand", JSONArray().put(JSONObject().put("suit", "hearts").put("rank", "K"))),
        )
        h.latestSocket.fire(
            SocketEvents.Server.BID_CLOCK,
            JSONObject().put("running", false).put("reason", "timeout").put("position", 1),
        )
        runCurrent()
        assertEquals("Time ran out: you bid 0", h.store.toast.value?.message)

        // 2. Casual spectator auto-watches first human seat (`gap-parity-1`)
        val specSnap = JSONObject()
            .put("v", 2)
            .put("gameId", "g-spec")
            .put("seq", 1)
            .put("stage", "PLAYING")
            .put("viewer", JSONObject().put("role", "spectator").put("canAct", false))
            .put("deal", JSONObject().put("handNo", 1).put("handSize", 12).put("dealer", 1))
            .put("trump", JSONObject().put("suit", "spades").put("rank", "A"))
            .put(
                "seats",
                JSONArray()
                    .put(JSONObject().put("position", 1).put("username", "BotMary").put("controller", "bot").put("isBot", true))
                    .put(JSONObject().put("position", 2).put("username", "bob").put("ownerUsername", "bob").put("controller", "human").put("presence", "connected")),
            )
        h.latestSocket.emitted.clear()
        h.latestSocket.fire(SocketEvents.Server.SPECTATOR_JOINED, JSONObject().put("snapshot", specSnap))
        runCurrent()
        val autoWatch = h.latestSocket.emitted.firstOrNull { it.first == SocketEvents.Client.WATCH_HAND }?.second
        assertNotNull("Casual spectator must auto-emit watchHand for first human seat", autoWatch)
        assertEquals(2, autoWatch!!.optInt("position"))

        // Explicit Table view suppresses auto-watch on reconnect
        h.latestSocket.emitted.clear()
        h.service.watchHand(null)
        h.latestSocket.emitted.clear()
        h.latestSocket.fire(SocketEvents.Server.SPECTATOR_JOINED, JSONObject().put("snapshot", specSnap))
        runCurrent()
        assertFalse("Explicit Table view must suppress auto-watch", h.latestSocket.emitted.any { it.first == SocketEvents.Client.WATCH_HAND })
    }

    @Test
    fun welcomeTipLogsInsteadOfCardAndAssistStateOffClearsTip() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-tut"))
        runCurrent()

        // T.welcome -> logged, NOT shown as a broken card (`gap-parity-4`)
        h.latestSocket.fire(
            SocketEvents.Server.ASSIST_HINT,
            JSONObject()
                .put("source", "tutorial")
                .put("kind", "tip")
                .put("tipId", "T.welcome")
                .put("headline", "Welcome")
                .put("reasons", JSONArray().put("Choose Turn off to stop.")),
        )
        runCurrent()
        assertNull("T.welcome must not populate activeTip card", h.store.table.value.activeTip)
        assertTrue(h.store.table.value.log.any { it.message.contains("graduation cap") })

        h.latestSocket.fire(
            SocketEvents.Server.GAME_START,
            JSONObject()
                .put("seq", 1)
                .put("gameId", "g-tip")
                .put("position", 1)
                .put("dealer", 1)
                .put("currentHand", 1)
                .put("trump", JSONObject().put("suit", "spades").put("rank", "A"))
                .put("hand", JSONArray().put(JSONObject().put("suit", "hearts").put("rank", "K"))),
        )
        runCurrent()

        // Regular tip shows, then assistState(tutorial=false) clears it (`gap-parity-3`)
        h.latestSocket.fire(
            SocketEvents.Server.ASSIST_HINT,
            JSONObject()
                .put("source", "tutorial")
                .put("kind", "tip")
                .put("tipId", "T.trump")
                .put("headline", "Trump")
                .put("reasons", JSONArray().put("Spades are trump.")),
        )
        runCurrent()
        assertNotNull(h.store.table.value.activeTip)
        assertTrue("a tip is in the log too", h.store.table.value.log.any { it.type == "hint" && it.message.contains("Spades are trump.") })

        h.latestSocket.fire(
            SocketEvents.Server.ASSIST_STATE,
            JSONObject().put("tutorial", false).put("auto", false).put("uses", 0).put("freeUses", 3),
        )
        runCurrent()
        assertNull("assistState(tutorial=false) must clear activeTip", h.store.table.value.activeTip)
    }

    @Test
    fun voiceShutsDownOnJoinTournamentAndJoinAsSpectatorRefusals() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // M3: Rejoin tournament lobby -> server refuses joinTournament -> voice MUST shut down!
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-ref").put("name", "Refused Cup").put("phase", "lobby"),
        )
        runCurrent()
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        runCurrent()
        h.voice.hasActiveSession = true
        val beforeTourn = h.voice.shutdownCount
        h.latestSocket.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject().put("handler", SocketEvents.Client.JOIN_TOURNAMENT).put("message", "Tournament not found"),
        )
        runCurrent()
        assertEquals(AppScreen.MAIN_ROOM, h.store.screen.value)
        assertTrue("Voice must shut down on joinTournament refusal (M3)", h.voice.shutdownCount > beforeTourn)
        assertFalse(h.voice.hasActiveSession)

        // M3: Re-spectate casual game -> server refuses joinAsSpectator -> voice MUST shut down!
        val specSnap = JSONObject()
            .put("v", 2)
            .put("gameId", "g-spec-ref")
            .put("seq", 1)
            .put("stage", "PLAYING")
            .put("viewer", JSONObject().put("role", "spectator").put("canAct", false))
            .put("seats", JSONArray())
        h.latestSocket.fire(SocketEvents.Server.SPECTATOR_JOINED, JSONObject().put("snapshot", specSnap))
        runCurrent()
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.fire(SocketEvents.Server.RESTORE_SESSION_RESPONSE, JSONObject().put("success", true).put("username", "ann"))
        runCurrent()
        h.voice.hasActiveSession = true
        val beforeSpec = h.voice.shutdownCount
        h.latestSocket.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject().put("handler", SocketEvents.Client.JOIN_AS_SPECTATOR).put("message", "Game not found"),
        )
        runCurrent()
        assertEquals(AppScreen.MAIN_ROOM, h.store.screen.value)
        assertTrue("Voice must shut down on joinAsSpectator refusal (M3)", h.voice.shutdownCount > beforeSpec)
        assertFalse(h.voice.hasActiveSession)
    }

    @Test
    fun casualTableRejoinFailedIgnoresStaleTournamentId() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // Populate stale tournament state from an earlier tournament
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-old").put("name", "Old Cup").put("phase", "lobby"),
        )
        runCurrent()

        // Enter a CASUAL table (table.tournamentId == null, gameId == "g-casual")
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-casual"))
        runCurrent()
        assertEquals(AppScreen.GAME, h.store.screen.value)
        assertNull(h.store.table.value.tournamentId)
        h.latestSocket.emitted.clear()

        // r4-net-2: rejoinFailed at casual table must return to MAIN_ROOM, never stale tournament t-old
        h.latestSocket.fire(
            SocketEvents.Server.REJOIN_FAILED,
            JSONObject().put("reason", "Game no longer exists"),
        )
        runCurrent()
        assertEquals(AppScreen.MAIN_ROOM, h.store.screen.value)
        assertTrue(h.latestSocket.emitted.any { it.first == SocketEvents.Client.JOIN_MAIN_ROOM })
        assertFalse(h.latestSocket.emitted.any { it.first == SocketEvents.Client.RETURN_TO_TOURNAMENT })
    }

    @Test
    fun statusAssistHintDoesNotOverwriteLiveAdvice() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-hint"))
        h.latestSocket.fire(
            SocketEvents.Server.GAME_START,
            JSONObject()
                .put("seq", 1)
                .put("gameId", "g-hint")
                .put("position", 1)
                .put("dealer", 1)
                .put("currentHand", 1)
                .put("trump", JSONObject().put("suit", "spades").put("rank", "A"))
                .put("hand", JSONArray().put(JSONObject().put("suit", "hearts").put("rank", "K"))),
        )
        h.latestSocket.fire(
            SocketEvents.Server.UPDATE_TURN,
            JSONObject().put("seq", 2).put("currentTurn", 1),
        )
        runCurrent()

        val liveKey = "1|BIDDING|1|0|0"
        h.latestSocket.fire(
            SocketEvents.Server.ASSIST_HINT,
            JSONObject().put("source", "help").put("kind", "bid").put("turnKey", liveKey).put("headline", "Bid 4"),
        )
        runCurrent()
        assertEquals("Bid 4", h.store.table.value.activeHint?.headline)

        // r4-table-8: a status reply ("One moment...") must NOT replace live advice
        h.latestSocket.fire(
            SocketEvents.Server.ASSIST_HINT,
            JSONObject().put("source", "help").put("kind", "status").put("headline", "One moment…"),
        )
        runCurrent()
        assertEquals("Live advice must survive status hint (r4-table-8)", "Bid 4", h.store.table.value.activeHint?.headline)
    }

    @Test
    fun transientNetworkErrorsInclude502To504AndStreamResetException() = runTest {
        // gap-deploy-6: HTTP 502/503/504 arrive as IOException("502") and HTTP/2 resets as StreamResetException
        assertNull(SocketService.classifyConnectError(EngineIOException("xhr poll error", IOException("502"))))
        assertNull(SocketService.classifyConnectError(EngineIOException("xhr poll error", IOException("503"))))
        assertNull(SocketService.classifyConnectError(EngineIOException("xhr poll error", IOException("504"))))
        assertNull(
            SocketService.classifyConnectError(
                EngineIOException("websocket error", StreamResetException(ErrorCode.CANCEL))
            )
        )
    }

    @Test
    fun tournamentSfuNoticePersistsAcrossTournamentJoined() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-sfu").put("name", "SFU Cup").put("phase", "lobby"),
        )
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_MESSAGE,
            JSONObject()
                .put("system", true)
                .put("message", "Update the app to use voice in this tournament lobby."),
        )
        runCurrent()
        assertEquals("Update the app to use voice in this tournament lobby.", h.store.voice.value.tournamentSfuNotice)

        // Re-receiving tournamentJoined replaces chat, but the persistent SFU voice notice remains (r4-voice-5)
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-sfu").put("name", "SFU Cup").put("phase", "lobby").put("messages", JSONArray()),
        )
        runCurrent()
        assertEquals("Update the app to use voice in this tournament lobby.", h.store.voice.value.tournamentSfuNotice)

        // When tournament switches back to mesh / none, voice controller is notified to clear it
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_VOICE_STATUS,
            JSONObject().put("mode", "mesh"),
        )
        runCurrent()
        assertEquals(1, h.voice.meshOrGoneCount)
    }

    @Test
    fun r5Net2ServerShutdownAtCasualTableAfterPriorTournamentShowsGameEndedNotTournamentEnded() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // User previously visited a tournament lobby
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-old").put("name", "Old Cup").put("phase", "lobby"),
        )
        runCurrent()

        // User then enters a CASUAL game (`allPlayersReady` with no tournament assignment)
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-casual"))
        runCurrent()
        assertEquals(AppScreen.GAME, h.store.screen.value)
        assertNull("Casual game clears stale tournament state (r5-net-2)", h.store.tournament.value.tournamentId)

        // Even if a stale tournamentId remained in TournamentState while seated at a casual table,
        // SERVER_SHUTDOWN itself must scope `inTournament` to table.tournamentId (not store.tournament)!
        h.store.updateTournament { it.copy(tournamentId = "t-stale") }

        // Server announces shutdown, drops socket, reconnects, and replies rejoinFailed
        h.latestSocket.fire(SocketEvents.Server.SERVER_SHUTDOWN, JSONObject())
        runCurrent()
        h.latestSocket.simulateDrop()
        runCurrent()
        h.latestSocket.simulateAutoReconnect()
        runCurrent()
        h.latestSocket.fire(
            SocketEvents.Server.REJOIN_FAILED,
            JSONObject().put("reason", "Game no longer exists"),
        )
        runCurrent()

        val alert = h.store.restartAlert.value
        assertNotNull("Expected restart alert after serverShutdown + rejoinFailed", alert)
        assertFalse(
            "Casual game shutdown alert must NOT say tournament ended (r5-net-2), got: $alert",
            alert!!.contains("tournament", ignoreCase = true),
        )
    }

    @Test
    fun r5SfuRosterAndMemberIgnoredUnlessInMatchingTournamentLobby() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")

        // On MAIN_ROOM: sfuRoster & sfuMember must be ignored (r5-sfu-roster-guard)
        h.latestSocket.fire(
            SocketEvents.Server.SFU_ROSTER,
            JSONObject().put("tournamentId", "t-1").put("bootId", "b1").put("status", "admitted").put("members", JSONArray()),
        )
        h.latestSocket.fire(
            SocketEvents.Server.SFU_MEMBER,
            JSONObject().put("tournamentId", "t-1").put("event", "published").put("member", JSONObject().put("username", "bob")),
        )
        runCurrent()
        assertTrue("sfuRoster ignored on MAIN_ROOM", h.voice.sfuRosters.isEmpty())
        assertTrue("sfuMember ignored on MAIN_ROOM", h.voice.sfuMembers.isEmpty())

        // Join tournament t-1 -> mismatched t-2 still ignored, matching t-1 forwarded
        h.latestSocket.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t-1").put("name", "Cup").put("phase", "lobby"),
        )
        runCurrent()
        h.latestSocket.fire(
            SocketEvents.Server.SFU_ROSTER,
            JSONObject().put("tournamentId", "t-2").put("bootId", "b1").put("status", "admitted").put("members", JSONArray()),
        )
        h.latestSocket.fire(
            SocketEvents.Server.SFU_MEMBER,
            JSONObject().put("tournamentId", "t-2").put("event", "published").put("member", JSONObject().put("username", "bob")),
        )
        runCurrent()
        assertTrue("sfuRoster for wrong tournament ignored", h.voice.sfuRosters.isEmpty())
        assertTrue("sfuMember for wrong tournament ignored", h.voice.sfuMembers.isEmpty())

        h.latestSocket.fire(
            SocketEvents.Server.SFU_ROSTER,
            JSONObject().put("tournamentId", "t-1").put("bootId", "b1").put("status", "admitted").put("members", JSONArray()),
        )
        h.latestSocket.fire(
            SocketEvents.Server.SFU_MEMBER,
            JSONObject().put("tournamentId", "t-1").put("event", "published").put("member", JSONObject().put("username", "bob")),
        )
        runCurrent()
        assertEquals("matching sfuRoster forwarded", 1, h.voice.sfuRosters.size)
        assertEquals("matching sfuMember forwarded", 1, h.voice.sfuMembers.size)
    }

    @Test
    fun foregroundWithinKeepAliveSkipsForceReconnectDuringFresh10sAttemptAndRebuildsAfter10s() = runTest {
        val h = Harness(this)
        h.nowMs = 10_000L
        h.service.connect()
        runCurrent()
        assertEquals(1, h.sockets.size)

        // Socket drops while connecting / early; background and foreground within 10s of connectStartedAtElapsedMs
        h.latestSocket.simulateDrop()
        runCurrent()
        h.nowMs = 12_000L
        h.service.onEnterBackground()
        h.nowMs = 15_000L // elapsedBg = 3s (< 25s), since connect = 5s (< 10s freshAttemptInFlight)
        h.service.onEnterForeground()
        runCurrent()
        assertEquals("Must NOT rebuild during fresh <10s connect attempt", 1, h.sockets.size)

        // Background & foreground again once > 10s has elapsed since connectStartedAtElapsedMs (still < 25s bg)
        h.nowMs = 21_000L
        h.service.onEnterBackground()
        h.nowMs = 23_000L // elapsedBg = 2s (< 25s), since connect = 13s (>= 10s)
        h.service.onEnterForeground()
        runCurrent()
        assertEquals("Must rebuild once connect attempt is >= 10s old", 2, h.sockets.size)
    }

    @Test
    fun babApplicationVoiceScreenShutdownGuardShutsDownOnlyOnNonVoiceScreens() = runTest {
        val store = BabAppStore()
        var shutdowns = 0
        com.babonline.android.BabApplication.installVoiceScreenShutdownGuard(
            scope = backgroundScope,
            screenFlow = store.screen,
            onShutdown = { shutdowns++ },
        )
        runCurrent()
        // Initial screen is SIGN_IN -> 1 shutdown
        assertEquals(1, shutdowns)

        store.setScreen(AppScreen.GAME_LOBBY)
        runCurrent()
        store.setScreen(AppScreen.GAME)
        runCurrent()
        store.setScreen(AppScreen.TOURNAMENT_LOBBY)
        runCurrent()
        assertEquals("Voice-capable screens must not trigger shutdown", 1, shutdowns)

        store.setScreen(AppScreen.MAIN_ROOM)
        runCurrent()
        assertEquals("Landing on MAIN_ROOM must shut down voice (M3)", 2, shutdowns)

        store.setScreen(AppScreen.REGISTER)
        runCurrent()
        assertEquals("Landing on REGISTER must shut down voice (M3)", 3, shutdowns)
    }

    @Test
    fun tipOutlivesDoneBiddingAndEndsWithMyOwnBid() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("ann")
        h.latestSocket.fire(SocketEvents.Server.ALL_PLAYERS_READY, JSONObject().put("gameId", "g-tip"))
        h.latestSocket.fire(
            SocketEvents.Server.GAME_START,
            JSONObject()
                .put("seq", 1)
                .put("gameId", "g-tip")
                .put("position", 1)
                .put("dealer", 1)
                .put("currentHand", 1)
                .put("trump", JSONObject().put("suit", "spades").put("rank", "A"))
                .put("hand", JSONArray().put(JSONObject().put("suit", "hearts").put("rank", "K"))),
        )
        h.latestSocket.fire(
            SocketEvents.Server.ASSIST_HINT,
            JSONObject().put("source", "tip").put("kind", "tip").put("headline", "Bidding tip"),
        )
        runCurrent()
        assertEquals("Bidding tip", h.store.table.value.activeTip?.headline)

        // A tip that came after my bid, or a hand score's, stays; only my own bid or card ends it, as on iOS
        h.latestSocket.fire(
            SocketEvents.Server.DONE_BIDDING,
            JSONObject().put("seq", 2).put("currentTurn", 2).put("bidWinner", 1).put("highestBid", "3"),
        )
        runCurrent()
        assertEquals("Bidding tip", h.store.table.value.activeTip?.headline)

        h.latestSocket.fire(
            SocketEvents.Server.BID_RECEIVED,
            JSONObject().put("seq", 3).put("position", 1).put("bid", "3"),
        )
        runCurrent()
        assertNull("my own bid must clear activeTip", h.store.table.value.activeTip)
    }

    // ---------- Same room (docs/claude/voice.md "Same room") ----------

    private fun Harness.sameRoomEmits(): List<JSONObject> =
        latestSocket.emitted.filter { it.first == SocketEvents.Client.SET_VOICE_SAME_ROOM }.mapNotNull { it.second }

    private fun Harness.asks(): Int = latestSocket.emitted.count { it.first == SocketEvents.Client.GET_VOICE_SAME_ROOM }

    private fun Harness.answer(
        bootId: String = "boot-1",
        group: List<String> = emptyList(),
        peers: List<Pair<String, Boolean>>? = null,
        change: JSONObject? = null,
        ack: JSONObject? = null,
        refused: Boolean = false,
    ) {
        val o = JSONObject().put("bootId", bootId).put("group", JSONArray(group))
        if (peers != null) o.put("peers", JSONArray(peers.map { JSONObject().put("username", it.first).put("capable", it.second) }))
        if (change != null) o.put("change", change)
        if (ack != null) o.put("ack", ack)
        if (refused) o.put("refused", true)
        latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM, o)
        testScope.runCurrent()
    }

    private fun Harness.peerList(vararg names: String) {
        latestSocket.fire(
            SocketEvents.Server.VOICE_PEER_LIST,
            JSONObject().put("peers", JSONArray(names.map { JSONObject().put("socketId", "s-$it").put("username", it) })),
        )
        testScope.runCurrent()
    }

    @Test
    fun sameRoomCapIsInClientHello() = runTest {
        val h = Harness(this)
        h.service.connect()
        runCurrent()
        val hello = h.latestSocket.emitted.first { it.first == SocketEvents.Client.CLIENT_HELLO }.second!!
        val caps = hello.getJSONArray("caps")
        assertTrue((0 until caps.length()).any { caps.getString(it) == "sameRoom" })
    }

    @Test
    fun sameRoomAsksAtOnceThenDebouncedAfterVoiceRoomChanges() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.peerList("Dad")
        assertEquals("the first ask goes at once", 1, h.asks())
        h.answer(group = emptyList(), peers = listOf("Dad" to true))
        h.latestSocket.fire(SocketEvents.Server.VOICE_PEER_JOINED, JSONObject().put("socketId", "s-Gma").put("username", "Gma"))
        h.peerList("Dad", "Gma")
        runCurrent()
        assertEquals(1, h.asks())
        advanceTimeBy(499)
        runCurrent()
        assertEquals(1, h.asks())
        advanceTimeBy(2)
        runCurrent()
        assertEquals("later asks are debounced 500 ms into one", 2, h.asks())
    }

    @Test
    fun sameRoomAnswerAppliesTheGroupAndTheButtonToVoice() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        assertNull(h.voice.sameRoomView)
        h.peerList("Dad", "Gma")
        h.answer(group = listOf("Dad"), peers = listOf("Dad" to true, "Gma" to false))
        val view = h.voice.sameRoomView!!
        assertTrue(view.available)
        assertTrue(view.isSameRoom("Dad"))
        assertTrue(view.isSameRoom("dad"))
        assertFalse(view.isSameRoom("Gma"))
        assertEquals(false, view.capableOf("Gma"))
        assertTrue(view.inRoom("Gma"))
        assertTrue("nothing new to say", h.store.sameRoomNotices.value.isEmpty())
    }

    @Test
    fun sameRoomButtonSendsTheExactCaseAndAppliesAtOnce() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.peerList("GrandPa")
        h.answer(group = emptyList(), peers = listOf("GrandPa" to true))
        h.latestSocket.emitted.clear()
        h.service.sameRoom.toggle("GrandPa")
        runCurrent()
        val sent = h.sameRoomEmits().single()
        assertEquals("GrandPa", sent.getString("username"))
        assertTrue(sent.getBoolean("on"))
        assertFalse(sent.has("restore"))
        assertFalse(sent.has("link"))
        assertTrue("pending applies before the ack", h.voice.sameRoomView!!.isSameRoom("GrandPa"))
        // the ack confirms; a later toggle unmarks
        h.answer(group = listOf("GrandPa"), ack = JSONObject().put("username", "GrandPa").put("on", true))
        h.latestSocket.emitted.clear()
        h.service.sameRoom.toggle("GrandPa")
        runCurrent()
        assertFalse(h.sameRoomEmits().single().getBoolean("on"))
        assertFalse(h.voice.sameRoomView!!.isSameRoom("GrandPa"))
    }

    @Test
    fun sameRoomRefusedShowsTheWarningAndPlaysAgain() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.peerList("Gma")
        h.answer(peers = listOf("Gma" to true))
        h.service.sameRoom.toggle("Gma")
        runCurrent()
        h.answer(ack = JSONObject().put("username", "Gma").put("on", true), refused = true)
        assertFalse(h.voice.sameRoomView!!.isSameRoom("Gma"))
        assertEquals("Same room isn't available for Gma right now.", h.store.toast.value?.message)
        assertEquals(true, h.store.toast.value?.isError)
    }

    @Test
    fun sameRoomNoteOffersUndoOfThatOneLink() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Dad")
        h.peerList("Mom")
        h.answer(group = listOf("Mom"), peers = listOf("Mom" to true), change = JSONObject().put("by", "Mom").put("on", true))
        val note = h.store.sameRoomNotices.value.single()
        assertEquals("Mom marked you as in the same room.", note.text)
        assertEquals(listOf("Undo"), note.actions.map { it.label })
        h.latestSocket.emitted.clear()
        h.store.pressSameRoomNotice(note.id, 0)
        runCurrent()
        val sent = h.sameRoomEmits().single()
        assertEquals("Mom", sent.getString("username"))
        assertFalse(sent.getBoolean("on"))
        assertTrue(sent.getBoolean("link"))
        assertTrue("an Undo waits for the answer", h.voice.sameRoomView!!.isSameRoom("Mom"))
        assertTrue(h.store.sameRoomNotices.value.isEmpty())
        h.answer(group = emptyList(), ack = JSONObject().put("username", "Mom").put("on", false))
        assertFalse(h.voice.sameRoomView!!.isSameRoom("Mom"))
        // an indirect change or a removal is a plain info toast, never a two-button note
        h.answer(group = emptyList(), change = JSONObject().put("by", "Mom").put("on", false))
        assertEquals("Mom turned off Same room with you.", h.store.toast.value?.message)
        assertEquals(false, h.store.toast.value?.isError)
        assertTrue(h.store.sameRoomNotices.value.isEmpty())
    }

    @Test
    fun sameRoomRestoresTheOldGroupAfterANewBootId() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.peerList("Dad", "Gpa")
        h.answer(bootId = "boot-1", group = listOf("Dad", "Gpa"), peers = listOf("Dad" to true, "Gpa" to true))
        h.latestSocket.emitted.clear()
        // a deploy: the new process knows no groups
        h.answer(bootId = "boot-2", group = emptyList(), peers = listOf("Dad" to true, "Gpa" to true))
        val restores = h.sameRoomEmits()
        assertEquals(setOf("Dad", "Gpa"), restores.map { it.getString("username") }.toSet())
        assertTrue(restores.all { it.getBoolean("on") && it.getBoolean("restore") })
        assertTrue("kept applied meanwhile", h.voice.sameRoomView!!.isSameRoom("Dad"))
        assertTrue(h.store.sameRoomNotices.value.isEmpty())
        assertNull(h.store.toast.value)
        // the other ends restored too: the pairs are back
        h.answer(bootId = "boot-2", group = listOf("Dad", "Gpa"), ack = JSONObject().put("username", "Dad").put("on", true))
        assertTrue(h.voice.sameRoomView!!.isSameRoom("Gpa"))
    }

    @Test
    fun sameRoomUnansweredForFiveSecondsTurnsOffButADroppedSocketDoesNot() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.peerList("Dad")
        h.answer(group = listOf("Dad"), peers = listOf("Dad" to true))
        // the next ask goes unanswered (SAME_ROOM=off after a deploy)
        h.peerList("Dad", "Gma")
        advanceTimeBy(500 + 4_999)
        runCurrent()
        assertTrue(h.voice.sameRoomView!!.isSameRoom("Dad"))
        advanceTimeBy(2)
        runCurrent()
        assertFalse("nothing applies with no answer", h.voice.sameRoomView!!.available)
        assertFalse(h.voice.sameRoomView!!.isSameRoom("Dad"))

        // a dropped socket never answers: not taken for a switched-off server
        h.answer(group = listOf("Dad"), peers = listOf("Dad" to true))
        h.peerList("Dad")
        advanceTimeBy(600)
        runCurrent()
        h.latestSocket.simulateDrop()
        runCurrent()
        advanceTimeBy(10_000)
        runCurrent()
        assertTrue(h.voice.sameRoomView!!.available)
        assertTrue(h.voice.sameRoomView!!.isSameRoom("Dad"))
    }

    @Test
    fun sameRoomHintWaitsForVoiceAndShowsOnce() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.peerList("Dad")
        h.answer(peers = listOf("Dad" to true))
        // voice not running yet: held
        h.latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM_HINT, JSONObject().put("username", "Dad"))
        runCurrent()
        assertTrue(h.store.sameRoomNotices.value.isEmpty())
        // voice starts: a new ask, and the hint shows with its answer (Dad still in the room)
        val asked = h.asks()
        h.store.updateVoice { it.copy(isActive = true) }
        runCurrent()
        advanceTimeBy(501)
        runCurrent()
        assertEquals(asked + 1, h.asks())
        h.answer(peers = listOf("Dad" to true))
        val hint = h.store.sameRoomNotices.value.single()
        assertEquals("You and Dad look like you're on the same Wi-Fi. Sitting together?", hint.text)
        assertEquals(listOf("Same room", "No thanks"), hint.actions.map { it.label })
        assertEquals(30_000L, hint.durationMs)
        // No thanks: declined for the sign-in
        h.store.pressSameRoomNotice(hint.id, 1)
        h.latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM_HINT, JSONObject().put("username", "Dad"))
        runCurrent()
        assertTrue(h.store.sameRoomNotices.value.isEmpty())
        assertTrue(h.sameRoomEmits().isEmpty())
    }

    @Test
    fun sameRoomHeldHintForSomeoneGoneIsDropped() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.peerList("Dad")
        h.answer(peers = listOf("Dad" to true))
        h.latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM_HINT, JSONObject().put("username", "Dad"))
        runCurrent()
        h.store.updateVoice { it.copy(isActive = true) }
        runCurrent()
        advanceTimeBy(501)
        runCurrent()
        // another room by now: Dad is not in it
        h.answer(peers = listOf("Gma" to true))
        assertTrue(h.store.sameRoomNotices.value.isEmpty())
    }

    @Test
    fun sameRoomHintAcceptedMarksAndATimeoutDeclines() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.store.updateVoice { it.copy(isActive = true) }
        runCurrent()
        h.peerList("Dad", "Gma")
        h.answer(peers = listOf("Dad" to true, "Gma" to true))
        h.latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM_HINT, JSONObject().put("username", "Dad"))
        h.latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM_HINT, JSONObject().put("username", "Gma"))
        runCurrent()
        val (dad, gma) = h.store.sameRoomNotices.value
        h.store.pressSameRoomNotice(dad.id, 0)
        runCurrent()
        val sent = h.sameRoomEmits().single()
        assertEquals("Dad", sent.getString("username"))
        assertTrue(sent.getBoolean("on"))
        assertTrue(h.voice.sameRoomView!!.isSameRoom("Dad"))
        // the next shows; its time runs out: declined, never asked again
        assertEquals(gma.id, h.store.sameRoomNotices.value.single().id)
        h.store.expireSameRoomNotice(gma.id)
        h.latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM_HINT, JSONObject().put("username", "Gma"))
        runCurrent()
        assertTrue(h.store.sameRoomNotices.value.isEmpty())
        // the other person marked me first: an open hint about them closes, the note shows
        h.latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM_HINT, JSONObject().put("username", "Cat"))
        runCurrent()
        assertEquals(1, h.store.sameRoomNotices.value.size)
        h.answer(group = listOf("Dad", "Cat"), change = JSONObject().put("by", "Cat").put("on", true))
        assertEquals(listOf("note:Cat"), h.store.sameRoomNotices.value.map { it.key })
        // voice stops: open hints go
        h.latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM_HINT, JSONObject().put("username", "Eve"))
        runCurrent()
        h.store.updateVoice { it.copy(isActive = false) }
        runCurrent()
        assertEquals(listOf("note:Cat"), h.store.sameRoomNotices.value.map { it.key })
    }

    @Test
    fun sameRoomOldClientIsToldOncePerPerson() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.peerList("Gma")
        h.answer(peers = listOf("Gma" to false))
        h.service.sameRoom.toggle("Gma")
        runCurrent()
        assertEquals("Ask Gma to mute you. Gma's app can't do this yet.", h.store.toast.value?.message)
        h.store.clearToast()
        h.answer(group = listOf("Gma"), ack = JSONObject().put("username", "Gma").put("on", true))
        assertNull("once per person", h.store.toast.value)
    }

    @Test
    fun sameRoomSfuMemberAsksOnlyForSomeoneNew() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Ann")
        h.latestSocket.fire(SocketEvents.Server.TOURNAMENT_JOINED, JSONObject().put("tournamentId", "t-sr").put("name", "Cup"))
        runCurrent()
        h.latestSocket.fire(SocketEvents.Server.SFU_ROSTER, JSONObject().put("tournamentId", "t-sr"))
        runCurrent()
        assertEquals(1, h.asks())
        h.answer(peers = listOf("Dad" to true))
        fun member(event: String, name: String) {
            h.latestSocket.fire(
                SocketEvents.Server.SFU_MEMBER,
                JSONObject().put("tournamentId", "t-sr").put("event", event).put("member", JSONObject().put("username", name)),
            )
            runCurrent()
            advanceTimeBy(600)
            runCurrent()
        }
        member("updated", "Dad")
        member("left", "Gma")
        assertEquals("a known member or one leaving asks nothing", 1, h.asks())
        member("updated", "Gma")
        assertEquals(2, h.asks())
        member("joined", "Dad")
        assertEquals(3, h.asks())
    }

    @Test
    fun sameRoomSignOutForgetsTheGroupAndNotices() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Dad")
        h.peerList("Mom")
        h.answer(group = listOf("Mom"), change = JSONObject().put("by", "Mom").put("on", true))
        assertEquals(1, h.store.sameRoomNotices.value.size)
        h.service.signOut()
        runCurrent()
        assertNull(h.voice.sameRoomView)
        assertTrue(h.store.sameRoomNotices.value.isEmpty())
        assertFalse(h.service.sameRoom.state.isSameRoom("Mom"))
        assertNull(h.service.sameRoom.state.bootId)
    }

    @Test
    fun sameRoomIgnoredUnderTheUpdateScreen() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("Dad")
        h.peerList("Mom")
        h.latestSocket.fire(SocketEvents.Server.UPDATE_REQUIRED, JSONObject().put("message", "Update"))
        runCurrent()
        h.answer(group = listOf("Mom"), change = JSONObject().put("by", "Mom").put("on", true))
        h.latestSocket.fire(SocketEvents.Server.VOICE_SAME_ROOM_HINT, JSONObject().put("username", "Mom"))
        runCurrent()
        assertTrue(h.store.sameRoomNotices.value.isEmpty())
        assertFalse(h.service.sameRoom.state.available)
        h.latestSocket.emitted.clear()
        h.service.sameRoom.toggle("Mom")
        runCurrent()
        assertTrue(h.sameRoomEmits().isEmpty())
    }

    @Test
    fun tournamentSpectatorWatchesFirstHumanSwitchesRestoresAndKeepsTableView() = runTest {
        val h = Harness(this)
        h.connectAndSignIn("watcher")

        fun tournSnap(seq: Int, shoulderPos: Int? = null): JSONObject {
            val viewer = JSONObject().put("role", "spectator").put("canAct", false)
            if (shoulderPos != null) {
                viewer.put(
                    "shoulder",
                    JSONObject()
                        .put("position", shoulderPos)
                        .put("hand", JSONArray().put(JSONObject().put("suit", "hearts").put("rank", "K"))),
                )
            }
            return JSONObject()
                .put("v", 2)
                .put("gameId", "g-tourn-watch")
                .put("seq", seq)
                .put("stage", "PLAYING")
                .put("viewer", viewer)
                .put("tournament", JSONObject().put("tournamentId", "t-1").put("name", "Club Cup").put("roundNumber", 1).put("totalRounds", 3))
                .put("deal", JSONObject().put("handNo", 1).put("handSize", 12).put("dealer", 1).put("dealSeq", 1))
                .put("trump", JSONObject().put("suit", "spades").put("rank", "A"))
                .put(
                    "seats",
                    JSONArray()
                        .put(JSONObject().put("position", 1).put("username", "Mary").put("controller", "bot").put("isBot", true))
                        .put(JSONObject().put("position", 2).put("username", "bob").put("ownerUsername", "bob").put("controller", "human").put("presence", "connected"))
                        .put(JSONObject().put("position", 3).put("username", "cat").put("ownerUsername", "cat").put("controller", "human").put("presence", "connected"))
                        .put(JSONObject().put("position", 4).put("username", "dan").put("ownerUsername", "dan").put("controller", "human").put("presence", "connected")),
                )
        }

        // 1. Joining a tournament table as a watcher auto-watches the first human seat (seat 2, skipping bot at seat 1)
        h.latestSocket.emitted.clear()
        h.latestSocket.fire(SocketEvents.Server.SPECTATOR_JOINED, JSONObject().put("snapshot", tournSnap(seq = 1)))
        runCurrent()
        assertEquals("t-1", h.store.table.value.tournamentId)
        val autoWatch = h.latestSocket.emitted.firstOrNull { it.first == SocketEvents.Client.WATCH_HAND }?.second
        assertNotNull("Tournament watcher must auto-emit watchHand for first human seat", autoWatch)
        assertEquals("g-tourn-watch", autoWatch!!.optString("gameId"))
        assertEquals(2, autoWatch.optInt("position"))

        // 2. Switching to another seat (seat 3) emits watchHand(3) and updates shoulderPosition on reply
        h.latestSocket.emitted.clear()
        h.service.watchHand(3)
        runCurrent()
        val switchEmit = h.latestSocket.emitted.firstOrNull { it.first == SocketEvents.Client.WATCH_HAND }?.second
        assertNotNull(switchEmit)
        assertEquals(3, switchEmit!!.optInt("position"))
        h.latestSocket.fire(SocketEvents.Server.STATE_SNAPSHOT, JSONObject().put("snapshot", tournSnap(seq = 2, shoulderPos = 3)))
        runCurrent()
        assertEquals(3, h.store.table.value.shoulderPosition)

        // 3. Full state after a reconnect (shoulder null) asks for the chosen seat (3) again
        h.latestSocket.emitted.clear()
        h.latestSocket.fire(SocketEvents.Server.SPECTATOR_JOINED, JSONObject().put("snapshot", tournSnap(seq = 3, shoulderPos = null)))
        runCurrent()
        val restoreWatch = h.latestSocket.emitted.firstOrNull { it.first == SocketEvents.Client.WATCH_HAND }?.second
        assertNotNull("Reconnect full state must re-request the chosen seat", restoreWatch)
        assertEquals(3, restoreWatch!!.optInt("position"))

        // 4. Choosing "Table view" stays chosen on the next deal and on a subsequent full state
        h.latestSocket.emitted.clear()
        h.service.watchHand(null)
        runCurrent()
        val tableViewEmit = h.latestSocket.emitted.firstOrNull { it.first == SocketEvents.Client.WATCH_HAND }?.second
        assertNotNull(tableViewEmit)
        assertTrue(tableViewEmit!!.isNull("position"))
        assertNull(h.store.table.value.shoulderPosition)

        h.latestSocket.emitted.clear()
        h.latestSocket.fire(
            SocketEvents.Server.GAME_START,
            JSONObject()
                .put("seq", 4)
                .put("gameId", "g-tourn-watch")
                .put("dealer", 2)
                .put("currentHand", 2)
                .put("handSize", 10)
                .put("dealSeq", 2)
                .put("trump", JSONObject().put("suit", "clubs").put("rank", "9")),
        )
        runCurrent()
        assertFalse(
            "Explicit Table view must stay chosen on the next deal",
            h.latestSocket.emitted.any { it.first == SocketEvents.Client.WATCH_HAND },
        )
        assertNull(h.store.table.value.shoulderPosition)

        h.latestSocket.fire(SocketEvents.Server.SPECTATOR_JOINED, JSONObject().put("snapshot", tournSnap(seq = 5, shoulderPos = null)))
        runCurrent()
        assertFalse(
            "Explicit Table view must stay chosen after reconnect full state too",
            h.latestSocket.emitted.any { it.first == SocketEvents.Client.WATCH_HAND },
        )
    }
}
