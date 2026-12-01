package com.babonline.android.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

val BabJson: Json = Json {
    ignoreUnknownKeys = true
    isLenient = true
    coerceInputValues = true
    explicitNulls = false
}

enum class SnapshotStage(val wire: String) {
    CREATED("CREATED"),
    DRAWING("DRAWING"),
    DRAW_RESOLVING("DRAW_RESOLVING"),
    TEAMS_ANNOUNCED("TEAMS_ANNOUNCED"),
    DEALING("DEALING"),
    BIDDING("BIDDING"),
    REDEAL("REDEAL"),
    PLAYING("PLAYING"),
    TRICK_RESOLVING("TRICK_RESOLVING"),
    HAND_RESOLVING("HAND_RESOLVING"),
    ENDED("ENDED"),
    ABORTED("ABORTED");

    companion object {
        fun fromWire(raw: String?): SnapshotStage? = entries.firstOrNull { it.wire == raw }
    }
}

@Serializable
data class TeamPair(
    val team1: Int = 0,
    val team2: Int = 0,
)

@Serializable
data class SnapshotAssist(
    val uses: Int = 0,
    val freeUses: Int = 3,
    val assisted: Boolean = false,
    val unlimited: Boolean? = null,
    val tutorial: Boolean? = null,
    val auto: Boolean? = null,
)

@Serializable
data class SnapshotShoulder(
    val position: Int,
    val hand: List<Card> = emptyList(),
    val hsi: Double? = null,
)

@Serializable
data class SnapshotViewer(
    val role: String = "none",
    val position: Int? = null,
    val ownerView: String? = null,
    val canAct: Boolean = false,
    val assist: SnapshotAssist? = null,
    val shoulder: SnapshotShoulder? = null,
)

@Serializable
data class SnapshotDeal(
    val handNo: Int = 1,
    val handSize: Int = 12,
    val dealer: Int = 1,
    val bidder: Int = 2,
    val dealSeq: Int = 1,
)

@Serializable
data class SnapshotTurn(
    val position: Int,
    val action: String,
)

@Serializable
data class SnapshotBids(
    val byPosition: List<JsonElement?> = emptyList(),
    val order: List<Int> = emptyList(),
    val teamBids: TeamPair? = null,
    val mults: TeamPair = TeamPair(1, 1),
) {
    fun normalizedByPosition(): List<String?> = byPosition.map { el ->
        when (el) {
            is JsonPrimitive -> el.contentOrNull?.takeIf { it != "null" }
            else -> null
        }
    }
}

@Serializable
data class SnapshotTrickCard(
    val position: Int,
    val card: Card,
)

@Serializable
data class SnapshotTrick(
    val number: Int? = null,
    val leadPosition: Int? = null,
    val cards: List<SnapshotTrickCard> = emptyList(),
)

@Serializable
data class SnapshotTrickHistoryEntry(
    val winner: Int,
    val lead: Int,
    val cards: List<Card> = emptyList(),
)

@Serializable
data class SnapshotSeat(
    val position: Int,
    val username: String = "",
    val pic: JsonElement? = null,
    val hasCustomPic: Boolean = false,
    val customPic: String? = null,
    val ownerUsername: String? = null,
    val controller: String = "human",
    val presence: String = "connected",
    val isBot: Boolean = false,
    val lazy: Boolean = false,
    val offered: Boolean = false,
    val graceDeadline: Long? = null,
    val resignableAt: Long? = null,
    val cardsInHand: Int = 0,
    val avatarUrl: String? = null,
    val tutorial: Boolean? = null,
    val askedHelp: Boolean? = null,
) {
    val stockPic: Int?
        get() = (pic as? JsonPrimitive)?.intOrNull
}

@Serializable
data class SnapshotEntrant(
    val username: String? = null,
    val isBot: Boolean = false,
    val presence: String = "connected",
    val hasDrawn: Boolean = false,
)

@Serializable
data class SnapshotDrawEntry(
    val drawOrder: Int,
    val username: String? = null,
    val isBot: Boolean = false,
    val card: Card,
    val position: Int? = null,
)

@Serializable
data class PlannedTeamMember(
    val username: String,
    val isBot: Boolean = false,
)

@Serializable
data class SnapshotDraw(
    val deckRemaining: Int? = null,
    val drawn: List<SnapshotDrawEntry> = emptyList(),
    val viewerDrawOrder: Int? = null,
    val teams: List<List<PlannedTeamMember>>? = null,
    val rotate: Boolean? = null,
)

@Serializable
data class SpectatorEntry(
    val username: String,
    val pic: JsonElement? = null,
    val avatarUrl: String? = null,
    val shoulder: Int? = null,
) {
    val stockPic: Int?
        get() = (pic as? JsonPrimitive)?.intOrNull
}

@Serializable
data class SnapshotWatching(
    val spectators: List<SpectatorEntry> = emptyList(),
    val count: Int = 0,
)

@Serializable
data class SnapshotTournament(
    val tournamentId: String,
    val name: String = "",
    val roundNumber: Int? = null,
    val totalRounds: Int = 4,
)

@Serializable
data class LogFaultInfo(
    val position: Int,
    val bid: Int,
    val took: Int,
)

@Serializable
data class LogHelpInfo(
    val position: Int,
)

@Serializable
data class LogTutorialInfo(
    val position: Int,
    val on: Boolean,
)

@Serializable
data class SnapshotLogEntry(
    val message: String,
    val type: String = "system",
    val position: Int? = null,
    val at: Long? = null,
    val fault: LogFaultInfo? = null,
    val help: LogHelpInfo? = null,
    val tutorial: LogTutorialInfo? = null,
)

@Serializable
data class SnapshotResume(
    val kind: String,
    val inMs: Long = 0L,
)

@Serializable
data class SnapshotBidClock(
    val position: Int,
    val inMs: Long,
    val durationMs: Long = 30_000L,
)

@Serializable
data class ForbiddenBidInfo(
    val position: Int,
    val bid: Int,
)

@Serializable
data class ScorecardHand(
    val handNo: Int,
    val handSize: Int,
    val trump: Card? = null,
    val dealer: Int = 1,
    val bids: List<JsonElement?> = emptyList(),
    val took: List<Int> = emptyList(),
    val points: List<Int> = emptyList(),
    val scores: List<Int> = emptyList(),
    val faults: List<Int> = emptyList(),
    val set: List<Boolean>? = null,
    val forbidden: ForbiddenBidInfo? = null,
) {
    fun normalizedBids(): List<String?> = bids.map { el ->
        when (el) {
            is JsonPrimitive -> el.contentOrNull?.takeIf { it != "null" }
            else -> null
        }
    }

    val isValid: Boolean
        get() {
            val bs = normalizedBids()
            return handNo in 1..13 &&
                handSize in 1..13 &&
                bs.size in 3..4 &&
                bs.all { it != null && isValidWireBid(it) } &&
                took.size == bs.size &&
                points.size in 2..3 &&
                scores.size == points.size
        }

    companion object {
        fun isValidWireBid(b: String): Boolean {
            val n = b.toIntOrNull()
            if (n != null) return n in 0..13 && n.toString() == b
            return b == "B" || b == "2B" || b == "3B" || b == "4B"
        }
    }
}

@Serializable
data class GybSnapshotOverlay(
    val scores: List<Int> = listOf(0, 0, 0),
    val made: List<Int> = listOf(0, 0, 0),
    val hands: Int? = null,
    val forbidden: ForbiddenBidInfo? = null,
    val trickHistory: List<SnapshotTrickHistoryEntry>? = null,
)

@Serializable
data class TableSnapshot(
    val v: Int,
    val gameId: String,
    val seq: Int,
    val serverTime: Long = 0L,
    val stage: String,
    val partial: List<String> = emptyList(),
    val viewer: SnapshotViewer = SnapshotViewer(),
    val hand: List<Card>? = null,
    val deal: SnapshotDeal? = null,
    val trump: Card? = null,
    val trumpBroken: Boolean = false,
    val turn: SnapshotTurn? = null,
    val bids: SnapshotBids = SnapshotBids(),
    val trick: SnapshotTrick = SnapshotTrick(),
    val tricks: TeamPair = TeamPair(),
    val tricksByPosition: List<Int> = listOf(0, 0, 0, 0),
    val trickHistory: List<SnapshotTrickHistoryEntry> = emptyList(),
    val score: TeamPair = TeamPair(),
    val rainbows: TeamPair = TeamPair(),
    val hsi: List<Double?>? = null,
    val seats: List<SnapshotSeat> = emptyList(),
    val entrants: List<SnapshotEntrant>? = null,
    val draw: SnapshotDraw? = null,
    val spectatorCount: Int = 0,
    val watching: SnapshotWatching = SnapshotWatching(),
    val tournament: SnapshotTournament? = null,
    val log: List<SnapshotLogEntry> = emptyList(),
    val resume: SnapshotResume? = null,
    val bidClock: SnapshotBidClock? = null,
    val scorecard: List<ScorecardHand>? = null,
) {
    val parsedStage: SnapshotStage? get() = SnapshotStage.fromWire(stage)
    val isSupported: Boolean get() = v == 2 && parsedStage != null
}
