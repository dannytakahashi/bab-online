package com.babonline.android.table

import com.babonline.android.model.Card
import com.babonline.android.model.GameMode
import com.babonline.android.model.GamePhase
import com.babonline.android.model.Positions
import com.babonline.android.model.TableState
import com.babonline.android.model.TeamPair
import com.babonline.android.rules.BidRules
import com.babonline.android.rules.PlayedCardEntry
import kotlin.math.abs

/**
 * Pure rules and display model for looking back at tricks won this hand.
 * Mirrors iOS `State/Table/TrickReview.swift` and `Views/Game/TrickReviewModel.swift`.
 *
 * Visibility rule:
 * - A seated player (including while a bot plays their seat, `isLazy` / `lazyWatcher`):
 *   their own team's tricks only (their own pile at Get Your Bid).
 * - A pure spectator (`isPureSpectator && shoulderPosition == null`): every pile.
 * - A spectator watching a hand (`shoulderPosition != null`): the watched player's team's tricks only.
 * - Only while the piles show (`GamePhase.PLAYING`).
 * - Never show a trick on the wrong icon: if `trickHistory` does not add up to the piles' counts
 *   (`tricks` in Classic, each seat's `tricksWon` in GYB) or has invalid seat numbers, nothing can
 *   be opened for that hand. A trick without a card from every seat cannot be opened either.
 */
object TrickReview {
    /**
     * Rows in the won-trick piles:
     * - [TEAM]: viewer's team (or viewer's own pile at Get Your Bid).
     * - [OPP]: opponents' team (or next seat clockwise at Get Your Bid).
     * - [OPP2]: third seat clockwise (Get Your Bid only).
     */
    enum class Row(val tag: String) {
        TEAM("team"),
        OPP("opp"),
        OPP2("opp2"),
    }

    /** An icon of a row: its row and 0-based place in that row (0 = first won in that row). */
    data class Key(
        val row: Row,
        val index: Int,
    )

    /** One trick won this hand, numbered 1..N by its place in the hand (counting every trick). */
    data class WonTrick(
        val number: Int,
        val winner: Int,
        val lead: Int,
        val cards: List<PlayedCardEntry>,
    )

    /** A trick the viewer may look at, paired with its pile icon key. */
    data class Item(
        val key: Key,
        val trick: WonTrick,
    )

    /** What closes an open review when it changes. */
    data class Signature(
        val gameId: String?,
        val dealSeq: Int,
        val handNo: Int,
        val tricks: TeamPair,
        val gybTricksWon: List<Int>,
        val historyCount: Int,
        val historyValid: Boolean,
        val viewerRole: String,
        val viewPos: Int,
        val shoulderPosition: Int?,
        val playing: Boolean,
    ) {
        companion object {
            fun from(table: TableState): Signature = Signature(
                gameId = table.gameId,
                dealSeq = table.dealSeq,
                handNo = table.handNo,
                tricks = table.tricks,
                gybTricksWon = if (table.mode == GameMode.GYB) {
                    (1..3).map { table.seats[it]?.tricksWon ?: 0 }
                } else {
                    emptyList()
                },
                historyCount = table.trickHistory.size,
                historyValid = rows(table).isNotEmpty() || table.trickHistory.isEmpty(),
                viewerRole = table.viewerRole,
                viewPos = viewPosition(table),
                shoulderPosition = table.shoulderPosition,
                playing = table.phase == GamePhase.PLAYING,
            )
        }
    }

    /** Seat position from which the piles are oriented (matches `TableCanvas` and `Positions`). */
    fun viewPosition(table: TableState): Int = table.effectiveViewerPosition.coerceIn(1, table.seatCount)

    /** The pile row a trick won by [winner] sits on, as drawn from [viewPos]. */
    fun rowForWinner(winner: Int, viewPos: Int, seatCount: Int): Row =
        if (seatCount == 3) {
            when (winner) {
                viewPos -> Row.TEAM
                Positions.nextClockwise(viewPos, 3) -> Row.OPP
                else -> Row.OPP2
            }
        } else {
            if (Positions.teamOf(winner) == Positions.teamOf(viewPos)) Row.TEAM else Row.OPP
        }

    /** Visual top-to-bottom order of rows as drawn in `TrickHistoryPiles`. */
    fun visualRowOrder(mode: GameMode): List<Row> =
        if (mode == GameMode.GYB) listOf(Row.OPP2, Row.OPP, Row.TEAM)
        else listOf(Row.OPP, Row.TEAM)

    /** Number of drawn slots in [row] (matching `TrickTrackRow`: `maxOf(1, bidTotal, won).coerceAtMost(13)`). */
    fun rowSlotCount(row: Row, table: TableState): Int {
        val viewPos = viewPosition(table)
        return if (table.mode == GameMode.GYB) {
            val pos = when (row) {
                Row.TEAM -> viewPos
                Row.OPP -> Positions.nextClockwise(viewPos, 3)
                Row.OPP2 -> Positions.nextClockwise(Positions.nextClockwise(viewPos, 3), 3)
            }
            val seat = table.seats[pos]
            val won = seat?.tricksWon ?: 0
            val bid = if (BidRules.isBore(seat?.bid)) table.handSize else (seat?.bid?.toIntOrNull() ?: 0)
            maxOf(1, bid, won).coerceAtMost(13)
        } else {
            val myTeam = Positions.teamOf(viewPos)
            val targetTeam = if (row == Row.TEAM) myTeam else if (myTeam == 1) 2 else 1
            val won = if (targetTeam == 1) table.tricks.team1 else table.tricks.team2
            val bid = if (targetTeam == 1) table.teamBids?.team1 ?: 0 else table.teamBids?.team2 ?: 0
            maxOf(1, bid, won).coerceAtMost(13)
        }
    }

    /** Maximum slot count across all drawn pile rows (1..13). */
    fun maxPileSlots(table: TableState): Int =
        visualRowOrder(table.mode).maxOf { rowSlotCount(it, table) }

    /** Pure spectator (not watching over a seat's shoulder) may inspect every pile. */
    fun seesEveryPile(table: TableState): Boolean =
        table.isPureSpectator && table.shoulderPosition == null

    /** Whether this viewer may look at [row]'s tricks right now. */
    fun mayReview(row: Row, table: TableState): Boolean {
        if (table.phase != GamePhase.PLAYING) return false
        return when (table.viewerRole) {
            "seat", "lazyWatcher" -> row == Row.TEAM
            "spectator" -> seesEveryPile(table) || row == Row.TEAM
            else -> false
        }
    }

    /**
     * Each row's tricks in the order they were won, or an empty map when [TableState.trickHistory]
     * does not match the piles' counts or names an invalid seat.
     */
    fun rows(table: TableState): Map<Row, List<WonTrick>> {
        if (table.phase != GamePhase.PLAYING) return emptyMap()
        val seatCount = table.seatCount
        val validSeats = 1..seatCount
        val viewPos = viewPosition(table)

        val expectedByPile: Map<Int, Int> = if (seatCount == 3) {
            (1..3).associateWith { (table.seats[it]?.tricksWon ?: 0).coerceAtLeast(0) }
        } else {
            mapOf(
                1 to table.tricks.team1.coerceAtLeast(0),
                2 to table.tricks.team2.coerceAtLeast(0),
            )
        }

        val countByPile = mutableMapOf<Int, Int>()
        val byRow = mutableMapOf<Row, MutableList<WonTrick>>()

        for ((idx, entry) in table.trickHistory.withIndex()) {
            if (entry.winner !in validSeats || entry.lead !in validSeats || entry.cards.size > seatCount) {
                return emptyMap()
            }
            val pileKey = if (seatCount == 3) entry.winner else Positions.teamOf(entry.winner)
            countByPile[pileKey] = (countByPile[pileKey] ?: 0) + 1

            val played = entry.cards.mapIndexed { cardIdx, card ->
                val pos = ((entry.lead - 1 + cardIdx) % seatCount) + 1
                PlayedCardEntry(position = pos, card = card)
            }
            val wonTrick = WonTrick(
                number = idx + 1,
                winner = entry.winner,
                lead = entry.lead,
                cards = played,
            )
            val row = rowForWinner(entry.winner, viewPos, seatCount)
            byRow.getOrPut(row) { mutableListOf() }.add(wonTrick)
        }

        val countsMatch = expectedByPile.all { (pileKey, expected) ->
            (countByPile[pileKey] ?: 0) == expected
        } && countByPile.keys.all { it in expectedByPile }

        return if (countsMatch) byRow else emptyMap()
    }

    /** The trick under icon [key], when the viewer may look at it and every seat's card is known. */
    fun item(table: TableState, key: Key): Item? {
        if (!mayReview(key.row, table)) return null
        val list = rows(table)[key.row] ?: return null
        val trick = list.getOrNull(key.index) ?: return null
        if (trick.cards.size != table.seatCount) return null
        return Item(key = key, trick = trick)
    }

    /** Every trick the viewer may look at, in the order they were won (by hand trick number). */
    fun reviewable(table: TableState): List<Item> {
        val grouped = rows(table)
        if (grouped.isEmpty()) return emptyList()
        val seatCount = table.seatCount
        val out = mutableListOf<Item>()
        for ((row, list) in grouped) {
            if (!mayReview(row, table)) continue
            for ((index, trick) in list.withIndex()) {
                if (trick.cards.size == seatCount) {
                    out.add(Item(key = Key(row = row, index = index), trick = trick))
                }
            }
        }
        return out.sortedBy { it.trick.number }
    }

    /** Rows that have at least one reviewable trick, in [Row] order. */
    fun reviewableRows(table: TableState): List<Row> {
        val have = reviewable(table).map { it.key.row }.toSet()
        return Row.entries.filter { it in have }
    }

    /** The latest reviewable trick in [row]. */
    fun latest(row: Row, table: TableState): Key? =
        reviewable(table).lastOrNull { it.key.row == row }?.key

    /** Previous (`delta = -1`) or next (`delta = 1`) reviewable trick in won order. */
    fun step(key: Key, delta: Int, table: TableState): Key? {
        val items = reviewable(table)
        val idx = items.indexOfFirst { it.key == key }
        if (idx < 0) return null
        return items.getOrNull(idx + delta)?.key
    }

    /**
     * The reviewable trick whose slot icon is nearest [point] (in table pane dp coordinates):
     * nearest reviewable row vertically, then nearest reviewable slot horizontally along that row.
     */
    fun keyAt(point: TablePoint, table: TableState, pileRect: TableRect): Key? {
        val items = reviewable(table)
        if (items.isEmpty()) return null
        val withRects = items.map { item ->
            item.key to TableChromeLayout.trickSlotRect(pileRect, table.mode, item.key.row, item.key.index)
        }
        val minDy = withRects.minOf { (_, rect) -> abs(rect.centerY - point.y) }
        return withRects
            .filter { (_, rect) -> abs(abs(rect.centerY - point.y) - minDy) < 0.5f }
            .minByOrNull { (_, rect) -> abs(rect.centerX - point.x) }
            ?.first
    }

    // --- Copy & TalkBack words ---

    /** Owner name for [position], never a team number. */
    fun name(position: Int, table: TableState): String = table.ownerName(position)

    /** TalkBack title: `"Trick 3, won by hal"`. */
    fun titleLabel(trick: WonTrick, table: TableState): String =
        "Trick ${trick.number}, won by ${name(trick.winner, table)}"

    /** Cards in play order for announcements: `"jon: 2 of Diamonds, ivy: 4 of Diamonds, ..."`. */
    fun cardsSummary(trick: WonTrick, table: TableState): String =
        trick.cards.joinToString(", ") { "${name(it.position, table)}: ${it.card.spokenName}" }

    /** TalkBack pile button label: `"Tricks won by ivy and hal"` (or `"Tricks won by ivy"` in GYB). */
    fun pileLabel(row: Row, table: TableState): String {
        val seatCount = table.seatCount
        val viewPos = viewPosition(table)
        val names = (0 until seatCount)
            .map { ((viewPos - 1 + it) % seatCount) + 1 }
            .filter { rowForWinner(it, viewPos, seatCount) == row }
            .map { name(it, table) }
        return "Tricks won by ${names.joinToString(" and ")}"
    }
}

/** Display model for the trick review card (derived purely from [TrickReview.Item] and [TableState]). */
data class TrickReviewModel(
    val key: TrickReview.Key,
    val number: Int,
    val winner: String,
    val cards: List<Played>,
    /** `"Trick 3, won by hal"` */
    val label: String,
    /** `"jon: 2 of Diamonds, ivy: 4 of Diamonds, ..."` */
    val value: String,
) {
    data class Played(
        val card: Card,
        val position: Int,
        val name: String,
        val led: Boolean,
        val won: Boolean,
    ) {
        /** `"hal: Jack of Diamonds, won the trick"` / `"jon: 2 of Diamonds, led"`. */
        val spoken: String
            get() = buildString {
                append("$name: ${card.spokenName}")
                if (led) append(", led")
                if (won) append(", won the trick")
            }
    }

    companion object {
        fun from(item: TrickReview.Item, table: TableState): TrickReviewModel {
            val t = item.trick
            return TrickReviewModel(
                key = item.key,
                number = t.number,
                winner = TrickReview.name(t.winner, table),
                cards = t.cards.mapIndexed { idx, entry ->
                    Played(
                        card = entry.card,
                        position = entry.position,
                        name = TrickReview.name(entry.position, table),
                        led = idx == 0,
                        won = entry.position == t.winner,
                    )
                },
                label = TrickReview.titleLabel(t, table),
                value = TrickReview.cardsSummary(t, table),
            )
        }
    }
}
