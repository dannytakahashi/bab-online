package com.babonline.android.model

import com.babonline.android.rules.PlayedCardEntry

enum class GamePhase {
    WAITING,
    DRAWING,
    BIDDING,
    PLAYING,
    ENDED,
}

data class SeatInfo(
    val position: Int,
    val username: String,
    val stockPic: Int? = null,
    val avatarUrl: String? = null,
    val ownerUsername: String? = null,
    val controller: String = "human",
    val presence: String = "connected",
    val isBot: Boolean = false,
    val isNativeBot: Boolean = false,
    val isLazy: Boolean = false,
    val offeredResign: Boolean = false,
    val cardsInHand: Int = 0,
    val bid: String? = null,
    val tricksWon: Int = 0,
    val socketId: String? = null,
    val tutorial: Boolean = false,
    val askedHelp: Boolean = false,
    val hsi: Double? = null,
) {
    val ownerName: String get() = ownerUsername?.takeIf { it.isNotEmpty() } ?: username
    val isDisconnected: Boolean get() = controller == "human" && (presence == "grace" || presence == "resignable")
    val isGone: Boolean get() = presence == "gone" || presence == "none"
    val isHumanSeat: Boolean get() = controller != "bot" && !isNativeBot && ownerUsername != null
}

data class DrawEntry(
    val drawOrder: Int,
    val username: String,
    val card: Card,
    val isBot: Boolean = false,
    val position: Int? = null,
)

data class DrawState(
    val active: Boolean = false,
    val hasDrawn: Boolean = false,
    val myDrawOrder: Int? = null,
    val myCard: Card? = null,
    val drawn: List<DrawEntry> = emptyList(),
    val plannedTeams: List<List<PlannedTeamMember>>? = null,
    val isRotatePartners: Boolean = false,
    val announcedTeam1: List<String>? = null,
    val announcedTeam2: List<String>? = null,
    val teamsAnnouncedAtMs: Long? = null,
)

data class BidClockState(
    val position: Int,
    val deadlineElapsedMs: Long,
    val durationMs: Long,
)

data class AssistHint(
    val source: String, // "help" or "tutorial"
    val kind: String,   // "bid", "card", "tip", "status"
    val turnKey: String = "",
    val headline: String = "",
    val reasons: List<String> = emptyList(),
    val details: List<String> = emptyList(),
    val uses: Int = 0,
    val freeUses: Int = 3,
    val assisted: Boolean = false,
    val counted: Boolean = false,
    val confidence: String? = null,
    val suggestedBid: String? = null,
    val suggestedCard: Card? = null,
    val tipId: String? = null,
    val note: String? = null,
    val watchedPosition: Int? = null,
    val unlimited: Boolean = false,
)

data class AssistState(
    val tutorial: Boolean = false,
    val auto: Boolean = false,
    val uses: Int = 0,
    val freeUses: Int = 3,
    val assisted: Boolean = false,
    val unlimited: Boolean = false,
)

data class TableLogEntry(
    val id: Long,
    val message: String,
    val type: String = "system", // system, chat, bid, trick, score, rainbow, help, hint
    val username: String? = null,
    val position: Int? = null,
    val isSpectator: Boolean = false,
    val timestampMs: Long = System.currentTimeMillis(),
    val fault: LogFaultInfo? = null,
    val help: LogHelpInfo? = null,
    val tutorial: LogTutorialInfo? = null,
)

data class PlayerEndStats(
    val position: Int,
    val username: String,
    val totalBids: Int = 0,
    val totalTricks: Int = 0,
    val setsCaused: Int = 0,
    val totalHsi: Double = 0.0,
    val avgHsi: Double = 0.0,
)

data class GameEndData(
    val score: TeamPair = TeamPair(),
    val playerStats: List<PlayerEndStats> = emptyList(),
    val tournamentId: String? = null,
    val gybScores: List<Int>? = null,
    val gybMade: List<Int>? = null,
    val gybWinners: List<Int>? = null,
    val scorecard: List<ScorecardHand> = emptyList(),
)

data class DisconnectBannerOffer(
    val position: Int,
    val username: String,
    val idle: Boolean = false,
)

data class PendingSubmission(
    val reqId: String,
    val action: String, // "bid" or "play"
    val bid: String? = null,
    val card: Card? = null,
    val dealSeq: Int,
    val trickNo: Int,
    val attempt: Int = 0,
)

data class SeatChatBubble(
    val id: Long,
    val position: Int?,
    val username: String,
    val message: String,
    val isSpectator: Boolean,
    val createdAtMs: Long = System.currentTimeMillis(),
)

sealed interface TableVisualEffect {
    val id: Long
    data class Bore(override val id: Long, val level: String) : TableVisualEffect
    data class OverTrump(override val id: Long) : TableVisualEffect
    data class Rainbow(override val id: Long, val position: Int) : TableVisualEffect
    data class TrickSweep(
        override val id: Long,
        val winnerPosition: Int,
        val cards: List<PlayedCardEntry>,
    ) : TableVisualEffect
}

data class TableState(
    val gameId: String? = null,
    val mode: GameMode = GameMode.CLASSIC,
    val stage: SnapshotStage = SnapshotStage.CREATED,
    val phase: GamePhase = GamePhase.WAITING,
    val viewerRole: String = "none", // seat, lazyWatcher, spectator, entrant, none
    val myPosition: Int? = null,
    val ownerView: String? = null,
    val canAct: Boolean = false,
    val hand: List<Card> = emptyList(),
    val handNo: Int = 1,
    val handSize: Int = 12,
    val dealer: Int = 1,
    val dealSeq: Int = 0,
    val trump: Card? = null,
    val trumpBroken: Boolean = false,
    val currentTurn: Int? = null,
    val turnAction: String? = null, // "bid" or "play"
    val bidsByPosition: Map<Int, String?> = emptyMap(),
    val bidOrder: List<Int> = emptyList(),
    val teamBids: TeamPair? = null,
    val mults: TeamPair = TeamPair(1, 1),
    val gybForbidden: ForbiddenBidInfo? = null,
    val trickNumber: Int = 1,
    val leadPosition: Int? = null,
    val currentTrick: List<PlayedCardEntry> = emptyList(),
    val tricks: TeamPair = TeamPair(),
    val trickHistory: List<SnapshotTrickHistoryEntry> = emptyList(),
    val score: TeamPair = TeamPair(),
    val gybScores: List<Int> = listOf(0, 0, 0),
    val gybMade: List<Int> = listOf(0, 0, 0),
    val rainbows: TeamPair = TeamPair(),
    val seats: Map<Int, SeatInfo> = emptyMap(),
    val entrants: List<SnapshotEntrant> = emptyList(),
    val draw: DrawState = DrawState(),
    val spectators: List<SpectatorEntry> = emptyList(),
    val spectatorCount: Int = 0,
    val shoulderPosition: Int? = null,
    val shoulderHand: List<Card> = emptyList(),
    val shoulderHsi: Double? = null,
    val tournamentId: String? = null,
    val tournamentName: String? = null,
    val tournamentRound: Int? = null,
    val tournamentTotalRounds: Int? = null,
    val log: List<TableLogEntry> = emptyList(),
    val unreadLogCount: Int = 0,
    val scorecard: List<ScorecardHand> = emptyList(),
    val bidClock: BidClockState? = null,
    val assistState: AssistState = AssistState(),
    val activeHint: AssistHint? = null,
    val activeTip: AssistHint? = null,
    val disconnectOffers: List<DisconnectBannerOffer> = emptyList(),
    val pending: PendingSubmission? = null,
    val leaveOutcomeVerified: Boolean = false,
    val gameEnd: GameEndData? = null,
    val abortedReason: String? = null,
    val unreadableReason: String? = null,
    val snapshotRetryCount: Int = 0,
    val chatBubbles: List<SeatChatBubble> = emptyList(),
    val effects: List<TableVisualEffect> = emptyList(),
    /** "Take back control" was tapped (or /active typed) and no answer came yet: the button shows progress. */
    val takingBackControl: Boolean = false,
) {
    val seatCount: Int get() = mode.seatCount
    val isSpectator: Boolean get() = viewerRole == "spectator"
    val isLazy: Boolean get() = viewerRole == "lazyWatcher" || (myPosition != null && seats[myPosition]?.isLazy == true)
    val isPureSpectator: Boolean get() = isSpectator && !isLazy

    /**
     * The "Take back control" button at my seat: I own this seat and a bot plays it. The server's
     * `/active` turns exactly that seat human again (lazyBot or resignBot, owner connected:
     * docs/claude/server-seats.md, "Rejoin as a lazy or resigned owner, and /active"); a seat that
     * was left for good (`gone`) cannot come back, and nothing is offered once the game is over.
     */
    val showTakeBackControl: Boolean
        get() = isLazy &&
            myPosition != null &&
            seats[myPosition]?.presence != "gone" &&
            phase != GamePhase.ENDED &&
            abortedReason == null
    val effectiveViewerPosition: Int get() = myPosition ?: shoulderPosition ?: 1
    val displayedHand: List<Card>
        get() = if (isPureSpectator && shoulderPosition != null) shoulderHand else hand
    val provisionalPlayCard: Card?
        get() {
            val p = pending ?: return null
            if (p.action != "play" || p.card == null) return null
            val pos = myPosition ?: return null
            if (currentTrick.any { it.position == pos }) return null
            return p.card
        }
    val displayedHandForRender: List<Card>
        get() {
            val prov = provisionalPlayCard ?: return displayedHand
            return if (isPureSpectator) displayedHand else displayedHand.filterNot { it == prov }
        }
    val myTurnToBid: Boolean
        get() = !isPureSpectator &&
            !isLazy &&
            phase == GamePhase.BIDDING &&
            myPosition != null &&
            currentTurn == myPosition &&
            bidsByPosition[myPosition] == null &&
            pending == null
    /**
     * Keeps the bid sheet visible (disabled with spinner) while a submitted bid is awaiting
     * server ack, and hides cleanly as soon as `bidsByPosition[myPosition]` lands (`table-3`).
     */
    val showMyBidSheet: Boolean
        get() = myTurnToBid ||
            (!isPureSpectator && !isLazy && phase == GamePhase.BIDDING && myPosition != null && pending?.action == "bid")
    val myTurnToPlay: Boolean
        get() = !isPureSpectator &&
            !isLazy &&
            phase == GamePhase.PLAYING &&
            stage == SnapshotStage.PLAYING &&
            myPosition != null &&
            currentTurn == myPosition &&
            pending == null &&
            currentTrick.none { it.position == myPosition }
    val hasNativeBot: Boolean
        get() = seats.values.any { it.isNativeBot || it.controller == "bot" }

    fun ownerName(position: Int): String = seats[position]?.ownerName ?: "P$position"
}
