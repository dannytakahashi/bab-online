package com.babonline.android.rules

import com.babonline.android.model.Card
import com.babonline.android.model.GameMode
import com.babonline.android.model.Suit
import kotlin.math.min

/**
 * Bidding, bores, forbidden bid (GYB), and scoring helpers mirroring `server/game/rules.js`.
 */
object BidRules {
    val BORE_ORDER = listOf("B", "2B", "3B", "4B")

    fun isBore(bid: String?): Boolean = bid in BORE_ORDER

    fun boreMultiplier(bid: String?): Int = when (bid) {
        "B" -> 2
        "2B" -> 4
        "3B" -> 8
        "4B" -> 16
        else -> 1
    }

    fun bidTricks(bid: String?, handSize: Int): Int {
        if (bid == null) return 0
        if (isBore(bid)) return handSize
        return bid.toIntOrNull()?.coerceIn(0, handSize) ?: 0
    }

    fun teamBidTotal(bidA: String?, bidB: String?, handSize: Int): Int =
        min(handSize, bidTricks(bidA, handSize) + bidTricks(bidB, handSize))

    fun teamMultiplier(bidA: String?, bidB: String?): Int =
        maxOf(boreMultiplier(bidA), boreMultiplier(bidB))

    /**
     * Returns which bore chips are currently legal to bid on this table given [existingBids].
     * Classic mode only (GYB has no bores).
     */
    fun availableBores(existingBids: Collection<String?>, mode: GameMode): List<String> {
        if (mode == GameMode.GYB) return emptyList()
        val present = existingBids.filterNotNull().toSet()
        return when {
            "4B" in present -> emptyList()
            "3B" in present -> listOf("4B")
            "2B" in present -> listOf("3B")
            "B" in present -> listOf("2B")
            else -> listOf("B")
        }
    }

    /**
     * Next single bore button shown in the bid sheet (in classic mode).
     */
    fun nextAvailableBore(existingBids: Collection<String?>, mode: GameMode): String? =
        availableBores(existingBids, mode).firstOrNull()

    /**
     * Get Your Bid (3-seat): on hands of 5+ cards, the last bidder (dealer) cannot make bids sum to handSize.
     */
    fun gybForbiddenBid(
        handSize: Int,
        existingBidsByPosition: Map<Int, String?>,
        myPosition: Int,
        mode: GameMode,
    ): Int? {
        if (mode != GameMode.GYB || handSize < 5) return null
        val otherBids = (1..3).filter { it != myPosition }.mapNotNull { existingBidsByPosition[it]?.toIntOrNull() }
        if (otherBids.size != 2) return null
        val forbidden = handSize - otherBids.sum()
        return if (forbidden in 0..handSize) forbidden else null
    }

    fun calculateClassicScore(
        teamBid: Int,
        tricks: Int,
        multiplier: Int,
        rainbows: Int = 0,
    ): Int {
        val rainbowBonus = rainbows * 10
        return if (tricks >= teamBid) {
            (teamBid * 10 * multiplier) + (tricks - teamBid) + rainbowBonus
        } else {
            -(teamBid * 10 * multiplier) + rainbowBonus
        }
    }

    fun calculateGybScore(
        bid: Int,
        took: Int,
        forbiddenBid: Int? = null,
    ): Int = when {
        took == bid -> if (bid == 0) 5 else 10 + bid
        forbiddenBid != null && took == forbiddenBid -> 1
        else -> 0
    }

    fun isRainbow(hand: List<Card>, trump: Card?): Boolean {
        if (hand.size != 4) return false
        val suits = hand.map { it.effectiveSuit(trump) }.filter { it != Suit.JOKER }.toSet()
        return suits.size == 4
    }
}
