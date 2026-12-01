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
import io.socket.client.Socket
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

    private class Harness(
        val testScope: TestScope,
        creds: FakeCredentialStorage = FakeCredentialStorage(),
    ) {
        var nowMs: Long = 10_000L
        val store = BabAppStore()
        val credsStorage = creds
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
        )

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

        // Server immediately emits allPlayersReady for the same tournament game
        h.latestSocket.fire(
            SocketEvents.Server.ALL_PLAYERS_READY,
            JSONObject().put("gameId", "g-t1"),
        )
        runCurrent()
        assertEquals(AppScreen.GAME, h.store.screen.value)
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
        runCurrent()
        h.latestSocket.emitted.clear()

        h.service.returnFromGameEnd()
        runCurrent()

        assertEquals(AppScreen.TOURNAMENT_LOBBY, h.store.screen.value)
        assertTrue(h.latestSocket.emitted.any { it.first == SocketEvents.Client.RETURN_TO_TOURNAMENT })
        assertFalse(h.latestSocket.emitted.any { it.first == SocketEvents.Client.JOIN_MAIN_ROOM })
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
}
