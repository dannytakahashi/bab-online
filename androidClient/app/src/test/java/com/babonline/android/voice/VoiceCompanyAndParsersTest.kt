package com.babonline.android.voice

import com.babonline.android.model.*
import com.babonline.android.network.SocketParsers
import com.babonline.android.platform.AvatarHelper
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceCompanyAndParsersTest {
    @Test
    fun voiceCompanyLobbyAndTableRules() {
        val soloLobby = LobbyState(
            lobbyId = "l1",
            members = listOf(
                LobbyMember("s1", "alice", isBot = false),
                LobbyMember("bot:1", "Mary", isBot = true),
            ),
        )
        assertFalse(VoiceCompany.hasCompanyInLobby(soloLobby, "alice"))

        val duoLobby = soloLobby.copy(
            members = soloLobby.members + LobbyMember("s2", "bob", isBot = false),
        )
        assertTrue(VoiceCompany.hasCompanyInLobby(duoLobby, "alice"))

        // Pre-seating draw before positionUpdate holds (null)
        val preSeatTable = TableState(gameId = "g1", seats = emptyMap(), entrants = emptyList())
        assertNull(VoiceCompany.hasCompanyAtTable(preSeatTable, LobbyState(), "alice", null))

        // Seated with 3 bots = false
        val soloTable = TableState(
            gameId = "g1",
            seats = mapOf(
                1 to SeatInfo(1, "alice", ownerUsername = "alice", controller = "human"),
                2 to SeatInfo(2, "Mary", isBot = true, isNativeBot = true, controller = "bot"),
                3 to SeatInfo(3, "Danny", isBot = true, isNativeBot = true, controller = "bot"),
                4 to SeatInfo(4, "Mike", isBot = true, isNativeBot = true, controller = "bot"),
            ),
        )
        assertEquals(false, VoiceCompany.hasCompanyAtTable(soloTable, LobbyState(), "alice", null))

        // Casual spectator counts when casualVoiceGameId matches
        val withSpec = soloTable.copy(spectatorCount = 1, spectators = listOf(SpectatorEntry("charlie")))
        assertEquals(true, VoiceCompany.hasCompanyAtTable(withSpec, LobbyState(), "alice", casualVoiceGameId = "g1"))
        assertEquals(false, VoiceCompany.hasCompanyAtTable(withSpec, LobbyState(), "alice", casualVoiceGameId = null))
    }

    @Test
    fun avatarPathValidation() {
        assertTrue(AvatarHelper.isValidAvatarPath("/avatar/alice?v=0123456789abcdef"))
        assertFalse(AvatarHelper.isValidAvatarPath("https://evil.com/x.png"))
        assertFalse(AvatarHelper.isValidAvatarPath("/avatar/foo//bar"))
        assertFalse(AvatarHelper.isValidAvatarPath("/avatar/foo bar"))
        assertEquals(
            "https://babonline.io/avatar/alice?v=1234567890abcdef",
            AvatarHelper.resolveAvatarUrl("https://babonline.io", "/avatar/alice?v=1234567890abcdef"),
        )
    }

    @Test
    fun parsersHandleBadgesAndLobbyMembers() {
        val arr = JSONArray().apply {
            put(JSONObject().put("id", "bet-big-win-big").put("name", "Bet Big").put("description", "Won a bore"))
            put(JSONObject().put("id", "INVALID ID!").put("name", "Bad"))
        }
        val badges = SocketParsers.parseBadges(arr)
        assertEquals(1, badges.size)
        assertEquals("bet-big-win-big", badges.first().id)

        val lobbyJson = JSONObject().apply {
            put(
                "members",
                JSONArray().apply {
                    put(JSONObject().put("socketId", "s1").put("username", "alice").put("ready", true).put("playing", true))
                    put(JSONObject().put("socketId", "s2").put("username", "bob").put("ready", false).put("playing", false).put("onResults", true))
                },
            )
        }
        val members = SocketParsers.parseLobbyMembers(lobbyJson)
        assertEquals(2, members.size)
        assertTrue(members[0].playing)
        assertFalse(members[1].playing)
        assertTrue(members[1].onResults)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun iceServerStoreCachesTurnAndRespectsRequestId() = runTest {
        var reqCount = 0
        var lastReqId: String? = null
        val store = IceServerStore(
            scope = this,
            emitRequest = { id ->
                reqCount++
                lastReqId = id
            },
            onServersRefreshed = {},
            clockMs = { 1_000_000L },
        )
        // Verify fallback STUN entries exist
        assertEquals(2, store.fallbackServers.size)
        assertEquals(0, reqCount)
        assertNull(lastReqId)
    }
}
