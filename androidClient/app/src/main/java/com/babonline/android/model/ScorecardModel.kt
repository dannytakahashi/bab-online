package com.babonline.android.model

import kotlinx.serialization.json.JsonPrimitive

/**
 * Pure ledger scorecard presentation model matching iOS `Scorecard.swift` and web `scorecard.js`.
 * Computes no scores — formats the server-sent [ScorecardHand] rows from the viewer's perspective.
 */
object ScorecardLedger {
    enum class Ink { PLAIN, GOLD, RED, GREEN }

    enum class Role { PLAIN, FAULT, BORE, BORE_SET }

    data class Cell(
        val position: Int,
        val bid: String?,
        val took: Int?,
        val extra: Boolean,
        val role: Role,
        val forbidden: Int? = null,
    ) {
        val ink: Ink
            get() = when (role) {
                Role.PLAIN -> Ink.PLAIN
                Role.FAULT, Role.BORE_SET -> Ink.RED
                Role.BORE -> Ink.GREEN
            }

        val tookInk: Ink get() = if (extra) Ink.GOLD else ink

        val text: String
            get() {
                val b = bid ?: "\u2013"
                if (bid == null) return "\u2013"
                return "$b \u2192 ${took?.toString() ?: "\u2013"}"
            }
    }

    data class ScoreCell(
        val total: Int,
        val delta: Int,
        val showDelta: Boolean,
        val colour: Int, // 1 = TeamA/Seat1, 2 = TeamB/Seat2, 3 = Gold/Seat3
    )

    data class PlayerCol(
        val position: Int,
        val name: String,
        val colour: Int,
        val mine: Boolean,
    )

    data class PairCol(
        val positions: List<Int>,
        val label: String,
        val spoken: String,
        val colour: Int,
        val teamIndex: Int,
    )

    data class ScoreColumn(
        val index: Int,
        val label: String,
        val lines: List<String>,
        val spoken: String,
        val colour: Int,
    )

    data class HandLabel(
        val size: Int,
        val symbol: String,
        val suit: Suit?,
        val joker: Boolean,
        val spoken: String,
    )

    data class Row(
        val handNo: Int,
        val hand: HandLabel,
        val dealer: String,
        val cells: List<Cell>,
        val scores: List<ScoreCell>?,
        val current: Boolean,
        val spoken: String,
    )

    data class Redeal(
        val handSize: Int,
        val bids: List<String>,
    )

    data class CurrentHand(
        val handNo: Int,
        val handSize: Int,
        val trump: Card?,
        val dealer: Int,
        val bids: List<String?>,
    )

    data class Model(
        val solo: Boolean,
        val players: List<PlayerCol>,
        val pairs: List<PairCol>,
        val scoreColumns: List<ScoreColumn>,
        val rows: List<Row>,
    )

    fun signed(n: Int): String = when {
        n > 0 -> "+$n"
        n < 0 -> "\u2212${-n}"
        else -> "0"
    }

    fun scoreText(n: Int): String = if (n < 0) "\u2212${-n}" else "$n"

    fun plainName(name: String): String {
        if (!name.startsWith("\uD83E\uDD16")) return name
        val rest = name.drop(2).trimStart { it == ' ' || it == '\uFE0F' }
        return rest.ifEmpty { name }
    }

    fun boreWords(bid: String): String = when (bid) {
        "2B" -> "a double bore"
        "3B" -> "a triple bore"
        "4B" -> "a quadruple bore"
        else -> "a bore"
    }

    fun spokenNumber(n: Int): String = if (n < 0) "minus ${-n}" else "$n"

    private fun spokenDelta(n: Int): String = when {
        n > 0 -> "plus $n"
        n < 0 -> "minus ${-n}"
        else -> "no change"
    }

    fun handLabel(size: Int, trump: Card?): HandLabel {
        if (trump == null) return HandLabel(size, "", null, false, "Hand $size")
        return when (trump.suit) {
            Suit.JOKER -> {
                val hi = trump.rank == Rank.HI
                HandLabel(
                    size = size,
                    symbol = if (hi) "HI" else "LO",
                    suit = Suit.JOKER,
                    joker = true,
                    spoken = "Hand $size, no trump, ${if (hi) "high" else "low"} joker",
                )
            }
            else -> HandLabel(
                size = size,
                symbol = trump.suit.textSymbol,
                suit = trump.suit,
                joker = false,
                spoken = "Hand $size, ${trump.suit.wire}",
            )
        }
    }

    fun merge(rows: List<ScorecardHand>, row: ScorecardHand): List<ScorecardHand> =
        (rows.filterNot { it.handNo == row.handNo } + row).sortedBy { it.handNo }

    private fun gybOrder(viewer: Int?): List<Int> {
        val start = if (viewer != null && viewer in 1..3) viewer else 1
        return listOf(start, (start % 3) + 1, ((start + 1) % 3) + 1)
    }

    fun columns(
        solo: Boolean,
        me: Int?,
        nameOf: (Int) -> String,
    ): Triple<List<PlayerCol>, List<PairCol>, List<ScoreColumn>> {
        fun n(p: Int): String = nameOf(p).ifEmpty { "P$p" }
        if (solo) {
            val order = gybOrder(me)
            val players = order.map { PlayerCol(it, n(it), colour = it, mine = it == me) }
            val scores = order.map {
                val plain = plainName(n(it))
                ScoreColumn(it - 1, plain, listOf(plain), plain, colour = it)
            }
            return Triple(players, emptyList(), scores)
        }
        val viewer = if (me != null && me in 1..4) me else 1
        val partner = Positions.partnerOf(viewer)
        val opp1 = (viewer % 4) + 1
        val opp2 = Positions.partnerOf(opp1)
        val pairs = listOf(listOf(viewer, partner), listOf(opp1, opp2)).map { pair ->
            val team = Positions.teamOf(pair[0])
            PairCol(
                positions = pair,
                label = "${n(pair[0])} & ${n(pair[1])}",
                spoken = "${plainName(n(pair[0]))} and ${plainName(n(pair[1]))}",
                colour = team,
                teamIndex = team - 1,
            )
        }
        val players = pairs.flatMap { p ->
            p.positions.map { PlayerCol(it, n(it), colour = p.colour, mine = it == me) }
        }
        val scores = pairs.map { p ->
            val a = plainName(n(p.positions[0]))
            val b = plainName(n(p.positions[1]))
            ScoreColumn(
                index = p.teamIndex,
                label = "$a & $b",
                lines = listOf("$a &", b),
                spoken = p.spoken,
                colour = p.colour,
            )
        }
        return Triple(players, pairs, scores)
    }

    fun cell(
        row: ScorecardHand,
        pos: Int,
        current: Boolean = false,
    ): Cell {
        val i = pos - 1
        val bids = row.normalizedBids()
        val bid = bids.getOrNull(i)?.takeIf { it.isNotEmpty() }
        return cell(
            bid = bid,
            took = if (current) null else row.took.getOrNull(i),
            pos = pos,
            faults = if (current) emptyList() else row.faults,
            set = if (current) null else row.set,
            forbidden = row.forbidden?.takeIf { it.position == pos }?.bid,
        )
    }

    fun cell(
        bid: String?,
        took: Int?,
        pos: Int,
        faults: List<Int>,
        set: List<Boolean>?,
        forbidden: Int?,
    ): Cell {
        val bore = bid?.contains("B") == true
        val teamIndex = if (pos % 2 == 1) 0 else 1
        val numBid = bid?.toIntOrNull()
        val extra = !bore && numBid != null && took != null && took > numBid
        val boreSet = bore && (set?.getOrNull(teamIndex) == true)
        val role = when {
            boreSet -> Role.BORE_SET
            bore -> Role.BORE
            pos in faults -> Role.FAULT
            else -> Role.PLAIN
        }
        return Cell(position = pos, bid = bid, took = took, extra = extra, role = role, forbidden = forbidden)
    }

    private fun words(name: String, c: Cell): String {
        val bid = c.bid ?: return "$name not bid yet"
        val bidWord = if (bid.contains("B")) "bid ${boreWords(bid)}" else "bid $bid"
        val took = c.took ?: return "$name $bidWord"
        val sb = StringBuilder("$name $bidWord, took $took")
        if (c.extra) {
            val n = took - (bid.toIntOrNull() ?: 0)
            sb.append(if (n == 1) ", one extra" else ", $n extra")
        }
        when (c.role) {
            Role.BORE_SET -> sb.append(", set")
            Role.FAULT -> sb.append(", at fault")
            else -> Unit
        }
        c.forbidden?.let { sb.append(", forbidden bid $it") }
        return sb.toString()
    }

    fun buildModel(
        rows: List<ScorecardHand>,
        solo: Boolean,
        me: Int?,
        nameOf: (Int) -> String,
        current: CurrentHand? = null,
    ): Model {
        val (players, pairs, scoreCols) = columns(solo, me, nameOf)
        val out = rows.map { buildRow(it, players, scoreCols, nameOf, current = false) }.toMutableList()
        if (current != null && current.handSize >= 1 && rows.none { it.handNo == current.handNo }) {
            val synth = ScorecardHand(
                handNo = current.handNo,
                handSize = current.handSize,
                trump = current.trump,
                dealer = current.dealer,
                bids = current.bids.map { b -> b?.let { JsonPrimitive(it) } },
            )
            out += buildRow(synth, players, scoreCols, nameOf, current = true, rawBids = current.bids)
        }
        return Model(solo = solo, players = players, pairs = pairs, scoreColumns = scoreCols, rows = out)
    }

    private fun buildRow(
        r: ScorecardHand,
        players: List<PlayerCol>,
        scoreCols: List<ScoreColumn>,
        nameOf: (Int) -> String,
        current: Boolean,
        rawBids: List<String?>? = null,
    ): Row {
        val hand = handLabel(r.handSize, r.trump)
        val cells = players.map { p ->
            if (rawBids != null) {
                cell(
                    bid = rawBids.getOrNull(p.position - 1),
                    took = null,
                    pos = p.position,
                    faults = emptyList(),
                    set = null,
                    forbidden = null,
                )
            } else {
                cell(r, p.position, current = current)
            }
        }
        val dealerName = if (r.dealer in 1..4) plainName(nameOf(r.dealer)).ifEmpty { "P${r.dealer}" } else ""
        val scores = if (current) {
            null
        } else {
            scoreCols.map { sc ->
                ScoreCell(
                    total = r.scores.getOrElse(sc.index) { 0 },
                    delta = r.points.getOrElse(sc.index) { 0 },
                    showDelta = r.handNo != 1,
                    colour = sc.colour,
                )
            }
        }
        val parts = mutableListOf("${hand.spoken}.")
        if (dealerName.isNotEmpty()) parts += "Dealer $dealerName."
        cells.forEachIndexed { idx, c -> parts += "${words(plainName(players[idx].name), c)}." }
        if (scores != null) {
            scores.forEachIndexed { idx, sc ->
                val deltaStr = if (sc.showDelta) ", ${spokenDelta(sc.delta)}" else ""
                parts += "${scoreCols[idx].spoken} ${spokenNumber(sc.total)}$deltaStr."
            }
        } else {
            parts += "Hand in play."
        }
        return Row(
            handNo = r.handNo,
            hand = hand,
            dealer = dealerName,
            cells = cells,
            scores = scores,
            current = current,
            spoken = parts.joinToString(" "),
        )
    }

    fun fromTableState(table: TableState): Model {
        val viewer = table.shoulderPosition ?: table.myPosition
        val current = if (table.phase == GamePhase.BIDDING || table.phase == GamePhase.PLAYING) {
            val seatCount = table.seatCount
            val bids = (1..seatCount).map { pos -> table.seats[pos]?.bid }
            CurrentHand(
                handNo = table.handNo,
                handSize = table.handSize,
                trump = table.trump,
                dealer = table.dealer,
                bids = bids,
            )
        } else {
            null
        }
        return buildModel(
            rows = table.scorecard,
            solo = table.mode == GameMode.GYB,
            me = viewer,
            nameOf = { pos -> table.seats[pos]?.ownerName ?: "" },
            current = current,
        )
    }
}
