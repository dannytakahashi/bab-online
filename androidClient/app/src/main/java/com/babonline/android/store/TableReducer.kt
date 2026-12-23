package com.babonline.android.store

import com.babonline.android.model.*
import com.babonline.android.rules.BidRules
import com.babonline.android.rules.HandSorter
import com.babonline.android.rules.PlayedCardEntry
import com.babonline.android.rules.TrickRules
import java.util.concurrent.atomic.AtomicLong

/**
 * Side-effect cue emitted by TableReducer on live (non-catch-up, non-snapshot) events.
 */
sealed interface TableCue {
    data class DrawCardSound(val drawOrder: Int) : TableCue
    data object DealSound : TableCue
    data class CardPlayedSound(val position: Int, val isMine: Boolean, val overTrump: Boolean) : TableCue
    data class TrickWonSound(val winnerPosition: Int, val isOurs: Boolean) : TableCue
    data class HandEndedSound(val made: Boolean?, val isPureSpectator: Boolean) : TableCue
    data class GameEndedSound(val outcome: String) : TableCue // "win", "lose", "neutral"
    data class TurnOpened(val gameId: String, val dealSeq: Int, val action: String, val trickNo: Int) : TableCue
    data object TurnClosed : TableCue
    data class BidClockUpdated(val clock: BidClockState?, val reason: String? = null) : TableCue
}

data class ReduceResult(
    val state: TableState,
    val cues: List<TableCue> = emptyList(),
)

/**
 * Pure unidirectional reducer for the BAB Online card table.
 * Handles Snapshot v2 application (with partial preservation & GYB overlay) and all live game events.
 */
object TableReducer {
    private val idGen = AtomicLong(1L)
    fun nextId(): Long = idGen.getAndIncrement()

    /**
     * A stored log line that is a spectator's chat: type "chat" with no position (the server's
     * chatHandlers give a seat's chat its position and bots theirs), "name: message" split at the
     * first ": " (usernames never contain ':'). Null for any other line.
     */
    fun spectatorLineOf(type: String, position: Int?, message: String): Pair<String, String>? {
        if (type != "chat" || position != null) return null
        val cut = message.indexOf(": ")
        if (cut <= 0) return null
        return message.substring(0, cut) to message.substring(cut + 2)
    }

    fun applySnapshot(
        current: TableState,
        snapshot: TableSnapshot,
        gyb: GybSnapshotOverlay? = null,
        requestId: String? = null,
        nowElapsedMs: Long = 0L,
    ): ReduceResult {
        val stage = snapshot.parsedStage ?: return ReduceResult(current)
        if (stage == SnapshotStage.ENDED || stage == SnapshotStage.ABORTED) {
            return ReduceResult(current)
        }

        val sameGame = current.gameId != null && current.gameId == snapshot.gameId
        val mode = if (gyb != null) GameMode.GYB else if (sameGame) current.mode else GameMode.CLASSIC
        val seatCount = mode.seatCount

        val phase = when (stage) {
            SnapshotStage.CREATED -> GamePhase.WAITING
            SnapshotStage.DRAWING, SnapshotStage.DRAW_RESOLVING, SnapshotStage.TEAMS_ANNOUNCED -> GamePhase.DRAWING
            SnapshotStage.DEALING, SnapshotStage.BIDDING, SnapshotStage.REDEAL -> GamePhase.BIDDING
            SnapshotStage.PLAYING, SnapshotStage.TRICK_RESOLVING, SnapshotStage.HAND_RESOLVING -> GamePhase.PLAYING
            SnapshotStage.ENDED, SnapshotStage.ABORTED -> GamePhase.ENDED
        }

        val bidList = snapshot.bids.normalizedByPosition()
        val bidsByPosition = mutableMapOf<Int, String?>()
        for (pos in 1..seatCount) {
            bidsByPosition[pos] = bidList.getOrNull(pos - 1)
        }

        val seatsMap = mutableMapOf<Int, SeatInfo>()
        for (s in snapshot.seats) {
            if (s.position !in 1..seatCount) continue
            val existing = if (sameGame) current.seats[s.position] else null
            val avatarUrl = s.avatarUrl ?: if (sameGame && existing?.username == s.username) existing.avatarUrl else null
            val tricksWon = snapshot.tricksByPosition.getOrNull(s.position - 1) ?: 0
            val hsiVal = snapshot.hsi?.getOrNull(s.position - 1)
            seatsMap[s.position] = SeatInfo(
                position = s.position,
                username = s.username,
                stockPic = s.stockPic ?: existing?.stockPic,
                avatarUrl = avatarUrl,
                ownerUsername = s.ownerUsername,
                controller = s.controller,
                presence = s.presence,
                isBot = s.isBot,
                isNativeBot = s.controller == "bot",
                isLazy = s.lazy,
                offeredResign = s.offered,
                cardsInHand = s.cardsInHand,
                bid = bidsByPosition[s.position],
                tricksWon = tricksWon,
                socketId = existing?.socketId,
                tutorial = s.tutorial == true,
                askedHelp = s.askedHelp == true,
                hsi = hsiVal,
            )
        }

        val sortedHand = snapshot.hand?.let { HandSorter.sortHand(it, snapshot.trump) } ?: emptyList()
        val shoulder = snapshot.viewer.shoulder
        val sortedShoulderHand = shoulder?.hand?.let { HandSorter.sortHand(it, snapshot.trump) } ?: emptyList()

        // Preserve existing log if `partial` contains "log" on same game
        val preservedLog = if (sameGame && "log" in snapshot.partial) {
            current.log
        } else {
            snapshot.log.map { entry ->
                // The server stores a spectator's line (also a watching seat owner's) as type "chat",
                // "name: message", with no position; usernames never contain ':' (usernameRules
                // ALLOWED), so it splits at the first ": " and comes back as the spectator row, as on
                // the web and iOS (owner 2026-12-07)
                val spectatorLine = spectatorLineOf(entry.type, entry.position, entry.message)
                TableLogEntry(
                    id = nextId(),
                    message = spectatorLine?.second ?: entry.message,
                    type = entry.type,
                    username = spectatorLine?.first,
                    position = entry.position,
                    isSpectator = spectatorLine != null,
                    timestampMs = entry.at ?: System.currentTimeMillis(),
                    fault = entry.fault,
                    help = entry.help,
                    tutorial = entry.tutorial,
                )
            }
        }

        val drawState = snapshot.draw?.let { d ->
            val myOrder = d.viewerDrawOrder
            val myDrawn = myOrder?.let { order -> d.drawn.firstOrNull { it.drawOrder == order } }
            DrawState(
                active = phase == GamePhase.DRAWING,
                hasDrawn = myOrder != null,
                myDrawOrder = myOrder,
                myCard = myDrawn?.card,
                drawn = d.drawn.map {
                    DrawEntry(
                        drawOrder = it.drawOrder,
                        username = it.username ?: "",
                        card = it.card,
                        isBot = it.isBot,
                        position = it.position,
                    )
                },
                plannedTeams = d.teams,
                isRotatePartners = d.rotate == true,
                announcedTeam1 = if (stage == SnapshotStage.TEAMS_ANNOUNCED) {
                    listOfNotNull(seatsMap[1]?.ownerName, seatsMap[3]?.ownerName).takeIf { it.isNotEmpty() }
                } else null,
                announcedTeam2 = if (stage == SnapshotStage.TEAMS_ANNOUNCED) {
                    listOfNotNull(seatsMap[2]?.ownerName, seatsMap[4]?.ownerName).takeIf { it.isNotEmpty() }
                } else null,
            )
        } ?: DrawState(active = phase == GamePhase.DRAWING)

        val trickEntries = snapshot.trick.cards.map { PlayedCardEntry(it.position, it.card) }
        val bidClock = snapshot.bidClock?.let { bc ->
            BidClockState(
                position = bc.position,
                deadlineElapsedMs = nowElapsedMs + bc.inMs,
                durationMs = bc.durationMs,
            )
        }

        val assistState = snapshot.viewer.assist?.let { a ->
            AssistState(
                tutorial = a.tutorial ?: current.assistState.tutorial,
                auto = a.auto ?: current.assistState.auto,
                uses = a.uses,
                freeUses = a.freeUses,
                assisted = a.assisted,
                unlimited = a.unlimited == true,
            )
        } ?: if (sameGame) current.assistState else AssistState()

        val disconnectOffers = seatsMap.values
            .filter { it.offeredResign && it.presence == "resignable" }
            .map { DisconnectBannerOffer(it.position, it.ownerUsername ?: it.username, idle = false) }

        // Preserve pending submission across gap resync if card still in hand and viewer can still act
        val keepPending = if (sameGame && requestId?.startsWith("gap-") == true && snapshot.viewer.canAct) {
            val p = current.pending
            when {
                p == null -> null
                p.action == "play" && p.card != null && p.card in sortedHand -> p
                p.action == "bid" && phase == GamePhase.BIDDING -> p
                else -> null
            }
        } else {
            null
        }

        val sameWatchedTarget = sameGame && current.shoulderPosition == shoulder?.position
        val nextState = TableState(
            gameId = snapshot.gameId,
            mode = mode,
            stage = stage,
            phase = phase,
            viewerRole = snapshot.viewer.role,
            myPosition = snapshot.viewer.position,
            ownerView = snapshot.viewer.ownerView,
            canAct = snapshot.viewer.canAct,
            hand = sortedHand,
            handNo = snapshot.deal?.handNo ?: current.handNo,
            handSize = snapshot.deal?.handSize ?: HandSequence.handSizeForNumber(snapshot.deal?.handNo ?: 1),
            dealer = snapshot.deal?.dealer ?: 1,
            dealSeq = snapshot.deal?.dealSeq ?: current.dealSeq,
            trump = snapshot.trump,
            trumpBroken = snapshot.trumpBroken,
            currentTurn = snapshot.turn?.position,
            turnAction = snapshot.turn?.action,
            bidsByPosition = bidsByPosition,
            bidOrder = snapshot.bids.order.take(seatCount),
            teamBids = snapshot.bids.teamBids,
            mults = snapshot.bids.mults,
            gybForbidden = gyb?.forbidden,
            trickNumber = snapshot.trick.number ?: 1,
            leadPosition = snapshot.trick.leadPosition,
            currentTrick = trickEntries,
            tricks = snapshot.tricks,
            trickHistory = gyb?.trickHistory ?: snapshot.trickHistory,
            score = snapshot.score,
            gybScores = gyb?.scores ?: if (sameGame) current.gybScores else listOf(0, 0, 0),
            gybMade = gyb?.made ?: if (sameGame) current.gybMade else listOf(0, 0, 0),
            rainbows = snapshot.rainbows,
            seats = seatsMap,
            entrants = snapshot.entrants ?: if (sameGame) current.entrants else emptyList(),
            draw = drawState,
            spectators = snapshot.watching.spectators,
            spectatorCount = maxOf(snapshot.spectatorCount, snapshot.watching.count),
            shoulderPosition = shoulder?.position,
            shoulderHand = sortedShoulderHand,
            shoulderHsi = shoulder?.hsi,
            tournamentId = snapshot.tournament?.tournamentId ?: if (sameGame) current.tournamentId else null,
            tournamentName = snapshot.tournament?.name ?: if (sameGame) current.tournamentName else null,
            tournamentRound = snapshot.tournament?.roundNumber ?: if (sameGame) current.tournamentRound else null,
            tournamentTotalRounds = snapshot.tournament?.totalRounds ?: if (sameGame) current.tournamentTotalRounds else null,
            log = preservedLog,
            unreadLogCount = if (sameGame) current.unreadLogCount else 0,
            scorecard = snapshot.scorecard ?: if (sameGame) current.scorecard else emptyList(),
            bidClock = bidClock,
            assistState = assistState,
            activeHint = if (sameWatchedTarget) current.activeHint else null,
            activeTip = if (sameWatchedTarget) current.activeTip else null,
            disconnectOffers = disconnectOffers,
            pending = keepPending,
            leaveOutcomeVerified = false,
            gameEnd = null,
            abortedReason = null,
            unreadableReason = null,
            snapshotRetryCount = 0,
            chatBubbles = if (sameGame) current.chatBubbles else emptyList(),
            effects = emptyList(),
        ).let {
            // A /active still on its way keeps its progress while the snapshot shows the seat bot-played
            it.copy(takingBackControl = sameGame && current.takingBackControl && it.showTakeBackControl)
        }

        return ReduceResult(
            state = nextState,
            cues = listOf(TableCue.BidClockUpdated(bidClock)),
        )
    }

    fun onStartDraw(
        state: TableState,
        plannedTeams: List<List<PlannedTeamMember>>?,
        isRotate: Boolean,
    ): ReduceResult = ReduceResult(
        state.copy(
            stage = SnapshotStage.DRAWING,
            phase = GamePhase.DRAWING,
            draw = DrawState(
                active = true,
                plannedTeams = plannedTeams,
                isRotatePartners = isRotate,
            ),
        )
    )

    fun onYouDrew(state: TableState, card: Card, drawOrder: Int): ReduceResult = ReduceResult(
        state.copy(
            draw = state.draw.copy(
                active = true,
                hasDrawn = true,
                myDrawOrder = drawOrder,
                myCard = card,
            )
        )
    )

    fun onPlayerDrew(
        state: TableState,
        username: String,
        card: Card,
        drawOrder: Int,
        catchUp: Boolean = false,
    ): ReduceResult {
        val isNew = state.draw.drawn.none { it.drawOrder == drawOrder }
        val updated = if (isNew) {
            state.draw.drawn + DrawEntry(drawOrder = drawOrder, username = username, card = card)
        } else {
            state.draw.drawn
        }
        val cues = if (!catchUp && isNew) listOf(TableCue.DrawCardSound(drawOrder)) else emptyList()
        return ReduceResult(state.copy(draw = state.draw.copy(active = true, drawn = updated)), cues)
    }

    fun onPositionUpdate(
        state: TableState,
        seats: List<SeatInfo>,
        myUsername: String?,
    ): ReduceResult {
        val map = state.seats.toMutableMap()
        var myPos = state.myPosition
        for (s in seats) {
            val existing = map[s.position]
            map[s.position] = s.copy(
                bid = existing?.bid,
                tricksWon = existing?.tricksWon ?: 0,
                cardsInHand = existing?.cardsInHand ?: 0,
                hsi = existing?.hsi,
            )
            if (myPos == null && myUsername != null &&
                (s.ownerUsername.equals(myUsername, ignoreCase = true) || s.username.equals(myUsername, ignoreCase = true))
            ) {
                myPos = s.position
            }
        }
        val role = if (myPos != null && state.viewerRole == "entrant") "seat" else state.viewerRole
        return ReduceResult(
            state.copy(
                seats = map,
                myPosition = myPos,
                viewerRole = role,
                mode = if (seats.size == 3) GameMode.GYB else state.mode,
            )
        )
    }

    fun onTeamsAnnounced(state: TableState, team1: List<String>, team2: List<String>, nowMs: Long): ReduceResult =
        ReduceResult(
            state.copy(
                stage = SnapshotStage.TEAMS_ANNOUNCED,
                draw = state.draw.copy(
                    announcedTeam1 = team1,
                    announcedTeam2 = team2,
                    teamsAnnouncedAtMs = nowMs,
                ),
            )
        )

    fun onGameStart(
        state: TableState,
        gameId: String,
        hand: List<Card>,
        trump: Card,
        score1: Int,
        score2: Int,
        dealer: Int,
        position: Int?,
        currentHand: Int,
        hsiByPosition: Map<Int, Double>,
        playerInfo: List<SeatInfo>,
        gybScores: List<Int>?,
        shoulder: SnapshotShoulder?,
        catchUp: Boolean = false,
    ): ReduceResult {
        val mode = if (gybScores != null) GameMode.GYB else state.mode
        val seatCount = mode.seatCount
        val handSize = currentHand
        val handNo = HandSequence.handNumberForSize(currentHand)
        val sortedHand = HandSorter.sortHand(hand, trump)
        val sortedShoulder = shoulder?.hand?.let { HandSorter.sortHand(it, trump) } ?: emptyList()

        val updatedSeats = state.seats.toMutableMap()
        for (p in playerInfo) {
            val prev = updatedSeats[p.position]
            updatedSeats[p.position] = (prev ?: p).copy(
                username = p.username.ifEmpty { prev?.username.orEmpty() },
                stockPic = p.stockPic ?: prev?.stockPic,
                avatarUrl = p.avatarUrl ?: prev?.avatarUrl,
                cardsInHand = handSize,
                bid = null,
                tricksWon = 0,
                askedHelp = false,
                hsi = hsiByPosition[p.position],
            )
        }
        for (pos in 1..seatCount) {
            updatedSeats[pos]?.let { s ->
                updatedSeats[pos] = s.copy(
                    cardsInHand = handSize,
                    bid = null,
                    tricksWon = 0,
                    askedHelp = false,
                    hsi = hsiByPosition[pos] ?: s.hsi,
                )
            }
        }

        val firstBidder = Positions.nextClockwise(dealer, seatCount)
        val bidOrder = (0 until seatCount).map { ((firstBidder - 1 + it) % seatCount) + 1 }
        val myPos = position ?: state.myPosition
        val role = when {
            position != null && state.viewerRole != "lazyWatcher" -> "seat"
            position == null && state.viewerRole == "none" -> "spectator"
            else -> state.viewerRole
        }

        val startLogLine = "Hand $handSize — Trump: ${trumpLogLabel(trump)}"
        val startLog = appendLog(state.log, startLogLine, type = "system")

        val next = state.copy(
            gameId = gameId,
            mode = mode,
            stage = SnapshotStage.BIDDING,
            phase = GamePhase.BIDDING,
            viewerRole = role,
            myPosition = myPos,
            hand = sortedHand,
            handNo = handNo,
            handSize = handSize,
            dealer = dealer,
            dealSeq = state.dealSeq + 1,
            trump = trump,
            trumpBroken = false,
            currentTurn = firstBidder,
            turnAction = "bid",
            bidsByPosition = (1..seatCount).associateWith { null },
            bidOrder = bidOrder,
            teamBids = null,
            mults = TeamPair(1, 1),
            gybForbidden = null,
            trickNumber = 1,
            leadPosition = null,
            currentTrick = emptyList(),
            tricks = TeamPair(0, 0),
            trickHistory = emptyList(),
            score = TeamPair(score1, score2),
            gybScores = gybScores ?: state.gybScores,
            rainbows = TeamPair(0, 0),
            seats = updatedSeats,
            draw = DrawState(active = false),
            shoulderPosition = shoulder?.position ?: state.shoulderPosition,
            shoulderHand = if (shoulder != null) sortedShoulder else state.shoulderHand,
            shoulderHsi = shoulder?.hsi ?: state.shoulderHsi,
            log = startLog,
            bidClock = null,
            activeHint = null,
            // A hand score tip arrives with the next deal: up until closed, the next tip, or my own bid or card
            activeTip = state.activeTip.takeIf { state.gameId == null || state.gameId == gameId },
            pending = null,
            effects = emptyList(),
        )

        val cues = mutableListOf<TableCue>(TableCue.BidClockUpdated(null, "deal"))
        if (!catchUp) {
            cues.add(TableCue.DealSound)
            if (next.myTurnToBid) {
                cues.add(TableCue.TurnOpened(gameId, next.dealSeq, "bid", 0))
            }
        }
        return ReduceResult(next, cues)
    }

    private fun appendLog(
        current: List<TableLogEntry>,
        message: String,
        type: String = "system",
        position: Int? = null,
    ): List<TableLogEntry> =
        (current + TableLogEntry(id = nextId(), message = message, type = type, position = position)).takeLast(500)

    /**
     * A rule tip: up over the table for a seat holder, and one private log line (a watched seat's tip
     * is the card only). Away from the bidding and the play it is the line only, as on iOS.
     */
    fun onTutorialTip(state: TableState, tip: AssistHint): ReduceResult {
        if (tip.watchedPosition != null) return ReduceResult(state.copy(activeTip = tip))
        val line = AssistRules.tipLogLine(tip)
        val noted = state.log.any { it.type == "hint" && it.message.startsWith(AssistRules.TUTORIAL_ROW_LABEL) }
        val logged = state.log.any { it.type == "hint" && it.message.removeSuffix(AssistRules.PRIVATE_NOTE) == line }
        val atTable = state.phase == GamePhase.BIDDING || state.phase == GamePhase.PLAYING
        return ReduceResult(
            state.copy(
                log = if (logged) state.log else appendLog(state.log, if (noted) line else line + AssistRules.PRIVATE_NOTE, type = "hint"),
                activeTip = if (atTable && state.viewerRole == "seat") tip else state.activeTip,
            ),
        )
    }

    private fun trumpLogLabel(trump: Card): String = when (trump.suit) {
        Suit.SPADES -> "${trump.rank.display}\u2660\uFE0E"
        Suit.HEARTS -> "${trump.rank.display}\u2665\uFE0E"
        Suit.DIAMONDS -> "${trump.rank.display}\u2666\uFE0E"
        Suit.CLUBS -> "${trump.rank.display}\u2663\uFE0E"
        Suit.JOKER -> if (trump.rank == Rank.HI) "High Joker" else "Low Joker"
    }

    fun onBidReceived(
        state: TableState,
        position: Int,
        bid: String,
        bidArray: List<String?>?,
        catchUp: Boolean = false,
    ): ReduceResult {
        val updatedBids = state.bidsByPosition.toMutableMap()
        if (bidArray != null && bidArray.isNotEmpty()) {
            for (pos in 1..state.seatCount) {
                bidArray.getOrNull(pos - 1)?.let { updatedBids[pos] = it }
            }
        }
        updatedBids[position] = bid

        val updatedSeats = state.seats.toMutableMap()
        updatedSeats[position]?.let { updatedSeats[position] = it.copy(bid = bid, askedHelp = false) }

        val pending = if (state.pending?.action == "bid" && state.myPosition == position) null else state.pending
        val effects = if (!catchUp && BidRules.isBore(bid)) {
            state.effects + TableVisualEffect.Bore(nextId(), bid)
        } else {
            state.effects
        }

        val bidClock = if (state.bidClock?.position == position) null else state.bidClock
        val cues = mutableListOf<TableCue>()
        if (state.bidClock?.position == position) {
            cues.add(TableCue.BidClockUpdated(null, "bid"))
        }
        if (state.myPosition == position) {
            cues.add(TableCue.TurnClosed)
        }

        val nextLog = appendLog(state.log, "${state.ownerName(position)} bid $bid", type = "bid", position = position)
        val clearHint = state.myPosition == position || state.shoulderPosition == position
        val clearTip = clearHint
        val liveMults = if (state.mode == GameMode.CLASSIC) {
            TeamPair(
                BidRules.teamMultiplier(updatedBids[1], updatedBids[3]),
                BidRules.teamMultiplier(updatedBids[2], updatedBids[4]),
            )
        } else {
            state.mults
        }

        return ReduceResult(
            state.copy(
                bidsByPosition = updatedBids,
                mults = liveMults,
                seats = updatedSeats,
                log = nextLog,
                bidClock = bidClock,
                pending = pending,
                activeHint = if (clearHint) null else state.activeHint,
                activeTip = if (clearTip) null else state.activeTip,
                effects = effects,
            ),
            cues,
        )
    }

    fun onDoneBidding(
        state: TableState,
        bids: List<String?>,
        lead: Int,
        teamBids: TeamPair,
        mults: TeamPair,
        gybForbidden: ForbiddenBidInfo?,
        catchUp: Boolean = false,
    ): ReduceResult {
        val bidsMap = (1..state.seatCount).associateWith { pos -> bids.getOrNull(pos - 1) ?: state.bidsByPosition[pos] }
        val updatedSeats = state.seats.mapValues { (pos, s) -> s.copy(bid = bidsMap[pos], askedHelp = false) }
        val viewerBase = if (state.isPureSpectator) 1 else (state.myPosition ?: 1)
        val summaryLine = if (state.mode == GameMode.GYB) {
            val order = (0 until 3).map { ((viewerBase - 1 + it) % 3) + 1 }
            val parts = order.joinToString(", ") { pos -> "${state.ownerName(pos)}: ${bidsMap[pos] ?: "-"}" }
            "Bidding complete — $parts"
        } else {
            val partner = Positions.partnerOf(viewerBase)
            val opp1 = Positions.nextClockwise(viewerBase, 4)
            val opp2 = Positions.partnerOf(opp1)
            val side: (Int, Int) -> String = { a, b ->
                "${state.ownerName(a)}/${state.ownerName(b)}: ${bidsMap[a] ?: "-"}/${bidsMap[b] ?: "-"}"
            }
            "Bidding complete — ${side(viewerBase, partner)}, ${side(opp1, opp2)}"
        }
        val nextLog = appendLog(state.log, summaryLine, type = "bid")

        val next = state.copy(
            stage = SnapshotStage.PLAYING,
            phase = GamePhase.PLAYING,
            bidsByPosition = bidsMap,
            seats = updatedSeats,
            teamBids = teamBids,
            mults = mults,
            gybForbidden = gybForbidden,
            currentTurn = lead,
            turnAction = "play",
            leadPosition = lead,
            trickNumber = 1,
            currentTrick = emptyList(),
            log = nextLog,
            bidClock = null,
            activeHint = null,
            pending = null,
        )
        val cues = mutableListOf<TableCue>(TableCue.BidClockUpdated(null, "doneBidding"))
        if (!catchUp && next.myTurnToPlay && next.gameId != null) {
            cues.add(TableCue.TurnOpened(next.gameId, next.dealSeq, "play", 1))
        }
        return ReduceResult(next, cues)
    }

    fun onDestroyHands(state: TableState): ReduceResult = ReduceResult(
        state.copy(
            stage = SnapshotStage.REDEAL,
            hand = emptyList(),
            shoulderHand = emptyList(),
            bidsByPosition = emptyMap(),
            bidClock = null,
            activeHint = null,
            pending = null,
        ),
        listOf(TableCue.BidClockUpdated(null, "redeal"), TableCue.TurnClosed),
    )

    fun onUpdateTurn(state: TableState, currentTurn: Int, catchUp: Boolean = false): ReduceResult {
        val prevTurn = state.currentTurn
        val updatedSeats = state.seats.mapValues { (pos, s) ->
            if (pos != currentTurn && s.askedHelp) s.copy(askedHelp = false) else s
        }
        val candidate = state.copy(
            currentTurn = currentTurn,
            turnAction = if (state.phase == GamePhase.BIDDING) "bid" else "play",
            seats = updatedSeats,
        )
        val keepHint = candidate.activeHint?.takeIf { AssistRules.stillLiveOnTurnUpdate(it, candidate) }
        val next = if (keepHint === candidate.activeHint) candidate else candidate.copy(activeHint = keepHint)
        val cues = mutableListOf<TableCue>()
        if (state.bidClock != null && state.bidClock.position != currentTurn) {
            cues.add(TableCue.BidClockUpdated(null, "turn"))
        }
        val becameMyTurn = prevTurn != currentTurn && (next.myTurnToBid || next.myTurnToPlay)
        if (!catchUp && becameMyTurn && next.gameId != null) {
            val action = if (next.phase == GamePhase.BIDDING) "bid" else "play"
            cues.add(TableCue.TurnOpened(next.gameId, next.dealSeq, action, next.trickNumber))
        } else if (prevTurn == state.myPosition && currentTurn != state.myPosition) {
            cues.add(TableCue.TurnClosed)
        }
        return ReduceResult(next, cues)
    }

    fun onCardPlayed(
        state: TableState,
        card: Card,
        position: Int,
        trumpBroken: Boolean,
        catchUp: Boolean = false,
    ): ReduceResult {
        val entry = PlayedCardEntry(position, card)
        val updatedTrick = if (state.currentTrick.any { it.position == position }) {
            state.currentTrick
        } else {
            state.currentTrick + entry
        }
        val leadPos = state.leadPosition ?: updatedTrick.firstOrNull()?.position
        val updatedHand = if (state.myPosition == position) state.hand.filterNot { it == card } else state.hand
        val updatedShoulderHand = if (state.shoulderPosition == position) {
            state.shoulderHand.filterNot { it == card }
        } else {
            state.shoulderHand
        }

        val updatedSeats = state.seats.toMutableMap()
        updatedSeats[position]?.let { s ->
            updatedSeats[position] = s.copy(
                cardsInHand = (s.cardsInHand - 1).coerceAtLeast(0),
                askedHelp = false,
            )
        }

        val confirmedMyPending = state.pending?.action == "play" && state.myPosition == position && state.pending.card == card
        val pending = if (confirmedMyPending) null else state.pending

        val overTrump = !catchUp && TrickRules.isOverTrump(updatedTrick, state.trump, state.seatCount)
        val effects = if (overTrump) state.effects + TableVisualEffect.OverTrump(nextId()) else state.effects

        val cues = mutableListOf<TableCue>()
        if (!catchUp) {
            if (!confirmedMyPending) {
                cues.add(TableCue.CardPlayedSound(position, state.myPosition == position, overTrump))
            } else if (overTrump) {
                cues.add(TableCue.CardPlayedSound(position, isMine = true, overTrump = true))
            }
            if (state.myPosition == position) {
                cues.add(TableCue.TurnClosed)
            }
        }

        val isTrickFull = updatedTrick.size >= state.seatCount
        val clearHint = state.myPosition == position || state.shoulderPosition == position
        val clearTip = clearHint
        val next = state.copy(
            stage = if (isTrickFull) SnapshotStage.TRICK_RESOLVING else SnapshotStage.PLAYING,
            currentTurn = if (isTrickFull) null else state.currentTurn,
            hand = updatedHand,
            shoulderHand = updatedShoulderHand,
            trumpBroken = state.trumpBroken || trumpBroken,
            leadPosition = leadPos,
            currentTrick = updatedTrick,
            seats = updatedSeats,
            pending = pending,
            activeHint = if (clearHint) null else state.activeHint,
            activeTip = if (clearTip) null else state.activeTip,
            effects = effects,
        )
        return ReduceResult(next, cues)
    }

    fun onTrickComplete(state: TableState, winner: Int, catchUp: Boolean = false): ReduceResult {
        val updatedSeats = state.seats.toMutableMap()
        updatedSeats[winner]?.let { s -> updatedSeats[winner] = s.copy(tricksWon = s.tricksWon + 1) }

        val updatedTricks = if (state.mode == GameMode.CLASSIC) {
            if (Positions.teamOf(winner) == 1) state.tricks.copy(team1 = state.tricks.team1 + 1)
            else state.tricks.copy(team2 = state.tricks.team2 + 1)
        } else {
            state.tricks
        }

        val historyEntry = if (state.currentTrick.isNotEmpty()) {
            SnapshotTrickHistoryEntry(
                winner = winner,
                lead = state.leadPosition ?: state.currentTrick.first().position,
                cards = state.currentTrick.map { it.card },
            )
        } else null

        val effects = if (!catchUp && state.currentTrick.isNotEmpty()) {
            state.effects + TableVisualEffect.TrickSweep(nextId(), winner, state.currentTrick)
        } else {
            state.effects
        }

        val isOurs = when {
            state.isPureSpectator -> false
            state.myPosition == null -> false
            state.mode == GameMode.GYB -> winner == state.myPosition
            else -> Positions.teamOf(winner) == Positions.teamOf(state.myPosition)
        }
        val cues = if (!catchUp) listOf(TableCue.TrickWonSound(winner, isOurs)) else emptyList()

        val trickLogMsg = if (state.mode == GameMode.GYB) {
            val base = if (state.isPureSpectator && state.shoulderPosition == null) 1 else state.effectiveViewerPosition
            val order = (0 until 3).map { ((base - 1 + it) % 3) + 1 }
            val tally = order.joinToString(", ") { p -> "${state.ownerName(p)} ${updatedSeats[p]?.tricksWon ?: 0}" }
            "${state.ownerName(winner)} won the trick ($tally)"
        } else {
            val viewerTeam = Positions.teamOf(state.effectiveViewerPosition)
            val mine = if (viewerTeam == 1) updatedTricks.team1 else updatedTricks.team2
            val theirs = if (viewerTeam == 1) updatedTricks.team2 else updatedTricks.team1
            "${state.ownerName(winner)} won the trick ($mine-$theirs)"
        }
        val nextLog = appendLog(state.log, trickLogMsg, type = "trick", position = winner)

        return ReduceResult(
            state.copy(
                stage = SnapshotStage.PLAYING,
                currentTurn = null,
                currentTrick = emptyList(),
                leadPosition = winner,
                trickNumber = state.trickNumber + 1,
                tricks = updatedTricks,
                trickHistory = if (historyEntry != null) state.trickHistory + historyEntry else state.trickHistory,
                seats = updatedSeats,
                log = nextLog,
                effects = effects,
            ),
            cues,
        )
    }

    fun onHandComplete(
        state: TableState,
        score: TeamPair,
        team1Tricks: Int,
        team2Tricks: Int,
        gybScores: List<Int>?,
        gybMade: List<Int>?,
        scorecardRow: ScorecardHand?,
        catchUp: Boolean = false,
    ): ReduceResult {
        val updatedScorecard = if (scorecardRow != null) {
            val filtered = state.scorecard.filterNot { it.handNo == scorecardRow.handNo }
            (filtered + scorecardRow).sortedBy { it.handNo }
        } else {
            state.scorecard
        }

        val cues = mutableListOf<TableCue>()
        if (!catchUp) {
            if (state.isPureSpectator || state.myPosition == null) {
                cues.add(TableCue.HandEndedSound(made = null, isPureSpectator = true))
            } else if (state.mode == GameMode.GYB) {
                val mySeat = state.seats[state.myPosition]
                val bidNum = mySeat?.bid?.toIntOrNull()
                val made = bidNum != null && mySeat.tricksWon == bidNum
                cues.add(TableCue.HandEndedSound(made = made, isPureSpectator = false))
            } else {
                val myTeam = Positions.teamOf(state.myPosition)
                val teamBid = if (myTeam == 1) state.teamBids?.team1 ?: 0 else state.teamBids?.team2 ?: 0
                val tricks = if (myTeam == 1) team1Tricks else team2Tricks
                cues.add(TableCue.HandEndedSound(made = tricks >= teamBid, isPureSpectator = false))
            }
        }

        var nextLog = appendLog(state.log, "--- HAND COMPLETE ---", type = "score")
        if (state.mode == GameMode.GYB && gybScores != null) {
            val base = if (state.isPureSpectator) 1 else (state.myPosition ?: 1)
            val order = (0 until 3).map { ((base - 1 + it) % 3) + 1 }
            val forbidden = scorecardRow?.forbidden ?: state.gybForbidden
            for (pos in order) {
                val oldSc = state.gybScores.getOrElse(pos - 1) { 0 }
                val newSc = gybScores.getOrElse(pos - 1) { oldSc }
                val delta = newSc - oldSc
                val change = if (delta >= 0) "+$delta" else "$delta"
                val bidStr = state.bidsByPosition[pos] ?: state.seats[pos]?.bid ?: "-"
                val won = state.seats[pos]?.tricksWon ?: 0
                val forbiddenHit = forbidden != null && forbidden.position == pos && won == forbidden.bid
                val forbiddenTag = if (forbiddenHit) " (Forbidden Bid)" else ""
                nextLog = appendLog(
                    nextLog,
                    "${state.ownerName(pos)}: Bid $bidStr, Won $won$forbiddenTag, $change → $newSc",
                    type = "score",
                    position = pos,
                )
            }
        } else {
            fun note(mult: Int, rainbows: Int): String {
                val parts = mutableListOf<String>()
                if (mult > 1) parts.add("${mult}x")
                if (rainbows > 0) parts.add("rainbow +${rainbows * 10}")
                return if (parts.isEmpty()) "" else " (${parts.joinToString(", ")})"
            }
            val a1 = note(state.mults.team1, state.rainbows.team1)
            val a2 = note(state.mults.team2, state.rainbows.team2)
            val base = if (state.isPureSpectator) 1 else (state.myPosition ?: 1)
            val partner = Positions.partnerOf(base)
            val opp1 = Positions.nextClockwise(base, 4)
            val opp2 = Positions.partnerOf(opp1)
            fun pairLine(a: Int, b: Int): String {
                val isTeam1 = Positions.teamOf(a) == 1
                val won = if (isTeam1) team1Tricks else team2Tricks
                val now = if (isTeam1) score.team1 else score.team2
                val was = if (isTeam1) state.score.team1 else state.score.team2
                val delta = now - was
                val change = if (delta >= 0) "+$delta" else "$delta"
                val bA = state.bidsByPosition[a] ?: state.seats[a]?.bid ?: "-"
                val bB = state.bidsByPosition[b] ?: state.seats[b]?.bid ?: "-"
                val suffix = if (isTeam1) a1 else a2
                return "${state.ownerName(a)}/${state.ownerName(b)}: Bid $bA/$bB, Won $won, $change → $now$suffix"
            }
            nextLog = appendLog(nextLog, pairLine(base, partner), type = "score")
            nextLog = appendLog(nextLog, pairLine(opp1, opp2), type = "score")
        }

        return ReduceResult(
            state.copy(
                stage = SnapshotStage.HAND_RESOLVING,
                score = score,
                tricks = TeamPair(team1Tricks, team2Tricks),
                gybScores = gybScores ?: state.gybScores,
                gybMade = gybMade ?: state.gybMade,
                scorecard = updatedScorecard,
                log = nextLog,
                bidClock = null,
                activeHint = null,
            ),
            cues,
        )
    }

    fun onGameEnd(state: TableState, endData: GameEndData, catchUp: Boolean = false): ReduceResult {
        val outcome = when {
            state.isPureSpectator || state.myPosition == null -> "neutral"
            state.mode == GameMode.GYB && endData.gybWinners != null -> when {
                endData.gybWinners.size == 1 && endData.gybWinners.first() == state.myPosition -> "win"
                state.myPosition in endData.gybWinners -> "neutral"
                else -> "lose"
            }
            else -> {
                val myTeam = Positions.teamOf(state.myPosition)
                val mine = if (myTeam == 1) endData.score.team1 else endData.score.team2
                val theirs = if (myTeam == 1) endData.score.team2 else endData.score.team1
                when {
                    mine > theirs -> "win"
                    mine < theirs -> "lose"
                    else -> "neutral"
                }
            }
        }
        val cues = mutableListOf<TableCue>(TableCue.BidClockUpdated(null, "gameEnd"), TableCue.TurnClosed)
        if (!catchUp) cues.add(TableCue.GameEndedSound(outcome))

        return ReduceResult(
            state.copy(
                stage = SnapshotStage.ENDED,
                phase = GamePhase.ENDED,
                score = endData.score,
                gybScores = endData.gybScores ?: state.gybScores,
                gybMade = endData.gybMade ?: state.gybMade,
                scorecard = endData.scorecard.ifEmpty { state.scorecard },
                gameEnd = endData,
                bidClock = null,
                pending = null,
                activeHint = null,
                activeTip = null,
            ),
            cues,
        )
    }

    fun onRainbow(state: TableState, position: Int, catchUp: Boolean = false): ReduceResult {
        val effects = if (!catchUp) state.effects + TableVisualEffect.Rainbow(nextId(), position) else state.effects
        val rainbows = if (Positions.teamOf(position) == 1) {
            state.rainbows.copy(team1 = state.rainbows.team1 + 1)
        } else {
            state.rainbows.copy(team2 = state.rainbows.team2 + 1)
        }
        val nextLog = appendLog(state.log, "${state.ownerName(position)} has a rainbow! (+10)", type = "rainbow", position = position)
        return ReduceResult(state.copy(rainbows = rainbows, log = nextLog, effects = effects))
    }

    fun onChatMessage(
        state: TableState,
        position: Int?,
        username: String,
        message: String,
        isSpectator: Boolean,
        logOpen: Boolean,
        myUsername: String? = null,
    ): ReduceResult {
        val entry = TableLogEntry(
            id = nextId(),
            message = message,
            type = "chat",
            username = username,
            position = position,
            isSpectator = isSpectator,
        )
        val bubble = SeatChatBubble(
            id = nextId(),
            position = position,
            username = username,
            message = message,
            isSpectator = isSpectator,
        )
        val isMine = myUsername != null && username.equals(myUsername, ignoreCase = true)
        // The server names every bot "🤖 …", which no player's name can be: its table talk
        // shows in the log and over the seat but never badges the chat icon.
        val isBot = username.startsWith("🤖")
        return ReduceResult(
            state.copy(
                log = (state.log + entry).takeLast(500),
                unreadLogCount = when {
                    logOpen -> 0
                    isMine || isBot -> state.unreadLogCount
                    else -> state.unreadLogCount + 1
                },
                chatBubbles = (state.chatBubbles.filterNot { it.position == position && it.isSpectator == isSpectator } + bubble).takeLast(6),
            )
        )
    }

    fun onGameLogEntry(
        state: TableState,
        message: String,
        type: String,
        fault: LogFaultInfo?,
        help: LogHelpInfo?,
        tutorial: LogTutorialInfo?,
        logOpen: Boolean,
    ): ReduceResult {
        val updatedSeats = state.seats.toMutableMap()
        help?.position?.let { pos ->
            updatedSeats[pos]?.let { updatedSeats[pos] = it.copy(askedHelp = true) }
        }
        tutorial?.let { t ->
            updatedSeats[t.position]?.let { updatedSeats[t.position] = it.copy(tutorial = t.on) }
        }
        val entry = TableLogEntry(
            id = nextId(),
            message = message,
            type = type,
            position = fault?.position ?: help?.position ?: tutorial?.position,
            fault = fault,
            help = help,
            tutorial = tutorial,
        )
        // System log lines do not increment unread chat badge (only other players' chat does).
        return ReduceResult(
            state.copy(
                seats = updatedSeats,
                log = (state.log + entry).takeLast(500),
                unreadLogCount = if (logOpen) 0 else state.unreadLogCount,
            )
        )
    }
}
