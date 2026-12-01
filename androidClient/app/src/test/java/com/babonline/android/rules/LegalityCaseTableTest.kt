package com.babonline.android.rules

import com.babonline.android.model.Card
import com.babonline.android.model.Rank
import com.babonline.android.model.Suit
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class LegalityCaseTableTest {
    private fun parseShortCard(token: String): Card {
        val suitChar = token.last()
        val rankStr = token.dropLast(1)
        val suit = when (suitChar) {
            's' -> Suit.SPADES
            'h' -> Suit.HEARTS
            'd' -> Suit.DIAMONDS
            'c' -> Suit.CLUBS
            'j' -> Suit.JOKER
            else -> error("Unknown suit char in $token")
        }
        val rank = Rank.fromWire(rankStr) ?: error("Unknown rank in $token")
        return Card(suit, rank)
    }

    private fun locateCasesFile(): File {
        val candidates = listOf(
            File("../contract/rules/legality-cases.json"),
            File("../../contract/rules/legality-cases.json"),
            File("../../../contract/rules/legality-cases.json"),
        )
        return candidates.firstOrNull { it.exists() }
            ?: error("Could not locate contract/rules/legality-cases.json from ${File(".").absolutePath}")
    }

    @Test
    fun allSharedLegalityCasesMatch() {
        val root = JSONObject(locateCasesFile().readText())
        val legalityArr = root.getJSONArray("legality")
        assertTrue("Expected legality cases", legalityArr.length() >= 21)

        for (i in 0 until legalityArr.length()) {
            val row = legalityArr.getJSONObject(i)
            val name = row.getString("name")
            val trump = parseShortCard(row.getString("trump"))
            val trumpBroken = row.getBoolean("trumpBroken")
            val position = row.getInt("position")
            val leadObj = row.optJSONObject("lead")
            val leadCard = leadObj?.let { parseShortCard(it.getString("card")) }
            val leadPos = leadObj?.getInt("position")

            val handArr = row.getJSONArray("hand")
            val hand = (0 until handArr.length()).map { parseShortCard(handArr.getString(it)) }

            val legalArr = row.getJSONArray("legal")
            val expectedLegal = (0 until legalArr.length()).map { parseShortCard(legalArr.getString(it)) }.toSet()

            val actualLegal = CardLegality.legalCards(
                hand = hand,
                leadCard = leadCard,
                trump = trump,
                trumpBroken = trumpBroken,
                isLeading = leadObj == null,
                leadPosition = leadPos,
                playerPosition = position,
                seatCount = 4,
            ).toSet()

            assertEquals("Legality case failed: $name", expectedLegal, actualLegal)
        }
    }

    @Test
    fun allSharedTrickWinnerAndOverTrumpCasesMatch() {
        val root = JSONObject(locateCasesFile().readText())
        val tricksArr = root.getJSONArray("tricks")
        assertTrue("Expected trick cases", tricksArr.length() >= 28)

        for (i in 0 until tricksArr.length()) {
            val row = tricksArr.getJSONObject(i)
            val name = row.getString("name")
            val trump = parseShortCard(row.getString("trump"))
            val trickStr = row.getString("trick")
            val trick = trickStr.split(" ").map { part ->
                val (posStr, cardToken) = part.split(":")
                PlayedCardEntry(posStr.toInt(), parseShortCard(cardToken))
            }
            val expectedWinner = row.getInt("winner")
            val expectedOverTrump = row.getBoolean("overTrump")

            val actualWinner = TrickRules.determineWinner(trick, trump)?.position
            assertEquals("Winner mismatch: $name", expectedWinner, actualWinner)

            val actualOverTrump = TrickRules.isOverTrump(trick, trump, seatCount = 4)
            assertEquals("OverTrump mismatch: $name", expectedOverTrump, actualOverTrump)
        }
    }

    @Test
    fun gybThreeSeatHiJokerAndOverTrumpRules() {
        val trump = parseShortCard("7s")
        // In 3-seat GYB, seat 3 is opponent of seat 1 (unlike 4-seat classic where 1 & 3 are partners!)
        val hand = listOf(parseShortCard("As"), parseShortCard("5s"), parseShortCard("Kh"))
        val legal = CardLegality.legalCards(
            hand = hand,
            leadCard = parseShortCard("HIj"),
            trump = trump,
            trumpBroken = true,
            isLeading = false,
            leadPosition = 1,
            playerPosition = 3,
            seatCount = 3,
        )
        assertEquals(listOf(parseShortCard("As")), legal)

        // Seat 3 trumping higher than seat 1's trump IS an over-trump in 3-seat GYB
        val trick = listOf(
            PlayedCardEntry(2, parseShortCard("Kh")),
            PlayedCardEntry(1, parseShortCard("5s")),
            PlayedCardEntry(3, parseShortCard("9s")),
        )
        assertTrue(TrickRules.isOverTrump(trick, trump, seatCount = 3))
    }
}
