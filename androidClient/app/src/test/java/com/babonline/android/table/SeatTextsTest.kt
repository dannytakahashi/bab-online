package com.babonline.android.table

import com.babonline.android.model.GameMode
import com.babonline.android.model.GamePhase
import com.babonline.android.model.PendingSubmission
import com.babonline.android.model.SeatInfo
import com.babonline.android.model.SnapshotStage
import com.babonline.android.model.TableState
import com.babonline.android.model.TeamPair
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SeatTextsTest {
    private val table = TableState(
        gameId = "g",
        mode = GameMode.CLASSIC,
        stage = SnapshotStage.PLAYING,
        phase = GamePhase.PLAYING,
        viewerRole = "seat",
        myPosition = 1,
        currentTurn = 2,
        dealer = 4,
        handSize = 8,
        tricks = TeamPair(team1 = 7, team2 = 1),
        seats = mapOf(
            1 to SeatInfo(1, "ann", bid = "B", tricksWon = 3, hsi = 9.25),
            2 to SeatInfo(2, "bob", bid = "2", tricksWon = 1, cardsInHand = 4),
            3 to SeatInfo(3, "cat", bid = "B", tricksWon = 4),
            4 to SeatInfo(4, "dan", bid = "0", tricksWon = 0, presence = "grace"),
        ),
    )

    @Test
    fun aBoreCountsTheTeamsTricksEverywhere() {
        assertEquals(7, SeatTexts.pips(table, 1)!!.won)
        assertEquals(7, SeatTexts.pips(table, 3)!!.won)
        assertEquals("7 of 8 bore tricks, HSI 9.3", SeatTexts.mySpoken(table, 1))
        assertEquals("cat, 7 of B tricks", SeatTexts.opponentSpoken(table, 3))
    }

    @Test
    fun aNumberCountsTheSeatsOwnTricks() {
        assertEquals(1, SeatTexts.pips(table, 2)!!.won)
        assertEquals("bob, current turn, 1 of 2 tricks, 4 cards", SeatTexts.opponentSpoken(table, 2))
        assertEquals("dan, dealer, 0 of 0 tricks, disconnected", SeatTexts.opponentSpoken(table, 4))
        assertEquals("Your turn. 1 of 2 tricks", SeatTexts.mySpoken(table.copy(myPosition = 2), 2))
    }

    @Test
    fun biddingSpeaksTheBidAndShowsNoPips() {
        val bidding = table.copy(phase = GamePhase.BIDDING)
        assertNull(SeatTexts.pips(bidding, 1))
        assertEquals("bob, current turn, bid 2, 4 cards", SeatTexts.opponentSpoken(bidding, 2))
        assertEquals("Bid B, HSI 9.3", SeatTexts.mySpoken(bidding, 1))
    }

    @Test
    fun aWatchedSeatSpeaksItsOwnHsiAndACardOnItsWay() {
        val watching = table.copy(viewerRole = "spectator", myPosition = null, shoulderPosition = 1, shoulderHsi = 12.0)
        assertEquals("HSI 12.0", SeatTexts.myHsiLabel(watching, 1))
        val sending = table.copy(pending = PendingSubmission(reqId = "r", action = "play", dealSeq = 1, trickNo = 1))
        assertTrue(SeatTexts.mySpoken(sending, 1).startsWith("Your card is on its way. "))
    }

    @Test
    fun getYourBidHasNoTeams() {
        val gyb = table.copy(mode = GameMode.GYB)
        assertEquals(3, SeatTexts.teamTricksWon(gyb, 1))
        assertEquals("bob, current turn, 1 of 2 tricks, 4 cards", SeatTexts.opponentSpoken(gyb, 2))
    }
}
