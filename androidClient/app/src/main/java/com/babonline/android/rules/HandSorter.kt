package com.babonline.android.rules

import com.babonline.android.model.Card
import com.babonline.android.model.Suit

/**
 * Alternating-color hand sorting with trump suit rightmost and jokers rightmost (`LO` before `HI`),
 * matching `CardUtils.sortHand` on iOS & web.
 */
object HandSorter {
    private fun suitOrder(trumpSuit: Suit?): List<Suit> = when (trumpSuit) {
        Suit.SPADES -> listOf(Suit.HEARTS, Suit.CLUBS, Suit.DIAMONDS, Suit.SPADES, Suit.JOKER)
        Suit.HEARTS -> listOf(Suit.SPADES, Suit.DIAMONDS, Suit.CLUBS, Suit.HEARTS, Suit.JOKER)
        Suit.DIAMONDS -> listOf(Suit.CLUBS, Suit.HEARTS, Suit.SPADES, Suit.DIAMONDS, Suit.JOKER)
        Suit.CLUBS -> listOf(Suit.DIAMONDS, Suit.SPADES, Suit.HEARTS, Suit.CLUBS, Suit.JOKER)
        Suit.JOKER, null -> listOf(Suit.CLUBS, Suit.DIAMONDS, Suit.HEARTS, Suit.SPADES, Suit.JOKER)
    }

    fun sortHand(hand: List<Card>, trump: Card?): List<Card> {
        val order = suitOrder(trump?.suit)
        return hand.sortedWith(
            compareBy<Card> { order.indexOf(it.suit).let { idx -> if (idx < 0) 99 else idx } }
                .thenBy { it.rank.value }
        )
    }
}
