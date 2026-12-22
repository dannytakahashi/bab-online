package com.babonline.android.table

import com.babonline.android.model.Card
import com.babonline.android.model.GameMode
import com.babonline.android.model.GamePhase
import com.babonline.android.model.Rank
import com.babonline.android.model.SeatInfo
import com.babonline.android.model.SnapshotTrickHistoryEntry
import com.babonline.android.model.Suit
import com.babonline.android.model.TableState
import com.babonline.android.model.TeamPair
import com.babonline.android.rules.PlayedCardEntry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TrickReviewTest {
    private val classicSeats = mapOf(
        1 to SeatInfo(1, "ivy", ownerUsername = "ivy", tricksWon = 1),
        2 to SeatInfo(2, "kim", ownerUsername = "kim", tricksWon = 0),
        3 to SeatInfo(3, "hal", ownerUsername = "hal", tricksWon = 1),
        4 to SeatInfo(4, "jon", ownerUsername = "jon", tricksWon = 1),
    )

    private val trick1 = SnapshotTrickHistoryEntry(
        winner = 1,
        lead = 1,
        cards = listOf(
            Card(Suit.CLUBS, Rank.ACE),
            Card(Suit.CLUBS, Rank.FOUR),
            Card(Suit.CLUBS, Rank.SIX),
            Card(Suit.CLUBS, Rank.QUEEN),
        ),
    )
    private val trick2 = SnapshotTrickHistoryEntry(
        winner = 4,
        lead = 1,
        cards = listOf(
            Card(Suit.HEARTS, Rank.THREE),
            Card(Suit.HEARTS, Rank.SEVEN),
            Card(Suit.HEARTS, Rank.NINE),
            Card(Suit.HEARTS, Rank.KING),
        ),
    )
    private val trick3 = SnapshotTrickHistoryEntry(
        winner = 3,
        lead = 4,
        cards = listOf(
            Card(Suit.DIAMONDS, Rank.TWO),
            Card(Suit.DIAMONDS, Rank.FOUR),
            Card(Suit.DIAMONDS, Rank.TEN),
            Card(Suit.DIAMONDS, Rank.JACK),
        ),
    )

    private fun classicTable(
        viewerRole: String = "seat",
        myPosition: Int? = 1,
        shoulderPosition: Int? = null,
        phase: GamePhase = GamePhase.PLAYING,
        tricks: TeamPair = TeamPair(team1 = 2, team2 = 1),
        history: List<SnapshotTrickHistoryEntry> = listOf(trick1, trick2, trick3),
        seats: Map<Int, SeatInfo> = classicSeats,
    ) = TableState(
        gameId = "g1",
        mode = GameMode.CLASSIC,
        phase = phase,
        viewerRole = viewerRole,
        myPosition = myPosition,
        shoulderPosition = shoulderPosition,
        seats = seats,
        tricks = tricks,
        teamBids = TeamPair(team1 = 3, team2 = 2),
        trickHistory = history,
    )

    private fun gybTable(
        viewerRole: String = "seat",
        myPosition: Int? = 1,
        shoulderPosition: Int? = null,
        phase: GamePhase = GamePhase.PLAYING,
    ): TableState {
        val seats = mapOf(
            1 to SeatInfo(1, "ivy", ownerUsername = "ivy", bid = "2", tricksWon = 1),
            2 to SeatInfo(2, "kim", ownerUsername = "kim", bid = "2", tricksWon = 1),
            3 to SeatInfo(3, "hal", ownerUsername = "hal", bid = "1", tricksWon = 1),
        )
        val t1 = SnapshotTrickHistoryEntry(
            winner = 2,
            lead = 1,
            cards = listOf(Card(Suit.SPADES, Rank.FOUR), Card(Suit.SPADES, Rank.ACE), Card(Suit.SPADES, Rank.SEVEN)),
        )
        val t2 = SnapshotTrickHistoryEntry(
            winner = 1,
            lead = 2,
            cards = listOf(Card(Suit.HEARTS, Rank.TWO), Card(Suit.HEARTS, Rank.FIVE), Card(Suit.HEARTS, Rank.KING)),
        )
        val t3 = SnapshotTrickHistoryEntry(
            winner = 3,
            lead = 1,
            cards = listOf(Card(Suit.CLUBS, Rank.NINE), Card(Suit.CLUBS, Rank.TEN), Card(Suit.JOKER, Rank.HI)),
        )
        return TableState(
            gameId = "gyb1",
            mode = GameMode.GYB,
            phase = phase,
            viewerRole = viewerRole,
            myPosition = myPosition,
            shoulderPosition = shoulderPosition,
            seats = seats,
            trickHistory = listOf(t1, t2, t3),
        )
    }

    @Test
    fun seatedPlayerSeesOnlyOwnTeamNumberedByHandPlace() {
        val table = classicTable()
        val items = TrickReview.reviewable(table)
        assertEquals(listOf(TrickReview.Row.TEAM), TrickReview.reviewableRows(table))
        assertEquals(listOf(1, 3), items.map { it.trick.number })
        assertEquals(listOf(TrickReview.Key(TrickReview.Row.TEAM, 0), TrickReview.Key(TrickReview.Row.TEAM, 1)), items.map { it.key })
        assertNull(TrickReview.item(table, TrickReview.Key(TrickReview.Row.OPP, 0)))
        assertEquals(TrickReview.Key(TrickReview.Row.TEAM, 1), TrickReview.latest(TrickReview.Row.TEAM, table))
        assertNull(TrickReview.latest(TrickReview.Row.OPP, table))
    }

    @Test
    fun lazyOwnerSeesOnlyOwnTeamAndUsesOwnerName() {
        val lazySeats = classicSeats.toMutableMap().apply {
            put(1, SeatInfo(1, "Mary", ownerUsername = "ivy", isBot = true, isLazy = true, tricksWon = 1))
        }
        val lazyWatcher = classicTable(viewerRole = "lazyWatcher", myPosition = 1, seats = lazySeats)
        assertEquals(listOf(1, 3), TrickReview.reviewable(lazyWatcher).map { it.trick.number })
        assertNull(TrickReview.item(lazyWatcher, TrickReview.Key(TrickReview.Row.OPP, 0)))
        assertEquals("Tricks won by ivy and hal", TrickReview.pileLabel(TrickReview.Row.TEAM, lazyWatcher))

        val lazySeat = classicTable(viewerRole = "seat", myPosition = 1, seats = lazySeats)
        assertEquals(listOf(1, 3), TrickReview.reviewable(lazySeat).map { it.trick.number })
        assertNull(TrickReview.item(lazySeat, TrickReview.Key(TrickReview.Row.OPP, 0)))
    }

    @Test
    fun gybSeatSeesOnlyOwnPileAndPureSpectatorSeesAllThree() {
        val seated = gybTable(viewerRole = "seat", myPosition = 1)
        assertEquals(listOf(TrickReview.Row.TEAM), TrickReview.reviewableRows(seated))
        assertEquals(listOf(2), TrickReview.reviewable(seated).map { it.trick.number })
        assertEquals("Tricks won by ivy", TrickReview.pileLabel(TrickReview.Row.TEAM, seated))
        assertNull(TrickReview.item(seated, TrickReview.Key(TrickReview.Row.OPP, 0)))
        assertNull(TrickReview.item(seated, TrickReview.Key(TrickReview.Row.OPP2, 0)))

        val spec = gybTable(viewerRole = "spectator", myPosition = null, shoulderPosition = null)
        assertEquals(listOf(TrickReview.Row.TEAM, TrickReview.Row.OPP, TrickReview.Row.OPP2), TrickReview.reviewableRows(spec))
        assertEquals(listOf(1, 2, 3), TrickReview.reviewable(spec).map { it.trick.number })
        assertEquals("Tricks won by kim", TrickReview.pileLabel(TrickReview.Row.OPP, spec))
        assertEquals("Tricks won by hal", TrickReview.pileLabel(TrickReview.Row.OPP2, spec))
    }

    @Test
    fun pureSpectatorSeesEveryPileAndShoulderWatcherSeesOnlyWatchedTeam() {
        val spec = classicTable(viewerRole = "spectator", myPosition = null, shoulderPosition = null)
        assertTrue(TrickReview.seesEveryPile(spec))
        assertEquals(listOf(TrickReview.Row.TEAM, TrickReview.Row.OPP), TrickReview.reviewableRows(spec))
        assertEquals(listOf(1, 2, 3), TrickReview.reviewable(spec).map { it.trick.number })
        assertEquals("Tricks won by kim and jon", TrickReview.pileLabel(TrickReview.Row.OPP, spec))

        // Watching seat 2 (kim, whose partner is jon at 4): TEAM is seats 2 & 4 -> only trick 2!
        val watcher = classicTable(viewerRole = "spectator", myPosition = null, shoulderPosition = 2)
        assertFalse(TrickReview.seesEveryPile(watcher))
        assertEquals(listOf(TrickReview.Row.TEAM), TrickReview.reviewableRows(watcher))
        assertEquals(listOf(2), TrickReview.reviewable(watcher).map { it.trick.number })
        assertEquals("Tricks won by kim and jon", TrickReview.pileLabel(TrickReview.Row.TEAM, watcher))
        assertNull(TrickReview.item(watcher, TrickReview.Key(TrickReview.Row.OPP, 0)))
    }

    @Test
    fun nonPlayingPhaseAndEntrantShowNothing() {
        for (phase in listOf(GamePhase.WAITING, GamePhase.DRAWING, GamePhase.BIDDING, GamePhase.ENDED)) {
            assertTrue(TrickReview.reviewable(classicTable(phase = phase)).isEmpty())
        }
        assertTrue(TrickReview.reviewable(classicTable(viewerRole = "entrant", myPosition = null)).isEmpty())
        assertTrue(TrickReview.reviewable(classicTable(viewerRole = "none", myPosition = null)).isEmpty())
    }

    @Test
    fun mismatchedCountsOrIncompleteTricksCannotBeOpened() {
        // Count mismatch in Classic (history has 2-1, tricks says 3-1)
        val mismatchClassic = classicTable(tricks = TeamPair(team1 = 3, team2 = 1))
        assertTrue(TrickReview.reviewable(mismatchClassic).isEmpty())

        // Count mismatch in GYB (seat 1 tricksWon is 2 instead of 1)
        val gyb = gybTable()
        val badGybSeats = gyb.seats.toMutableMap().apply { put(1, getValue(1).copy(tricksWon = 2)) }
        assertTrue(TrickReview.reviewable(gyb.copy(seats = badGybSeats)).isEmpty())

        // Trick without a card from every seat cannot be opened, and does not shift trick 3 onto index 0
        val shortTrick1 = trick1.copy(cards = trick1.cards.take(3))
        val withShort = classicTable(history = listOf(shortTrick1, trick2, trick3))
        assertNull(TrickReview.item(withShort, TrickReview.Key(TrickReview.Row.TEAM, 0)))
        val kept = TrickReview.item(withShort, TrickReview.Key(TrickReview.Row.TEAM, 1))
        assertNotNull(kept)
        assertEquals(3, kept!!.trick.number)
    }

    @Test
    fun arrowsSkipOtherTeamAndStopAtEnds() {
        val seat = classicTable()
        val first = TrickReview.Key(TrickReview.Row.TEAM, 0)
        val second = TrickReview.Key(TrickReview.Row.TEAM, 1)
        assertNull(TrickReview.step(first, -1, seat))
        assertEquals(second, TrickReview.step(first, 1, seat))
        assertNull(TrickReview.step(second, 1, seat))
        assertEquals(first, TrickReview.step(second, -1, seat))

        // Pure spectator steps through all piles in won order: trick 1 -> trick 2 (OPP) -> trick 3 (TEAM)
        val spec = classicTable(viewerRole = "spectator", myPosition = null)
        val opp0 = TrickReview.Key(TrickReview.Row.OPP, 0)
        assertEquals(opp0, TrickReview.step(first, 1, spec))
        assertEquals(second, TrickReview.step(opp0, 1, spec))
        assertNull(TrickReview.step(second, 1, spec))
    }

    @Test
    fun keyAtPicksNearestSlotPastLastAndBetweenRows() {
        val layout = TableLayoutSolver.compute(411f, 891f, GameMode.CLASSIC, scoreBarHeightDp = 98f, topInsetDp = 24f, bottomInsetDp = 24f)
        val seat = classicTable()
        val pile = TableChromeLayout.trickPileRect(layout, GameMode.CLASSIC, isPlainSpectator = false, iAmDealer = false, maxSlots = 6)

        fun center(row: TrickReview.Row, idx: Int): TablePoint {
            val r = TableChromeLayout.trickSlotRect(pile, GameMode.CLASSIC, row, idx)
            return TablePoint(r.centerX, r.centerY)
        }

        // Exact icons
        assertEquals(TrickReview.Key(TrickReview.Row.TEAM, 0), TrickReview.keyAt(center(TrickReview.Row.TEAM, 0), seat, pile))
        assertEquals(TrickReview.Key(TrickReview.Row.TEAM, 1), TrickReview.keyAt(center(TrickReview.Row.TEAM, 1), seat, pile))
        // Past the last won trick (slot 9) -> clamps to last won trick (index 1)
        assertEquals(TrickReview.Key(TrickReview.Row.TEAM, 1), TrickReview.keyAt(center(TrickReview.Row.TEAM, 9), seat, pile))
        // On opponents' row -> seat still gets own pile
        assertEquals(TrickReview.Key(TrickReview.Row.TEAM, 0), TrickReview.keyAt(center(TrickReview.Row.OPP, 0), seat, pile))

        // Spectator picks the row nearest Y, including between rows
        val spec = classicTable(viewerRole = "spectator", myPosition = null)
        assertEquals(TrickReview.Key(TrickReview.Row.OPP, 0), TrickReview.keyAt(center(TrickReview.Row.OPP, 0), spec, pile))
        assertEquals(TrickReview.Key(TrickReview.Row.TEAM, 1), TrickReview.keyAt(center(TrickReview.Row.TEAM, 1), spec, pile))
        val oppY = center(TrickReview.Row.OPP, 0).y
        val teamY = center(TrickReview.Row.TEAM, 0).y
        val closerToOpp = TablePoint(center(TrickReview.Row.OPP, 0).x, oppY + (teamY - oppY) * 0.3f)
        val closerToTeam = TablePoint(center(TrickReview.Row.TEAM, 0).x, oppY + (teamY - oppY) * 0.7f)
        assertEquals(TrickReview.Key(TrickReview.Row.OPP, 0), TrickReview.keyAt(closerToOpp, spec, pile))
        assertEquals(TrickReview.Key(TrickReview.Row.TEAM, 0), TrickReview.keyAt(closerToTeam, spec, pile))
    }

    @Test
    fun modelFormatsTitleAndTalkBackCardWords() {
        val table = classicTable()
        val item = TrickReview.item(table, TrickReview.Key(TrickReview.Row.TEAM, 1))!!
        val model = TrickReviewModel.from(item, table)
        assertEquals(3, model.number)
        assertEquals("hal", model.winner)
        assertEquals("Trick 3, won by hal", model.label)
        assertEquals(
            listOf(
                "jon: 2 of Diamonds, led",
                "ivy: 4 of Diamonds",
                "kim: 10 of Diamonds",
                "hal: Jack of Diamonds, won the trick",
            ),
            model.cards.map { it.spoken },
        )
        assertTrue(model.cards[0].led)
        assertFalse(model.cards[0].won)
        assertTrue(model.cards[3].won)
        assertFalse(model.cards[3].led)
    }

    @Test
    fun signatureStaysEqualMidTrickAndChangesOnCloseEvents() {
        val base = classicTable()
        val sig = TrickReview.Signature.from(base)
        // Playing a card mid-trick keeps the review open
        val midTrick = base.copy(currentTrick = listOf(PlayedCardEntry(1, Card(Suit.SPADES, Rank.ACE))))
        assertEquals(sig, TrickReview.Signature.from(midTrick))

        // New trick won, new deal, game end, and changing watched seat all change the signature
        assertNotEquals(sig, TrickReview.Signature.from(base.copy(tricks = TeamPair(3, 1))))
        assertNotEquals(sig, TrickReview.Signature.from(base.copy(dealSeq = 2)))
        assertNotEquals(sig, TrickReview.Signature.from(base.copy(phase = GamePhase.ENDED)))
        assertNotEquals(sig, TrickReview.Signature.from(base.copy(shoulderPosition = 2)))
    }
}
