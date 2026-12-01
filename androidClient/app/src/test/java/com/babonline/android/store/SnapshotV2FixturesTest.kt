package com.babonline.android.store

import com.babonline.android.model.BabJson
import com.babonline.android.model.GameMode
import com.babonline.android.model.SnapshotStage
import com.babonline.android.model.TableSnapshot
import com.babonline.android.model.TableState
import com.babonline.android.network.SocketParsers
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class SnapshotV2FixturesTest {
    private fun locateFixturesDir(): File {
        val candidates = listOf(
            File("../contract/fixtures/v2"),
            File("../../contract/fixtures/v2"),
            File("../../../contract/fixtures/v2"),
        )
        return candidates.firstOrNull { it.isDirectory }
            ?: error("Could not locate contract/fixtures/v2")
    }

    @Test
    fun decodesAndReducesAllSnapshotV2FixturesWithFullFieldVerification() {
        val dir = locateFixturesDir()
        val files = dir.listFiles { f -> f.extension == "json" && f.name != "index.json" }
            ?.sortedBy { it.name }
            .orEmpty()
        assertTrue("Expected >= 14 snapshot v2 fixtures, found ${files.size}", files.size >= 14)

        for (file in files) {
            val wrapper = JSONObject(file.readText())
            val snapshotJson = wrapper.getJSONObject("snapshot").toString()
            val decoded = BabJson.decodeFromString<TableSnapshot>(snapshotJson)
            assertTrue("Unsupported snapshot in ${file.name}", decoded.isSupported)
            assertEquals(2, decoded.v)
            assertNotNull("Missing parsedStage in ${file.name}", decoded.parsedStage)

            val gyb = SocketParsers.parseGybOverlay(wrapper.optJSONObject("gyb"))
            val reduced = TableReducer.applySnapshot(TableState(), decoded, gyb = gyb, nowElapsedMs = 10_000L)
            val st = reduced.state

            assertEquals("gameId mismatch in ${file.name}", decoded.gameId, st.gameId)
            assertEquals("stage mismatch in ${file.name}", decoded.parsedStage, st.stage)
            assertEquals("viewerRole mismatch in ${file.name}", decoded.viewer.role, st.viewerRole)
            assertEquals("myPosition mismatch in ${file.name}", decoded.viewer.position, st.myPosition)
            assertEquals("hand count mismatch in ${file.name}", decoded.hand.orEmpty().size, st.hand.size)
            assertEquals("seats count mismatch in ${file.name}", decoded.seats.size, st.seats.size)
            assertEquals("score mismatch in ${file.name}", decoded.score, st.score)
            assertEquals("currentTurn mismatch in ${file.name}", decoded.turn?.position, st.currentTurn)
            assertEquals("trick card count mismatch in ${file.name}", decoded.trick.cards.size, st.currentTrick.size)
            for (seat in decoded.seats) {
                val mapped = st.seats[seat.position]
                assertNotNull("Seat ${seat.position} missing in ${file.name}", mapped)
                assertEquals("Seat username mismatch in ${file.name}", seat.username, mapped!!.username)
            }
            if (gyb != null) {
                assertEquals(GameMode.GYB, st.mode)
                assertEquals("GYB scores mismatch in ${file.name}", gyb.scores, st.gybScores)
                assertEquals("GYB made mismatch in ${file.name}", gyb.made, st.gybMade)
                gyb.trickHistory?.let { hist ->
                    assertEquals("GYB trickHistory mismatch in ${file.name}", hist.size, st.trickHistory.size)
                }
            }
        }
    }

    @Test
    fun gybSnapshotOverlayParsesAndReducesIntoGybTableState() {
        val snapJson = """
            {
              "v": 2,
              "gameId": "gyb-1",
              "seq": 12,
              "stage": "BIDDING",
              "viewer": { "role": "seat", "position": 3, "canAct": true },
              "hand": [
                { "suit": "spades", "rank": "A" },
                { "suit": "hearts", "rank": "K" },
                { "suit": "clubs", "rank": "Q" },
                { "suit": "diamonds", "rank": "J" },
                { "suit": "spades", "rank": "10" }
              ],
              "deal": { "handNo": 1, "handSize": 5, "dealer": 3, "bidder": 1, "dealSeq": 1 },
              "turn": { "position": 3, "action": "bid" },
              "bids": { "byPosition": ["2", "1", null], "order": [1, 2, 3] },
              "seats": [
                { "position": 1, "username": "Alice", "ownerUsername": "Alice", "controller": "human", "presence": "connected", "cardsInHand": 5 },
                { "position": 2, "username": "Bob", "ownerUsername": "Bob", "controller": "human", "presence": "connected", "cardsInHand": 5 },
                { "position": 3, "username": "Cara", "ownerUsername": "Cara", "controller": "human", "presence": "connected", "cardsInHand": 5 }
              ]
            }
        """.trimIndent()
        val gybJson = JSONObject(
            """
            {
              "scores": [12, 11, 5],
              "made": [1, 1, 1],
              "hands": 5,
              "forbidden": { "position": 3, "bid": 2 },
              "trickHistory": [
                { "winner": 1, "lead": 1, "cards": [
                  { "suit": "spades", "rank": "A" },
                  { "suit": "spades", "rank": "K" },
                  { "suit": "spades", "rank": "Q" }
                ] }
              ]
            }
            """.trimIndent()
        )
        val snap = BabJson.decodeFromString<TableSnapshot>(snapJson)
        val gyb = SocketParsers.parseGybOverlay(gybJson)
        assertNotNull(gyb)
        val st = TableReducer.applySnapshot(TableState(), snap, gyb = gyb).state
        assertEquals(GameMode.GYB, st.mode)
        assertEquals(listOf(12, 11, 5), st.gybScores)
        assertEquals(listOf(1, 1, 1), st.gybMade)
        assertEquals(3, st.gybForbidden?.position)
        assertEquals(2, st.gybForbidden?.bid)
        assertEquals(1, st.trickHistory.size)
        assertEquals(5, st.hand.size)
    }

    @Test
    fun drawSnapshotAllowsNullEntrantAndDrawnUsernames() {
        val json = """
            {
              "v": 2,
              "gameId": "g-null-names",
              "seq": 3,
              "stage": "DRAWING",
              "viewer": { "role": "entrant", "canAct": true },
              "entrants": [
                { "username": null, "isBot": false, "presence": "connected", "hasDrawn": true }
              ],
              "draw": {
                "deckRemaining": 53,
                "viewerDrawOrder": 0,
                "drawn": [
                  { "drawOrder": 0, "username": null, "isBot": false, "card": { "suit": "spades", "rank": "A" } }
                ]
              }
            }
        """.trimIndent()
        val snap = BabJson.decodeFromString<TableSnapshot>(json)
        assertTrue(snap.isSupported)
        assertEquals(SnapshotStage.DRAWING, snap.parsedStage)
        val reduced = TableReducer.applySnapshot(TableState(), snap).state
        assertEquals(1, reduced.draw.drawn.size)
        assertEquals("", reduced.draw.drawn.first().username)
    }

    @Test
    fun partialLogPreservationAcrossSameGameSnapshot() {
        val dir = locateFixturesDir()
        val file = File(dir, "action-rejected.json")
        val snapshotJson = JSONObject(file.readText()).getJSONObject("snapshot").toString()
        val snap = BabJson.decodeFromString<TableSnapshot>(snapshotJson)

        val initial = TableReducer.applySnapshot(TableState(), snap).state
        val withLog = TableReducer.onGameLogEntry(initial, "Existing log line", "system", null, null, null, logOpen = false).state
        assertEquals(1, withLog.log.size)

        // Applying partial=["log"] snapshot on SAME game must preserve existing log
        val afterPartial = TableReducer.applySnapshot(withLog, snap).state
        assertEquals(1, afterPartial.log.size)
        assertEquals("Existing log line", afterPartial.log.first().message)
    }
}
