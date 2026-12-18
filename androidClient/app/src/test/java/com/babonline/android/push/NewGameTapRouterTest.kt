package com.babonline.android.push

import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.InProgressGame
import com.babonline.android.model.InProgressGamePlayer
import com.babonline.android.model.LobbySummary
import com.babonline.android.model.LobbySummaryPlayer
import com.babonline.android.model.StatsScope
import com.babonline.android.network.SocketService
import com.babonline.android.network.SocketTransport
import com.babonline.android.platform.CredentialStorage
import com.babonline.android.platform.StoredCredentials
import com.babonline.android.store.AppScreen
import com.babonline.android.store.BabAppStore
import com.babonline.android.store.RestoreDestination
import io.socket.client.Socket
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class NewGameTapRouterTest {

    @Test
    fun signedInInMainRoomJoinsImmediately() {
        var now = 1_000L
        val joined = mutableListOf<String>()
        val router = NewGameTapRouter(
            nowElapsedMs = { now },
            onJoinLobby = { joined.add(it) },
            onShowNotOpen = {},
            onShowAlreadyStarted = { _, _ -> },
        )

        val handled = router.onNotificationIntent(
            kind = "newGame",
            lobbyId = "lobby-42",
            isUpdateGated = false,
            isSignedIn = true,
            canSendMainRoomActions = true,
            screen = AppScreen.MAIN_ROOM,
        )
        assertTrue(handled)
        assertEquals(listOf("lobby-42"), joined)
        assertNull(router.pendingLobbyIdForTest)
        assertEquals("lobby-42", router.inFlightLobbyIdForTest)
    }

    @Test
    fun ignoresOtherKindsAndBlankLobbyIds() {
        val joined = mutableListOf<String>()
        val router = NewGameTapRouter(
            nowElapsedMs = { 1_000L },
            onJoinLobby = { joined.add(it) },
            onShowNotOpen = {},
            onShowAlreadyStarted = { _, _ -> },
        )

        assertFalse(router.onNotificationIntent("other", "lobby-1", false, true, true, AppScreen.MAIN_ROOM))
        assertFalse(router.onNotificationIntent("newGame", "   ", false, true, true, AppScreen.MAIN_ROOM))
        assertFalse(router.onNotificationIntent(null, "lobby-1", false, true, true, AppScreen.MAIN_ROOM))
        assertTrue(joined.isEmpty())
        assertNull(router.pendingLobbyIdForTest)
    }

    @Test
    fun remembersWhenNotSignedInAndJoinsOnceInMainRoomWithinTenMinutes() {
        var now = 10_000L
        val joined = mutableListOf<String>()
        val router = NewGameTapRouter(
            nowElapsedMs = { now },
            onJoinLobby = { joined.add(it) },
            onShowNotOpen = {},
            onShowAlreadyStarted = { _, _ -> },
        )

        assertTrue(
            router.onNotificationIntent(
                kind = "newGame",
                lobbyId = "lobby-99",
                isUpdateGated = false,
                isSignedIn = false,
                canSendMainRoomActions = false,
                screen = AppScreen.SIGN_IN,
            ),
        )
        assertTrue(joined.isEmpty())
        assertEquals("lobby-99", router.pendingLobbyIdForTest)

        // Advance 9m 59s -> still valid
        now += NewGameTapRouter.PENDING_TTL_MS - 1_000L
        router.onEnteredMainRoom(
            isUpdateGated = false,
            isSignedIn = true,
            canSendMainRoomActions = true,
            screen = AppScreen.MAIN_ROOM,
        )
        assertEquals(listOf("lobby-99"), joined)
        assertNull(router.pendingLobbyIdForTest)
    }

    @Test
    fun pendingTapExpiresAfterTenMinutes() {
        var now = 10_000L
        val joined = mutableListOf<String>()
        val router = NewGameTapRouter(
            nowElapsedMs = { now },
            onJoinLobby = { joined.add(it) },
            onShowNotOpen = {},
            onShowAlreadyStarted = { _, _ -> },
        )

        router.onNotificationIntent(
            kind = "newGame",
            lobbyId = "lobby-old",
            isUpdateGated = false,
            isSignedIn = false,
            canSendMainRoomActions = false,
            screen = AppScreen.SIGN_IN,
        )

        // Advance past 10 minutes
        now += NewGameTapRouter.PENDING_TTL_MS + 1L
        router.onEnteredMainRoom(
            isUpdateGated = false,
            isSignedIn = true,
            canSendMainRoomActions = true,
            screen = AppScreen.MAIN_ROOM,
        )
        assertTrue("Expired pending tap must not join", joined.isEmpty())
        assertNull(router.pendingLobbyIdForTest)
    }

    @Test
    fun busyScreensIgnoreNotificationTapAndAuthRestoreIntoGameDropsPendingTap() {
        val joined = mutableListOf<String>()
        val router = NewGameTapRouter(
            nowElapsedMs = { 1_000L },
            onJoinLobby = { joined.add(it) },
            onShowNotOpen = {},
            onShowAlreadyStarted = { _, _ -> },
        )

        for (busy in listOf(AppScreen.GAME_LOBBY, AppScreen.TOURNAMENT_LOBBY, AppScreen.GAME)) {
            assertTrue(router.onNotificationIntent("newGame", "lobby-x", false, true, true, busy))
            assertTrue("Must not join while on $busy", joined.isEmpty())
            assertNull("Must not remember tap while on $busy", router.pendingLobbyIdForTest)
        }

        // Cold launch tap remembered while connecting, then server restores player into an active game
        router.onNotificationIntent("newGame", "lobby-y", false, false, false, AppScreen.SIGN_IN)
        assertEquals("lobby-y", router.pendingLobbyIdForTest)
        router.onAuthDestination(RestoreDestination.RejoinGame("game-active"))
        assertNull("Pending tap must be dropped when auth restores into a game", router.pendingLobbyIdForTest)
    }

    @Test
    fun refusalClassifiesGoneFullPrivateVsAlreadyStartedWithWatchAction() {
        val notOpenNotes = mutableListOf<String>()
        val startedNotes = mutableListOf<Pair<String, String?>>()
        val router = NewGameTapRouter(
            nowElapsedMs = { 1_000L },
            onJoinLobby = {},
            onShowNotOpen = { notOpenNotes.add(it) },
            onShowAlreadyStarted = { msg, gid -> startedNotes.add(msg to gid) },
        )

        // 1. Lobby gone / private -> "That game isn't open anymore."
        router.onNotificationIntent("newGame", "lob-gone", false, true, true, AppScreen.MAIN_ROOM)
        assertTrue(router.onJoinLobbyError(JSONObject().put("message", "Lobby not found"), emptyList()))
        assertEquals(listOf("That game isn't open anymore."), notOpenNotes)

        // 2. Lobby full -> "That game isn't open anymore."
        router.onNotificationIntent("newGame", "lob-full", false, true, true, AppScreen.MAIN_ROOM)
        assertTrue(router.onJoinLobbyError(JSONObject().put("message", "Lobby is full"), emptyList()))
        assertEquals(2, notOpenNotes.size)
        assertEquals("That game isn't open anymore.", notOpenNotes.last())

        // 3. Game already started + spectatable in-progress game matched by lobbyId -> Watch action
        val liveGame = InProgressGame(
            gameId = "game-55",
            lobbyId = "lob-started",
            players = listOf(InProgressGamePlayer(1, "Sam"), InProgressGamePlayer(2, "Jordan")),
        )
        router.onNotificationIntent("newGame", "lob-started", false, true, true, AppScreen.MAIN_ROOM)
        assertTrue(router.onJoinLobbyError(JSONObject().put("message", "Lobby not found"), listOf(liveGame)))
        assertEquals(listOf("That game has already started." to "game-55"), startedNotes)

        // 4. Game already started matched via previously observed lobby players -> Watch action
        startedNotes.clear()
        router.observeMainRoomLobbies(
            listOf(
                LobbySummary(
                    id = "lob-seen",
                    name = "Sam's Game",
                    playerCount = 2,
                    players = listOf(LobbySummaryPlayer("Sam"), LobbySummaryPlayer("Jordan")),
                ),
            ),
        )
        val liveGameWithoutLobbyId = InProgressGame(
            gameId = "game-77",
            players = listOf(
                InProgressGamePlayer(1, "Sam"),
                InProgressGamePlayer(2, "Jordan"),
                InProgressGamePlayer(3, "Mary"),
                InProgressGamePlayer(4, "Sharon"),
            ),
        )
        router.onNotificationIntent("newGame", "lob-seen", false, true, true, AppScreen.MAIN_ROOM)
        assertTrue(router.onJoinLobbyError(JSONObject().put("message", "Lobby not found"), listOf(liveGameWithoutLobbyId)))
        assertEquals(listOf("That game has already started." to "game-77"), startedNotes)

        // 5. Game already started with no spectatable match -> note without Watch action
        startedNotes.clear()
        router.onNotificationIntent("newGame", "lob-priv-started", false, true, true, AppScreen.MAIN_ROOM)
        assertTrue(router.onJoinLobbyError(JSONObject().put("message", "That game has already started"), emptyList()))
        assertEquals(listOf("That game has already started." to null), startedNotes)
    }

    @Test
    fun socketServiceEndToEndTapRoutingAndWatchAction() {
        val dispatcher = StandardTestDispatcher()
        val scope = TestScope(dispatcher)
        val store = BabAppStore()
        var now = 5_000L
        val transport = object : SocketTransport {
            override val id = "s-tap"
            var connected = false
            val listeners = mutableMapOf<String, MutableList<(Array<out Any?>) -> Unit>>()
            val emitted = mutableListOf<Pair<String, JSONObject?>>()
            override fun connected() = connected
            override fun on(event: String, listener: (Array<out Any?>) -> Unit) {
                listeners.getOrPut(event) { mutableListOf() }.add(listener)
            }
            override fun off() { listeners.clear() }
            override fun emit(event: String, vararg args: Any) {
                emitted.add(event to (args.firstOrNull() as? JSONObject))
            }
            override fun connect() { connected = true; fire(Socket.EVENT_CONNECT) }
            override fun disconnect() { connected = false }
            override fun close() { connected = false }
            fun fire(event: String, vararg args: Any?) {
                listeners[event]?.toList()?.forEach { it.invoke(args) }
            }
        }
        val creds = object : CredentialStorage {
            override fun loadCredentials() = StoredCredentials("Alex", "tok")
            override fun loadSavedUsername() = "Alex"
            override fun saveCredentials(username: String, sessionToken: String) {}
            override fun clearSessionToken(keepUsername: Boolean) {}
            override fun loadStatsScope() = StatsScope.HUMAN
            override fun saveStatsScope(scope: StatsScope) {}
            override fun savePendingCrashReport(report: String?) {}
            override fun loadPendingCrashReport(): String? = null
        }

        val service = SocketService(
            scope = scope,
            store = store,
            credentials = creds,
            nowElapsedMs = { now },
            socketFactory = { transport },
        )

        // Notification tapped on cold launch before connecting
        assertTrue(service.onNewGameNotificationTap("newGame", "lob-123"))

        service.connect()
        scope.runCurrent()

        transport.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject().put("success", true).put("username", "Alex"),
        )
        scope.runCurrent()

        // Server sends mainRoomJoined with an inProgressGame matching lob-123
        transport.fire(
            SocketEvents.Server.MAIN_ROOM_JOINED,
            JSONObject()
                .put("messages", JSONArray())
                .put("lobbies", JSONArray())
                .put(
                    "inProgressGames",
                    JSONArray().put(
                        JSONObject()
                            .put("gameId", "game-999")
                            .put("lobbyId", "lob-123")
                            .put("currentHand", 1)
                            .put("spectatorCount", 0)
                            .put("players", JSONArray().put(JSONObject().put("position", 1).put("username", "Sam"))),
                    ),
                )
                .put("tournaments", JSONArray())
                .put("onlineCount", 2)
                .put("onlineUsers", JSONArray().put("Alex").put("Sam")),
        )
        scope.runCurrent()

        // Should have emitted joinLobby { lobbyId: "lob-123" }
        val joinEmit = transport.emitted.last { it.first == SocketEvents.Client.JOIN_LOBBY }.second!!
        assertEquals("lob-123", joinEmit.getString("lobbyId"))

        // Server rejects joinLobby because the lobby already turned into game-999
        transport.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject()
                .put("code", "rejected")
                .put("handler", SocketEvents.Client.JOIN_LOBBY)
                .put("message", "Lobby not found"),
        )
        scope.runCurrent()

        val toast = store.toast.value
        assertNotNull(toast)
        assertEquals("That game has already started.", toast!!.message)
        assertNotNull("Watch action should be offered", toast.action)
        assertEquals("Watch", toast.action!!.label)

        // Tapping Watch emits joinAsSpectator { gameId: "game-999" }
        toast.action!!.onClick()
        val spectateEmit = transport.emitted.last { it.first == SocketEvents.Client.JOIN_AS_SPECTATOR }.second!!
        assertEquals("game-999", spectateEmit.getString("gameId"))
    }

    @Test
    fun refusedJoinMatchesStartedGameByPushHostExtraOnColdStart() {
        var now = 1_000L
        var alreadyStartedMsg: String? = null
        var watchId: String? = null
        val router = NewGameTapRouter(
            nowElapsedMs = { now },
            onJoinLobby = {},
            onShowNotOpen = {},
            onShowAlreadyStarted = { msg, gid ->
                alreadyStartedMsg = msg
                watchId = gid
            },
        )

        // Cold-start tap carries host="Danny" (from FCM data.host); started game has a new gameId and no lobbyId match.
        assertTrue(
            router.onNotificationIntent(
                kind = "newGame",
                lobbyId = "lob-gone",
                isUpdateGated = false,
                isSignedIn = false,
                canSendMainRoomActions = false,
                screen = AppScreen.SIGN_IN,
                host = "Danny",
            ),
        )
        router.onEnteredMainRoom(
            isUpdateGated = false,
            isSignedIn = true,
            canSendMainRoomActions = true,
            screen = AppScreen.MAIN_ROOM,
        )
        val games = listOf(
            InProgressGame(
                gameId = "game-started-by-danny",
                lobbyId = null,
                players = listOf(
                    InProgressGamePlayer(position = 1, username = "danny"),
                    InProgressGamePlayer(position = 2, username = "Mary"),
                ),
            ),
        )
        assertTrue(
            router.onJoinLobbyError(
                JSONObject().put("handler", "joinLobby").put("message", "Lobby not found"),
                games,
            ),
        )
        assertEquals(NewGameTapRouter.NOTE_ALREADY_STARTED, alreadyStartedMsg)
        assertEquals("game-started-by-danny", watchId)
    }
}
