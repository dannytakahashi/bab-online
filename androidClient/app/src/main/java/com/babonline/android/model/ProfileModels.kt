package com.babonline.android.model

enum class StatsScope(val wire: String, val label: String) {
    HUMAN("human", "Humans"),
    BOTS("bots", "Bots"),
    ALL("all", "All");

    companion object {
        fun fromWire(raw: String?): StatsScope = entries.firstOrNull { it.wire == raw } ?: HUMAN
    }
}

data class EarnedBadge(
    val id: String,
    val name: String,
    val description: String,
    val earnedAt: String? = null,
)

data class TournamentRecentResult(
    val tournamentId: String = "",
    val name: String = "",
    val rank: Int = 0,
    val playerCount: Int = 0,
    val totalScore: Int = 0,
    val won: Boolean = false,
    val wonCut: Boolean = false,
    val date: String? = null,
)

data class ProfileTournaments(
    val played: Int = 0,
    val won: Int = 0,
    val cutWins: Int = 0,
    val cutPlayed: Int = 0,
    val recent: List<TournamentRecentResult> = emptyList(),
)

data class PlayerStatsSummary(
    val gamesPlayed: Int = 0,
    val gamesWon: Int = 0,
    val winRate: Double = 0.0,
    val totalScore: Int = 0,
    val avgScore: Double = 0.0,
    val totalBids: Int = 0,
    val totalTricks: Int = 0,
    val bidsMade: Int = 0,
    val bidsAttempted: Int = 0,
    val bidSuccessRate: Double = 0.0,
    val setsCaused: Int = 0,
    val setsSuffered: Int = 0,
    val avgHsi: Double = 0.0,
    val bagsPerGame: Double = 0.0,
    val rainbows: Int = 0,
    val boresMade: Int = 0,
    val boresAttempted: Int = 0,
    val rawFields: Map<String, String> = emptyMap(),
)

data class PlayerProfileData(
    val username: String,
    val stockPic: Int? = null,
    val avatarUrl: String? = null,
    val stats: PlayerStatsSummary = PlayerStatsSummary(),
    val tournaments: ProfileTournaments? = null,
    val badges: List<EarnedBadge> = emptyList(),
    val scope: StatsScope = StatsScope.HUMAN,
)

data class LeaderboardRow(
    val rank: Int,
    val username: String,
    val isPopulation: Boolean = false,
    val stockPic: Int? = null,
    val avatarUrl: String? = null,
    val gamesPlayed: Int = 0,
    val wins: Int = 0,
    val winRate: Double = 0.0,
    val avgScore: Double = 0.0,
    val bidMakeRate: Double = 0.0,
    val avgHsi: Double = 0.0,
    val setsCaused: Double = 0.0,
    val bagsPerGame: Double = 0.0,
    val boreRate: Double = 0.0,
)

data class RecordEntry(
    val label: String,
    val value: String,
    val holder: String,
    val detail: String? = null,
    val tone: String = "neutral", // success, danger, warning, gold, neutral
)

data class PeriodRecords(
    val periodKey: String,
    val title: String,
    val gamesCount: Int = 0,
    val entries: List<RecordEntry> = emptyList(),
    val superlatives: List<RecordEntry> = emptyList(),
)

data class PlayerSearchRow(
    val username: String,
    val stockPic: Int? = null,
    val avatarUrl: String? = null,
    val online: Boolean = false,
    val gamesPlayed: Int = 0,
)
