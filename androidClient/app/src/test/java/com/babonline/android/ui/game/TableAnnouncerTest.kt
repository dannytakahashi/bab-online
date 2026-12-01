package com.babonline.android.ui.game

import com.babonline.android.model.GameMode
import com.babonline.android.model.GamePhase
import com.babonline.android.model.SeatInfo
import com.babonline.android.model.SnapshotStage
import com.babonline.android.model.TableLogEntry
import com.babonline.android.model.TableState
import com.babonline.android.model.TeamPair
import com.babonline.android.store.TableReducer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TableAnnouncerTest {
    private var nextId = 1L
    private fun line(message: String, type: String) = TableLogEntry(id = nextId++, message = message, type = type)

    private val start = TableState(
        gameId = "g",
        mode = GameMode.CLASSIC,
        stage = SnapshotStage.PLAYING,
        phase = GamePhase.PLAYING,
        viewerRole = "seat",
        myPosition = 1,
        currentTurn = 2,
        seats = (1..4).associateWith { SeatInfo(it, "p$it", ownerUsername = "p$it") },
        log = listOf(TableLogEntry(id = 1000, message = "Hand 12", type = "system")),
    )

    private fun TableState.plus(vararg lines: TableLogEntry) = copy(log = log + lines)
    private fun TableAnnouncer.say(table: TableState): String? =
        if (update(table)) take().removeSuffix(TableAnnouncer.ZERO_WIDTH_SPACE) else null

    private fun joined(table: TableState = start) = TableAnnouncer().also { it.say(table) }

    @Test
    fun joiningMidGameReadsOnlyTheTurn() {
        val old = start.plus(line("Bob bid 3", "bid"), line("Bob won the trick (1-0)", "trick"))
        assertEquals(null, TableAnnouncer().say(old))
        assertEquals("Your turn to play", TableAnnouncer().say(old.copy(currentTurn = 1)))
        // The table first comes without a log (joining), then with all of it
        val announcer = TableAnnouncer()
        assertEquals(null, announcer.say(start.copy(log = emptyList())))
        assertEquals(null, announcer.say(old))
        assertEquals("Bob bid 4", announcer.say(old.plus(line("Bob bid 4", "bid"))))
    }

    @Test
    fun aResyncsLogIsNotReadAgain() {
        val announcer = joined()
        assertEquals(null, announcer.say(start.copy(log = listOf(line("Bob bid 3", "bid"), line("Cat bid 2", "bid")))))
    }

    @Test
    fun everyLineOfOneFrameIsSpokenOnceAndChatIsNot() {
        val announcer = joined()
        val t = start.plus(line("Bob bid 3", "bid"), line("hello", "chat"), line("Cat bid 2", "bid"))
        assertEquals("Bob bid 3. Cat bid 2", announcer.say(t))
        assertEquals(null, announcer.say(t))
    }

    @Test
    fun equalLinesInARowAreDifferentTexts() {
        val announcer = joined()
        var t = start
        val texts = (1..4).map {
            t = t.plus(line("Bob bid 0", "bid"))
            assertTrue(announcer.update(t))
            announcer.take()
        }
        texts.zipWithNext { a, b -> assertNotEquals(a, b) }
        assertTrue(texts.all { it.removeSuffix(TableAnnouncer.ZERO_WIDTH_SPACE) == "Bob bid 0" })
    }

    @Test
    fun aWonTrickIsSpokenWithMyTurn() {
        val announcer = joined()
        val won = TableReducer.onTrickComplete(start.copy(currentTurn = null), winner = 1).state
        assertEquals("p1 won the trick (1-0). Your turn to play", announcer.say(TableReducer.onUpdateTurn(won, 1).state))
        // The trick and the turn in two states close together: still one text
        val second = joined()
        assertTrue(second.update(won))
        assertTrue(second.update(TableReducer.onUpdateTurn(won, 1).state))
        assertEquals("p1 won the trick (1-0). Your turn to play", second.take().removeSuffix(TableAnnouncer.ZERO_WIDTH_SPACE))
    }

    @Test
    fun playingACardDoesNotReadTheLastTrickAgain() {
        val announcer = joined()
        val t = start.plus(line("Bob won the trick (0-1)", "trick"))
        announcer.say(t)
        assertEquals("Your turn to play", announcer.say(t.copy(currentTurn = 1)))
        assertEquals(null, announcer.say(t.copy(currentTurn = 2)))
        assertEquals("Your turn to play", announcer.say(t.copy(currentTurn = 1, trickNumber = 2)))
        // My next turn is said even when the state between was never drawn
        assertEquals("Your turn to play", announcer.say(t.copy(currentTurn = 1, trickNumber = 3)))
    }

    @Test
    fun scoreLinesAreSpokenTogether() {
        val announcer = joined()
        val done = TableReducer.onHandComplete(start, TeamPair(60, 30), 7, 5, null, null, null).state
        val text = announcer.say(done)!!
        assertTrue(text, text.startsWith("HAND COMPLETE. p1/p3: "))
        assertTrue(text, "p2/p4: " in text)
    }

    @Test
    fun noTurnPromptOnceTheTableIsCovered() {
        assertEquals(null, TableAnnouncer.turnPrompt(start.copy(currentTurn = 1, unreadableReason = "x")))
        assertEquals(null, TableAnnouncer.turnPrompt(start.copy(currentTurn = 1, phase = GamePhase.ENDED)))
        assertFalse(joined().update(start))
    }

    @Test
    fun myTurnToBidIsSpokenInEveryDeal() {
        val bidding = start.copy(stage = SnapshotStage.BIDDING, phase = GamePhase.BIDDING, currentTurn = 1)
        val announcer = joined(bidding.copy(currentTurn = 4))
        assertEquals("Your turn to bid", announcer.say(bidding))
        assertEquals("Your turn to bid", announcer.say(bidding.copy(dealSeq = bidding.dealSeq + 1)))
    }

    @Test
    fun anotherGameStartsOver() {
        val late = joined()
        assertTrue(late.update(start.plus(line("Bob bid 3", "bid"))))
        assertFalse(late.update(start.copy(gameId = "h")))
        val mine = joined(start.copy(currentTurn = 1))
        assertEquals("Your turn to play", mine.say(start.copy(gameId = "h", currentTurn = 1)))
        val announcer = joined()
        assertEquals(null, announcer.say(start.copy(gameId = "h", log = listOf(line("Bob bid 3", "bid")))))
    }
}
