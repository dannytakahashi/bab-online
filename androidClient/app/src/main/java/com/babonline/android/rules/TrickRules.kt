package com.babonline.android.rules

import com.babonline.android.model.Card
import com.babonline.android.model.Positions

data class PlayedCardEntry(
    val position: Int,
    val card: Card,
)

/**
 * Trick winner & Over-Trump (OT) detection mirroring `server/game/rules.js` & `TrickRules.isOverTrump`.
 * Validated directly against `contract/rules/legality-cases.json`.
 */
object TrickRules {
    fun determineWinner(
        trick: List<PlayedCardEntry>,
        trump: Card?,
    ): PlayedCardEntry? {
        if (trick.isEmpty()) return null
        val lead = trick.first()
        val leadSuit = lead.card.effectiveSuit(trump)
        var winner = lead

        for (i in 1 until trick.size) {
            val current = trick[i]
            if (beats(current.card, winner.card, leadSuit, trump)) {
                winner = current
            }
        }
        return winner
    }

    fun beats(challenger: Card, currentWinner: Card, leadSuit: com.babonline.android.model.Suit, trump: Card?): Boolean {
        val challengerTrump = challenger.isTrump(trump)
        val winnerTrump = currentWinner.isTrump(trump)

        if (challengerTrump && !winnerTrump) return true
        if (!challengerTrump && winnerTrump) return false
        if (challengerTrump && winnerTrump) {
            return challenger.rank.value > currentWinner.rank.value
        }

        val challengerFollows = challenger.effectiveSuit(trump) == leadSuit
        val winnerFollows = currentWinner.effectiveSuit(trump) == leadSuit
        if (challengerFollows && !winnerFollows) return true
        if (challengerFollows && winnerFollows) {
            return challenger.rank.value > currentWinner.rank.value
        }
        return false
    }

    /**
     * Over-Trump (OT) rule:
     * - trick has at least 3 cards
     * - lead card is NOT trump (a joker lead IS trump, so never OT)
     * - last card played IS trump
     * - winner before last card IS trump AND is an opponent of last card's seat
     * - last card beats the previous winner
     */
    fun isOverTrump(
        trick: List<PlayedCardEntry>,
        trump: Card?,
        seatCount: Int = 4,
    ): Boolean {
        if (trick.size < 3) return false
        val lead = trick.first()
        val last = trick.last()
        if (lead.card.isTrump(trump)) return false
        if (!last.card.isTrump(trump)) return false

        val before = determineWinner(trick.dropLast(1), trump) ?: return false
        if (!before.card.isTrump(trump)) return false
        if (!Positions.areOpponents(before.position, last.position, seatCount)) return false

        val after = determineWinner(trick, trump) ?: return false
        return after.position == last.position && after.card == last.card
    }
}
