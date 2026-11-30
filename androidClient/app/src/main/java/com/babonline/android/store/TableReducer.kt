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
                TableLogEntry(
                    id = nextId(),
                    message = entry.message,
                    type = entry.type,
                    position = entry.position,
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
                        username = it.username,
                        card = it.card,
                        isBot = it.isBot,
                        position = it.position,
                    )
                },
                plannedTeams = d.teams,
                isRotatePartners = d.rotate == true,
                announcedTeam1 = if (stage == SnapshotStage.TEAMS_ANNOUNCED) {
                    listOfNotNull(seatsMap[1]?.username, seatsMap[3]?.username).takeIf { it.isNotEmpty() }
                } else null,
                announcedTeam2 = if (stage == SnapshotStage.TEAMS_ANNOUNCED) {
                    listOfNotNull(seatsMap[2]?.username, seatsMap[4]?.username).takeIf { it.isNotEmpty() }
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
            activeHint = if (sameGame) current.activeHint else null,
            activeTip = if (sameGame) current.activeTip else null,
            disconnectOffers = disconnectOffers,
            pending = keepPending,
            gameEnd = null,
            abortedReason = null,
            unreadableReason = null,
            snapshotRetryCount = 0,
            chatBubbles = if (sameGame) current.chatBubbles else emptyList(),
            effects = emptyList(),
        )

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
            bidClock = null,
            activeHint = null,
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
        updatedSeats[position]?.let { updatedSeats[position] = it.copy(bid = bid) }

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

        return ReduceResult(
            state.copy(
                bidsByPosition = updatedBids,
                seats = updatedSeats,
                bidClock = bidClock,
                pending = pending,
                activeHint = if (state.myPosition == position) null else state.activeHint,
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
        val updatedSeats = state.seats.mapValues { (pos, s) -> s.copy(bid = bidsMap[pos]) }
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
        val next = state.copy(
            currentTurn = currentTurn,
            turnAction = if (state.phase == GamePhase.BIDDING) "bid" else "play",
        )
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
            updatedSeats[position] = s.copy(cardsInHand = (s.cardsInHand - 1).coerceAtLeast(0))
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
        val next = state.copy(
            stage = if (isTrickFull) SnapshotStage.TRICK_RESOLVING else SnapshotStage.PLAYING,
            hand = updatedHand,
            shoulderHand = updatedShoulderHand,
            trumpBroken = state.trumpBroken || trumpBroken,
            leadPosition = leadPos,
            currentTrick = updatedTrick,
            seats = updatedSeats,
            pending = pending,
            activeHint = if (state.myPosition == position) null else state.activeHint,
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

        return ReduceResult(
            state.copy(
                stage = SnapshotStage.PLAYING,
                currentTrick = emptyList(),
                leadPosition = winner,
                trickNumber = state.trickNumber + 1,
                tricks = updatedTricks,
                trickHistory = if (historyEntry != null) state.trickHistory + historyEntry else state.trickHistory,
                seats = updatedSeats,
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

        return ReduceResult(
            state.copy(
                stage = SnapshotStage.HAND_RESOLVING,
                score = score,
                tricks = TeamPair(team1Tricks, team2Tricks),
                gybScores = gybScores ?: state.gybScores,
                gybMade = gybMade ?: state.gybMade,
                scorecard = updatedScorecard,
                bidClock = null,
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
        return ReduceResult(state.copy(rainbows = rainbows, effects = effects))
    }

    fun onChatMessage(
        state: TableState,
        position: Int?,
        username: String,
        message: String,
        isSpectator: Boolean,
        logOpen: Boolean,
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
        return ReduceResult(
            state.copy(
                log = (state.log + entry).takeLast(250),
                unreadLogCount = if (logOpen) 0 else state.unreadLogCount + 1,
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
        return ReduceResult(
            state.copy(
                seats = updatedSeats,
                log = (state.log + entry).takeLast(250),
                unreadLogCount = if (logOpen) 0 else state.unreadLogCount + 1,
            )
        )
    }
}
