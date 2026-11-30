package com.babonline.android.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
enum class Suit(val wire: String, val symbol: String, val drawOrder: Int) {
    @SerialName("clubs") CLUBS("clubs", "♣", 0),
    @SerialName("diamonds") DIAMONDS("diamonds", "♦", 1),
    @SerialName("hearts") HEARTS("hearts", "♥", 2),
    @SerialName("spades") SPADES("spades", "♠", 3),
    @SerialName("joker") JOKER("joker", "★", 4);

    /** Forces monochrome vector text glyph presentation instead of Android color emoji. */
    val textSymbol: String get() = "$symbol\uFE0E"

    companion object {
        fun fromWire(raw: String?): Suit? = entries.firstOrNull { it.wire == raw }
    }
}

@Serializable
enum class Rank(val wire: String, val value: Int, val display: String) {
    @SerialName("2") TWO("2", 2, "2"),
    @SerialName("3") THREE("3", 3, "3"),
    @SerialName("4") FOUR("4", 4, "4"),
    @SerialName("5") FIVE("5", 5, "5"),
    @SerialName("6") SIX("6", 6, "6"),
    @SerialName("7") SEVEN("7", 7, "7"),
    @SerialName("8") EIGHT("8", 8, "8"),
    @SerialName("9") NINE("9", 9, "9"),
    @SerialName("10") TEN("10", 10, "10"),
    @SerialName("J") JACK("J", 11, "J"),
    @SerialName("Q") QUEEN("Q", 12, "Q"),
    @SerialName("K") KING("K", 13, "K"),
    @SerialName("A") ACE("A", 14, "A"),
    @SerialName("LO") LO("LO", 15, "LO"),
    @SerialName("HI") HI("HI", 16, "HI");

    companion object {
        fun fromWire(raw: String?): Rank? = entries.firstOrNull { it.wire == raw }
    }
}

@Serializable
data class Card(
    val suit: Suit,
    val rank: Rank,
) {
    val isJoker: Boolean get() = suit == Suit.JOKER || rank == Rank.HI || rank == Rank.LO
    val isHiJoker: Boolean get() = rank == Rank.HI
    val isLoJoker: Boolean get() = rank == Rank.LO
    val id: String get() = "${rank.wire}_${suit.wire}"

    val shortLabel: String
        get() = when {
            isHiJoker -> "HI"
            isLoJoker -> "LO"
            else -> "${rank.display}${suit.symbol}"
        }

    val spokenName: String
        get() = when {
            isHiJoker -> "High Joker"
            isLoJoker -> "Low Joker"
            else -> {
                val r = when (rank) {
                    Rank.JACK -> "Jack"
                    Rank.QUEEN -> "Queen"
                    Rank.KING -> "King"
                    Rank.ACE -> "Ace"
                    else -> rank.display
                }
                val s = suit.wire.replaceFirstChar { it.uppercase() }
                "$r of $s"
            }
        }

    fun isTrump(trump: Card?): Boolean {
        if (suit == Suit.JOKER) return true
        if (trump == null) return false
        return suit == trump.suit
    }

    fun effectiveSuit(trump: Card?): Suit =
        if (suit == Suit.JOKER) trump?.suit ?: Suit.JOKER else suit

    companion object {
        fun fromStrings(suit: String?, rank: String?): Card? {
            val s = Suit.fromWire(suit) ?: return null
            val r = Rank.fromWire(rank) ?: return null
            return Card(s, r)
        }

        val ALL_54: List<Card> by lazy {
            val standard = listOf(Suit.SPADES, Suit.HEARTS, Suit.DIAMONDS, Suit.CLUBS).flatMap { s ->
                listOf(
                    Rank.TWO, Rank.THREE, Rank.FOUR, Rank.FIVE, Rank.SIX, Rank.SEVEN,
                    Rank.EIGHT, Rank.NINE, Rank.TEN, Rank.JACK, Rank.QUEEN, Rank.KING, Rank.ACE,
                ).map { r -> Card(s, r) }
            }
            standard + listOf(Card(Suit.JOKER, Rank.LO), Card(Suit.JOKER, Rank.HI))
        }
    }
}

enum class CardBackColor {
    RED, BLUE;

    companion object {
        fun forHandNumber(handNo: Int): CardBackColor =
            if (handNo == 0 || handNo % 2 == 1) RED else BLUE
    }
}

enum class GameMode(val wire: String, val seatCount: Int) {
    CLASSIC("classic", 4),
    GYB("gyb", 3);

    val isGyb: Boolean get() = this == GYB

    companion object {
        fun fromWire(raw: String?): GameMode =
            if (raw == "gyb") GYB else CLASSIC
    }
}

enum class RelativeSeat {
    BOTTOM, LEFT, TOP, RIGHT
}

object HandSequence {
    val PROGRESSION: List<Int> = listOf(12, 10, 8, 6, 4, 2, 1, 3, 5, 7, 9, 11, 13)

    fun handSizeForNumber(handNo: Int): Int =
        PROGRESSION.getOrElse(handNo - 1) { 12 }

    fun handNumberForSize(handSize: Int): Int {
        val idx = PROGRESSION.indexOf(handSize)
        return if (idx >= 0) idx + 1 else 1
    }
}

object Positions {
    fun nextClockwise(position: Int, seatCount: Int = 4): Int =
        (position % seatCount) + 1

    fun partnerOf(position: Int): Int = ((position + 1) % 4) + 1

    fun teamOf(position: Int): Int = if (position == 1 || position == 3) 1 else 2

    fun areOpponents(posA: Int, posB: Int, seatCount: Int = 4): Boolean =
        if (seatCount == 3) posA != posB else (posA % 2) != (posB % 2)

    fun arePartners(posA: Int, posB: Int, seatCount: Int = 4): Boolean =
        seatCount == 4 && posA != posB && (posA % 2) == (posB % 2)

    /**
     * Maps a table seat [target] to its screen slot relative to [viewerPos] (1..seatCount).
     * For 3-seat GYB, TOP is never used: 0->BOTTOM, 1->LEFT, 2->RIGHT.
     */
    fun relativeSeat(target: Int, viewerPos: Int, seatCount: Int = 4): RelativeSeat {
        val base = viewerPos.coerceIn(1, seatCount)
        val delta = ((target - base) % seatCount + seatCount) % seatCount
        return if (seatCount == 3) {
            when (delta) {
                0 -> RelativeSeat.BOTTOM
                1 -> RelativeSeat.LEFT
                else -> RelativeSeat.RIGHT
            }
        } else {
            when (delta) {
                0 -> RelativeSeat.BOTTOM
                1 -> RelativeSeat.LEFT
                2 -> RelativeSeat.TOP
                else -> RelativeSeat.RIGHT
            }
        }
    }

    fun positionForRelativeSeat(slot: RelativeSeat, viewerPos: Int, seatCount: Int = 4): Int? {
        val base = viewerPos.coerceIn(1, seatCount)
        val offset = if (seatCount == 3) {
            when (slot) {
                RelativeSeat.BOTTOM -> 0
                RelativeSeat.LEFT -> 1
                RelativeSeat.RIGHT -> 2
                RelativeSeat.TOP -> return null
            }
        } else {
            when (slot) {
                RelativeSeat.BOTTOM -> 0
                RelativeSeat.LEFT -> 1
                RelativeSeat.TOP -> 2
                RelativeSeat.RIGHT -> 3
            }
        }
        return ((base - 1 + offset) % seatCount) + 1
    }
}
