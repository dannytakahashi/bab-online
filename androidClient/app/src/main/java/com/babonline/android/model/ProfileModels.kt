package com.babonline.android.model

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Which games the stats pages count, in the order shown. All games until the player picks another (owner 2026-12-19). */
enum class StatsScope(val wire: String, val label: String, val menuLabel: String) {
    ALL("all", "All", "All games"),
    HUMAN("human", "Humans", "Human games"),
    BOTS("bots", "Bots", "Bot games");

    companion object {
        val DEFAULT = ALL

        fun fromWire(raw: String?): StatsScope = entries.firstOrNull { it.wire == raw } ?: DEFAULT
    }
}

data class EarnedBadge(
    val id: String,
    val name: String,
    val description: String,
    val earnedAt: String? = null,
)

/**
 * Matches `server/game/tournamentRecord.js` `recentResult` and iOS `TournamentHistory.Result`.
 */
data class TournamentRecentResult(
    val id: String = "",
    val name: String = "",
    val completedAt: String? = null,
    val totalRounds: Int = 0,
    val players: Int = 0,
    val place: Int? = null,
    val won: Boolean = false,
    val winners: List<String> = emptyList(),
    val cutWinner: String? = null,
) {
    fun resultLabel(): String = when {
        won -> if (winners.size > 1) "Won (tied)" else "Won"
        place != null -> ordinal(place) + if (players > 0) " of $players" else ""
        else -> "Finished"
    }

    fun metaLine(locale: Locale = Locale.getDefault(), zoneId: ZoneId = ZoneId.systemDefault()): String {
        val parts = mutableListOf<String>()
        completedAt?.let { iso ->
            runCatching {
                val inst = Instant.parse(iso)
                DateTimeFormatter.ofPattern("MMM d, yyyy", locale).withZone(zoneId).format(inst)
            }.getOrNull()?.let { parts.add(it) }
        }
        if (players > 0) parts.add("$players players")
        if (totalRounds > 0) parts.add(if (totalRounds == 1) "1 round" else "$totalRounds rounds")
        return parts.joinToString(" · ")
    }

    fun cutLine(username: String): String? {
        val w = cutWinner?.takeIf { it.isNotEmpty() } ?: return null
        return if (w.equals(username, ignoreCase = true)) "Won cut for a buck" else "Cut for a buck: $w"
    }

    companion object {
        fun ordinal(k: Int): String {
            val tens = k % 100
            if (tens in 11..13) return "${k}th"
            return when (k % 10) {
                1 -> "${k}st"
                2 -> "${k}nd"
                3 -> "${k}rd"
                else -> "${k}th"
            }
        }
    }
}

data class ProfileTournaments(
    val played: Int = 0,
    val won: Int = 0,
    val cutWins: Int = 0,
    val cutPlayed: Int = 0,
    val recent: List<TournamentRecentResult> = emptyList(),
) {
    val isEmpty: Boolean get() = played == 0 && cutPlayed == 0
    val cutStat: String? get() = if (cutPlayed > 0) "$cutWins of $cutPlayed" else null
}

data class ProfileStatCell(
    val id: String,
    val label: String,
    val value: String,
    val spokenLabel: String,
)

/**
 * Exact stored profile totals from `server/socket/profileHandlers.js` and iOS `PlayerProfile.swift`.
 */
data class PlayerStatsSummary(
    val gamesPlayed: Double = 0.0,
    val wins: Double = 0.0,
    val losses: Double = 0.0,
    val totalPoints: Double = 0.0,
    val totalTricksBid: Double = 0.0,
    val totalTricksTaken: Double = 0.0,
    val totalHands: Double = 0.0,
    val totalSets: Double = 0.0,
    val totalSetPoints: Double = 0.0,
    val totalFaults: Double = 0.0,
    val totalHSI: Double = 0.0,
) {
    val cells: List<ProfileStatCell>
        get() {
            fun fixed(v: Double, digits: Int) = "%.${digits}f".format(Locale.US, v)
            fun count(v: Double) = Math.round(v).toString()
            fun per(total: Double, digits: Int = 1) = if (gamesPlayed > 0) fixed(total / gamesPlayed, digits) else "0"
            val winRate = if (gamesPlayed > 0) fixed(wins / gamesPlayed * 100.0, 1) + "%" else "0%"
            val tricksPerBid = if (totalTricksBid > 0) fixed(totalTricksTaken / totalTricksBid, 2) else "0"
            val setRate = if (totalHands > 0) fixed(totalSets / totalHands * 100.0, 1) + "%" else "0%"
            val hsi = if (totalHands > 0) fixed(totalHSI / totalHands, 1) else "0"
            return listOf(
                ProfileStatCell("gamesPlayed", "Games Played", count(gamesPlayed), "Games played"),
                ProfileStatCell("wins", "Wins", count(wins), "Wins"),
                ProfileStatCell("losses", "Losses", count(losses), "Losses"),
                ProfileStatCell("winRate", "Win Rate", winRate, "Win rate"),
                ProfileStatCell("pointsPerGame", "Points/Game", per(totalPoints), "Points per game"),
                ProfileStatCell("bidsPerGame", "Bids/Game", per(totalTricksBid), "Bids per game"),
                ProfileStatCell("tricksPerGame", "Tricks/Game", per(totalTricksTaken), "Tricks per game"),
                ProfileStatCell("tricksPerBid", "Tricks/Bid", tricksPerBid, "Tricks per bid"),
                ProfileStatCell("setRate", "Set Rate", setRate, "Set rate"),
                ProfileStatCell("drag", "Drag", per(totalSetPoints), "Drag"),
                ProfileStatCell("faultsPerGame", "Faults/Game", per(totalFaults, 2), "Faults per game"),
                ProfileStatCell("hsi", "HSI", hsi, "Hand strength index"),
            )
        }
}

data class PlayerProfileData(
    val username: String,
    val stockPic: Int? = null,
    val avatarUrl: String? = null,
    val stats: PlayerStatsSummary = PlayerStatsSummary(),
    val tournaments: ProfileTournaments? = null,
    val badges: List<EarnedBadge> = emptyList(),
    val scope: StatsScope = StatsScope.HUMAN,
)

enum class LeaderboardColumn(
    val key: String,
    val title: String,
    val defaultAscending: Boolean,
) {
    GAMES_PLAYED("gamesPlayed", "Games", false),
    WIN_RATE("winRate", "Win %", false),
    RATING("rating", "Rating", false),
    POINTS_PER_GAME("pointsPerGame", "Pts/Game", false),
    BIDS_PER_GAME("bidsPerGame", "Bids/Game", false),
    TRICKS_PER_BID("tricksPerBid", "Tricks/Bid", true),
    SET_RATE("setRate", "Set %", true),
    DRAG("drag", "Drag", true),
    AVG_HSI("avgHSI", "HSI", false);

    fun value(row: LeaderboardRow): Double = when (this) {
        GAMES_PLAYED -> row.gamesPlayed.toDouble()
        WIN_RATE -> row.winRate
        RATING -> (row.rating ?: 0).toDouble()
        POINTS_PER_GAME -> row.pointsPerGame
        BIDS_PER_GAME -> row.bidsPerGame
        TRICKS_PER_BID -> row.tricksPerBid
        SET_RATE -> row.setRate
        DRAG -> row.drag
        AVG_HSI -> row.avgHsi
    }

    fun format(row: LeaderboardRow): String = when (this) {
        GAMES_PLAYED -> "${row.gamesPlayed}"
        WIN_RATE, SET_RATE -> "%.1f%%".format(Locale.US, value(row))
        RATING -> when {
            row.isPopulation -> "—"
            row.rating != null -> if (row.ratingError != null) "${row.rating} ±${row.ratingError}" else "${row.rating}"
            row.ratingGames != null && row.ratingGames > 0 -> "${ratingGamesToGo(row.ratingGames)} to go"
            else -> "—"
        }
        TRICKS_PER_BID -> "%.2f".format(Locale.US, value(row))
        else -> "%.1f".format(Locale.US, value(row))
    }

    fun spoken(row: LeaderboardRow): String = when (this) {
        RATING -> when {
            row.isPopulation -> "No rating"
            row.rating != null -> if (row.ratingError != null) {
                "Rating ${row.rating}, plus or minus ${row.ratingError}"
            } else {
                "Rating ${row.rating}"
            }
            row.ratingGames != null && row.ratingGames > 0 -> {
                val left = ratingGamesToGo(row.ratingGames)
                "$left more ${if (left == 1) "game" else "games"} until a first rating"
            }
            else -> "No rating"
        }
        else -> "$title ${format(row)}"
    }

    companion object {
        const val RATED_GAMES = 30

        /** The games left to a first rating, for a player with some graded. */
        private fun ratingGamesToGo(graded: Int): Int = (RATED_GAMES - graded).coerceAtLeast(1)

        /**
         * What a rating means in words (the web's `explainRating`, RatingTip.js; the same words in
         * every client): the games in 100 won with Mary bots in the other three seats. Null with no
         * graded game and for the Population row.
         */
        fun explainRating(row: LeaderboardRow, isMe: Boolean): String? {
            if (row.isPopulation) return null
            val rating = row.rating ?: run {
                if (row.ratingGames == null || row.ratingGames <= 0) return null
                val left = ratingGamesToGo(row.ratingGames)
                return "$left more ${if (left == 1) "game" else "games"} until a first rating."
            }
            val whose = if (isMe) "Your" else "${row.username}'s"
            val team = if (isMe) "your team" else "${row.username}'s team"
            val wins = Math.round(100 / (1 + Math.pow(10.0, (1500 - rating) / 400.0))).toInt()
            val off = Math.abs(wins - 50)
            val games = if (off == 1) "win" else "wins"
            val seats = "With Mary bots in the other three seats, $team would win about $wins games in 100"
            val text = when {
                wins < 50 -> "$whose choices cost about $off $games in 100. $seats instead of 50."
                wins > 50 -> "$whose choices add about $off $games in 100. $seats instead of 50."
                else -> "$whose choices are about as good as the Mary bot's. $seats."
            }
            val error = row.ratingError ?: return text
            return "$text The true rating is very likely between ${rating - error} and ${rating + error}."
        }

        const val RATING_NOTE =
            "Rating compares your bids and plays with Mary's, our strongest bot (1500). A first rating takes $RATED_GAMES games."
    }
}

/**
 * Exact wire fields from `server/socket/profileHandlers.js` `fillLeaderboard` and iOS `LeaderboardEntry.swift`.
 */
data class LeaderboardRow(
    val username: String,
    val isPopulation: Boolean = false,
    val stockPic: Int? = null,
    val avatarUrl: String? = null,
    val gamesPlayed: Int = 0,
    val winRate: Double = 0.0,
    val pointsPerGame: Double = 0.0,
    val bidsPerGame: Double = 0.0,
    val tricksPerBid: Double = 0.0,
    val setRate: Double = 0.0,
    val drag: Double = 0.0,
    val faultsPerGame: Double = 0.0,
    val avgHsi: Double = 0.0,
    val rating: Int? = null,
    val ratingError: Int? = null,
    val ratingGames: Int? = null,
) {
    companion object {
        /**
         * Stable sort matching web `LeaderboardPage.js` and iOS `LeaderboardSort.sorted`, keeping
         * Population in sorted position and assigning 1-based ranks strictly to non-Population rows.
         * For [LeaderboardColumn.RATING], rated players always come first (ordered by `rating` in the
         * chosen direction), followed by unrated rows ordered by `ratingGames` highest first (null = -1).
         */
        fun sortAndRank(
            rows: List<LeaderboardRow>,
            column: LeaderboardColumn,
            ascending: Boolean,
        ): List<Pair<Int?, LeaderboardRow>> {
            val ordered = rows.withIndex().sortedWith { a, b ->
                val cmp = if (column == LeaderboardColumn.RATING) {
                    val aRated = !a.value.isPopulation && a.value.rating != null
                    val bRated = !b.value.isPopulation && b.value.rating != null
                    when {
                        aRated != bRated -> if (aRated) -1 else 1
                        aRated -> {
                            val rCmp = a.value.rating!!.compareTo(b.value.rating!!)
                            if (ascending) rCmp else -rCmp
                        }
                        else -> {
                            val ag = if (a.value.isPopulation) -1 else (a.value.ratingGames ?: -1)
                            val bg = if (b.value.isPopulation) -1 else (b.value.ratingGames ?: -1)
                            bg.compareTo(ag)
                        }
                    }
                } else {
                    val x = column.value(a.value)
                    val y = column.value(b.value)
                    if (x != y) {
                        if (ascending) x.compareTo(y) else y.compareTo(x)
                    } else {
                        0
                    }
                }
                if (cmp != 0) cmp else a.index.compareTo(b.index)
            }.map { it.value }

            var rankCounter = 0
            return ordered.map { row ->
                if (row.isPopulation) null to row
                else {
                    rankCounter += 1
                    rankCounter to row
                }
            }
        }
    }
}

data class RecordEntry(
    val label: String,
    val value: String,
    val holder: String,
    val detail: String? = null,
    val extraLines: List<String> = emptyList(),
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
