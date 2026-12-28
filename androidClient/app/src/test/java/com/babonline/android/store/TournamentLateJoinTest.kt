package com.babonline.android.store

import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.CutForABuckState
import com.babonline.android.model.StatsScope
import com.babonline.android.model.TournamentActiveGame
import com.babonline.android.model.TournamentPlayer
import com.babonline.android.model.TournamentState
import com.babonline.android.model.TournamentSummary
import com.babonline.android.network.SocketService
import com.babonline.android.network.SocketTransport
import com.babonline.android.platform.CredentialStorage
import com.babonline.android.platform.StoredCredentials
import io.socket.client.Socket
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class TournamentLateJoinTest {

    // ---------- Section 1: Main room actions ----------

    @Test
    fun mainRoomTournamentButtonRulesMatchWebAndIos() {
        val lobby = TournamentSummary(id = "t1", name = "Cup", phase = "lobby")
        assertTrue(TournamentLobbySlot.canJoinInMainRoom(lobby))
        assertFalse(TournamentLobbySlot.showsSpectateInMainRoom(lobby))

        for (phase in listOf("starting", "round_active", "between_rounds")) {
            val t = TournamentSummary(id = "t1", name = "Cup", phase = phase, cut = false)
            assertTrue("canJoin for $phase", TournamentLobbySlot.canJoinInMainRoom(t))
            assertTrue("showsSpectate for $phase", TournamentLobbySlot.showsSpectateInMainRoom(t))
        }

        val cutFlag = TournamentSummary(id = "t1", name = "Cup", phase = "round_active", cut = true)
        assertFalse(TournamentLobbySlot.canJoinInMainRoom(cutFlag))
        assertTrue(TournamentLobbySlot.showsSpectateInMainRoom(cutFlag))

        val cutPhase = TournamentSummary(id = "t1", name = "Cup", phase = "cut", cut = false)
        assertFalse(TournamentLobbySlot.canJoinInMainRoom(cutPhase))
        assertTrue(TournamentLobbySlot.showsSpectateInMainRoom(cutPhase))

        val complete = TournamentSummary(id = "t1", name = "Cup", phase = "complete")
        assertFalse(TournamentLobbySlot.canJoinInMainRoom(complete))
        assertTrue(TournamentLobbySlot.showsSpectateInMainRoom(complete))
    }

    // ---------- Section 2: Tournament lobby slot & copy ----------

    @Test
    fun spectatorLateSlotCoversAllPhasesAndBotStates() {
        val botTable = TournamentActiveGame(gameId = "g1", humanPlayers = listOf("ann", "ben", "cy"), botCount = 1, status = "active")
        val fullTable = TournamentActiveGame(gameId = "g2", humanPlayers = listOf("ann", "ben", "cy", "dan"), botCount = 0, status = "active")
        val doneBotTable = TournamentActiveGame(gameId = "g3", humanPlayers = listOf("ann"), botCount = 3, status = "complete")

        // Spectator, lobby -> Join Tournament, no caption
        assertEquals(
            TournamentLobbySlot.Slot(TournamentLobbySlot.Action.JOIN, "Join Tournament", null),
            TournamentLobbySlot.lateSlot("lobby", true, emptyList(), "zoe", 0, 4),
        )

        // Spectator, between rounds -> Join Tournament + missed-rounds line
        assertEquals(
            TournamentLobbySlot.Slot(
                TournamentLobbySlot.Action.JOIN,
                "Join Tournament",
                "A round you missed gets a random middle score from that round.",
            ),
            TournamentLobbySlot.lateSlot("between_rounds", true, emptyList(), "zoe", 1, 4),
        )

        // Spectator, round_active with active bot table -> takes over bot right away
        assertEquals(
            TournamentLobbySlot.Slot(
                TournamentLobbySlot.Action.JOIN,
                "Join Tournament",
                "You take over a bot's seat right away.",
            ),
            TournamentLobbySlot.lateSlot("round_active", true, listOf(fullTable, botTable), "zoe", 1, 4),
        )

        // Spectator, round_active with no active bot table (not last round)
        assertEquals(
            TournamentLobbySlot.Slot(
                TournamentLobbySlot.Action.JOIN,
                "Join Tournament",
                "Every seat is taken. You play from the next round.",
            ),
            TournamentLobbySlot.lateSlot("round_active", true, listOf(fullTable, doneBotTable), "zoe", 2, 4),
        )

        // Spectator, round_active with no active bot table (last round)
        assertEquals(
            TournamentLobbySlot.Slot(
                TournamentLobbySlot.Action.JOIN,
                "Join Tournament",
                "Every seat is taken, and this is the last round.",
            ),
            TournamentLobbySlot.lateSlot("round_active", true, listOf(fullTable), "zoe", 4, 4),
        )

        // Spectator, round_active before activeGames arrive -> Join Tournament, no caption
        assertEquals(
            TournamentLobbySlot.Slot(TournamentLobbySlot.Action.JOIN, "Join Tournament", null),
            TournamentLobbySlot.lateSlot("round_active", true, emptyList(), "zoe", 1, 4),
        )

        // Spectator in cut / complete / starting -> hidden
        assertNull(TournamentLobbySlot.lateSlot("cut", true, emptyList(), "zoe", 4, 4))
        assertNull(TournamentLobbySlot.lateSlot("complete", true, emptyList(), "zoe", 4, 4))
        assertNull(TournamentLobbySlot.lateSlot("starting", true, emptyList(), "zoe", 1, 4))
    }

    @Test
    fun memberSittingOutGetsTakeABotsSeatOnlyWhenNotAtAnyTableAndBotExists() {
        val botTable = TournamentActiveGame(gameId = "g1", humanPlayers = listOf("ann", "ben", "cy"), botCount = 1, status = "active")
        val myFullTable = TournamentActiveGame(gameId = "g2", humanPlayers = listOf("zoe", "dan", "eva", "fay"), botCount = 0, status = "active")
        val doneBotTable = TournamentActiveGame(gameId = "g3", humanPlayers = listOf("ann"), botCount = 3, status = "complete")

        // Sitting out with an active bot seat
        assertEquals(
            TournamentLobbySlot.Slot(
                TournamentLobbySlot.Action.SEAT,
                "Take a Bot's Seat",
                "You are sitting this round out.",
            ),
            TournamentLobbySlot.lateSlot("round_active", false, listOf(botTable), "zoe", 1, 4),
        )

        // At a table of this round (even though another table has a bot) -> hidden
        assertNull(TournamentLobbySlot.lateSlot("round_active", false, listOf(botTable, myFullTable), "zoe", 1, 4))

        // Sitting out but no active bot table -> hidden
        assertNull(TournamentLobbySlot.lateSlot("round_active", false, listOf(doneBotTable), "zoe", 1, 4))

        // Sitting out in cut / complete -> hidden
        assertNull(TournamentLobbySlot.lateSlot("cut", false, listOf(botTable), "zoe", 4, 4))
        assertNull(TournamentLobbySlot.lateSlot("complete", false, listOf(botTable), "zoe", 4, 4))
    }

    // ---------- Section 6: Leave confirmation wording ----------

    @Test
    fun leaveConfirmMessageUpdatesOutUnlessBackAndPreservesCut() {
        val players = listOf(
            TournamentPlayer("s1", "ann", ready = true, connected = true, isCreator = true),
            TournamentPlayer("s2", "ben", ready = true, connected = true, isCreator = false),
        )

        // Active round (member)
        val roundMember = TournamentState(
            tournamentId = "t1",
            phase = "round_active",
            players = players,
            creatorUsername = "ann",
            isSpectator = false,
        )
        assertEquals(
            "You won't be among the winners unless you join again.",
            TournamentLobbySlot.leaveConfirmMessage(roundMember, "ben"),
        )
        assertFalse(TournamentLobbySlot.leaveConfirmMessage(roundMember, "ben").contains("can't come back"))

        // Active round (host with another connected player)
        assertEquals(
            "You won't be among the winners unless you join again. Another player becomes the host.",
            TournamentLobbySlot.leaveConfirmMessage(roundMember, "ann"),
        )

        // Between rounds with others connected
        val between = roundMember.copy(phase = "between_rounds")
        assertEquals(
            "You won't be among the winners unless you join again.",
            TournamentLobbySlot.leaveConfirmMessage(between, "ben"),
        )

        // Cut for a Buck unchanged
        val cut = roundMember.copy(phase = "cut")
        assertEquals(
            "You'll be out of cut for a buck.",
            TournamentLobbySlot.leaveConfirmMessage(cut, "ben"),
        )
        assertEquals(
            "You'll be out of cut for a buck. Another player becomes the host.",
            TournamentLobbySlot.leaveConfirmMessage(cut, "ann"),
        )

        // Lobby alone vs with others
        val lobbyAlone = TournamentState(
            tournamentId = "t1",
            phase = "lobby",
            players = listOf(players.first()),
            creatorUsername = "ann",
        )
        assertEquals(
            "The tournament ends, since nobody else has joined.",
            TournamentLobbySlot.leaveConfirmMessage(lobbyAlone, "ann"),
        )
        val lobbyTwo = roundMember.copy(phase = "lobby")
        assertEquals(
            "You can join again while it's waiting to start. Another player becomes the host.",
            TournamentLobbySlot.leaveConfirmMessage(lobbyTwo, "ann"),
        )
        assertEquals(
            "You can join again while it's waiting to start.",
            TournamentLobbySlot.leaveConfirmMessage(lobbyTwo, "ben"),
        )

        // Between rounds nobody else connected
        val betweenAlone = between.copy(players = listOf(players.first(), players[1].copy(connected = false)))
        assertEquals(
            "The tournament ends, since nobody else is connected.",
            TournamentLobbySlot.leaveConfirmMessage(betweenAlone, "ann"),
        )

        // Spectator
        assertEquals(
            "You go back to the main room.",
            TournamentLobbySlot.leaveConfirmMessage(roundMember.copy(isSpectator = true), "zoe"),
        )
    }

    // ---------- Section 7: Cut for a Buck list order ----------

    @Test
    fun cutOrderListsMeFirstThenAliveThenOutLatestFirstAndDelaysCurrentLosers() {
        assertEquals(listOf("me", "c", "a", "b"), CutOrder.ring(listOf("a", "b", "me", "c"), "me"))
        assertEquals(listOf("a", "b"), CutOrder.ring(listOf("a", "b"), null))

        val cut = CutForABuckState(
            active = true,
            round = 2,
            participants = listOf("a", "b", "me", "c", "d"),
            alive = listOf("b", "d"),
            eliminatedRounds = mapOf("me" to 1, "c" to 1, "a" to 2),
            lastRevealRound = 2,
        )

        // After cards turn: me first (even though out), then alive in ring order (d, b), then out latest first (a, c)
        assertEquals(listOf("me", "d", "b", "a", "c"), CutOrder.list(cut, me = "me", verdictPending = false))
        // Spectator (me = null): alive in participant order (b, d), then out latest first (a, me, c)
        assertEquals(listOf("b", "d", "a", "me", "c"), CutOrder.list(cut, me = null, verdictPending = false))
        assertEquals(emptyList<String>(), CutOrder.list(null, me = "me", verdictPending = false))

        // While round 2 cards are still turning: round 2's loser ("a") stays in ring position among the living
        assertEquals(listOf("me", "d", "a", "b", "c"), CutOrder.list(cut, me = "me", verdictPending = true))

        // A player who LEFT during round 2 moves down immediately even while verdictPending is true
        val withLeaver = cut.copy(leftPlayers = setOf("a"))
        assertEquals(listOf("me", "d", "b", "a", "c"), CutOrder.list(withLeaver, me = "me", verdictPending = true))
    }

    // ---------- Sections 1, 3, 4: SocketService wire tests ----------

    private class FakeTransport(override val id: String = "sock-1") : SocketTransport {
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

    private class MemoryCreds(private var creds: StoredCredentials? = StoredCredentials("zoe", "tok-zoe")) : CredentialStorage {
        private var scope = StatsScope.DEFAULT
        private var crash: String? = null
        override fun loadCredentials(): StoredCredentials? = creds
        override fun loadSavedUsername(): String? = creds?.username
        override fun saveCredentials(username: String, sessionToken: String) { creds = StoredCredentials(username, sessionToken) }
        override fun clearSessionToken(keepUsername: Boolean) { creds = null }
        override fun loadStatsScope(): StatsScope = scope
        override fun saveStatsScope(scope: StatsScope) { this.scope = scope }
        override fun savePendingCrashReport(report: String?) { crash = report }
        override fun loadPendingCrashReport(): String? = crash
    }

    private fun newService(scope: TestScope): Pair<SocketService, FakeTransport> {
        val store = BabAppStore()
        val transport = FakeTransport()
        val svc = SocketService(
            scope = scope.backgroundScope,
            store = store,
            credentials = MemoryCreds(),
            sound = null,
            haptics = null,
            nowElapsedMs = { scope.testScheduler.currentTime },
            socketFactory = { transport },
        )
        svc.connect()
        scope.runCurrent()
        return svc to transport
    }

    @Test
    fun aRenameIsSentAndTheServersNameReachesEveryMember() = runTest {
        val (svc, transport) = newService(this)
        transport.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject().put("tournamentId", "t1").put("name", "Sunday Cup").put("phase", "lobby").put("totalRounds", 4),
        )
        runCurrent()

        svc.renameTournament("Friday night")
        assertEquals("Friday night", transport.emitted.last { it.first == SocketEvents.Client.RENAME_TOURNAMENT }.second!!.getString("name"))
        assertEquals("the title waits for the server's answer", "Sunday Cup", svc.store.tournament.value.name)

        transport.fire(
            SocketEvents.Server.TOURNAMENT_SETTINGS_UPDATED,
            JSONObject().put("totalRounds", 4).put("by", "kim").put("name", "Friday night"),
        )
        runCurrent()
        assertEquals("Friday night", svc.store.tournament.value.name)

        // a change of rounds carries no name; an empty or odd one is ignored
        for (name in listOf(null, "", 7, JSONObject.NULL)) {
            val rounds = JSONObject().put("totalRounds", 3).put("by", "kim")
            if (name != null) rounds.put("name", name)
            transport.fire(SocketEvents.Server.TOURNAMENT_SETTINGS_UPDATED, rounds)
            runCurrent()
            assertEquals("Friday night", svc.store.tournament.value.name)
        }
        assertEquals(3, svc.store.tournament.value.totalRounds)
    }

    @Test
    fun theNameSaveSends() {
        assertEquals("Friday night", TournamentRename.toSend("  Friday night ", "Sunday Cup"))
        assertNull(TournamentRename.toSend("  ", "Sunday Cup"))
        assertNull(TournamentRename.toSend(" Sunday Cup ", "Sunday Cup"))
        assertEquals(50, TournamentRename.trimmed("x".repeat(60)).length)
        assertEquals("never half a character", 49, TournamentRename.clipped("x".repeat(49) + "\uD83C\uDCCF").length)
        val long = "y".repeat(42) + "'s Tournament"
        assertNull("a long default name, untouched", TournamentRename.toSend(long, long))
    }

    @Test
    fun joinTournamentSendsSeatTrueOnlyWhenRequestedAndNeverOnReconnect() = runTest {
        val (svc, transport) = newService(this)

        // Explicit button tap -> seat: true
        svc.joinTournament("t-42", seat = true)
        val buttonEmit = transport.emitted.last { it.first == SocketEvents.Client.JOIN_TOURNAMENT }.second!!
        assertEquals("t-42", buttonEmit.getString("tournamentId"))
        assertTrue("Button join must send seat: true", buttonEmit.optBoolean("seat", false))

        // Plain call (default seat = false) -> no seat key
        transport.emitted.clear()
        svc.joinTournament("t-42")
        val plainEmit = transport.emitted.last { it.first == SocketEvents.Client.JOIN_TOURNAMENT }.second!!
        assertEquals("t-42", plainEmit.getString("tournamentId"))
        assertFalse("Default joinTournament must omit seat", plainEmit.has("seat"))

        // Reconnect: RestoreDestination.RejoinTournament (activeTournamentId from server) -> NO seat
        transport.emitted.clear()
        transport.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject()
                .put("success", true)
                .put("username", "zoe")
                .put("activeTournamentId", "t-reconnect-1"),
        )
        runCurrent()
        val rejoinTourn = transport.emitted.last { it.first == SocketEvents.Client.JOIN_TOURNAMENT }.second!!
        assertEquals("t-reconnect-1", rejoinTourn.getString("tournamentId"))
        assertFalse("RejoinTournament reconnect must never send seat", rejoinTourn.has("seat"))

        // Reconnect: RestoreDestination.RejoinTournamentLobby (member on tournament lobby screen, no activeTournamentId) -> NO seat
        svc.store.setScreen(AppScreen.TOURNAMENT_LOBBY)
        svc.store.updateTournament {
            TournamentState(tournamentId = "t-reconnect-2", phase = "lobby", isSpectator = false)
        }
        transport.emitted.clear()
        transport.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject()
                .put("success", true)
                .put("username", "zoe"),
        )
        runCurrent()
        val rejoinLobby = transport.emitted.last { it.first == SocketEvents.Client.JOIN_TOURNAMENT }.second!!
        assertEquals("t-reconnect-2", rejoinLobby.getString("tournamentId"))
        assertFalse("RejoinTournamentLobby reconnect must never send seat", rejoinLobby.has("seat"))
    }

    @Test
    fun tournamentGamesReplacesActiveGamesAndOptionalPairingsAndRoundStartClearsActiveGames() = runTest {
        val (svc, transport) = newService(this)

        // Enter tournament in round_active
        transport.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject()
                .put("tournamentId", "t1")
                .put("name", "Cup")
                .put("phase", "round_active")
                .put("currentRound", 1)
                .put("totalRounds", 4)
                .put("isSpectator", true)
                .put("players", JSONArray())
                .put("activeGames", JSONArray()),
        )
        runCurrent()
        assertTrue(svc.store.tournament.value.activeGames.isEmpty())

        // tournamentGames arrives with activeGames and pairings
        transport.fire(
            SocketEvents.Server.TOURNAMENT_GAMES,
            JSONObject()
                .put(
                    "activeGames",
                    JSONArray().put(
                        JSONObject()
                            .put("gameId", "g1")
                            .put("humanPlayers", JSONArray().put("ann").put("ben").put("cy"))
                            .put("botCount", 1)
                            .put("status", "active"),
                    ),
                )
                .put(
                    "pairings",
                    JSONArray().put(
                        JSONObject()
                            .put("roundNumber", 1)
                            .put(
                                "tables",
                                JSONArray().put(
                                    JSONObject()
                                        .put("gameId", "g1")
                                        .put(
                                            "teams",
                                            JSONArray()
                                                .put(JSONArray().put("ann").put("ben"))
                                                .put(JSONArray().put("cy").put(JSONObject.NULL)),
                                        ),
                                ),
                            ),
                    ),
                ),
        )
        runCurrent()
        assertEquals(1, svc.store.tournament.value.activeGames.size)
        assertEquals("g1", svc.store.tournament.value.activeGames[0].gameId)
        assertEquals(1, svc.store.tournament.value.activeGames[0].botCount)
        assertEquals(1, svc.store.tournament.value.pairings.size)

        // tournamentGames without pairings replaces activeGames and keeps existing pairings
        transport.fire(
            SocketEvents.Server.TOURNAMENT_GAMES,
            JSONObject().put(
                "activeGames",
                JSONArray().put(
                    JSONObject()
                        .put("gameId", "g1")
                        .put("humanPlayers", JSONArray().put("ann").put("ben").put("cy").put("zoe"))
                        .put("botCount", 0)
                        .put("status", "active"),
                ),
            ),
        )
        runCurrent()
        assertEquals(0, svc.store.tournament.value.activeGames[0].botCount)
        assertEquals(listOf("ann", "ben", "cy", "zoe"), svc.store.tournament.value.activeGames[0].humanPlayers)
        assertEquals(1, svc.store.tournament.value.pairings.size)

        // tournamentRoundStart clears activeGames
        transport.fire(
            SocketEvents.Server.TOURNAMENT_ROUND_START,
            JSONObject()
                .put("roundNumber", 2)
                .put("totalRounds", 4),
        )
        runCurrent()
        assertTrue("tournamentRoundStart must clear activeGames", svc.store.tournament.value.activeGames.isEmpty())
        assertEquals(2, svc.store.tournament.value.currentRound)
    }

    @Test
    fun spectatorJoinsBetweenRoundsFlipsSpectatorFlagAndShowsReadySlot() = runTest {
        val (svc, transport) = newService(this)

        // 1. Spectate between rounds
        transport.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject()
                .put("tournamentId", "t1")
                .put("name", "Cup")
                .put("phase", "between_rounds")
                .put("currentRound", 1)
                .put("totalRounds", 4)
                .put("isSpectator", true)
                .put(
                    "players",
                    JSONArray().put(
                        JSONObject().put("socketId", "s1").put("username", "ann").put("ready", false).put("connected", true).put("isCreator", true),
                    ),
                ),
        )
        runCurrent()
        assertTrue(svc.store.tournament.value.isSpectator)
        assertEquals(
            TournamentLobbySlot.Slot(
                TournamentLobbySlot.Action.JOIN,
                "Join Tournament",
                "A round you missed gets a random middle score from that round.",
            ),
            TournamentLobbySlot.compute(svc.store.tournament.value, "zoe"),
        )

        // 2. Spectator taps Join -> server responds with tournamentJoined { isSpectator: false }
        transport.fire(
            SocketEvents.Server.TOURNAMENT_JOINED,
            JSONObject()
                .put("tournamentId", "t1")
                .put("name", "Cup")
                .put("phase", "between_rounds")
                .put("currentRound", 1)
                .put("totalRounds", 4)
                .put("isSpectator", false)
                .put(
                    "players",
                    JSONArray()
                        .put(JSONObject().put("socketId", "s1").put("username", "ann").put("ready", false).put("connected", true).put("isCreator", true))
                        .put(JSONObject().put("socketId", "s2").put("username", "zoe").put("ready", false).put("connected", true).put("isCreator", false)),
                ),
        )
        runCurrent()
        assertFalse("isSpectator must flip to false when spectator joins", svc.store.tournament.value.isSpectator)
        val nextSlot = TournamentLobbySlot.compute(svc.store.tournament.value, "zoe")
        assertEquals(TournamentLobbySlot.Action.READY, nextSlot?.action)
        assertEquals("Ready", nextSlot?.label)
    }
}
