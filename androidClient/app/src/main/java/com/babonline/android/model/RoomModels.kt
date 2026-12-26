package com.babonline.android.model

data class ChatLine(
    val id: Long = 0L,
    val username: String,
    val message: String,
    val timestampMs: Long,
    val isSystem: Boolean = false,
    val isSpectator: Boolean = false,
)

data class LobbySummaryPlayer(
    val username: String,
    val ready: Boolean = false,
)

data class LobbySummary(
    val id: String,
    val name: String,
    val playerCount: Int,
    val maxPlayers: Int = 4,
    val players: List<LobbySummaryPlayer> = emptyList(),
    val createdAt: Long = 0L,
    val memberCount: Int? = null,
    val capacity: Int? = null,
    val memberUsernames: List<String> = emptyList(),
    val mode: GameMode = GameMode.CLASSIC,
    val seats: Int = mode.seatCount,
) {
    val effectiveCapacity: Int get() = capacity ?: maxPlayers
    val effectiveCount: Int get() = memberCount ?: playerCount
    val allNames: List<String>
        get() = memberUsernames.ifEmpty { players.map { it.username } }
}

data class InProgressGamePlayer(
    val position: Int,
    val username: String,
)

data class InProgressGame(
    val gameId: String,
    val players: List<InProgressGamePlayer> = emptyList(),
    val currentHand: Int = 1,
    val score: TeamPair = TeamPair(),
    val spectatorCount: Int = 0,
    /** Who is watching, by name; null from a server that sends only the count. */
    val watchers: List<String>? = null,
    val mode: GameMode = GameMode.CLASSIC,
    val gybScores: List<Int>? = null,
    val lobbyId: String? = null,
) {
    /**
     * "ann watching", "ann and bob watching", "ann, bob and 2 more watching" (three names at
     * most), as the web card; the count where the server sends no names; null when nobody is.
     */
    val watchingText: String?
        get() {
            val names = watchers ?: return if (spectatorCount > 0) "$spectatorCount watching" else null
            if (names.isEmpty()) return null
            val shown = if (names.size > 3) names.take(2) + "${names.size - 2} more" else names
            val head = shown.dropLast(1).joinToString(", ")
            return (if (head.isEmpty()) shown.last() else "$head and ${shown.last()}") + " watching"
        }
}

data class TournamentSummary(
    val id: String,
    val name: String,
    val playerCount: Int = 0,
    val phase: String = "lobby",
    val currentRound: Int = 0,
    val totalRounds: Int = 4,
    val creatorUsername: String? = null,
    val cut: Boolean = false,
) {
    val phaseDescription: String
        get() = when {
            phase == "cut" || cut -> "Cut for a buck"
            phase == "lobby" -> "Waiting for players · $totalRounds ${if (totalRounds == 1) "round" else "rounds"}"
            phase == "starting" -> "Starting"
            phase == "round_active" -> "Round $currentRound of $totalRounds"
            phase == "between_rounds" -> "Between rounds ($currentRound/$totalRounds)"
            phase == "complete" -> "Complete"
            else -> phase
        }
}

data class LobbyMember(
    val socketId: String,
    val username: String,
    val ready: Boolean = false,
    val isBot: Boolean = false,
    val playing: Boolean = true,
    val reconnecting: Boolean = false,
    val returning: Boolean = false,
    val onResults: Boolean = false,
)

data class LobbyState(
    val lobbyId: String? = null,
    val name: String = "",
    val mode: GameMode = GameMode.CLASSIC,
    val capacity: Int = 4,
    val host: String? = null,
    val hasSettings: Boolean = false,
    val spectatorsCanTalk: Boolean = true,
    val rotatePartners: Boolean = false,
    val members: List<LobbyMember> = emptyList(),
    val expected: List<String> = emptyList(),
    val messages: List<ChatLine> = emptyList(),
    val rejoiningLobbyId: String? = null,
    val returnFromGameId: String? = null,
    val carriesVoice: Boolean = false,
) {
    val seatLimit: Int get() = mode.seatCount
    val readyCount: Int get() = members.count { it.ready && it.playing }
    fun canAddBot(): Boolean = (members.size + expected.size) < seatLimit
}

// Tournament & Cut for a Buck

data class TournamentPlayer(
    val socketId: String,
    val username: String,
    val stockPic: Int? = null,
    val ready: Boolean = false,
    val connected: Boolean = true,
    val isCreator: Boolean = false,
)

data class TournamentScoreEntry(
    val username: String,
    val totalScore: Int = 0,
    val roundScores: List<Int?> = emptyList(),
    val roundFlags: List<String?> = emptyList(), // "aborted", "left", "missed"
)

data class TournamentActiveGame(
    val gameId: String,
    val humanPlayers: List<String> = emptyList(),
    val botCount: Int = 0,
    val status: String = "active",
)

data class TournamentPairingTable(
    val gameId: String? = null,
    val teams: List<List<String?>> = emptyList(),
)

data class TournamentRoundPairings(
    val roundNumber: Int,
    val tables: List<TournamentPairingTable> = emptyList(),
)

data class CutDrawReveal(
    val username: String,
    val slot: Int,
    val card: Card,
)

data class CutResult(
    val winner: String,
    val participants: List<String> = emptyList(),
    val rounds: Int = 0,
)

enum class CutStage(val wire: String) {
    GATHER("gather"),
    DRAWING("drawing"),
    REVEAL("reveal"),
    WINNER("winner");

    companion object {
        fun fromWire(raw: String?): CutStage = entries.firstOrNull { it.wire == raw } ?: GATHER
    }
}

data class CutForABuckState(
    val active: Boolean = false,
    val stage: CutStage = CutStage.GATHER,
    val round: Int = 0,
    val candidates: List<String> = emptyList(),
    val participants: List<String> = emptyList(),
    val alive: List<String> = emptyList(),
    val eliminatedRounds: Map<String, Int> = emptyMap(),
    val leftPlayers: Set<String> = emptySet(),
    val deckCount: Int = 54,
    val reshuffled: Boolean = false,
    val drawnSlotsByUser: Map<String, Int> = emptyMap(),
    val autoDrawnUsers: Set<String> = emptySet(),
    val revealedDraws: List<CutDrawReveal> = emptyList(),
    val lastRevealRound: Int? = null,
    val historyByUser: Map<String, List<Card>> = emptyMap(),
    val eliminatedThisRound: Set<String> = emptySet(),
    val redraw: Boolean = false,
    val winner: String? = null,
    val closesAtElapsedMs: Long? = null,
    val startsAtElapsedMs: Long? = null,
) {
    val ringPlayers: List<String> get() = participants.ifEmpty { candidates }
    val deckLeft: Int
        get() = if (stage == CutStage.DRAWING) (deckCount - drawnSlotsByUser.size).coerceAtLeast(0) else deckCount

    val freeSlots: List<Int>
        get() {
            val taken = drawnSlotsByUser.values.toSet()
            val n = if (stage == CutStage.DRAWING) deckCount else deckLeft
            return (0 until n.coerceAtLeast(0)).filter { stage != CutStage.DRAWING || it !in taken }
        }

    fun isAlive(me: String?): Boolean =
        me != null && alive.any { it.equals(me, ignoreCase = true) }

    fun hasDrawn(me: String?): Boolean =
        me != null && drawnSlotsByUser.keys.any { it.equals(me, ignoreCase = true) }

    fun canDraw(me: String?, isSpectator: Boolean): Boolean =
        !isSpectator && stage == CutStage.DRAWING && round > 0 && winner == null && isAlive(me) && !hasDrawn(me)

    fun canSayBack(me: String?, isSpectator: Boolean): Boolean =
        !isSpectator && stage == CutStage.DRAWING && round > 0 && winner == null && isAlive(me) &&
            me != null && autoDrawnUsers.any { it.equals(me, ignoreCase = true) }
}

data class TournamentState(
    val tournamentId: String? = null,
    val name: String = "",
    val phase: String = "lobby", // lobby, round_active, between_rounds, cut, complete
    val currentRound: Int = 0,
    val totalRounds: Int = 4,
    val players: List<TournamentPlayer> = emptyList(),
    val messages: List<ChatLine> = emptyList(),
    val scoreboard: List<TournamentScoreEntry> = emptyList(),
    val activeGames: List<TournamentActiveGame> = emptyList(),
    val creatorUsername: String? = null,
    val winners: List<String> = emptyList(),
    val readyDeadlinePassed: Boolean = false,
    val pairings: List<TournamentRoundPairings> = emptyList(),
    val isSpectator: Boolean = false,
    val cut: CutForABuckState = CutForABuckState(),
    val cutResult: CutResult? = null,
    val rejoiningTournamentId: String? = null,
    val voiceStatusFull: Boolean = false,
    val voiceCap: Int? = null,
) {
    fun isHost(username: String?): Boolean =
        username != null && !isSpectator && (creatorUsername.equals(username, ignoreCase = true) ||
            players.any { it.username.equals(username, ignoreCase = true) && it.isCreator })

    fun myReady(username: String?): Boolean =
        username != null && players.any { it.username.equals(username, ignoreCase = true) && it.ready }

    val connectedCount: Int get() = players.count { it.connected }
    val readyConnectedCount: Int get() = players.count { it.connected && it.ready }
    val allConnectedReady: Boolean get() = connectedCount > 0 && connectedCount == readyConnectedCount
}
