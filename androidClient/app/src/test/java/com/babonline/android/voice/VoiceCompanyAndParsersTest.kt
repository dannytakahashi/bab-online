package com.babonline.android.voice

import com.babonline.android.model.*
import com.babonline.android.network.SocketParsers
import com.babonline.android.platform.AvatarHelper
import com.babonline.android.ui.admin.AdminParsers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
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

        val preSeatTable = TableState(gameId = "g1", seats = emptyMap(), entrants = emptyList())
        assertNull(VoiceCompany.hasCompanyAtTable(preSeatTable, LobbyState(), "alice", null))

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

        val withSpec = soloTable.copy(spectatorCount = 1, spectators = listOf(SpectatorEntry("charlie")))
        assertEquals(true, VoiceCompany.hasCompanyAtTable(withSpec, LobbyState(), "alice", casualVoiceGameId = "g1"))
        assertEquals(false, VoiceCompany.hasCompanyAtTable(withSpec, LobbyState(), "alice", casualVoiceGameId = null))
    }

    @Test
    fun m12VoiceFocusPolicyNeverSilencesColdStartAndClearsWhenRoomClosed() {
        // Cold start with music playing & no open room -> never enters permanent focus loss
        assertEquals(
            VoiceFocusPolicy.ForegroundAction.CLEAR_PERMANENT_LOSS,
            VoiceFocusPolicy.onForeground(
                hadCallAtBackground = false,
                hasOpenRoom = false,
                permanentFocusLost = false,
                otherMusicActive = true,
            ),
        )
        // Returning to a room that did NOT have an active call at background -> never enters permanent focus loss
        assertEquals(
            VoiceFocusPolicy.ForegroundAction.RECLAIM_IF_CALL_ACTIVE,
            VoiceFocusPolicy.onForeground(
                hadCallAtBackground = false,
                hasOpenRoom = true,
                permanentFocusLost = false,
                otherMusicActive = true,
            ),
        )
        // Returning to an active call while user started music in background -> enters permanent focus loss
        assertEquals(
            VoiceFocusPolicy.ForegroundAction.ENTER_PERMANENT_LOSS,
            VoiceFocusPolicy.onForeground(
                hadCallAtBackground = true,
                hasOpenRoom = true,
                permanentFocusLost = false,
                otherMusicActive = true,
            ),
        )
        // Staying in that room keeps voice silenced until user tap
        assertEquals(
            VoiceFocusPolicy.ForegroundAction.KEEP_SILENCED,
            VoiceFocusPolicy.onForeground(
                hadCallAtBackground = false,
                hasOpenRoom = true,
                permanentFocusLost = true,
                otherMusicActive = false,
            ),
        )
        // Once no room is open, permanent focus loss is cleared so future rooms start un-silenced
        assertEquals(
            VoiceFocusPolicy.ForegroundAction.CLEAR_PERMANENT_LOSS,
            VoiceFocusPolicy.onForeground(
                hadCallAtBackground = false,
                hasOpenRoom = false,
                permanentFocusLost = true,
                otherMusicActive = false,
            ),
        )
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
    fun leaderboardParserAndDynamicRankingMatchServerWire() {
        val payload = JSONObject(
            """
            {
              "success": true,
              "scope": "human",
              "avatarUrls": { "ann": "/avatar/ann?v=123" },
              "leaderboard": [
                {
                  "username": "Population",
                  "isPopulation": true,
                  "gamesPlayed": 20,
                  "winRate": 50.0,
                  "pointsPerGame": 310.5,
                  "bidsPerGame": 33.2,
                  "tricksPerBid": 1.05,
                  "setRate": 18.4,
                  "drag": 22.0,
                  "faultsPerGame": 0.4,
                  "avgHSI": 100.0
                },
                {
                  "username": "ann",
                  "profilePic": 7,
                  "gamesPlayed": 30,
                  "winRate": 63.3,
                  "pointsPerGame": 362.0,
                  "bidsPerGame": 35.5,
                  "tricksPerBid": 1.02,
                  "setRate": 12.0,
                  "drag": 14.5,
                  "faultsPerGame": 0.2,
                  "avgHSI": 104.2
                },
                {
                  "username": "bo",
                  "profilePic": 3,
                  "gamesPlayed": 15,
                  "winRate": 40.0,
                  "pointsPerGame": 280.0,
                  "bidsPerGame": 30.0,
                  "tricksPerBid": 1.11,
                  "setRate": 25.0,
                  "drag": 31.0,
                  "faultsPerGame": 0.6,
                  "avgHSI": 96.5
                }
              ]
            }
            """.trimIndent()
        )
        val rows = SocketParsers.parseLeaderboardResponse(payload)!!
        assertEquals(3, rows.size)
        val ranked = LeaderboardRow.sortAndRank(rows, LeaderboardColumn.POINTS_PER_GAME, ascending = false)
        assertEquals(1, ranked[0].first)
        assertEquals("ann", ranked[0].second.username)
        assertEquals("/avatar/ann?v=123", ranked[0].second.avatarUrl)
        assertEquals(362.0, ranked[0].second.pointsPerGame, 0.01)
        assertNull("Population row is unranked", ranked[1].first)
        assertEquals("Population", ranked[1].second.username)
        assertEquals(2, ranked[2].first)
        assertEquals("bo", ranked[2].second.username)
    }

    @Test
    fun recordsAndSuperlativesParserMatchesServerWire() {
        val payload = JSONObject(
            """
            {
              "success": true,
              "totalGames": 42,
              "periodGames": { "allTime": 42, "thisYear": 20, "thisMonth": 5 },
              "records": {
                "allTime": {
                  "highestScore": { "score": 520, "players": ["ann", "bo"] },
                  "lowestScore": { "score": -80, "players": ["cat", "dan"] },
                  "biggestWin": {
                    "margin": 290,
                    "winnerScore": 410,
                    "loserScore": 120,
                    "winnerPlayers": ["ann", "bo"],
                    "loserPlayers": ["cat", "dan"]
                  },
                  "mostBags": { "bags": 14, "players": ["ann", "bo"] },
                  "leastBags": { "bags": 0, "players": ["cat", "dan"] },
                  "superlatives": [
                    { "id": "bagBoy", "title": "Bag Boy", "names": ["ann", "bo"], "detail": "2.4 bags a game" }
                  ]
                },
                "thisYear": null,
                "thisMonth": null
              }
            }
            """.trimIndent()
        )
        val periods = SocketParsers.parseRecordsResponse(payload)
        val allTime = periods.first { it.periodKey == "allTime" }
        assertEquals(42, allTime.gamesCount)
        assertEquals(5, allTime.entries.size)
        assertEquals("ann & bo", allTime.entries[0].holder)
        assertEquals("520 pts", allTime.entries[0].value)
        assertEquals("290 pt margin", allTime.entries[2].value)
        assertEquals("410 - 120", allTime.entries[2].holder)
        assertEquals("W: ann & bo", allTime.entries[2].detail)
        assertEquals(listOf("L: cat & dan"), allTime.entries[2].extraLines)
        assertEquals("14 bags", allTime.entries[3].value)
        assertEquals("0 bags", allTime.entries[4].value)
        assertEquals(1, allTime.superlatives.size)
        assertEquals("Bag Boy", allTime.superlatives[0].label)
        assertEquals("ann, bo", allTime.superlatives[0].holder)
        assertEquals("2.4 bags a game", allTime.superlatives[0].detail)
    }

    @Test
    fun profileStatsAndTournamentHistoryParserMatchServerWire() {
        val payload = JSONObject(
            """
            {
              "success": true,
              "scope": "human",
              "avatarUrl": "/avatar/ann?v=99",
              "profile": {
                "username": "ann",
                "profilePic": 12,
                "stats": {
                  "gamesPlayed": 10,
                  "wins": 7,
                  "losses": 3,
                  "totalPoints": 3450,
                  "totalTricksBid": 320,
                  "totalTricksTaken": 336,
                  "totalHands": 130,
                  "totalSets": 13,
                  "totalSetPoints": 180,
                  "totalFaults": 5,
                  "totalHSI": 13260
                },
                "tournaments": {
                  "played": 4,
                  "won": 2,
                  "recent": [
                    {
                      "id": "t1",
                      "name": "Sunday Cup",
                      "completedAt": "2026-11-25T20:00:00.000Z",
                      "totalRounds": 3,
                      "players": 6,
                      "place": 2,
                      "won": false,
                      "winners": ["bo"],
                      "cutWinner": "ann"
                    }
                  ]
                },
                "cutForABuck": { "wins": 2, "played": 4 }
              }
            }
            """.trimIndent()
        )
        val profile = SocketParsers.parseProfileData(payload)!!
        val cellMap = profile.stats.cells.associate { it.id to it.value }
        assertEquals(12, cellMap.size)
        assertEquals("10", cellMap["gamesPlayed"])
        assertEquals("7", cellMap["wins"])
        assertEquals("3", cellMap["losses"])
        assertEquals("70.0%", cellMap["winRate"])
        assertEquals("345.0", cellMap["pointsPerGame"])
        assertEquals("32.0", cellMap["bidsPerGame"])
        assertEquals("33.6", cellMap["tricksPerGame"])
        assertEquals("1.05", cellMap["tricksPerBid"])
        assertEquals("10.0%", cellMap["setRate"])
        assertEquals("18.0", cellMap["drag"])
        assertEquals("0.50", cellMap["faultsPerGame"])
        assertEquals("102.0", cellMap["hsi"])

        val t = profile.tournaments!!
        assertEquals("2 of 4", t.cutStat)
        assertEquals("2nd of 6", t.recent[0].resultLabel())
        assertEquals("Won cut for a buck", t.recent[0].cutLine("ann"))
    }

    @Test
    fun cutWireStateParsesDrawnArrayStageAndCandidates() {
        val cutJson = JSONObject(
            """
            {
              "stage": "drawing",
              "inMs": 9000,
              "round": 2,
              "candidates": ["ann", "bo", "cat"],
              "participants": ["ann", "bo", "cat"],
              "alive": ["ann", "bo"],
              "out": [{ "username": "cat", "round": 1, "left": false }],
              "table": [{ "username": "ann", "cards": [{ "suit": "spades", "rank": "K" }] }],
              "drawn": [{ "username": "ann", "slot": 17, "auto": false }],
              "lastReveal": {
                "round": 1,
                "draws": [
                  { "username": "ann", "slot": 3, "card": { "suit": "spades", "rank": "K" } },
                  { "username": "cat", "slot": 5, "card": { "suit": "clubs", "rank": "2" } }
                ],
                "eliminated": ["cat"],
                "redraw": false
              },
              "deckCount": 51
            }
            """.trimIndent()
        )
        val cut = SocketParsers.parseCutWireState(cutJson, nowElapsedMs = 1_000L)
        assertEquals(CutStage.DRAWING, cut.stage)
        assertEquals(mapOf("ann" to 17), cut.drawnSlotsByUser)
        assertEquals(1, cut.eliminatedRounds["cat"])
        assertEquals(1, cut.historyByUser["ann"]?.size)
        // Rejoining during DRAWING round >= 2 must NOT show round 1's lastReveal as current-round cards (`state-3`)
        assertTrue("revealedDraws must be empty during DRAWING", cut.revealedDraws.isEmpty())
        assertTrue("eliminatedThisRound must be empty during DRAWING", cut.eliminatedThisRound.isEmpty())
        assertEquals(50, cut.deckLeft)
        assertFalse(cut.canDraw("ann", isSpectator = false))
        assertTrue(cut.canDraw("bo", isSpectator = false))
        assertFalse(17 in cut.freeSlots)
    }

    @Test
    fun adminParsersHandleResetTokenPlanHashAndTombstones() {
        val link = AdminParsers.parseResetLink(
            JSONObject().put("ok", true).put("username", "ann").put("token", "secret123"),
            fallbackUser = "ann",
            origin = "https://babonline.io",
        )
        assertNotNull(link)
        assertEquals("https://babonline.io/reset#secret123", link!!.url)

        val players = AdminParsers.parsePlayers(
            JSONArray().put(
                JSONObject().put("username", "oldann").put("mergedInto", "ann").put("renamed", true)
            )
        )
        assertEquals(1, players.size)
        assertTrue(players[0].isTombstone)
        assertTrue(players[0].renamed)

        val plan = AdminParsers.parseMergePlan(
            JSONObject()
                .put("ok", true)
                .put("planHash", "a".repeat(64))
                .put("plan", JSONObject().put("target", "ann").put("sources", JSONArray().put("ann2")).put("changeCount", 4))
        )
        assertNotNull(plan)
        assertEquals("a".repeat(64), plan!!.planHash)
        assertEquals(4, plan.changeCount)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun iceServerStoreConcurrentWaitersDoNotHangOnTimeout() = runTest {
        var reqCount = 0
        val store = IceServerStore(
            scope = this,
            emitRequest = { reqCount++ },
            onServersRefreshed = {},
            clockMs = { 1_000_000L },
        )
        val d1 = async { store.ensure("alice") }
        val d2 = async { store.ensure("alice") }
        advanceTimeBy(IceServerStore.FETCH_TIMEOUT_MS + 1_000L)
        val s1 = d1.await()
        val s2 = d2.await()
        assertEquals(1, reqCount)
        assertEquals(2, s1.size)
        assertEquals(2, s2.size)
    }
}
