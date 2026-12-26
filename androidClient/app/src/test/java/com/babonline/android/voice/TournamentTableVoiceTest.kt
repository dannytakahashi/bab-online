package com.babonline.android.voice

import android.Manifest
import android.app.Application
import android.content.Context
import android.media.AudioManager
import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.GamePhase
import com.babonline.android.model.LobbyState
import com.babonline.android.model.SeatInfo
import com.babonline.android.model.StatsScope
import com.babonline.android.model.TableState
import com.babonline.android.model.TournamentState
import com.babonline.android.network.SocketService
import com.babonline.android.network.SocketTransport
import com.babonline.android.platform.CredentialStorage
import com.babonline.android.platform.StoredCredentials
import com.babonline.android.store.AppScreen
import com.babonline.android.store.BabAppStore
import com.babonline.android.store.RestoreDestination
import com.babonline.android.store.RestoreRoute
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
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowSystemClock
import org.webrtc.AudioTrack
import org.webrtc.MediaStream
import java.time.Duration

/**
 * End-to-end tournament table voice tests driving the real [SocketService], real [VoiceChatManager],
 * real [SfuVoice], and scripted [FakeSfuServer] + [FakeSfuPeerConnectionFactory].
 */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(
    sdk = [34],
    application = Application::class,
    instrumentedPackages = ["org.webrtc"],
    shadows = [FakePeerConnectionFactory::class, FakePeerConnectionFactoryBuilder::class, FakeNativePeerConnection::class],
)
class TournamentTableVoiceTest {

    private class FakeTransport(override val id: String) : SocketTransport {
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

        fun fire(event: String, vararg args: Any?) {
            listeners[event]?.toList()?.forEach { it.invoke(args) }
        }
    }

    private class MemoryCreds : CredentialStorage {
        private var creds: StoredCredentials? = StoredCredentials("me", "tok-me")
        private var scope = StatsScope.HUMAN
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

    private class RecordingAudioTrack : AudioTrack(1L) {
        var on: Boolean = true
        var lastVolume: Double = 1.0
        override fun setEnabled(enable: Boolean): Boolean {
            on = enable
            return true
        }
        override fun enabled(): Boolean = on
        override fun setVolume(volume: Double) { lastVolume = volume }
    }

    private class Harness(val scope: TestScope, grantMic: Boolean = true) {
        val context: Application = RuntimeEnvironment.getApplication()
        val store = BabAppStore()
        val sfuFactory = FakeSfuPeerConnectionFactory()
        val sfuServer = FakeSfuServer(scope.backgroundScope)
        val transports = mutableListOf<FakeTransport>()
        val meshOffers = mutableListOf<Pair<String, String>>() // targetSocketId -> username
        var currentTransport: FakeTransport? = null
            private set

        val socket: SocketService
        val voice: VoiceChatManager

        init {
            if (grantMic) {
                shadowOf(context).grantPermissions(Manifest.permission.RECORD_AUDIO)
            } else {
                shadowOf(context).denyPermissions(Manifest.permission.RECORD_AUDIO)
            }

            var nextSock = 0
            socket = SocketService(
                scope = scope.backgroundScope,
                store = store,
                credentials = MemoryCreds(),
                sound = null,
                haptics = null,
                nowElapsedMs = { scope.testScheduler.currentTime },
                socketFactory = {
                    val t = FakeTransport("sock-${++nextSock}")
                    transports.add(t)
                    currentTransport = t
                    t
                },
            )
            voice = VoiceChatManager(
                context = context,
                scope = scope.backgroundScope,
                store = store,
                getMySocketId = { currentTransport?.id },
                getMyUsername = { store.auth.value.username },
                emitOffer = { target, _, _, user -> meshOffers.add(target to (user ?: "")) },
                emitAnswer = { _, _, _ -> },
                emitIceCandidate = { _, _, _, _ -> },
                emitGetIceServers = {},
                emitSfu = { event, payload -> sfuServer.receive(event, payload) },
                requestMicPermission = { false },
                sfuPcFactory = sfuFactory,
                sfuNowMs = { scope.testScheduler.currentTime },
            )
            socket.voice = voice
            sfuServer.deliver = { reply -> currentTransport?.fire(SocketEvents.Server.SFU_REPLY, reply) }

            socket.connect()
            advance(100)
            signIn()
        }

        val sfu: SfuVoice get() = voice.sfu

        fun signIn() {
            currentTransport!!.fire(
                SocketEvents.Server.SIGN_IN_RESPONSE,
                JSONObject()
                    .put("success", true)
                    .put("username", "me")
                    .put("sessionToken", "tok-me")
                    .put("blockedUsers", JSONArray()),
            )
            currentTransport!!.fire(
                SocketEvents.Server.MAIN_ROOM_JOINED,
                JSONObject()
                    .put("lobbies", JSONArray())
                    .put("games", JSONArray())
                    .put("tournaments", JSONArray())
                    .put("onlineUsers", JSONArray()),
            )
            advance(100)
        }

        fun fire(event: String, payload: JSONObject = JSONObject()) {
            currentTransport!!.fire(event, payload)
        }

        fun advance(ms: Long) {
            ShadowSystemClock.advanceBy(Duration.ofMillis(ms))
            scope.advanceTimeBy(ms)
            scope.runCurrent()
        }

        fun settleVoice() {
            advance(8_500)
        }

        fun memberJson(
            username: String,
            sessionId: String? = "pub-$username",
            trackName: String? = "mic",
            state: String = "live",
        ): JSONObject {
            if (sessionId != null) sfuServer.publishers[sessionId] = username
            return JSONObject()
                .put("username", username)
                .put("sessionId", sessionId ?: JSONObject.NULL)
                .put("trackName", if (sessionId == null) JSONObject.NULL else (trackName ?: JSONObject.NULL))
                .put("state", state)
        }

        fun rosterJson(
            members: List<JSONObject>,
            tournamentId: String = "T1",
            gameId: String? = null,
            status: String = "admitted",
            rev: Int = 1,
            bootId: String = "boot-1",
            cap: Int = 100,
            meSessionId: String? = null,
            meState: String = "live",
        ): JSONObject {
            val arr = JSONArray()
            members.forEach { arr.put(it) }
            return JSONObject().apply {
                put("tournamentId", tournamentId)
                if (gameId != null) put("gameId", gameId)
                put("bootId", bootId)
                put("rev", rev)
                put("status", status)
                put("cap", cap)
                put("graceMs", 38000)
                put(
                    "self",
                    JSONObject()
                        .put("sessionId", meSessionId ?: JSONObject.NULL)
                        .put("trackName", JSONObject.NULL)
                        .put("state", meState),
                )
                put("members", arr)
            }
        }

        fun memberEventJson(
            event: String,
            member: JSONObject,
            tournamentId: String = "T1",
            gameId: String? = null,
            rev: Int = 2,
            bootId: String = "boot-1",
        ): JSONObject = JSONObject().apply {
            put("tournamentId", tournamentId)
            if (gameId != null) put("gameId", gameId)
            put("bootId", bootId)
            put("rev", rev)
            put("event", event)
            put("member", member)
        }

        fun voiceSettingsJson(gameId: String, role: String): JSONObject = JSONObject()
            .put("gameId", gameId)
            .put("host", JSONObject.NULL)
            .put("spectatorsCanTalk", true)
            .put("role", role)
            .put("canTalk", role != "none")
            .put("canChange", false)

        fun joinTournamentLobby(
            tournamentId: String = "T1",
            players: List<String> = listOf("me", "ann", "bo"),
            phase: String = "lobby",
        ) {
            val arr = JSONArray()
            players.forEach { u ->
                arr.put(JSONObject().put("username", u).put("ready", false).put("connected", true))
            }
            fire(
                SocketEvents.Server.TOURNAMENT_JOINED,
                JSONObject()
                    .put("tournamentId", tournamentId)
                    .put("name", "Cup")
                    .put("phase", phase)
                    .put("creatorUsername", "me")
                    .put("currentRound", 1)
                    .put("totalRounds", 3)
                    .put("players", arr),
            )
            advance(50)
        }

        fun seatSnapshotCarrier(
            gameId: String,
            tournamentId: String? = "T1",
            viewerRole: String = "seat",
            myPos: Int? = 1,
            seatNames: List<String> = listOf("me", "bo", "Mary", "Danny"),
            spectators: List<String> = emptyList(),
            isLazy: Boolean = false,
            seq: Int = 1,
        ): JSONObject {
            val seats = JSONArray()
            seatNames.forEachIndexed { idx, name ->
                val pos = idx + 1
                val isNativeBot = name in setOf("Mary", "Danny", "Mike", "Sharon")
                val lazySeat = isLazy && pos == myPos
                seats.put(
                    JSONObject()
                        .put("position", pos)
                        .put("username", if (lazySeat) "Mary" else name)
                        .put("ownerUsername", if (isNativeBot) JSONObject.NULL else name)
                        .put("pic", pos)
                        .put("controller", when {
                            isNativeBot -> "bot"
                            lazySeat -> "lazyBot"
                            else -> "human"
                        })
                        .put("presence", "connected")
                        .put("isBot", isNativeBot || lazySeat)
                        .put("lazy", lazySeat)
                        .put("cardsInHand", 12),
                )
            }
            val specArr = JSONArray()
            spectators.forEach { sp ->
                specArr.put(JSONObject().put("username", sp).put("pic", 1))
            }
            val viewer = JSONObject()
                .put("role", if (isLazy) "lazyWatcher" else viewerRole)
                .put("position", if (viewerRole == "spectator") JSONObject.NULL else (myPos ?: JSONObject.NULL))
            val snap = JSONObject()
                .put("v", 2)
                .put("gameId", gameId)
                .put("seq", seq)
                .put("stage", "PLAYING")
                .put("hand", JSONArray())
                .put("deal", JSONObject().put("handNo", 1).put("handSize", 12).put("dealer", 1).put("bidder", 2).put("dealSeq", 1))
                .put("turn", JSONObject().put("position", 1).put("action", "play"))
                .put("score", JSONObject().put("team1", 0).put("team2", 0))
                .put("tricks", JSONObject().put("team1", 0).put("team2", 0))
                .put("seats", seats)
                .put("trick", JSONObject().put("cards", JSONArray()))
                .put("trickHistory", JSONArray())
                .put("spectatorCount", spectators.size)
                .put("watching", JSONObject().put("count", spectators.size).put("spectators", specArr))
                .put("viewer", viewer)
            if (tournamentId != null) {
                snap.put(
                    "tournament",
                    JSONObject()
                        .put("tournamentId", tournamentId)
                        .put("name", "Cup")
                        .put("roundNumber", 1)
                        .put("totalRounds", 3),
                )
            }
            return JSONObject().put("snapshot", snap)
        }

        fun assignSeatAtTable(
            gameId: String,
            round: Int = 1,
            seatNames: List<String> = listOf("me", "bo", "Mary", "Danny"),
        ) {
            fire(
                SocketEvents.Server.TOURNAMENT_GAME_ASSIGNMENT,
                JSONObject()
                    .put("gameId", gameId)
                    .put("tournamentId", "T1")
                    .put("roundNumber", round),
            )
            fire(
                SocketEvents.Server.ALL_PLAYERS_READY,
                JSONObject().put("gameId", gameId).put("mode", "classic"),
            )
            val positions = JSONArray()
            val sockets = JSONArray()
            val usernames = JSONArray()
            val pics = JSONArray()
            val isBots = JSONArray()
            val nativeBots = JSONArray()
            val owners = JSONArray()
            seatNames.forEachIndexed { idx, name ->
                val pos = idx + 1
                val isBot = name in setOf("Mary", "Danny", "Mike", "Sharon")
                positions.put(pos)
                sockets.put(
                    when {
                        name == "me" -> currentTransport?.id ?: "sock-me"
                        isBot -> "bot:$name"
                        else -> "s-$name"
                    },
                )
                usernames.put(JSONObject().put("username", name))
                pics.put(pos)
                isBots.put(isBot)
                nativeBots.put(isBot)
                owners.put(if (isBot) JSONObject.NULL else name)
            }
            fire(
                SocketEvents.Server.POSITION_UPDATE,
                JSONObject()
                    .put("gameId", gameId)
                    .put("positions", positions)
                    .put("sockets", sockets)
                    .put("usernames", usernames)
                    .put("pics", pics)
                    .put("isBot", isBots)
                    .put("nativeBot", nativeBots)
                    .put("owners", owners),
            )
            advance(50)
        }

        fun emitCount(event: String): Int =
            transports.sumOf { t -> t.emitted.count { it.first == event } }
    }

    @Test
    fun lobbyToTableToLobby() = runTest {
        val h = Harness(this)
        // Enter tournament lobby on SFU
        h.joinTournamentLobby()
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
        h.settleVoice()
        assertEquals(SfuRoomKey("T1", null), h.sfu.room)
        assertTrue(h.store.voice.value.isActive)
        assertEquals(setOf("ann"), h.sfu.pulledUsernames())
        val lobbySession = h.sfu.sessionId
        assertNotNull(lobbySession)

        // Move to round 1 table g1 (server sends out -> assignment -> positionUpdate -> table sfuRoster)
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), status = "out", rev = 2))
        h.assignSeatAtTable("g1")
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("bo")), gameId = "g1", rev = 1))
        h.fire(SocketEvents.Server.VOICE_SETTINGS, h.voiceSettingsJson("g1", "player"))
        h.advance(100)

        assertEquals(SfuRoomKey("T1", "g1"), h.sfu.room)
        assertTrue(h.store.voice.value.isActive)
        assertEquals(setOf("bo"), h.sfu.pulledUsernames())
        assertNotEquals("table opens a new session instead of resuming lobby session", lobbySession, h.sfu.sessionId)
        assertEquals("no sfuLeave on server-driven room move", 0, h.sfuServer.count(SocketEvents.Client.SFU_LEAVE))
        assertTrue("Same room synced on table roster", h.emitCount(SocketEvents.Client.GET_VOICE_SAME_ROOM) >= 1)

        // Return to tournament lobby after game ends
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), gameId = "g1", status = "out", rev = 2))
        h.socket.returnFromGameEnd()
        h.joinTournamentLobby(phase = "between_rounds")
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann")), rev = 5))
        h.advance(100)

        assertEquals(AppScreen.TOURNAMENT_LOBBY, h.store.screen.value)
        assertEquals(SfuRoomKey("T1", null), h.sfu.room)
        assertTrue(h.store.voice.value.isActive)
        assertEquals(setOf("ann"), h.sfu.pulledUsernames())
        assertEquals(0, h.sfuServer.count(SocketEvents.Client.SFU_LEAVE))
    }

    @Test
    fun tableToTableAsWatcherAndWatchersGroupedUnderWatching() = runTest {
        val h = Harness(this)
        h.joinTournamentLobby()
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
        h.settleVoice()
        assertTrue(h.store.voice.value.isActive)

        // Watch table g2: lobby out -> spectatorJoined -> table sfuRoster -> voiceSettings
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), status = "out", rev = 2))
        h.fire(
            SocketEvents.Server.SPECTATOR_JOINED,
            h.seatSnapshotCarrier(
                gameId = "g2",
                viewerRole = "spectator",
                seatNames = listOf("bo", "cat", "Mary", "Danny"),
                spectators = listOf("me", "zed"),
            ),
        )
        h.advance(50)
        assertFalse("watcher does not start voice before voiceSettings", h.store.voice.value.isActive)

        h.fire(
            SocketEvents.Server.SFU_ROSTER,
            h.rosterJson(listOf(h.memberJson("bo"), h.memberJson("zed")), gameId = "g2", rev = 1),
        )
        h.fire(SocketEvents.Server.VOICE_SETTINGS, h.voiceSettingsJson("g2", "spectator"))
        h.settleVoice()

        assertEquals(SfuRoomKey("T1", "g2"), h.sfu.room)
        assertTrue(h.store.voice.value.isActive)
        assertEquals(setOf("bo", "zed"), h.sfu.pulledUsernames())
        val boRow = h.store.voice.value.peers.single { it.username == "bo" }
        val zedRow = h.store.voice.value.peers.single { it.username == "zed" }
        assertFalse("seated player is not under Watching", boRow.isSpectator)
        assertTrue("SFU watcher is marked isSpectator for Watching section and eye icon", zedRow.isSpectator)

        // Switch directly to watching table g3
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), gameId = "g2", status = "out", rev = 2))
        h.fire(
            SocketEvents.Server.SPECTATOR_JOINED,
            h.seatSnapshotCarrier(
                gameId = "g3",
                viewerRole = "spectator",
                seatNames = listOf("eve", "dan", "Mary", "Danny"),
                spectators = listOf("me"),
            ),
        )
        h.advance(50)
        assertFalse("switching watched tables pauses voice until new table's voiceSettings", h.store.voice.value.isActive)

        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("eve")), gameId = "g3", rev = 1))
        h.fire(SocketEvents.Server.VOICE_SETTINGS, h.voiceSettingsJson("g3", "spectator"))
        h.settleVoice()

        assertEquals(SfuRoomKey("T1", "g3"), h.sfu.room)
        assertTrue(h.store.voice.value.isActive)
        assertEquals(setOf("eve"), h.sfu.pulledUsernames())
    }

    @Test
    fun nextRoundOverScoreScreenWithEarlyRosterBeforeGameStart() = runTest {
        val h = Harness(this)
        h.joinTournamentLobby()
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
        h.settleVoice()

        // Round 1 table g1
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), status = "out", rev = 2))
        h.assignSeatAtTable("g1", round = 1)
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("bo")), gameId = "g1", rev = 1))
        h.advance(100)
        assertEquals(SfuRoomKey("T1", "g1"), h.sfu.room)

        // Game 1 ends -> score screen keeps voice alive
        h.fire(
            SocketEvents.Server.GAME_END,
            JSONObject()
                .put("score", JSONObject().put("team1", 250).put("team2", 100))
                .put("playerStats", JSONObject())
                .put("tournamentId", "T1"),
        )
        h.advance(35_000)
        assertEquals(GamePhase.ENDED, h.store.table.value.phase)
        assertTrue("voice continues on score screen while table has company", h.store.voice.value.isActive)
        assertEquals(SfuRoomKey("T1", "g1"), h.sfu.room)

        // Round 2 starts over score screen: g1 out -> assignment for g2 -> g2 roster arrives BEFORE gameStart
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), gameId = "g1", status = "out", rev = 2))
        h.assignSeatAtTable("g2", round = 2)
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("cat")), gameId = "g2", rev = 1))
        h.advance(100)

        assertEquals("g2", h.store.table.value.gameId)
        assertEquals(SfuRoomKey("T1", "g2"), h.sfu.room)
        assertTrue(h.store.voice.value.isActive)
        assertEquals(setOf("cat"), h.sfu.pulledUsernames())
    }

    @Test
    fun lateOutAndLateSfuMemberFromOldRoomAreIgnored() = runTest {
        val h = Harness(this)
        h.joinTournamentLobby()
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
        h.settleVoice()

        // Move to table g1 and open its SFU session
        h.assignSeatAtTable("g1")
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("bo")), gameId = "g1", rev = 1))
        h.advance(100)
        val tableSession = h.sfu.sessionId
        assertNotNull(tableSession)
        assertEquals(SfuRoomKey("T1", "g1"), h.sfu.room)

        // Late `out` from the tournament lobby (gameId == null) MUST NOT close g1
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), gameId = null, status = "out", rev = 9))
        // Late `out` from an older table g0 MUST NOT close g1
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), gameId = "g0", status = "out", rev = 9))
        // Late `sfuMember` from the lobby and from table g0 MUST be ignored
        h.fire(SocketEvents.Server.SFU_MEMBER, h.memberEventJson("left", h.memberJson("bo", null), gameId = null, rev = 10))
        h.fire(SocketEvents.Server.SFU_MEMBER, h.memberEventJson("joined", h.memberJson("eve"), gameId = "g0", rev = 10))
        h.advance(100)

        assertEquals(SfuRoomKey("T1", "g1"), h.sfu.room)
        assertEquals(tableSession, h.sfu.sessionId)
        assertEquals(setOf("bo"), h.sfu.pulledUsernames())
        assertTrue(h.store.voice.value.isActive)
    }

    @Test
    fun sfuToDirectCallsForPlayerAndWatcherKeepsMutesAndVolumes() = runTest {
        // Part A: Seated player
        val h = Harness(this)
        h.joinTournamentLobby()
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
        h.settleVoice()
        h.voice.toggleSelfMute() // unmute self
        h.advance(100)
        assertFalse(h.store.voice.value.isSelfMuted)

        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), status = "out", rev = 2))
        h.fire(SocketEvents.Server.REJOIN_SUCCESS, h.seatSnapshotCarrier(gameId = "g7", seatNames = listOf("me", "bo", "cat", "Danny")))
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("bo"), h.memberJson("cat")), gameId = "g7", rev = 1))
        h.advance(100)
        assertTrue(h.sfu.holdsSession)

        // Mute bo and set cat's volume to 150% while on SFU
        h.voice.togglePeerMute("bo")
        h.voice.setPeerVolume("cat", 1.5f)
        h.advance(50)

        // Older app joins -> table switches SFU -> direct calls (out -> voicePeerList)
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), gameId = "g7", status = "out", rev = 3))
        h.fire(
            SocketEvents.Server.VOICE_PEER_LIST,
            JSONObject().put(
                "peers",
                JSONArray()
                    .put(JSONObject().put("socketId", "s-bo").put("username", "bo"))
                    .put(JSONObject().put("socketId", "s-cat").put("username", "cat")),
            ),
        )
        h.advance(35_000)

        assertFalse("SFU session closed on switch to mesh", h.sfu.holdsSession)
        assertTrue("voice kept running past 30s grace", h.store.voice.value.isActive)
        assertFalse("self unmute preserved across SFU -> mesh", h.store.voice.value.isSelfMuted)
        val boPeer = h.store.voice.value.peers.single { it.username == "bo" }
        val catPeer = h.store.voice.value.peers.single { it.username == "cat" }
        assertEquals("s-bo", boPeer.socketId)
        assertTrue("per-peer mute carried over by username", boPeer.isMuted)
        assertEquals(1.5f, catPeer.volume, 0.01f)
        assertTrue("no duplicate SFU rows alongside mesh calls", h.store.voice.value.peers.none { it.socketId.startsWith("sfu:") })

        // Verify audio tracks receive carried-over mute & volume
        val boTrack = RecordingAudioTrack()
        FakeWebRtcObservers.list[FakeWebRtcObservers.list.size - 2].onAddStream(MediaStream(1L).apply { audioTracks.add(boTrack) })
        val catTrack = RecordingAudioTrack()
        FakeWebRtcObservers.list.last().onAddStream(MediaStream(1L).apply { audioTracks.add(catTrack) })
        h.advance(50)
        assertFalse("muted peer track stays disabled on mesh", boTrack.on)
        assertTrue("unmuted peer track plays on mesh", catTrack.on)
        assertEquals(1.5, catTrack.lastVolume, 0.01)

        // Part B: Watcher switching SFU -> direct calls
        val w = Harness(this)
        w.joinTournamentLobby()
        w.fire(
            SocketEvents.Server.SPECTATOR_JOINED,
            w.seatSnapshotCarrier(gameId = "g8", viewerRole = "spectator", seatNames = listOf("bo", "cat", "Mary", "Danny"), spectators = listOf("me")),
        )
        w.fire(SocketEvents.Server.SFU_ROSTER, w.rosterJson(listOf(w.memberJson("bo")), gameId = "g8", rev = 1))
        w.fire(SocketEvents.Server.VOICE_SETTINGS, w.voiceSettingsJson("g8", "spectator"))
        w.settleVoice()
        w.voice.toggleSelfMute()
        w.voice.togglePeerMute("bo")
        w.voice.setPeerVolume("bo", 0.5f)
        w.advance(100)
        assertTrue(w.sfu.holdsSession)

        w.fire(SocketEvents.Server.SFU_ROSTER, w.rosterJson(emptyList(), gameId = "g8", status = "out", rev = 2))
        w.fire(SocketEvents.Server.VOICE_SETTINGS, w.voiceSettingsJson("g8", "spectator"))
        w.fire(
            SocketEvents.Server.VOICE_PEER_LIST,
            JSONObject().put("peers", JSONArray().put(JSONObject().put("socketId", "s-bo").put("username", "bo"))),
        )
        w.advance(35_000)

        assertFalse(w.sfu.holdsSession)
        assertTrue("watcher voice stays running on mesh", w.store.voice.value.isActive)
        assertFalse("watcher unmute preserved", w.store.voice.value.isSelfMuted)
        val wBo = w.store.voice.value.peers.single { it.username == "bo" }
        assertTrue(wBo.isMuted)
        assertEquals(0.5f, wBo.volume, 0.01f)
    }

    @Test
    fun reconnectAtTableWithAndWithoutRoster() = runTest {
        // Case A: Reconnect with roster -> resumes same session
        val h1 = Harness(this)
        h1.fire(SocketEvents.Server.REJOIN_SUCCESS, h1.seatSnapshotCarrier(gameId = "g7"))
        h1.fire(SocketEvents.Server.SFU_ROSTER, h1.rosterJson(listOf(h1.memberJson("bo")), gameId = "g7", rev = 1))
        h1.settleVoice()
        val origSid = h1.sfu.sessionId!!
        assertEquals(SfuRoomKey("T1", "g7"), h1.sfu.room)

        // Socket drops & reconnects -> rejoinSuccess arms 10s roster wait -> roster arrives -> resumes
        h1.currentTransport!!.drop()
        h1.advance(100)
        h1.currentTransport!!.connect()
        h1.advance(100)
        h1.fire(SocketEvents.Server.REJOIN_SUCCESS, h1.seatSnapshotCarrier(gameId = "g7", seq = 2))
        h1.advance(50)
        assertTrue("awaiting table roster after reconnect", h1.sfu.awaitingRoster)
        h1.fire(
            SocketEvents.Server.SFU_ROSTER,
            h1.rosterJson(
                listOf(h1.memberJson("bo")),
                gameId = "g7",
                rev = 2,
                meSessionId = origSid,
                meState = "reconnecting",
            ),
        )
        h1.advance(100)
        assertFalse(h1.sfu.awaitingRoster)
        assertEquals("resumed same SFU session", origSid, h1.sfu.sessionId)
        assertEquals(1, h1.sfuServer.count(SocketEvents.Client.SFU_RESUME))

        // Case B: Reconnect with NO roster and NO mesh event -> ends session after 10 s
        val h2 = Harness(this)
        h2.fire(SocketEvents.Server.REJOIN_SUCCESS, h2.seatSnapshotCarrier(gameId = "g7"))
        h2.fire(SocketEvents.Server.SFU_ROSTER, h2.rosterJson(listOf(h2.memberJson("bo")), gameId = "g7", rev = 1))
        h2.settleVoice()
        assertTrue(h2.sfu.holdsSession)

        h2.currentTransport!!.drop()
        h2.advance(100)
        h2.currentTransport!!.connect()
        h2.advance(100)
        h2.fire(SocketEvents.Server.REJOIN_SUCCESS, h2.seatSnapshotCarrier(gameId = "g7", seq = 2))
        h2.advance(9_500)
        assertTrue("still waiting inside 10 s", h2.sfu.holdsSession)
        h2.advance(1_000)
        assertFalse("session ended after 10 s without roster or mesh event", h2.sfu.holdsSession)
        assertNull(h2.sfu.room)
        assertEquals("no sfuLeave on awaitRoster expiry", 0, h2.sfuServer.count(SocketEvents.Client.SFU_LEAVE))
    }

    @Test
    fun roleNoneForFullTableVsLazyOwnerThenActive() = runTest {
        // Case A: Pure spectator gets role "none" (full 8-person mesh table) -> stops voice & shows "Voice is full (8 people)"
        val spec = Harness(this)
        spec.fire(
            SocketEvents.Server.SPECTATOR_JOINED,
            spec.seatSnapshotCarrier(gameId = "g5", viewerRole = "spectator", seatNames = listOf("bo", "cat", "Mary", "Danny")),
        )
        spec.fire(SocketEvents.Server.VOICE_SETTINGS, spec.voiceSettingsJson("g5", "spectator"))
        spec.settleVoice()
        assertTrue(spec.store.voice.value.isActive)

        spec.fire(SocketEvents.Server.VOICE_SETTINGS, spec.voiceSettingsJson("g5", "none"))
        spec.advance(100)
        assertFalse(spec.store.voice.value.isActive)
        assertEquals("Voice is full (8 people)", spec.store.voice.value.voiceFullNotice)

        // Case B: Seat owner watching bot (/lazy) gets role "none" on mesh table -> NO notice, stops voice,
        // table people do NOT restart it, then /active (role "player") restarts it!
        val lazy = Harness(this)
        lazy.fire(
            SocketEvents.Server.REJOIN_SUCCESS,
            lazy.seatSnapshotCarrier(gameId = "g7", isLazy = true, seatNames = listOf("me", "bo", "Mary", "Danny")),
        )
        lazy.fire(SocketEvents.Server.SFU_ROSTER, lazy.rosterJson(listOf(lazy.memberJson("bo")), gameId = "g7", rev = 1))
        lazy.fire(SocketEvents.Server.VOICE_SETTINGS, lazy.voiceSettingsJson("g7", "spectator"))
        lazy.settleVoice()
        assertTrue(lazy.store.voice.value.isActive)

        // Table moves to mesh -> lazy owner gets out + role "none"
        lazy.fire(SocketEvents.Server.SFU_ROSTER, lazy.rosterJson(emptyList(), gameId = "g7", status = "out", rev = 2))
        lazy.fire(SocketEvents.Server.VOICE_SETTINGS, lazy.voiceSettingsJson("g7", "none"))
        lazy.advance(100)
        assertFalse("voice stopped and mic hidden for lazy owner on mesh", lazy.store.voice.value.isActive)
        assertNull("no Voice is full notice for lazy owner", lazy.store.voice.value.voiceFullNotice)
        assertFalse(
            "no Voice is full toast for lazy owner",
            lazy.store.toast.value?.message?.contains("full", ignoreCase = true) == true,
        )

        // People at table / spectator updates / rejoin while still lazy MUST NOT restart voice
        lazy.fire(
            SocketEvents.Server.SPECTATORS_UPDATED,
            JSONObject().put("gameId", "g7").put("count", 1).put("spectators", JSONArray().put(JSONObject().put("username", "zed"))),
        )
        lazy.fire(
            SocketEvents.Server.REJOIN_SUCCESS,
            lazy.seatSnapshotCarrier(gameId = "g7", isLazy = true, seatNames = listOf("me", "bo", "Mary", "Danny"), seq = 2),
        )
        lazy.advance(4_500)
        assertFalse("table company does not restart voice while role is none", lazy.store.voice.value.isActive)

        // Player takes back control (/active): restorePlayerState + voicePeerList + role "player" -> restarts voice!
        lazy.fire(
            SocketEvents.Server.RESTORE_PLAYER_STATE,
            lazy.seatSnapshotCarrier(gameId = "g7", isLazy = false, seatNames = listOf("me", "bo", "Mary", "Danny"), seq = 3),
        )
        lazy.fire(
            SocketEvents.Server.VOICE_PEER_LIST,
            JSONObject().put("peers", JSONArray().put(JSONObject().put("socketId", "s-bo").put("username", "bo"))),
        )
        lazy.fire(SocketEvents.Server.VOICE_SETTINGS, lazy.voiceSettingsJson("g7", "player"))
        lazy.settleVoice()
        assertTrue("voice restarts on /active (role player)", lazy.store.voice.value.isActive)
        assertTrue("connects mesh call to bo", lazy.store.voice.value.peers.any { it.username == "bo" })
    }

    @Test
    fun muteCarriesBothWaysAcrossLobbyAndWatchedTable() = runTest {
        // Direction 1: Unmuted in lobby -> unmuted at watched table -> mute at table -> muted back in lobby
        val h1 = Harness(this)
        h1.joinTournamentLobby()
        h1.fire(SocketEvents.Server.SFU_ROSTER, h1.rosterJson(listOf(h1.memberJson("ann"))))
        h1.settleVoice()
        assertTrue("starts muted", h1.store.voice.value.isSelfMuted)
        h1.voice.toggleSelfMute()
        h1.advance(100)
        assertFalse("unmuted in lobby", h1.store.voice.value.isSelfMuted)
        assertEquals("mic", h1.sfu.publishedTrackName)

        // Watch table g2 -> stays unmuted & publishes mic in g2
        h1.fire(SocketEvents.Server.SFU_ROSTER, h1.rosterJson(emptyList(), status = "out", rev = 2))
        h1.fire(SocketEvents.Server.SPECTATOR_JOINED, h1.seatSnapshotCarrier(gameId = "g2", viewerRole = "spectator"))
        h1.fire(SocketEvents.Server.SFU_ROSTER, h1.rosterJson(listOf(h1.memberJson("bo")), gameId = "g2", rev = 1))
        h1.fire(SocketEvents.Server.VOICE_SETTINGS, h1.voiceSettingsJson("g2", "spectator"))
        h1.settleVoice()
        assertTrue(h1.store.voice.value.isActive)
        assertFalse("stays unmuted when watching table", h1.store.voice.value.isSelfMuted)
        assertEquals("mic", h1.sfu.publishedTrackName)

        // Mute while watching -> return to lobby -> stays muted in lobby
        h1.voice.toggleSelfMute()
        h1.advance(100)
        assertTrue(h1.store.voice.value.isSelfMuted)
        h1.fire(SocketEvents.Server.SFU_ROSTER, h1.rosterJson(emptyList(), gameId = "g2", status = "out", rev = 2))
        h1.fire(SocketEvents.Server.LEFT_GAME)
        h1.joinTournamentLobby()
        h1.fire(SocketEvents.Server.SFU_ROSTER, h1.rosterJson(listOf(h1.memberJson("ann")), rev = 5))
        h1.advance(100)
        assertTrue("mute made at table carries back to lobby", h1.store.voice.value.isSelfMuted)
        assertNull("does not push mic while muted in lobby", h1.sfu.publishedTrackName)

        // Direction 2: Muted in lobby -> unmute while watching -> stays unmuted back in lobby
        val h2 = Harness(this)
        h2.joinTournamentLobby()
        h2.fire(SocketEvents.Server.SFU_ROSTER, h2.rosterJson(listOf(h2.memberJson("ann"))))
        h2.settleVoice()
        assertTrue(h2.store.voice.value.isSelfMuted)

        h2.fire(SocketEvents.Server.SFU_ROSTER, h2.rosterJson(emptyList(), status = "out", rev = 2))
        h2.fire(SocketEvents.Server.SPECTATOR_JOINED, h2.seatSnapshotCarrier(gameId = "g2", viewerRole = "spectator"))
        h2.fire(SocketEvents.Server.SFU_ROSTER, h2.rosterJson(listOf(h2.memberJson("bo")), gameId = "g2", rev = 1))
        h2.fire(SocketEvents.Server.VOICE_SETTINGS, h2.voiceSettingsJson("g2", "spectator"))
        h2.settleVoice()
        assertTrue("stays muted on arrival", h2.store.voice.value.isSelfMuted)
        h2.voice.toggleSelfMute()
        h2.advance(100)
        assertFalse(h2.store.voice.value.isSelfMuted)

        h2.fire(SocketEvents.Server.SFU_ROSTER, h2.rosterJson(emptyList(), gameId = "g2", status = "out", rev = 2))
        h2.fire(SocketEvents.Server.LEFT_GAME)
        h2.joinTournamentLobby()
        h2.fire(SocketEvents.Server.SFU_ROSTER, h2.rosterJson(listOf(h2.memberJson("ann")), rev = 5))
        h2.advance(100)
        assertFalse("unmute made while watching carries back to lobby", h2.store.voice.value.isSelfMuted)
        assertEquals("mic", h2.sfu.publishedTrackName)
    }

    @Test
    fun olderServerWithoutTableRostersLetsPlayersTalkByMeshAndWatchersStaySilent() = runTest {
        // Seated player on older server: gets positionUpdate / rejoinSuccess + voicePeerList (no table sfuRoster)
        val player = Harness(this)
        player.joinTournamentLobby()
        player.fire(SocketEvents.Server.SFU_ROSTER, player.rosterJson(listOf(player.memberJson("ann"))))
        player.settleVoice()

        player.fire(SocketEvents.Server.SFU_ROSTER, player.rosterJson(emptyList(), status = "out", rev = 2))
        player.assignSeatAtTable("g9")
        player.fire(
            SocketEvents.Server.REJOIN_SUCCESS,
            player.seatSnapshotCarrier(gameId = "g9", seatNames = listOf("me", "bo", "Mary", "Danny")),
        )
        player.fire(
            SocketEvents.Server.VOICE_PEER_LIST,
            JSONObject().put("peers", JSONArray().put(JSONObject().put("socketId", "s-bo").put("username", "bo"))),
        )
        player.settleVoice()
        assertTrue("player talks by direct call", player.store.voice.value.isActive)
        assertEquals(listOf("s-bo"), player.store.voice.value.peers.map { it.socketId })
        assertFalse(player.sfu.holdsSession)

        // Watcher on older server: gets spectatorJoined, NO sfuRoster and NO voiceSettings -> stays silent, no mic
        val watcher = Harness(this)
        watcher.joinTournamentLobby()
        watcher.fire(SocketEvents.Server.SFU_ROSTER, watcher.rosterJson(listOf(watcher.memberJson("ann"))))
        watcher.settleVoice()
        assertTrue(watcher.store.voice.value.isActive)

        watcher.fire(SocketEvents.Server.SFU_ROSTER, watcher.rosterJson(emptyList(), status = "out", rev = 2))
        watcher.fire(
            SocketEvents.Server.SPECTATOR_JOINED,
            watcher.seatSnapshotCarrier(gameId = "g9", viewerRole = "spectator", seatNames = listOf("bo", "cat", "Mary", "Danny")),
        )
        watcher.settleVoice()
        assertFalse("watcher without voiceSettings has no voice and no mic button", watcher.store.voice.value.isActive)
    }

    @Test
    fun lobbyVoiceFullLineNeverChangesFromTableRoster() = runTest {
        val h = Harness(this)
        h.joinTournamentLobby()
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), status = "waiting", cap = 100, rev = 1))
        h.advance(50)
        assertEquals("Voice is full (100 people)", h.store.voice.value.voiceFullNotice)

        // At a table, a waiting table roster does NOT set lobby's "Voice is full" notice
        h.assignSeatAtTable("g7")
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), gameId = "g7", status = "waiting", cap = 100, rev = 1))
        h.advance(50)
        assertNull("table waiting roster must not set Voice is full notice", h.store.voice.value.voiceFullNotice)
        assertFalse("waiting in line at SFU table counts as alone", h.store.voice.value.isActive)
    }

    @Test
    fun speakingIndicatorsAndSameRoomWorkForSfuTablePlayersAndWatchers() = runTest {
        val h = Harness(this)
        h.fire(
            SocketEvents.Server.REJOIN_SUCCESS,
            h.seatSnapshotCarrier(
                gameId = "g7",
                seatNames = listOf("me", "bo", "Mary", "Danny"),
                spectators = listOf("zed"),
            ),
        )
        h.fire(
            SocketEvents.Server.SFU_ROSTER,
            h.rosterJson(listOf(h.memberJson("bo"), h.memberJson("zed")), gameId = "g7", rev = 1),
        )
        h.settleVoice()
        assertTrue(h.sfu.holdsSession)
        val boMid = h.sfu.pulledMid("bo")!!
        val zedMid = h.sfu.pulledMid("zed")!!

        // Simulate inbound audio level on bo (player) and zed (watcher)
        h.sfuFactory.current!!.simulatedStats = listOf(
            SfuTrackStats(mid = boMid, kind = "audio", type = "inbound-rtp", packetsReceived = 10, audioLevel = 0.2),
            SfuTrackStats(mid = zedMid, kind = "audio", type = "inbound-rtp", packetsReceived = 10, audioLevel = 0.2),
        )
        h.advance(250)

        val voiceState = h.store.voice.value
        val boPeer = voiceState.peers.single { it.username == "bo" }
        val zedPeer = voiceState.peers.single { it.username == "zed" }
        assertTrue("SFU player speaking drives seat speaking ring by username", boPeer.isSpeaking)
        assertFalse(boPeer.isSpectator)
        assertTrue("SFU watcher speaking drives watcher icon ring", zedPeer.isSpeaking)
        assertTrue(zedPeer.isSpectator)
        assertTrue("anySpectatorSpeaking lights up eye chip for SFU watcher", voiceState.anySpectatorSpeaking)

        // Same room synced on table roster; stale lobby sfuMember must not trigger another sync
        val asksBefore = h.emitCount(SocketEvents.Client.GET_VOICE_SAME_ROOM)
        assertTrue("Same room synced on table SFU roster", asksBefore >= 1)
        h.fire(
            SocketEvents.Server.SFU_MEMBER,
            h.memberEventJson("joined", h.memberJson("staleLobbyUser"), gameId = null, rev = 99),
        )
        h.advance(600)
        assertEquals("stale lobby sfuMember ignored by SameRoomSync", asksBefore, h.emitCount(SocketEvents.Client.GET_VOICE_SAME_ROOM))
    }

    @Test
    fun rejoiningSeatFromLobbyWithLobbyOutBeforeRejoinSuccessKeepsUnmute() = runTest {
        val h = Harness(this)
        h.joinTournamentLobby()
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
        h.settleVoice()
        h.voice.toggleSelfMute()
        h.advance(100)
        assertFalse(h.store.voice.value.isSelfMuted)

        // Lobby out arrives BEFORE rejoinSuccess
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), gameId = null, status = "out", rev = 3))
        h.fire(SocketEvents.Server.REJOIN_SUCCESS, h.seatSnapshotCarrier(gameId = "g7"))
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("bo")), gameId = "g7", rev = 1))
        h.fire(SocketEvents.Server.VOICE_SETTINGS, h.voiceSettingsJson("g7", "player"))
        h.advance(100)

        assertEquals(SfuRoomKey("T1", "g7"), h.sfu.room)
        assertTrue(h.store.voice.value.isActive)
        assertFalse("unmute preserved from lobby to seat", h.store.voice.value.isSelfMuted)
        assertEquals("mic", h.sfu.publishedTrackName)
        assertEquals(setOf("bo"), h.sfu.pulledUsernames())
    }

    @Test
    fun restoreRouteOrderForWatchedTournamentTable() {
        val watchedTourn = TableState(
            gameId = "g-watch",
            tournamentId = "T1",
            viewerRole = "spectator",
            phase = GamePhase.PLAYING,
        )
        // Watched tournament table beats activeTournamentId
        assertEquals(
            RestoreDestination.RespectateGame("g-watch"),
            RestoreRoute.compute(
                activeGameId = null,
                activeTournamentId = "T1",
                currentScreen = AppScreen.GAME,
                table = watchedTourn,
                lobby = LobbyState(),
                tournament = TournamentState(tournamentId = "T1"),
            ),
        )
        // activeGameId beats both watched tournament table and activeTournamentId
        assertEquals(
            RestoreDestination.RejoinGame("g-seated"),
            RestoreRoute.compute(
                activeGameId = "g-seated",
                activeTournamentId = "T1",
                currentScreen = AppScreen.GAME,
                table = watchedTourn,
                lobby = LobbyState(),
                tournament = TournamentState(tournamentId = "T1"),
            ),
        )
        // Seated player is NOT treated as a watcher
        val seatedTourn = watchedTourn.copy(viewerRole = "seat", myPosition = 1)
        assertEquals(
            RestoreDestination.RejoinTournament("T1"),
            RestoreRoute.compute(
                activeGameId = null,
                activeTournamentId = "T1",
                currentScreen = AppScreen.GAME,
                table = seatedTourn,
                lobby = LobbyState(),
                tournament = TournamentState(tournamentId = "T1"),
            ),
        )
        // Lazy owner is NOT treated as a pure spectator
        val lazyTourn = watchedTourn.copy(viewerRole = "lazyWatcher", myPosition = 1)
        assertEquals(
            RestoreDestination.RejoinTournament("T1"),
            RestoreRoute.compute(
                activeGameId = null,
                activeTournamentId = "T1",
                currentScreen = AppScreen.GAME,
                table = lazyTourn,
                lobby = LobbyState(),
                tournament = TournamentState(tournamentId = "T1"),
            ),
        )
        // Ended watched tournament table is NOT returned to
        val endedTourn = watchedTourn.copy(phase = GamePhase.ENDED)
        assertEquals(
            RestoreDestination.RejoinTournament("T1"),
            RestoreRoute.compute(
                activeGameId = null,
                activeTournamentId = "T1",
                currentScreen = AppScreen.GAME,
                table = endedTourn,
                lobby = LobbyState(),
                tournament = TournamentState(tournamentId = "T1"),
            ),
        )
        // Watched casual table still returns RespectateGame
        val watchedCasual = watchedTourn.copy(tournamentId = null)
        assertEquals(
            RestoreDestination.RespectateGame("g-watch"),
            RestoreRoute.compute(
                activeGameId = null,
                activeTournamentId = null,
                currentScreen = AppScreen.GAME,
                table = watchedCasual,
                lobby = LobbyState(),
                tournament = TournamentState(),
            ),
        )
    }

    @Test
    fun watcherReconnectKeepsVoiceForSameGameAndEndsForAnother() = runTest {
        for (startUnmuted in listOf(false, true)) {
            val h = Harness(this)
            h.joinTournamentLobby()
            h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
            h.settleVoice()
            if (startUnmuted) {
                h.voice.toggleSelfMute()
                h.advance(100)
                assertFalse(h.store.voice.value.isSelfMuted)
            }

            // Watch tournament table g2 on SFU
            h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), status = "out", rev = 2))
            h.fire(
                SocketEvents.Server.SPECTATOR_JOINED,
                h.seatSnapshotCarrier(gameId = "g2", viewerRole = "spectator", spectators = listOf("me")),
            )
            h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("bo")), gameId = "g2", rev = 1))
            h.fire(SocketEvents.Server.VOICE_SETTINGS, h.voiceSettingsJson("g2", "spectator"))
            h.settleVoice()
            val origSid = h.sfu.sessionId!!
            assertTrue(h.store.voice.value.isActive)
            assertEquals(!startUnmuted, h.store.voice.value.isSelfMuted)

            // Network drop & reconnect with activeTournamentId = "T1" (no activeGameId)
            h.currentTransport!!.emitted.clear()
            h.currentTransport!!.drop()
            h.advance(100)
            h.currentTransport!!.connect()
            h.advance(100)
            h.fire(
                SocketEvents.Server.RESTORE_SESSION_RESPONSE,
                JSONObject()
                    .put("success", true)
                    .put("username", "me")
                    .put("activeTournamentId", "T1")
                    .put("blockedUsers", JSONArray()),
            )
            h.advance(50)

            assertTrue(
                "emits joinAsSpectator for watched tournament table g2",
                h.currentTransport!!.emitted.any {
                    it.first == SocketEvents.Client.JOIN_AS_SPECTATOR && it.second?.optString("gameId") == "g2"
                },
            )
            assertFalse(
                "does not emit joinTournament while returning to watched table",
                h.currentTransport!!.emitted.any { it.first == SocketEvents.Client.JOIN_TOURNAMENT },
            )
            assertTrue("SFU session kept across respectate for same game", h.sfu.holdsSession)
            assertTrue("voice stays active across respectate for same game", h.store.voice.value.isActive)

            // Server answers with spectatorJoined + reconnecting roster + voiceSettings
            h.fire(
                SocketEvents.Server.SPECTATOR_JOINED,
                h.seatSnapshotCarrier(gameId = "g2", viewerRole = "spectator", spectators = listOf("me"), seq = 2),
            )
            h.fire(
                SocketEvents.Server.SFU_ROSTER,
                h.rosterJson(
                    listOf(h.memberJson("bo")),
                    gameId = "g2",
                    rev = 2,
                    meSessionId = origSid,
                    meState = "reconnecting",
                ),
            )
            h.fire(SocketEvents.Server.VOICE_SETTINGS, h.voiceSettingsJson("g2", "spectator"))
            h.advance(100)

            assertEquals(AppScreen.GAME, h.store.screen.value)
            assertEquals("same SFU session resumed", origSid, h.sfu.sessionId)
            assertEquals(!startUnmuted, h.store.voice.value.isSelfMuted)
            assertEquals("no sfuLeave on same-game respectate", 0, h.sfuServer.count(SocketEvents.Client.SFU_LEAVE))

            // Respectating a DIFFERENT game ends the held session
            h.currentTransport!!.drop()
            h.advance(50)
            h.voice.respectating("g-other")
            h.advance(50)
            assertFalse("voice ended when respectating another game", h.store.voice.value.isActive)
            assertFalse("SFU session closed when respectating another game", h.sfu.holdsSession)
        }
    }

    @Test
    fun watcherReconnectRefusedAtTournamentTableReturnsToTournamentLobby() = runTest {
        val h = Harness(this)
        h.joinTournamentLobby()
        h.fire(
            SocketEvents.Server.SPECTATOR_JOINED,
            h.seatSnapshotCarrier(gameId = "g2", viewerRole = "spectator", spectators = listOf("me")),
        )
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("bo")), gameId = "g2", rev = 1))
        h.fire(SocketEvents.Server.VOICE_SETTINGS, h.voiceSettingsJson("g2", "spectator"))
        h.settleVoice()
        assertTrue(h.sfu.holdsSession)

        // Drop & reconnect -> joinAsSpectator refused ("Game not found") -> tournament lobby!
        h.currentTransport!!.drop()
        h.advance(100)
        h.currentTransport!!.connect()
        h.advance(100)
        h.currentTransport!!.emitted.clear()
        h.fire(
            SocketEvents.Server.RESTORE_SESSION_RESPONSE,
            JSONObject()
                .put("success", true)
                .put("username", "me")
                .put("activeTournamentId", "T1")
                .put("blockedUsers", JSONArray()),
        )
        h.advance(50)
        h.fire(
            SocketEvents.Server.SERVER_ERROR,
            JSONObject().put("handler", SocketEvents.Client.JOIN_AS_SPECTATOR).put("message", "Game not found"),
        )
        h.advance(100)

        assertEquals(AppScreen.TOURNAMENT_LOBBY, h.store.screen.value)
        assertTrue(
            "emits returnToTournament instead of joinMainRoom",
            h.currentTransport!!.emitted.any { it.first == SocketEvents.Client.RETURN_TO_TOURNAMENT },
        )
        assertFalse(
            "does not leave for main room",
            h.currentTransport!!.emitted.any { it.first == SocketEvents.Client.JOIN_MAIN_ROOM },
        )
        assertEquals("The game ended while you were offline", h.store.toast.value?.message)
        assertFalse("table SFU session closed on refusal", h.sfu.holdsSession)
    }

    @Test
    fun rejoinSuccessThenEmptyRosterInSameBurstStopsVoiceWithin40s() = runTest {
        for (startUnmuted in listOf(false, true)) {
            val h = Harness(this)
            if (startUnmuted) {
                // Establish sessionUnmuted = true before arriving at the table
                h.joinTournamentLobby()
                h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
                h.settleVoice()
                h.voice.toggleSelfMute()
                h.advance(100)
                assertFalse(h.store.voice.value.isSelfMuted)
                h.voice.shutdown()
                h.advance(100)
            }

            // Same burst: rejoinSuccess naming another human (starts initialize -> isInitializing = true),
            // immediately followed by an empty admitted SFU roster!
            h.fire(
                SocketEvents.Server.REJOIN_SUCCESS,
                h.seatSnapshotCarrier(gameId = "g7", seatNames = listOf("me", "bo", "Mary", "Danny")),
            )
            h.fire(
                SocketEvents.Server.SFU_ROSTER,
                h.rosterJson(emptyList(), gameId = "g7", status = "admitted", rev = 1),
            )
            h.advance(40_000)

            assertFalse("voice must be off after ~40s when alone (startUnmuted=$startUnmuted)", h.store.voice.value.isActive)
            assertFalse("SFU session must not stay open when alone (startUnmuted=$startUnmuted)", h.sfu.holdsSession)
        }
    }

    @Test
    fun emptyRosterAfterAssignedTableStopsVoiceAfterGrace() = runTest {
        val h = Harness(this)
        h.joinTournamentLobby()
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
        h.settleVoice()
        assertTrue(h.store.voice.value.isActive)

        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), status = "out", rev = 2))
        h.assignSeatAtTable("g-solo", seatNames = listOf("me", "bo", "Mary", "Danny"))
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(emptyList(), gameId = "g-solo", status = "admitted", rev = 1))
        h.advance(35_000)

        assertFalse("voice stops after grace when table SFU roster is empty", h.store.voice.value.isActive)
        assertFalse(h.sfu.holdsSession)
    }

    @Test
    fun closeMeshCallsForSfuReleasesAudioFocusWhenNoSfuSessionOpens() = runTest {
        val h = Harness(this)
        val audio = h.context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        h.fire(SocketEvents.Server.REJOIN_SUCCESS, h.seatSnapshotCarrier(gameId = "g7"))
        h.fire(
            SocketEvents.Server.VOICE_PEER_LIST,
            JSONObject().put("peers", JSONArray().put(JSONObject().put("socketId", "s-bo").put("username", "bo"))),
        )
        h.settleVoice()
        assertEquals(AudioManager.MODE_IN_COMMUNICATION, audio.mode)

        // Admitted SFU roster with a muted peer (no publisher, self muted) -> no SFU session opens
        h.fire(
            SocketEvents.Server.SFU_ROSTER,
            h.rosterJson(listOf(h.memberJson("bo", sessionId = null)), gameId = "g7", status = "admitted", rev = 1),
        )
        h.advance(200)
        assertFalse("no SFU session opened when nobody publishes", h.sfu.holdsSession)
        assertEquals("audio focus / communication mode released after closing mesh calls", AudioManager.MODE_NORMAL, audio.mode)
    }

    @Test
    fun changeRoomCancelsOldGraceTimer() = runTest {
        val h = Harness(this)
        h.joinTournamentLobby()
        h.fire(SocketEvents.Server.SFU_ROSTER, h.rosterJson(listOf(h.memberJson("ann"))))
        h.settleVoice()
        assertTrue(h.store.voice.value.isActive)

        // Ann leaves -> 30s alone grace armed at t=0
        h.fire(SocketEvents.Server.SFU_MEMBER, h.memberEventJson("left", h.memberJson("ann", null), rev = 2))
        h.advance(20_000)
        assertTrue("still inside 30s grace", h.store.voice.value.isActive)

        // Move to a table (changeRoom cancels old grace); pre-seating (no company word yet)
        h.voice.changeRoom()
        h.advance(15_000)
        assertTrue("old room's grace must not end voice after changeRoom()", h.store.voice.value.isActive)
    }
}
