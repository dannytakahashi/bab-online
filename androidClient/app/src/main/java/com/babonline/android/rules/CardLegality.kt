package com.babonline.android.rules

import com.babonline.android.model.Card
import com.babonline.android.model.Positions
import com.babonline.android.model.Suit

data class LegalityResult(
    val legal: Boolean,
    val reason: String? = null,
)

/**
 * Exact Kotlin port of `server/game/rules.js` & `CardLegality.swift`.
 * Validated directly against `contract/rules/legality-cases.json`.
 */
object CardLegality {
    fun isTrumpTight(hand: List<Card>, trump: Card?): Boolean =
        hand.isNotEmpty() && hand.all { it.isTrump(trump) }

    fun isVoidInSuit(hand: List<Card>, suit: Suit, trump: Card?): Boolean =
        hand.none { it.effectiveSuit(trump) == suit }

    fun isHighestTrump(card: Card, hand: List<Card>, trump: Card?): Boolean {
        val playedVal = card.rank.value
        for (c in hand) {
            if (c.isTrump(trump) && c.rank.value > playedVal) {
                return false
            }
        }
        return true
    }

    fun canPlayCard(
        card: Card,
        hand: List<Card>,
        leadCard: Card?,
        trump: Card?,
        trumpBroken: Boolean,
        isLeading: Boolean,
        leadPosition: Int?,
        playerPosition: Int,
        seatCount: Int = 4,
    ): LegalityResult {
        if (isLeading || leadCard == null) {
            if (card.isTrump(trump) && !trumpBroken && !isTrumpTight(hand, trump)) {
                return LegalityResult(false, "Trump has not been broken yet")
            }
            return LegalityResult(true)
        }

        val leadSuit = leadCard.effectiveSuit(trump)
        val cardSuit = card.effectiveSuit(trump)
        if (cardSuit != leadSuit && !isVoidInSuit(hand, leadSuit, trump)) {
            return LegalityResult(false, "Must follow suit")
        }

        // HI joker lead forces opponents to play their highest trump (if holding any trumps)
        if (leadCard.isHiJoker && leadPosition != null) {
            if (Positions.areOpponents(playerPosition, leadPosition, seatCount)) {
                val hasAnyTrump = hand.any { it.isTrump(trump) }
                if (hasAnyTrump) {
                    if (!card.isTrump(trump) || !isHighestTrump(card, hand, trump)) {
                        return LegalityResult(false, "Must play highest trump on High Joker")
                    }
                }
            }
        }

        return LegalityResult(true)
    }

    fun legalCards(
        hand: List<Card>,
        leadCard: Card?,
        trump: Card?,
        trumpBroken: Boolean,
        isLeading: Boolean,
        leadPosition: Int?,
        playerPosition: Int,
        seatCount: Int = 4,
    ): List<Card> = hand.filter { card ->
        canPlayCard(
            card = card,
            hand = hand,
            leadCard = leadCard,
            trump = trump,
            trumpBroken = trumpBroken,
            isLeading = isLeading,
            leadPosition = leadPosition,
            playerPosition = playerPosition,
            seatCount = seatCount,
        ).legal
    }
}
