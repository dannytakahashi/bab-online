package com.babonline.android.rules

import com.babonline.android.model.Card
import com.babonline.android.model.GameMode
import com.babonline.android.model.HandSequence
import com.babonline.android.model.Positions
import com.babonline.android.model.Rank
import com.babonline.android.model.RelativeSeat
import com.babonline.android.model.Suit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BidRulesTest {
    @Test
    fun handProgressionMatchesServer() {
        assertEquals(listOf(12, 10, 8, 6, 4, 2, 1, 3, 5, 7, 9, 11, 13), HandSequence.PROGRESSION)
        assertEquals(12, HandSequence.handSizeForNumber(1))
        assertEquals(1, HandSequence.handSizeForNumber(7))
        assertEquals(13, HandSequence.handSizeForNumber(13))
    }

    @Test
    fun boreChainAndMultipliers() {
        assertEquals(listOf("B"), BidRules.availableBores(listOf(null, "3", null, null), GameMode.CLASSIC))
        assertEquals(listOf("2B"), BidRules.availableBores(listOf("B", "2", null, null), GameMode.CLASSIC))
        assertEquals(listOf("3B"), BidRules.availableBores(listOf("B", "2B", null, null), GameMode.CLASSIC))
        assertEquals(listOf("4B"), BidRules.availableBores(listOf("B", "2B", "3B", null), GameMode.CLASSIC))
        assertEquals(emptyList<String>(), BidRules.availableBores(listOf("B", "2B", "3B", "4B"), GameMode.CLASSIC))
        assertEquals(emptyList<String>(), BidRules.availableBores(emptyList(), GameMode.GYB))

        assertEquals(8, BidRules.teamBidTotal("B", "3", 8))
        assertEquals(2, BidRules.teamMultiplier("B", "3"))
        assertEquals(16, BidRules.teamMultiplier("4B", "B"))
    }

    @Test
    fun gybForbiddenBidRules() {
        // Under 5 cards: no forbidden bid
        assertNull(BidRules.gybForbiddenBid(4, mapOf(1 to "2", 2 to "1"), 3, GameMode.GYB))
        // 5+ cards, 2 others bid: forbidden = 5 - (2+1) = 2
        assertEquals(2, BidRules.gybForbiddenBid(5, mapOf(1 to "2", 2 to "1"), 3, GameMode.GYB))
        // Others sum > handSize: no forbidden bid
        assertNull(BidRules.gybForbiddenBid(5, mapOf(1 to "3", 2 to "3"), 3, GameMode.GYB))
        // Only 1 other bid so far: null
        assertNull(BidRules.gybForbiddenBid(5, mapOf(1 to "2"), 3, GameMode.GYB))
    }

    @Test
    fun scoringClassicAndGyb() {
        assertEquals(62, BidRules.calculateClassicScore(teamBid = 6, tricks = 8, multiplier = 1))
        assertEquals(-120, BidRules.calculateClassicScore(teamBid = 6, tricks = 5, multiplier = 2))
        assertEquals(-110, BidRules.calculateClassicScore(teamBid = 6, tricks = 5, multiplier = 2, rainbows = 1))

        assertEquals(5, BidRules.calculateGybScore(bid = 0, took = 0))
        assertEquals(14, BidRules.calculateGybScore(bid = 4, took = 4))
        assertEquals(1, BidRules.calculateGybScore(bid = 4, took = 2, forbiddenBid = 2))
        assertEquals(0, BidRules.calculateGybScore(bid = 4, took = 3, forbiddenBid = 2))
    }

    @Test
    fun handSortingAlternatesAndPutsTrumpAndJokersRightmost() {
        val trump = Card(Suit.SPADES, Rank.SEVEN)
        val hand = listOf(
            Card(Suit.JOKER, Rank.HI),
            Card(Suit.SPADES, Rank.ACE),
            Card(Suit.HEARTS, Rank.TWO),
            Card(Suit.JOKER, Rank.LO),
            Card(Suit.DIAMONDS, Rank.KING),
            Card(Suit.CLUBS, Rank.TEN),
        )
        val sorted = HandSorter.sortHand(hand, trump)
        assertEquals(
            listOf(
                Card(Suit.HEARTS, Rank.TWO),
                Card(Suit.CLUBS, Rank.TEN),
                Card(Suit.DIAMONDS, Rank.KING),
                Card(Suit.SPADES, Rank.ACE),
                Card(Suit.JOKER, Rank.LO),
                Card(Suit.JOKER, Rank.HI),
            ),
            sorted,
        )
    }

    @Test
    fun relativeSeatsForClassicAndGyb() {
        assertEquals(RelativeSeat.BOTTOM, Positions.relativeSeat(2, 2, 4))
        assertEquals(RelativeSeat.LEFT, Positions.relativeSeat(3, 2, 4))
        assertEquals(RelativeSeat.TOP, Positions.relativeSeat(4, 2, 4))
        assertEquals(RelativeSeat.RIGHT, Positions.relativeSeat(1, 2, 4))

        assertEquals(RelativeSeat.BOTTOM, Positions.relativeSeat(2, 2, 3))
        assertEquals(RelativeSeat.LEFT, Positions.relativeSeat(3, 2, 3))
        assertEquals(RelativeSeat.RIGHT, Positions.relativeSeat(1, 2, 3))
        assertFalse(Positions.arePartners(1, 3, 3))
        assertTrue(Positions.arePartners(1, 3, 4))
    }
}
