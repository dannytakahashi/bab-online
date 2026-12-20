package com.babonline.android.model

import com.babonline.android.contract.SocketEvents
import com.babonline.android.store.GameHistoryListPhase
import com.babonline.android.store.GameHistoryStore
import kotlinx.serialization.json.JsonPrimitive
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.Locale
import java.util.TimeZone

class GameHistoryAndScorecardTest {
    private fun cardJson(suit: String, rank: String) = JSONObject().put("suit", suit).put("rank", rank)

    private fun sampleDetailJson(gameId: String = "g1", position: Int? = 2): JSONObject {
        val row1 = JSONObject()
            .put("handNo", 1)
            .put("handSize", 2)
            .put("trump", cardJson("hearts", "K"))
            .put("dealer", 1)
            .put("bids", JSONArray(listOf("1", "1", "0", "B")))
            .put("took", JSONArray(listOf(2, 0, 0, 0)))
            .put("points", JSONArray(listOf(11, -40)))
            .put("scores", JSONArray(listOf(11, -40)))
            .put("faults", JSONArray(listOf(4)))
            .put("set", JSONArray(listOf(false, true)))

        val trick1 = JSONObject()
            .put("lead", 2)
            .put("winner", 1)
            .put(
                "cards",
                JSONArray(
                    listOf(
                        cardJson("spades", "A"),
                        cardJson("spades", "9"),
                        cardJson("spades", "4"),
                        cardJson("spades", "K"),
                    ),
                ),
            )
            .put("auto", JSONArray(listOf(3)))

        val trick2 = JSONObject()
            .put("lead", 1)
            .put("winner", 1)
            .put(
                "cards",
                JSONArray(
                    listOf(
                        cardJson("hearts", "Q"),
                        cardJson("clubs", "3"),
                        cardJson("joker", "LO"),
                        cardJson("diamonds", "2"),
                    ),
                ),
            )

        val hand1 = JSONObject()
            .put("handNo", 1)
            .put("tricks", JSONArray(listOf(trick1, trick2)))
            .put("botBids", JSONArray(listOf(3)))
            .put("timeoutBids", JSONArray(listOf(2)))
            .put(
                "redeals",
                JSONArray(
                    listOf(
                        JSONObject().put("bids", JSONArray(listOf("0", "0", "0", "0"))),
                    ),
                ),
            )

        return JSONObject().apply {
            put("gameId", gameId)
            put("completedAt", 1764244800000L) // Nov 27, 2025 UTC
            put("names", JSONArray(listOf("Ann", "Bo", "🤖 Cy", "Dan")))
            if (position != null) put("position", position)
            put("scores", JSONArray(listOf(11, -40)))
            put("scorecard", JSONArray(listOf(row1)))
            put("hands", JSONArray(listOf(hand1)))
        }
    }

    @Test
    fun ledgerScorecardRotatesColumnsToViewerAndHighlightsRoles() {
        val row = ScorecardHand(
            handNo = 2,
            handSize = 4,
            trump = Card(Suit.DIAMONDS, Rank.SEVEN),
            dealer = 3,
            bids = listOf("2", "1", "0", "B").map { JsonPrimitive(it) },
            took = listOf(3, 1, 0, 0),
            points = listOf(21, -80),
            scores = listOf(51, -40),
            faults = listOf(4),
            set = listOf(false, true),
        )
        val model = ScorecardLedger.buildModel(
            rows = listOf(row),
            solo = false,
            me = 2,
            nameOf = { pos -> listOf("Ann", "Bo", "🤖 Cy", "Dan")[pos - 1] },
        )
        // Viewer is seat 2 -> order is [2, 4, 3, 1]
        assertEquals(listOf(2, 4, 3, 1), model.players.map { it.position })
        assertEquals(listOf(2, 1), model.scoreColumns.map { it.colour })
        assertEquals("Cy", model.rows.first().dealer)
        val cells = model.rows.first().cells
        // Seat 4 bid B and team2 was set -> BORE_SET
        assertEquals(ScorecardLedger.Role.BORE_SET, cells.first { it.position == 4 }.role)
        // Seat 1 bid 2 took 3 -> extra = true (gold took)
        val s1 = cells.first { it.position == 1 }
        assertTrue(s1.extra)
        assertEquals(ScorecardLedger.Ink.GOLD, s1.tookInk)
        // Hand 2 shows delta
        val scores = model.rows.first().scores!!
        assertTrue(scores.all { it.showDelta })
        assertEquals("\u221280", ScorecardLedger.signed(scores[0].delta))
        assertEquals("\u221240", ScorecardLedger.scoreText(scores[0].total))
    }

    @Test
    fun gameHistoryParsesDetailBuildsSheetAndHandReplay() {
        val detail = GameHistory.parseDetail(sampleDetailJson(position = 2))
        assertNotNull(detail)
        detail!!

        // Viewer is seat 2 (team 2: -40 vs team 1: 11 -> Lost)
        val row = GameHistory.listRow(detail.game, Locale.US, TimeZone.getTimeZone("UTC"))
        assertEquals(GameHistory.Result.LOST, row.result)
        assertEquals(-40, row.mine)
        assertEquals(11, row.theirs)
        assertEquals("Dan", row.partner)
        assertEquals(listOf("🤖 Cy", "Ann"), row.opponents)

        val sheet = GameHistory.sheet(detail)
        assertEquals(1, sheet.redeals[1]?.size)
        assertEquals(0, sheet.indexByHandNo[1])

        val hand = GameHistory.hand(detail, 0)!!
        assertEquals("Hand 1 of 1", hand.place)
        assertEquals("Ann", hand.dealer)
        assertEquals(2, hand.tricks.size)
        assertEquals("", hand.tricks[0].note)
        assertEquals("Trump broken", hand.tricks[1].note)
        assertEquals(1, hand.faults.size)
        assertTrue(hand.faults[0].contains("Dan"))

        // Check dealt hand sorting (jokers first, then trump, then others high-to-low)
        val cy = hand.players.first { it.position == 3 }
        assertEquals(GameHistory.By.BOT, cy.by)
        assertEquals("LO\u2605", cy.dealt.first().text)
    }

    private fun coachOf(coach: Any?, position: Int? = 2): List<GameHistory.CoachMove>? =
        GameHistory.parseDetail(sampleDetailJson(position = position).put("coach", coach))!!.coach

    private fun coachMove(handNo: Any = 1, cost: Any = 23) = JSONObject().put("handNo", handNo).put("cost", cost)

    @Test
    fun coachPairsTheViewersMovesWithWhatTheMaryBotDoes() {
        val sent = JSONArray()
            .put(coachMove().put("trick", 2).put("card", cardJson("joker", "HI")))
            .put(coachMove(cost = 9).put("trick", 1).put("card", cardJson("spades", "J")))
            .put(coachMove(cost = 4).put("bid", "2B"))
        val detail = GameHistory.parseDetail(sampleDetailJson(position = 2).put("coach", sent))!!
        val moves = detail.coach!!
        // The game page keeps the order sent
        assertEquals(
            listOf("Hand of 2 \u00B7 Trick 2", "Hand of 2 \u00B7 Trick 1", "Hand of 2 \u00B7 Bid"),
            moves.map { it.place },
        )
        assertEquals(listOf("\u221223%", "\u22129%", "\u22124%"), moves.map { it.costText })
        assertEquals(
            listOf(
                "You played 3\u2663\uFE0E. The Mary bot plays HI\u2605.",
                "You led 9\u2660\uFE0E. The Mary bot leads J\u2660\uFE0E.",
                "You bid 1. The Mary bot bids 2B.",
            ),
            moves.map { "${it.yours.text} ${it.marys.text}" },
        )
        assertEquals(
            listOf(
                "Hand of 2, trick 2. You played the 3 of clubs. The Mary bot plays the high joker. " +
                    "It lowered your team's chance to win by 23 percent.",
                "Hand of 2, trick 1. You led the 9 of spades. The Mary bot leads the jack of spades. " +
                    "It lowered your team's chance to win by 9 percent.",
                "Hand of 2, bid. You bid 1. The Mary bot bids a double bore. " +
                    "It lowered your team's chance to win by 4 percent.",
            ),
            moves.map { it.spoken },
        )
        // The hand page has them in play order
        assertEquals(listOf(null, 1, 2), GameHistory.hand(detail, 0)!!.coach.map { it.trick })
    }

    @Test
    fun coachIsReadLeniently() {
        val good = coachMove().put("bid", "2")
        val bad = listOf(
            "x",
            JSONObject.NULL,
            coachMove(),
            coachMove(handNo = 7).put("bid", "2"),
            coachMove(cost = "9").put("bid", "2"),
            coachMove(cost = 0).put("bid", "2"),
            coachMove().put("bid", 2),
            coachMove().put("bid", "5B"),
            coachMove().put("trick", 0).put("card", cardJson("spades", "J")),
            coachMove().put("trick", 3).put("card", cardJson("spades", "J")),
            coachMove().put("trick", 1),
            coachMove().put("trick", 1).put("card", cardJson("spades", "HI")),
        )
        assertEquals(listOf("You bid 1."), coachOf(JSONArray(bad + good))!!.map { it.yours.text })
        bad.forEach { assertNull("$it", coachOf(JSONArray(listOf(it)))) }

        assertEquals(emptyList<GameHistory.CoachMove>(), coachOf(JSONArray()))
        assertNull(coachOf(null))
        assertNull(coachOf("x"))
        assertNull(coachOf(JSONArray(listOf(good)), position = null))
        assertTrue(GameHistory.hand(GameHistory.parseDetail(sampleDetailJson())!!, 0)!!.coach.isEmpty())
    }

    @Test
    fun gameHistoryStorePaginationTimeoutRateLimitAndRestore() {
        var ready = true
        val sentLists = mutableListOf<Long?>()
        val sentDetails = mutableListOf<String>()
        val scheduled = mutableListOf<() -> Unit>()

        val store = GameHistoryStore(
            sendList = { sentLists.add(it) },
            sendDetail = { sentDetails.add(it) },
            isReady = { ready },
            schedule = { _, block ->
                scheduled.add(block)
                val cancel: () -> Unit = {}
                cancel
            },
            timeoutMs = 10_000L,
        )

        store.open()
        assertEquals(listOf<Long?>(null), sentLists)
        assertEquals(GameHistoryListPhase.Loading, store.state.value.phase)

        // First page arrives with more=true
        val page1 = JSONObject()
            .put("success", true)
            .put("more", true)
            .put(
                "games",
                JSONArray(
                    listOf(
                        JSONObject()
                            .put("gameId", "g2")
                            .put("completedAt", 2000L)
                            .put("names", JSONArray(listOf("A", "B", "C", "D")))
                            .put("position", 1)
                            .put("scores", JSONArray(listOf(100, 50))),
                    ),
                ),
            )
        assertTrue(store.applyListResponse(page1))
        assertEquals(GameHistoryListPhase.Loaded, store.state.value.phase)
        assertEquals(1, store.state.value.games.size)
        assertTrue(store.state.value.more)

        // Request next page -> server rate limit error fails only `moreFailure`
        store.requestMore()
        assertEquals(listOf(null, 2000L), sentLists)
        assertTrue(store.applyServerError(JSONObject().put("handler", SocketEvents.Client.GET_GAME_HISTORY)))
        assertEquals(GameHistoryStore.LIST_FAILED, store.state.value.moreFailure)

        // Detail request when offline -> restores automatically on sessionRestored()
        ready = false
        store.openDetail("g2")
        assertEquals(GameHistoryStore.OFFLINE_DETAIL, store.state.value.detailFailures["g2"])
        ready = true
        store.sessionRestored()
        assertEquals(listOf("g2"), sentDetails)

        // Apply valid detail response
        assertTrue(
            store.applyDetailResponse(
                JSONObject()
                    .put("success", true)
                    .put("gameId", "g2")
                    .put("game", sampleDetailJson("g2", 1)),
            ),
        )
        assertNotNull(store.state.value.details["g2"])
        assertNull(store.state.value.detailFailures["g2"])
    }
}
