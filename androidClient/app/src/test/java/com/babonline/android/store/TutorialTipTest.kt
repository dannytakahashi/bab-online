package com.babonline.android.store

import com.babonline.android.model.AssistHint
import com.babonline.android.model.Card
import com.babonline.android.model.GameEndData
import com.babonline.android.model.GameMode
import com.babonline.android.model.GamePhase
import com.babonline.android.model.Rank
import com.babonline.android.model.SeatInfo
import com.babonline.android.model.SnapshotStage
import com.babonline.android.model.Suit
import com.babonline.android.model.TableState
import com.babonline.android.model.TeamPair
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TutorialTipTest {
    private val tip = AssistHint(
        source = "tutorial", kind = "tip", tipId = "T.handScore1", headline = "Hand score", reasons = listOf("You made your bid."),
    )
    private val table = TableState(
        gameId = "g",
        mode = GameMode.CLASSIC,
        stage = SnapshotStage.PLAYING,
        phase = GamePhase.PLAYING,
        viewerRole = "seat",
        myPosition = 1,
        currentTurn = 1,
        seats = (1..4).associateWith { SeatInfo(it, "p$it") },
    )
    private val card = Card(Suit.HEARTS, Rank.ACE)

    private fun deal(state: TableState, gameId: String = "g") = TableReducer.onGameStart(
        state, gameId, listOf(card), Card(Suit.SPADES, Rank.TWO), 0, 0, 1, 1, 10, emptyMap(), emptyList(), null, null,
    ).state

    @Test
    fun aHandScoreTipOutlivesTheDealAndEndsWithMyBidOrCard() {
        val up = TableReducer.onTutorialTip(table, tip).state
        val dealt = deal(up)
        assertEquals(tip, dealt.activeTip)
        val others = TableReducer.onBidReceived(dealt, 2, "3", null).state
        assertEquals(tip, others.activeTip)
        val done = TableReducer.onDoneBidding(others, listOf("1", "3", "1", "1"), 1, TeamPair(2, 4), TeamPair(1, 1), null).state
        assertEquals(tip, done.activeTip)
        assertEquals(tip, TableReducer.onDestroyHands(dealt).state.activeTip)
        assertNull(TableReducer.onBidReceived(dealt, 1, "3", null).state.activeTip)
        assertNull(TableReducer.onCardPlayed(done, card, 1, false).state.activeTip)
    }

    @Test
    fun aTipEndsWithItsGame() {
        val up = TableReducer.onTutorialTip(table, tip).state
        assertNull(deal(up, gameId = "h").activeTip)
        assertNull(TableReducer.onGameEnd(up, GameEndData(score = TeamPair(1, 2))).state.activeTip)
    }

    @Test
    fun everyTipIsLoggedOnceAndOnlyTheFirstSaysItIsPrivate() {
        val one = TableReducer.onTutorialTip(table, tip).state
        assertEquals(listOf("Tutorial: You made your bid. (only you see this)"), one.log.map { it.message })
        val again = TableReducer.onTutorialTip(one, tip).state
        assertEquals(1, again.log.size)
        val two = TableReducer.onTutorialTip(again, tip.copy(tipId = "T.lead", headline = "Leading", reasons = emptyList())).state
        assertEquals("Tutorial: Leading", two.log.last().message)
        assertEquals("hint", two.log.last().type)
        assertEquals("Leading", two.activeTip?.headline)
    }

    @Test
    fun awayFromTheHandItIsOnlyTheLine() {
        for (state in listOf(table.copy(phase = GamePhase.ENDED), table.copy(phase = GamePhase.DRAWING), table.copy(viewerRole = "lazyWatcher"))) {
            val next = TableReducer.onTutorialTip(state, tip).state
            assertNull(next.activeTip)
            assertEquals(1, next.log.size)
        }
    }

    @Test
    fun aWatchedSeatsTipIsTheCardOnly() {
        val next = TableReducer.onTutorialTip(table.copy(viewerRole = "spectator"), tip.copy(watchedPosition = 2)).state
        assertEquals(2, next.activeTip?.watchedPosition)
        assertEquals(0, next.log.size)
    }
}
