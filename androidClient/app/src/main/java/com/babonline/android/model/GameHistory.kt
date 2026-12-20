package com.babonline.android.model

import kotlinx.serialization.json.JsonPrimitive
import org.json.JSONArray
import org.json.JSONObject
import java.text.DateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * Pure Kotlin port of iOS `GameHistory.swift` / web `client/src/state/gameHistory.js`.
 * Three levels: [ListRow] -> [Sheet] (scorecard + redeals) -> [HandModel] (dealt hands + trick-by-trick).
 */
object GameHistory {
    data class Game(
        val gameId: String,
        val completedAt: Long,
        val names: List<String>,
        val position: Int?,
        val scores: List<Int>,
    )

    data class Trick(
        val lead: Int,
        val winner: Int,
        val cards: List<Card>,
        val auto: List<Int>,
    )

    enum class By { PLAYER, BOT, TIMEOUT }

    data class Redeal(
        val bids: List<String>,
        val botBids: List<Int>,
        val timeoutBids: List<Int>,
    )

    data class Hand(
        val row: ScorecardHand,
        val tricks: List<Trick>,
        val botBids: List<Int>,
        val timeoutBids: List<Int>,
        val redeals: List<Redeal>,
    ) {
        fun by(position: Int): By = GameHistory.by(botBids, timeoutBids, position)
    }

    data class Detail(
        val game: Game,
        val hands: List<Hand>,
        val coach: List<CoachMove>? = null,
    )

    /** One half of a coach row: "You led" J♥, or "The Mary bot bids" 2. [face] is null for a bid. */
    data class CoachChoice(val said: String, val what: String, val face: Face?, val spokenWhat: String) {
        val text: String get() = "$said $what."
        val spoken: String get() = "$said ${if (face != null) "the " else ""}$spokenWhat."
    }

    /**
     * One of the viewer's own costliest moves and what the Mary bot does there. [trick] counts from 1, null for
     * the bid; [cost] is in percentage points of the team's chance to win the game.
     */
    data class CoachMove(
        val handIndex: Int,
        val handSize: Int,
        val trick: Int?,
        val cost: Int,
        val yours: CoachChoice,
        val marys: CoachChoice,
    ) {
        val place: String get() = "Hand of $handSize \u00B7 ${if (trick == null) "Bid" else "Trick $trick"}"
        val costText: String get() = "${ScorecardLedger.scoreText(-cost)}%"
        val spoken: String
            get() = "Hand of $handSize, ${if (trick == null) "bid" else "trick $trick"}. ${yours.spoken} " +
                "${marys.spoken} It lowered your team's chance to win by $cost percent."
    }

    data class Face(
        val rank: String,
        val symbol: String,
        val suit: Suit,
        val spoken: String,
    ) {
        val isJoker: Boolean get() = suit == Suit.JOKER
        val text: String get() = rank + symbol
    }

    enum class Result(val label: String) {
        WON("Won"),
        LOST("Lost"),
        TIED("Tied"),
    }

    data class ListRow(
        val gameId: String,
        val date: String,
        val result: Result,
        val mine: Int,
        val theirs: Int,
        val colours: List<Int>,
        val partner: String,
        val opponents: List<String>,
        val spoken: String,
    ) {
        val who: String get() = "with $partner \u00B7 vs ${opponents.joinToString(" & ")}"
    }

    data class Sheet(
        val model: ScorecardLedger.Model,
        val redeals: Map<Int, List<ScorecardLedger.Redeal>>,
        val indexByHandNo: Map<Int, Int>,
    )

    data class HandPlayer(
        val position: Int,
        val name: String,
        val colour: Int,
        val cell: ScorecardLedger.Cell,
        val by: By,
        val dealt: List<Face>,
        val spoken: String,
        val fault: Boolean,
    ) {
        val bid: String get() = cell.bid ?: "\u2013"
        val took: Int get() = cell.took ?: 0
    }

    data class TrickCell(
        val position: Int,
        val face: Face,
        val led: Boolean,
        val won: Boolean,
        val auto: Boolean,
    )

    data class TrickRow(
        val no: Int,
        val cells: List<TrickCell>,
        val note: String,
        val spoken: String,
    )

    data class HandModel(
        val index: Int,
        val count: Int,
        val handNo: Int,
        val size: Int,
        val trump: Face?,
        val dealer: String,
        val players: List<HandPlayer>,
        val tricks: List<TrickRow>,
        val faults: List<String>,
        val coach: List<CoachMove>,
    ) {
        val place: String get() = "Hand ${index + 1} of $count"
        val placeShort: String get() = "${index + 1} of $count"
    }

    // ---- Lenient wire parsers ----

    fun optStrictInt(obj: JSONObject, key: String): Int? {
        if (!obj.has(key) || obj.isNull(key)) return null
        val raw = obj.opt(key) ?: return null
        if (raw is Boolean || raw is String) return null
        return when (raw) {
            is Int -> raw
            is Long -> raw.toInt()
            is Double -> if (raw % 1.0 == 0.0) raw.toInt() else null
            else -> null
        }
    }

    fun optStrictLong(obj: JSONObject, key: String): Long? {
        if (!obj.has(key) || obj.isNull(key)) return null
        val raw = obj.opt(key) ?: return null
        if (raw is Boolean || raw is String) return null
        return when (raw) {
            is Long -> raw
            is Int -> raw.toLong()
            is Double -> if (raw % 1.0 == 0.0) raw.toLong() else null
            else -> null
        }
    }

    private fun toStrictInt(raw: Any?): Int? {
        if (raw == null || raw == JSONObject.NULL || raw is Boolean || raw is String) return null
        return when (raw) {
            is Int -> raw
            is Long -> raw.toInt()
            is Double -> if (raw % 1.0 == 0.0) raw.toInt() else null
            else -> null
        }
    }

    fun parsePosition(raw: Any?): Int? = toStrictInt(raw)?.takeIf { it in 1..4 }

    private fun parsePositions(arr: JSONArray?): List<Int> {
        if (arr == null) return emptyList()
        return buildList {
            for (i in 0 until arr.length()) {
                parsePosition(arr.opt(i))?.let { add(it) }
            }
        }
    }

    fun isValidCard(c: Card): Boolean = (c.suit == Suit.JOKER) == (c.rank == Rank.HI || c.rank == Rank.LO)

    private fun parseCard(obj: JSONObject?): Card? {
        if (obj == null) return null
        val suit = Suit.fromWire(obj.optString("suit")) ?: return null
        val rank = Rank.fromWire(obj.optString("rank")) ?: return null
        val c = Card(suit, rank)
        return c.takeIf { isValidCard(it) }
    }

    fun parseGame(obj: JSONObject?): Game? {
        if (obj == null) return null
        val id = obj.optString("gameId").takeIf { it.isNotEmpty() } ?: return null
        val namesArr = obj.optJSONArray("names") ?: return null
        if (namesArr.length() != 4) return null
        val scoresArr = obj.optJSONArray("scores") ?: return null
        if (scoresArr.length() != 2) return null
        val s0 = toStrictInt(scoresArr.opt(0)) ?: return null
        val s1 = toStrictInt(scoresArr.opt(1)) ?: return null
        val names = (0 until 4).map { idx ->
            val v = namesArr.opt(idx)
            if (v is String) v else ""
        }
        val completedAt = (optStrictLong(obj, "completedAt") ?: 0L).coerceAtLeast(0L)
        val pos = parsePosition(obj.opt("position"))
        return Game(gameId = id, completedAt = completedAt, names = names, position = pos, scores = listOf(s0, s1))
    }

    fun parseScorecardRow(obj: JSONObject?): ScorecardHand? {
        if (obj == null) return null
        val handNo = optStrictInt(obj, "handNo") ?: return null
        val handSize = optStrictInt(obj, "handSize") ?: return null
        val dealer = optStrictInt(obj, "dealer") ?: return null
        val trump = parseCard(obj.optJSONObject("trump"))
        val bidsArr = obj.optJSONArray("bids") ?: return null
        val bids = (0 until bidsArr.length()).map { i ->
            val v = bidsArr.opt(i)
            if (v is String) JsonPrimitive(v) else null
        }
        val tookArr = obj.optJSONArray("took") ?: return null
        val took = buildList {
            for (i in 0 until tookArr.length()) {
                val v = toStrictInt(tookArr.opt(i)) ?: return null
                add(v)
            }
        }
        val ptsArr = obj.optJSONArray("points") ?: return null
        val points = buildList {
            for (i in 0 until ptsArr.length()) {
                val v = toStrictInt(ptsArr.opt(i)) ?: return null
                add(v)
            }
        }
        val scArr = obj.optJSONArray("scores") ?: return null
        val scores = buildList {
            for (i in 0 until scArr.length()) {
                val v = toStrictInt(scArr.opt(i)) ?: return null
                add(v)
            }
        }
        val faults = parsePositions(obj.optJSONArray("faults"))
        val setArr = obj.optJSONArray("set")
        val setList = if (setArr != null && setArr.length() == 2) {
            listOf(setArr.optBoolean(0, false), setArr.optBoolean(1, false))
        } else {
            null
        }
        val forbObj = obj.optJSONObject("forbidden")
        val forbidden = if (forbObj != null) {
            val fp = parsePosition(forbObj.opt("position"))
            val fb = optStrictInt(forbObj, "bid")
            if (fp != null && fb != null) ForbiddenBidInfo(fp, fb) else null
        } else {
            null
        }
        val row = ScorecardHand(
            handNo = handNo,
            handSize = handSize,
            trump = trump,
            dealer = dealer,
            bids = bids,
            took = took,
            points = points,
            scores = scores,
            faults = faults,
            set = setList,
            forbidden = forbidden,
        )
        return row.takeIf { it.isValid }
    }

    fun parseScorecardRows(arr: JSONArray?): List<ScorecardHand> {
        if (arr == null) return emptyList()
        var out = emptyList<ScorecardHand>()
        for (i in 0 until arr.length()) {
            val row = parseScorecardRow(arr.optJSONObject(i)) ?: continue
            out = ScorecardLedger.merge(out, row)
        }
        return out
    }

    fun parseDetail(obj: JSONObject?): Detail? {
        if (obj == null) return null
        val game = parseGame(obj) ?: return null
        val rows = parseScorecardRows(obj.optJSONArray("scorecard"))
        val handsArr = obj.optJSONArray("hands") ?: return null
        val hands = buildList {
            for (i in 0 until handsArr.length()) {
                parseHand(handsArr.optJSONObject(i), rows)?.let { add(it) }
            }
        }
        if (hands.isEmpty()) return null
        return Detail(game = game, hands = hands, coach = parseCoach(obj.optJSONArray("coach"), hands, game.position))
    }

    /** The coach's moves in the order sent, unreadable ones left out; null shows no coach, empty "none cost much". */
    private fun parseCoach(arr: JSONArray?, hands: List<Hand>, position: Int?): List<CoachMove>? {
        if (arr == null || position == null) return null
        val moves = (0 until arr.length()).mapNotNull { parseCoachMove(arr.optJSONObject(it), hands, position) }
        // Moves were sent but none can be read: "none cost much" would be false
        return moves.takeUnless { it.isEmpty() && arr.length() > 0 }
    }

    private fun parseCoachMove(obj: JSONObject?, hands: List<Hand>, position: Int): CoachMove? {
        if (obj == null) return null
        val no = optStrictInt(obj, "handNo") ?: return null
        val index = hands.indexOfFirst { it.row.handNo == no }
        val hand = hands.getOrNull(index) ?: return null
        val cost = optStrictInt(obj, "cost")?.takeIf { it in 1..100 } ?: return null
        val trickNo: Int?
        val yours: CoachChoice
        val marys: CoachChoice
        if (obj.has("bid")) {
            val bid = (obj.opt("bid") as? String)?.takeIf(ScorecardHand::isValidWireBid) ?: return null
            val own = hand.row.normalizedBids()[position - 1] ?: return null
            trickNo = null
            yours = coachBid("You bid", own)
            marys = coachBid("The Mary bot bids", bid)
        } else {
            val n = optStrictInt(obj, "trick") ?: return null
            val trick = hand.tricks.getOrNull(n - 1) ?: return null
            val card = parseCard(obj.optJSONObject("card")) ?: return null
            val led = trick.lead == position
            trickNo = n
            yours = coachCard(if (led) "You led" else "You played", trick.cards[position - 1])
            marys = coachCard(if (led) "The Mary bot leads" else "The Mary bot plays", card)
        }
        return CoachMove(index, hand.row.handSize, trickNo, cost, yours, marys)
    }

    private fun coachBid(said: String, bid: String) =
        CoachChoice(said, bid, null, if (bid.contains("B")) ScorecardLedger.boreWords(bid) else bid)

    private fun coachCard(said: String, card: Card) = face(card).let { CoachChoice(said, it.text, it, it.spoken) }

    private fun parseHand(obj: JSONObject?, rows: List<ScorecardHand>): Hand? {
        if (obj == null) return null
        val no = optStrictInt(obj, "handNo") ?: return null
        val row = rows.firstOrNull { it.handNo == no } ?: return null
        if (row.bids.size != 4 || row.points.size != 2) return null
        val tricksArr = obj.optJSONArray("tricks") ?: return null
        if (tricksArr.length() != row.handSize) return null
        val tricks = buildList {
            for (i in 0 until tricksArr.length()) {
                val t = parseTrick(tricksArr.optJSONObject(i)) ?: return null
                add(t)
            }
        }
        val redealsArr = obj.optJSONArray("redeals")
        val redeals = buildList {
            if (redealsArr != null) {
                for (i in 0 until redealsArr.length()) {
                    val r = redealsArr.optJSONObject(i) ?: continue
                    val bArr = r.optJSONArray("bids") ?: continue
                    if (bArr.length() != 4) continue
                    val bids = (0 until 4).map { j ->
                        val v = bArr.opt(j)
                        if (v is String) v else "\u2013"
                    }
                    add(
                        Redeal(
                            bids = bids,
                            botBids = parsePositions(r.optJSONArray("botBids")),
                            timeoutBids = parsePositions(r.optJSONArray("timeoutBids")),
                        ),
                    )
                }
            }
        }
        return Hand(
            row = row,
            tricks = tricks,
            botBids = parsePositions(obj.optJSONArray("botBids")),
            timeoutBids = parsePositions(obj.optJSONArray("timeoutBids")),
            redeals = redeals,
        )
    }

    private fun parseTrick(obj: JSONObject?): Trick? {
        if (obj == null) return null
        val lead = parsePosition(obj.opt("lead")) ?: return null
        val winner = parsePosition(obj.opt("winner")) ?: return null
        val cardsArr = obj.optJSONArray("cards") ?: return null
        if (cardsArr.length() != 4) return null
        val cards = buildList {
            for (i in 0 until 4) {
                val c = parseCard(cardsArr.optJSONObject(i)) ?: return null
                add(c)
            }
        }
        return Trick(lead = lead, winner = winner, cards = cards, auto = parsePositions(obj.optJSONArray("auto")))
    }

    fun by(botBids: List<Int>, timeoutBids: List<Int>, position: Int): By = when {
        position in botBids -> By.BOT
        position in timeoutBids -> By.TIMEOUT
        else -> By.PLAYER
    }

    // ---- Formatting & Sorting ----

    fun face(card: Card): Face {
        if (card.suit == Suit.JOKER) {
            val hi = card.rank == Rank.HI
            return Face(
                rank = if (hi) "HI" else "LO",
                symbol = "\u2605",
                suit = Suit.JOKER,
                spoken = if (hi) "high joker" else "low joker",
            )
        }
        val word = when (card.rank) {
            Rank.ACE -> "ace"
            Rank.KING -> "king"
            Rank.QUEEN -> "queen"
            Rank.JACK -> "jack"
            else -> card.rank.display
        }
        return Face(
            rank = card.rank.display,
            symbol = card.suit.textSymbol,
            suit = card.suit,
            spoken = "$word of ${card.suit.wire}",
        )
    }

    private val rankOrder = listOf(
        Rank.TWO, Rank.THREE, Rank.FOUR, Rank.FIVE, Rank.SIX, Rank.SEVEN,
        Rank.EIGHT, Rank.NINE, Rank.TEN, Rank.JACK, Rank.QUEEN, Rank.KING, Rank.ACE,
    )
    private val suitOrder = listOf(Suit.SPADES, Suit.HEARTS, Suit.CLUBS, Suit.DIAMONDS)

    private fun trumpSuit(trump: Card?): Suit? = trump?.takeUnless { it.isJoker }?.suit

    fun sortedDealt(cards: List<Card>, trump: Card?): List<Card> {
        val tSuit = trumpSuit(trump)
        val suits = if (tSuit != null) listOf(tSuit) + suitOrder.filter { it != tSuit } else suitOrder
        fun sortKey(c: Card): Int {
            if (c.isJoker) return if (c.rank == Rank.HI) 0 else 1
            val si = suits.indexOf(c.suit).coerceAtLeast(0)
            val ri = rankOrder.indexOf(c.rank).coerceAtLeast(0)
            return 2 + si * 13 + (12 - ri)
        }
        return cards.sortedBy(::sortKey)
    }

    fun seatOrder(position: Int?): List<Int> {
        val me = if (position != null && position in 1..4) position else 1
        val partner = Positions.partnerOf(me)
        val opp1 = (me % 4) + 1
        val opp2 = Positions.partnerOf(opp1)
        return listOf(me, partner, opp1, opp2)
    }

    fun seatName(game: Game, position: Int): String {
        val raw = game.names.getOrNull(position - 1) ?: ""
        return raw.ifEmpty { "Player $position" }
    }

    fun dateLabel(
        ms: Long,
        locale: Locale = Locale.getDefault(),
        timeZone: TimeZone = TimeZone.getDefault(),
    ): String {
        if (ms <= 0L) return ""
        val fmt = DateFormat.getDateInstance(DateFormat.MEDIUM, locale)
        fmt.timeZone = timeZone
        return fmt.format(Date(ms))
    }

    fun listRow(
        game: Game,
        locale: Locale = Locale.getDefault(),
        timeZone: TimeZone = TimeZone.getDefault(),
    ): ListRow {
        val order = seatOrder(game.position)
        val colours = listOf(Positions.teamOf(order[0]), Positions.teamOf(order[2]))
        val mine = game.scores[colours[0] - 1]
        val theirs = game.scores[colours[1] - 1]
        val result = when {
            mine > theirs -> Result.WON
            mine < theirs -> Result.LOST
            else -> Result.TIED
        }
        val names = order.map { seatName(game, it) }
        val plain = names.map(ScorecardLedger::plainName)
        val date = dateLabel(game.completedAt, locale, timeZone)
        val datePrefix = if (date.isEmpty()) "" else "$date. "
        val spoken = "$datePrefix${result.label} ${ScorecardLedger.spokenNumber(mine)} to " +
            "${ScorecardLedger.spokenNumber(theirs)}, with ${plain[1]} against ${plain[2]} and ${plain[3]}"
        return ListRow(
            gameId = game.gameId,
            date = date,
            result = result,
            mine = mine,
            theirs = theirs,
            colours = colours,
            partner = names[1],
            opponents = listOf(names[2], names[3]),
            spoken = spoken,
        )
    }

    fun sheet(detail: Detail): Sheet {
        val game = detail.game
        val card = ScorecardLedger.buildModel(
            rows = detail.hands.map { it.row },
            solo = false,
            me = game.position,
            nameOf = { seatName(game, it) },
        )
        val redeals = mutableMapOf<Int, List<ScorecardLedger.Redeal>>()
        val index = mutableMapOf<Int, Int>()
        val rows = card.rows.zip(detail.hands).mapIndexed { i, (r, hand) ->
            index[r.handNo] = i
            if (hand.redeals.isNotEmpty()) {
                redeals[r.handNo] = hand.redeals.map { d ->
                    ScorecardLedger.Redeal(
                        handSize = r.hand.size,
                        bids = card.players.map { p -> d.bids[p.position - 1] },
                    )
                }
            }
            val n = hand.redeals.size
            val suffix = if (n == 0) "" else " Redealt ${if (n == 1) "once" else "$n times"} first."
            r.copy(spoken = r.spoken + suffix)
        }
        return Sheet(
            model = card.copy(rows = rows),
            redeals = redeals,
            indexByHandNo = index,
        )
    }

    private fun byWords(by: By): String = when (by) {
        By.PLAYER -> ""
        By.BOT -> " (a bot bid for them)"
        By.TIMEOUT -> " (out of time)"
    }

    fun hand(detail: Detail, index: Int): HandModel? {
        val h = detail.hands.getOrNull(index) ?: return null
        val game = detail.game
        val row = h.row
        val order = seatOrder(game.position)
        fun plain(p: Int) = ScorecardLedger.plainName(seatName(game, p))
        val tSuit = trumpSuit(row.trump)
        var broken = false
        val tricks = h.tricks.mapIndexed { i, t ->
            var note = ""
            if (!broken && t.cards.any { it.isJoker || it.suit == tSuit }) {
                broken = true
                note = "Trump broken"
            }
            val cells = order.map { p ->
                TrickCell(
                    position = p,
                    face = face(t.cards[p - 1]),
                    led = t.lead == p,
                    won = t.winner == p,
                    auto = p in t.auto,
                )
            }
            val said = cells.joinToString(", ") { c ->
                "${plain(c.position)} ${if (c.led) "led" else "played"} the ${c.face.spoken}" +
                    if (c.auto) " (a bot played it)" else ""
            }
            TrickRow(
                no = i + 1,
                cells = cells,
                note = note,
                spoken = "Trick ${i + 1}. $said. ${plain(t.winner)} won." +
                    if (note.isEmpty()) "" else " $note.",
            )
        }
        val players = order.map { p ->
            val cell = ScorecardLedger.cell(row, p)
            val by = h.by(p)
            val dealt = sortedDealt(h.tricks.map { it.cards[p - 1] }, row.trump).map(::face)
            val bid = cell.bid ?: "\u2013"
            val bore = bid.contains("B")
            val fault = p in row.faults
            val end = when {
                cell.role == ScorecardLedger.Role.BORE_SET -> ", set"
                fault -> ", at fault"
                else -> ""
            }
            HandPlayer(
                position = p,
                name = seatName(game, p),
                colour = Positions.teamOf(p),
                cell = cell,
                by = by,
                dealt = dealt,
                spoken = "${plain(p)}: bid ${if (bore) ScorecardLedger.boreWords(bid) else bid}${byWords(by)}, " +
                    "took ${cell.took ?: 0}$end. Dealt ${dealt.joinToString(", ") { it.spoken }}.",
                fault = fault,
            )
        }
        val dealer = if (row.dealer in 1..4) plain(row.dealer) else ""
        val faults = players.filter { it.fault }.map {
            "Fault: ${ScorecardLedger.plainName(it.name)} (bid ${it.bid}, took ${it.took})"
        }
        return HandModel(
            index = index,
            count = detail.hands.size,
            handNo = row.handNo,
            size = row.handSize,
            trump = row.trump?.let(::face),
            dealer = dealer,
            players = players,
            tricks = tricks,
            faults = faults,
            // In play order: the bid, then by trick
            coach = detail.coach.orEmpty().filter { it.handIndex == index }.sortedBy { it.trick ?: 0 },
        )
    }
}
