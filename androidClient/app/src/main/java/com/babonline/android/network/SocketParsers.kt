package com.babonline.android.network

import com.babonline.android.model.*
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicLong

/**
 * Lenient JSON parsers for all BAB Online S2C payloads.
 */
object SocketParsers {
    private val lineIdGen = AtomicLong(1L)

    fun parseCard(obj: JSONObject?): Card? {
        if (obj == null) return null
        return Card.fromStrings(obj.optString("suit", ""), obj.optString("rank", ""))
    }

    fun parseCardList(arr: JSONArray?): List<Card> {
        if (arr == null) return emptyList()
        val out = mutableListOf<Card>()
        for (i in 0 until arr.length()) {
            parseCard(arr.optJSONObject(i))?.let { out.add(it) }
        }
        return out
    }

    fun parseChatLine(obj: JSONObject?): ChatLine? {
        if (obj == null) return null
        val msg = obj.optString("message", "")
        if (msg.isEmpty()) return null
        return ChatLine(
            id = lineIdGen.getAndIncrement(),
            username = obj.optString("username", ""),
            message = msg,
            timestampMs = obj.optLong("timestamp", System.currentTimeMillis()),
            isSystem = obj.optBoolean("system", false) || obj.optString("type", "") == "system",
            isSpectator = obj.optBoolean("isSpectator", false),
        )
    }

    fun parseChatList(arr: JSONArray?): List<ChatLine> {
        if (arr == null) return emptyList()
        return (0 until arr.length()).mapNotNull { parseChatLine(arr.optJSONObject(it)) }
    }

    fun parseLobbySummary(obj: JSONObject?): LobbySummary? {
        if (obj == null) return null
        val id = obj.optString("id", "").ifEmpty { return null }
        val playersArr = obj.optJSONArray("players")
        val players = if (playersArr != null) {
            (0 until playersArr.length()).mapNotNull { i ->
                val p = playersArr.optJSONObject(i) ?: return@mapNotNull null
                LobbySummaryPlayer(
                    username = p.optString("username", ""),
                    ready = p.optBoolean("ready", false),
                )
            }
        } else emptyList()

        val memberNames = obj.optJSONArray("memberUsernames")?.let { arr ->
            (0 until arr.length()).mapNotNull { arr.optString(it, "").takeIf { s -> s.isNotEmpty() } }
        } ?: emptyList()

        val mode = GameMode.fromWire(obj.optString("mode", "classic"))
        return LobbySummary(
            id = id,
            name = obj.optString("name", "Game Lobby"),
            playerCount = obj.optInt("playerCount", players.size),
            maxPlayers = obj.optInt("maxPlayers", mode.seatCount),
            players = players,
            createdAt = obj.optLong("createdAt", 0L),
            memberCount = if (obj.has("memberCount") && !obj.isNull("memberCount")) obj.optInt("memberCount") else null,
            capacity = if (obj.has("capacity") && !obj.isNull("capacity")) obj.optInt("capacity") else null,
            memberUsernames = memberNames,
            mode = mode,
            seats = obj.optInt("seats", mode.seatCount),
        )
    }

    fun parseInProgressGame(obj: JSONObject?): InProgressGame? {
        if (obj == null) return null
        val gameId = obj.optString("gameId", "").ifEmpty { return null }
        val players = obj.optJSONArray("players")?.let { arr ->
            (0 until arr.length()).mapNotNull { i ->
                val p = arr.optJSONObject(i) ?: return@mapNotNull null
                InProgressGamePlayer(
                    position = p.optInt("position", i + 1),
                    username = p.optString("username", ""),
                )
            }
        } ?: emptyList()
        val scoreObj = obj.optJSONObject("score")
        val score = TeamPair(
            team1 = scoreObj?.optInt("team1", 0) ?: 0,
            team2 = scoreObj?.optInt("team2", 0) ?: 0,
        )
        val gybScores = obj.optJSONArray("scores")?.let { arr ->
            (0 until arr.length()).map { arr.optInt(it, 0) }
        }
        val mode = GameMode.fromWire(obj.optString("mode", if (gybScores != null) "gyb" else "classic"))
        return InProgressGame(
            gameId = gameId,
            players = players,
            currentHand = obj.optInt("currentHand", 1),
            score = score,
            spectatorCount = obj.optInt("spectatorCount", 0),
            watchers = obj.optJSONArray("watchers")?.let { arr ->
                (0 until arr.length()).mapNotNull { arr.optString(it, "").ifEmpty { null } }
            },
            mode = mode,
            gybScores = gybScores,
            lobbyId = obj.optString("lobbyId", "").takeIf { it.isNotEmpty() && !obj.isNull("lobbyId") },
        )
    }

    fun parseTournamentSummary(obj: JSONObject?): TournamentSummary? {
        if (obj == null) return null
        val id = obj.optString("id", "").ifEmpty { return null }
        return TournamentSummary(
            id = id,
            name = obj.optString("name", "Tournament"),
            playerCount = obj.optInt("playerCount", 0),
            phase = obj.optString("phase", "lobby"),
            currentRound = obj.optInt("currentRound", 0),
            totalRounds = obj.optInt("totalRounds", 4),
            creatorUsername = obj.optString("creatorUsername", "").takeIf { it.isNotEmpty() },
            cut = obj.optBoolean("cut", false),
        )
    }

    fun parseLobbyMembers(payload: JSONObject): List<LobbyMember> {
        val reconnectingSet = payload.optJSONArray("reconnecting")?.let { arr ->
            (0 until arr.length()).map { arr.optString(it, "").lowercase() }.toSet()
        } ?: emptySet()

        val membersArr = payload.optJSONArray("members")
        if (membersArr != null) {
            return (0 until membersArr.length()).mapNotNull { i ->
                val m = membersArr.optJSONObject(i) ?: return@mapNotNull null
                val sid = m.optString("socketId", "")
                val uname = m.optString("username", "")
                LobbyMember(
                    socketId = sid,
                    username = uname,
                    ready = m.optBoolean("ready", false),
                    isBot = m.optBoolean("isBot", false) || sid.startsWith("bot:"),
                    playing = m.optBoolean("playing", true),
                    reconnecting = m.optBoolean("reconnecting", false) || uname.lowercase() in reconnectingSet,
                    returning = m.optBoolean("returning", false),
                    onResults = m.optBoolean("onResults", false),
                )
            }
        }

        val playersArr = payload.optJSONArray("players") ?: return emptyList()
        return (0 until playersArr.length()).mapNotNull { i ->
            val p = playersArr.optJSONObject(i) ?: return@mapNotNull null
            val sid = p.optString("socketId", "")
            val uname = p.optString("username", "")
            LobbyMember(
                socketId = sid,
                username = uname,
                ready = p.optBoolean("ready", false),
                isBot = p.optBoolean("isBot", false) || sid.startsWith("bot:"),
                playing = true,
                reconnecting = uname.lowercase() in reconnectingSet,
            )
        }
    }

    fun parseSnapshot(obj: JSONObject?): TableSnapshot? {
        if (obj == null) return null
        return runCatching {
            BabJson.decodeFromString<TableSnapshot>(obj.toString())
        }.getOrNull()
    }

    fun parseGybOverlay(obj: JSONObject?): GybSnapshotOverlay? {
        if (obj == null) return null
        return runCatching {
            BabJson.decodeFromString<GybSnapshotOverlay>(obj.toString())
        }.getOrNull()
    }

    fun parseScorecardHand(obj: JSONObject?): ScorecardHand? {
        if (obj == null) return null
        return runCatching {
            BabJson.decodeFromString<ScorecardHand>(obj.toString())
        }.getOrNull()
    }

    fun parseAssistHint(obj: JSONObject): AssistHint {
        val reasonsArr = obj.optJSONArray("reasons")
        val reasons = if (reasonsArr != null) {
            (0 until reasonsArr.length()).mapNotNull { reasonsArr.optString(it, "").takeIf { s -> s.isNotEmpty() } }
        } else emptyList()

        val detailsArr = obj.optJSONArray("details")
        val details = if (detailsArr != null) {
            (0 until detailsArr.length()).mapNotNull { detailsArr.optString(it, "").takeIf { s -> s.isNotEmpty() } }
        } else emptyList()

        val suggest = obj.optJSONObject("suggest")
        val suggestedBid = suggest?.opt("bid")?.takeIf { it != JSONObject.NULL }?.toString()
        val suggestedCard = parseCard(suggest?.optJSONObject("card"))

        return AssistHint(
            source = obj.optString("source", "help"),
            kind = obj.optString("kind", "status"),
            turnKey = obj.optString("turnKey", ""),
            headline = obj.optString("headline", ""),
            reasons = reasons,
            details = details,
            uses = obj.optInt("uses", 0),
            freeUses = obj.optInt("freeUses", 3),
            assisted = obj.optBoolean("assisted", false),
            counted = obj.optBoolean("counted", false),
            confidence = obj.optString("confidence", "").takeIf { it.isNotEmpty() },
            suggestedBid = suggestedBid,
            suggestedCard = suggestedCard,
            tipId = obj.optString("tipId", "").takeIf { it.isNotEmpty() },
            note = obj.optString("note", "").takeIf { it.isNotEmpty() },
            watchedPosition = if (obj.has("watched") && !obj.isNull("watched")) obj.optInt("watched") else null,
            unlimited = obj.optBoolean("unlimited", false),
        )
    }

    fun parseBadges(arr: JSONArray?): List<EarnedBadge> {
        if (arr == null) return emptyList()
        val idRegex = Regex("^[a-z0-9]+(-[a-z0-9]+)*$")
        return (0 until arr.length()).mapNotNull { i ->
            val b = arr.optJSONObject(i) ?: return@mapNotNull null
            val id = b.optString("id", "")
            if (id.isEmpty() || id.length > 40 || !idRegex.matches(id)) return@mapNotNull null
            EarnedBadge(
                id = id,
                name = b.optString("name", id),
                description = b.optString("description", ""),
                earnedAt = b.optString("at", "").takeIf { it.isNotEmpty() },
            )
        }
    }

    private fun optDoubleOrZero(obj: JSONObject, key: String): Double {
        if (!obj.has(key) || obj.isNull(key)) return 0.0
        val raw = obj.opt(key)
        if (raw is Boolean) return 0.0
        val d = when (raw) {
            is Number -> raw.toDouble()
            is String -> raw.toDoubleOrNull()
            else -> null
        }
        return if (d != null && d.isFinite()) d else 0.0
    }

    private fun optNullableDouble(obj: JSONObject, key: String): Double? {
        if (!obj.has(key) || obj.isNull(key)) return null
        val raw = obj.opt(key)
        if (raw is Boolean) return null
        val d = when (raw) {
            is Number -> raw.toDouble()
            is String -> raw.toDoubleOrNull()
            else -> null
        }
        return if (d != null && d.isFinite()) d else null
    }

    private fun optNullableInt(obj: JSONObject, key: String): Int? =
        optNullableDouble(obj, key)
            ?.takeIf { kotlin.math.abs(it) < 1e15 }
            ?.let { kotlin.math.round(it).toInt() }

    private fun optStringList(obj: JSONObject, key: String): List<String> {
        val arr = obj.optJSONArray(key) ?: return emptyList()
        return (0 until arr.length()).mapNotNull { i ->
            if (arr.isNull(i)) null else arr.optString(i, "").takeIf { it.isNotEmpty() }
        }
    }

    private fun formatNumber(n: Double): String =
        if (n == kotlin.math.round(n) && kotlin.math.abs(n) < 1e15) n.toLong().toString() else n.toString()

    fun parseLeaderboardResponse(payload: JSONObject): List<LeaderboardRow>? {
        if (!payload.optBoolean("success", false)) return null
        val arr = payload.optJSONArray("leaderboard") ?: return null
        val avatarUrls = payload.optJSONObject("avatarUrls")
        return (0 until arr.length()).mapNotNull { i ->
            val r = arr.optJSONObject(i) ?: return@mapNotNull null
            val uname = r.optString("username", "")
            if (uname.isEmpty()) return@mapNotNull null
            val isPop = r.optBoolean("isPopulation", false)
            LeaderboardRow(
                username = uname,
                isPopulation = isPop,
                stockPic = if (isPop) null else (r.opt("profilePic") as? Number)?.toInt() ?: 1,
                avatarUrl = if (isPop) null else avatarUrls?.optString(uname, "")?.takeIf { it.isNotEmpty() },
                gamesPlayed = kotlin.math.round(optDoubleOrZero(r, "gamesPlayed")).toInt(),
                winRate = optDoubleOrZero(r, "winRate"),
                pointsPerGame = optDoubleOrZero(r, "pointsPerGame"),
                bidsPerGame = optDoubleOrZero(r, "bidsPerGame"),
                tricksPerBid = optDoubleOrZero(r, "tricksPerBid"),
                setRate = optDoubleOrZero(r, "setRate"),
                drag = optDoubleOrZero(r, "drag"),
                faultsPerGame = optDoubleOrZero(r, "faultsPerGame"),
                avgHsi = optDoubleOrZero(r, "avgHSI"),
                rating = if (isPop) null else optNullableInt(r, "rating"),
                ratingError = if (isPop) null else optNullableInt(r, "ratingError"),
                ratingGames = if (isPop) null else optNullableInt(r, "ratingGames"),
            )
        }
    }

    fun parseProfileData(payload: JSONObject): PlayerProfileData? {
        val prof = payload.optJSONObject("profile") ?: return null
        val uname = prof.optString("username", "")
        if (uname.isEmpty()) return null
        val statsObj = prof.optJSONObject("stats") ?: JSONObject()

        val stats = PlayerStatsSummary(
            gamesPlayed = optDoubleOrZero(statsObj, "gamesPlayed"),
            wins = optDoubleOrZero(statsObj, "wins"),
            losses = optDoubleOrZero(statsObj, "losses"),
            totalPoints = optDoubleOrZero(statsObj, "totalPoints"),
            totalTricksBid = optDoubleOrZero(statsObj, "totalTricksBid"),
            totalTricksTaken = optDoubleOrZero(statsObj, "totalTricksTaken"),
            totalHands = optDoubleOrZero(statsObj, "totalHands"),
            totalSets = optDoubleOrZero(statsObj, "totalSets"),
            totalSetPoints = optDoubleOrZero(statsObj, "totalSetPoints"),
            totalFaults = optDoubleOrZero(statsObj, "totalFaults"),
            totalHSI = optDoubleOrZero(statsObj, "totalHSI"),
        )

        val tournObj = prof.optJSONObject("tournaments")
        val cutObj = prof.optJSONObject("cutForABuck")
        val tournaments = if (tournObj != null || cutObj != null) {
            val recentArr = tournObj?.optJSONArray("recent")
            val recent = if (recentArr != null) {
                (0 until recentArr.length()).mapNotNull { i ->
                    val r = recentArr.optJSONObject(i) ?: return@mapNotNull null
                    val placeVal = optNullableDouble(r, "place")?.toInt()?.takeIf { it >= 1 }
                    TournamentRecentResult(
                        id = r.optString("id", r.optString("tournamentId", i.toString())),
                        name = r.optString("name", "Tournament"),
                        completedAt = r.optString("completedAt", "").takeIf { it.isNotEmpty() && !r.isNull("completedAt") },
                        totalRounds = optDoubleOrZero(r, "totalRounds").toInt().coerceAtLeast(0),
                        players = optDoubleOrZero(r, "players").toInt().coerceAtLeast(0),
                        place = placeVal,
                        won = r.optBoolean("won", false),
                        winners = optStringList(r, "winners"),
                        cutWinner = r.optString("cutWinner", "").takeIf { it.isNotEmpty() && !r.isNull("cutWinner") },
                    )
                }.take(5)
            } else emptyList()
            ProfileTournaments(
                played = optDoubleOrZero(tournObj ?: JSONObject(), "played").toInt().coerceAtLeast(0),
                won = optDoubleOrZero(tournObj ?: JSONObject(), "won").toInt().coerceAtLeast(0),
                cutWins = optDoubleOrZero(cutObj ?: JSONObject(), "wins").toInt().coerceAtLeast(0),
                cutPlayed = optDoubleOrZero(cutObj ?: JSONObject(), "played").toInt().coerceAtLeast(0),
                recent = recent,
            )
        } else null

        val picVal = prof.opt("profilePic")
        val stockPic = (picVal as? Number)?.toInt()

        return PlayerProfileData(
            username = uname,
            stockPic = stockPic,
            avatarUrl = payload.optString("avatarUrl", "").takeIf { it.isNotEmpty() },
            stats = stats,
            tournaments = tournaments,
            badges = parseBadges(payload.optJSONArray("badges")),
            scope = StatsScope.fromWire(payload.optString("scope", "human")),
        )
    }

    fun parseCutWireState(cutObj: JSONObject, nowElapsedMs: Long = android.os.SystemClock.elapsedRealtime()): CutForABuckState {
        val stage = CutStage.fromWire(cutObj.optString("stage", "gather"))
        val inMs = if (cutObj.has("inMs") && !cutObj.isNull("inMs")) cutObj.optLong("inMs", -1L).takeIf { it >= 0L } else null
        val endsAt = inMs?.let { nowElapsedMs + it }
        val candidates = optStringList(cutObj, "candidates")
        val participants = optStringList(cutObj, "participants")
        val alive = optStringList(cutObj, "alive")

        val elimRounds = mutableMapOf<String, Int>()
        val leftSet = mutableSetOf<String>()
        val outArr = cutObj.optJSONArray("out")
        if (outArr != null) {
            for (i in 0 until outArr.length()) {
                val o = outArr.optJSONObject(i) ?: continue
                val u = o.optString("username", "")
                if (u.isEmpty()) continue
                elimRounds[u] = o.optInt("round", 0)
                if (o.optBoolean("left", false)) leftSet.add(u)
            }
        }

        val tableHistory = mutableMapOf<String, List<Card>>()
        val tableArr = cutObj.optJSONArray("table")
        if (tableArr != null) {
            for (i in 0 until tableArr.length()) {
                val t = tableArr.optJSONObject(i) ?: continue
                val u = t.optString("username", "")
                if (u.isEmpty()) continue
                val cardsArr = t.optJSONArray("cards") ?: continue
                val cards = (0 until cardsArr.length()).mapNotNull { j -> parseCard(cardsArr.optJSONObject(j)) }
                tableHistory[u] = cards
            }
        }

        val drawnSlots = mutableMapOf<String, Int>()
        val autoDrawn = mutableSetOf<String>()
        if (stage == CutStage.DRAWING) {
            // Wire format is an array [{username, slot, auto?}] (server/game/cutForABuck.js drawnSlots()).
            val drawnArr = cutObj.optJSONArray("drawn")
            if (drawnArr != null) {
                for (i in 0 until drawnArr.length()) {
                    val d = drawnArr.optJSONObject(i) ?: continue
                    val u = d.optString("username", "")
                    if (u.isEmpty()) continue
                    drawnSlots[u] = d.optInt("slot", 0)
                    if (d.optBoolean("auto", false)) autoDrawn.add(u)
                }
            }
        }

        val winner = cutObj.optString("winner", "").takeIf { it.isNotEmpty() && !cutObj.isNull("winner") }
        val finalStage = if (winner != null) CutStage.WINNER else stage
        // During DRAWING (round >= 2), lastReveal belongs to the previous round and must not
        // mask current-round face-down backs or "Drew card" / "Waiting…" status (`state-3`).
        val showLastRevealAsCurrent = finalStage == CutStage.REVEAL || finalStage == CutStage.WINNER
        val lastRevealObj = cutObj.optJSONObject("lastReveal")
        val revealedDraws = if (showLastRevealAsCurrent) {
            lastRevealObj?.optJSONArray("draws")?.let { arr ->
                (0 until arr.length()).mapNotNull { i ->
                    val d = arr.optJSONObject(i) ?: return@mapNotNull null
                    val card = parseCard(d.optJSONObject("card")) ?: return@mapNotNull null
                    CutDrawReveal(d.optString("username", ""), d.optInt("slot", 0), card)
                }
            } ?: emptyList()
        } else {
            emptyList()
        }
        val elimThisRound = if (showLastRevealAsCurrent) {
            lastRevealObj?.let { optStringList(it, "eliminated").toSet() } ?: emptySet()
        } else {
            emptySet()
        }
        val redraw = if (showLastRevealAsCurrent) {
            lastRevealObj?.optBoolean("redraw", false) ?: false
        } else {
            false
        }
        val people = if (participants.isNotEmpty()) participants.size else candidates.size
        val defaultDeck = 54 * maxOf(1, (people + 53) / 54)

        return CutForABuckState(
            active = true,
            stage = finalStage,
            round = cutObj.optInt("round", 0),
            candidates = candidates,
            participants = participants,
            alive = alive,
            eliminatedRounds = elimRounds,
            leftPlayers = leftSet,
            deckCount = cutObj.optInt("deckCount", defaultDeck),
            drawnSlotsByUser = drawnSlots,
            autoDrawnUsers = autoDrawn,
            revealedDraws = revealedDraws,
            lastRevealRound = lastRevealObj?.optInt("round", 0)?.takeIf { it > 0 },
            historyByUser = tableHistory,
            eliminatedThisRound = elimThisRound,
            redraw = redraw,
            winner = winner,
            startsAtElapsedMs = if (finalStage == CutStage.GATHER) endsAt else null,
            closesAtElapsedMs = if (finalStage == CutStage.DRAWING || finalStage == CutStage.REVEAL) endsAt else null,
        )
    }

    fun parseTournamentState(payload: JSONObject, existing: TournamentState = TournamentState()): TournamentState {
        val players = parseTournamentPlayers(payload.optJSONArray("players")) ?: existing.players
        val scoreboard = parseTournamentScoreboard(payload.optJSONArray("scoreboard")) ?: existing.scoreboard
        val activeGames = parseTournamentActiveGames(payload.optJSONArray("activeGames")) ?: existing.activeGames
        val pairings = parseTournamentPairings(payload.optJSONArray("pairings")) ?: existing.pairings
        val messages = payload.optJSONArray("messages")?.let { parseChatList(it) } ?: existing.messages
        val winners = payload.optJSONArray("winners")?.let { arr ->
            (0 until arr.length()).mapNotNull { arr.optString(it, "").takeIf { s -> s.isNotEmpty() } }
        } ?: existing.winners

        val cutResult = payload.optJSONObject("cutForABuck")?.let { c ->
            CutResult(
                winner = c.optString("winner", ""),
                participants = optStringList(c, "participants"),
                rounds = c.optInt("rounds", 0),
            )
        } ?: existing.cutResult

        val cutObj = payload.optJSONObject("cut")
        val cutState = if (cutObj != null) parseCutWireState(cutObj) else existing.cut

        return existing.copy(
            tournamentId = payload.optString("tournamentId", existing.tournamentId ?: ""),
            name = payload.optString("name", existing.name),
            phase = payload.optString("phase", existing.phase),
            currentRound = payload.optInt("currentRound", existing.currentRound),
            totalRounds = payload.optInt("totalRounds", existing.totalRounds),
            players = players,
            messages = messages,
            scoreboard = scoreboard,
            activeGames = activeGames,
            creatorUsername = payload.optString("creatorUsername", existing.creatorUsername ?: "").takeIf { it.isNotEmpty() },
            winners = winners,
            readyDeadlinePassed = if (payload.has("readyDeadlinePassed")) payload.optBoolean("readyDeadlinePassed", false) else existing.readyDeadlinePassed,
            pairings = pairings,
            isSpectator = if (payload.has("isSpectator")) payload.optBoolean("isSpectator", false) else existing.isSpectator,
            cut = cutState,
            cutResult = cutResult,
            rejoiningTournamentId = null,
        )
    }

    fun parseTournamentPlayers(arr: JSONArray?): List<TournamentPlayer>? {
        if (arr == null) return null
        return (0 until arr.length()).mapNotNull { i ->
            val p = arr.optJSONObject(i) ?: return@mapNotNull null
            TournamentPlayer(
                socketId = p.optString("socketId", ""),
                username = p.optString("username", ""),
                stockPic = (p.opt("pic") as? Number)?.toInt(),
                ready = p.optBoolean("ready", false),
                connected = p.optBoolean("connected", true),
                isCreator = p.optBoolean("isCreator", false),
            )
        }
    }

    fun parseTournamentScoreboard(arr: JSONArray?): List<TournamentScoreEntry>? {
        if (arr == null) return null
        return (0 until arr.length()).mapNotNull { i ->
            val s = arr.optJSONObject(i) ?: return@mapNotNull null
            val scores = s.optJSONArray("roundScores")?.let { a ->
                (0 until a.length()).map { idx -> if (a.isNull(idx)) null else a.optInt(idx) }
            } ?: emptyList()
            val details = s.optJSONArray("roundDetails")?.let { a ->
                (0 until a.length()).map { idx ->
                    val d = a.optJSONObject(idx)
                    when {
                        d == null -> null
                        d.optBoolean("missed", false) -> "missed"
                        d.optBoolean("left", false) -> "left"
                        d.optBoolean("aborted", false) -> "aborted"
                        else -> null
                    }
                }
            } ?: emptyList()
            TournamentScoreEntry(
                username = s.optString("username", ""),
                totalScore = s.optInt("totalScore", 0),
                roundScores = scores,
                roundFlags = details,
            )
        }
    }

    fun parseTournamentActiveGames(arr: JSONArray?): List<TournamentActiveGame>? {
        if (arr == null) return null
        return (0 until arr.length()).mapNotNull { i ->
            val g = arr.optJSONObject(i) ?: return@mapNotNull null
            val humans = g.optJSONArray("humanPlayers")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList()
            TournamentActiveGame(
                gameId = g.optString("gameId", ""),
                humanPlayers = humans,
                botCount = g.optInt("botCount", 0),
                status = g.optString("status", "active"),
            )
        }
    }

    fun parseTournamentPairings(arr: JSONArray?): List<TournamentRoundPairings>? {
        if (arr == null) return null
        return (0 until arr.length()).mapNotNull { i ->
            val r = arr.optJSONObject(i) ?: return@mapNotNull null
            val tablesArr = r.optJSONArray("tables")
            val tables = if (tablesArr != null) {
                (0 until tablesArr.length()).mapNotNull { j ->
                    val t = tablesArr.optJSONObject(j) ?: return@mapNotNull null
                    val teamsArr = t.optJSONArray("teams")
                    val teams = if (teamsArr != null) {
                        (0 until teamsArr.length()).map { k ->
                            val teamArr = teamsArr.optJSONArray(k)
                            if (teamArr != null) {
                                (0 until teamArr.length()).map { m ->
                                    if (teamArr.isNull(m)) null else teamArr.optString(m, "").takeIf { it.isNotEmpty() }
                                }
                            } else emptyList()
                        }
                    } else emptyList()
                    TournamentPairingTable(
                        gameId = t.optString("gameId", "").takeIf { it.isNotEmpty() },
                        teams = teams,
                    )
                }
            } else emptyList()
            TournamentRoundPairings(
                roundNumber = r.optInt("roundNumber", i + 1),
                tables = tables,
            )
        }
    }

    fun parseRecordsResponse(payload: JSONObject): List<PeriodRecords> {
        val recordsObj = payload.optJSONObject("records") ?: JSONObject()
        val periodGames = payload.optJSONObject("periodGames")
        val totalGames = optNullableDouble(payload, "totalGames")?.toInt()?.coerceAtLeast(0)
        val periods = listOf(
            "allTime" to "All Time",
            "thisYear" to "This Year",
            "thisMonth" to "This Month",
        )
        return periods.map { (key, title) ->
            val pObj = recordsObj.optJSONObject(key)
            val gamesCount = periodGames?.let { optNullableDouble(it, key)?.toInt()?.coerceAtLeast(0) }
                ?: if (key == "allTime") (totalGames ?: 0) else 0
            val entries = mutableListOf<RecordEntry>()
            val superlatives = mutableListOf<RecordEntry>()

            if (pObj != null) {
                fun addTeamRecord(field: String, valueKey: String, unit: String, label: String, tone: String) {
                    val item = pObj.optJSONObject(field) ?: return
                    val num = optNullableDouble(item, valueKey) ?: return
                    val players = optStringList(item, "players")
                    val holder = if (players.isNotEmpty()) players.joinToString(" & ") else "—"
                    entries.add(
                        RecordEntry(
                            label = label,
                            value = "${formatNumber(num)} ${if (unit == "bags" && num == 1.0) "bag" else unit}",
                            holder = holder,
                            tone = tone,
                        )
                    )
                }

                addTeamRecord("highestScore", "score", "pts", "Highest Score", "success")
                addTeamRecord("lowestScore", "score", "pts", "Lowest Score", "danger")

                pObj.optJSONObject("biggestWin")?.let { win ->
                    val margin = optNullableDouble(win, "margin")
                    if (margin != null) {
                        val wScore = optDoubleOrZero(win, "winnerScore")
                        val lScore = optDoubleOrZero(win, "loserScore")
                        val wPlayers = optStringList(win, "winnerPlayers").joinToString(" & ").ifEmpty { "—" }
                        val lPlayers = optStringList(win, "loserPlayers").joinToString(" & ").ifEmpty { "—" }
                        entries.add(
                            RecordEntry(
                                label = "Biggest Win",
                                value = "${formatNumber(margin)} pt margin",
                                holder = "${formatNumber(wScore)} - ${formatNumber(lScore)}",
                                detail = "W: $wPlayers",
                                extraLines = listOf("L: $lPlayers"),
                                tone = "warning",
                            )
                        )
                    }
                }

                addTeamRecord("mostBags", "bags", "bags", "Most Bags", "neutral")
                addTeamRecord("leastBags", "bags", "bags", "Least Bags", "neutral")

                val supArr = pObj.optJSONArray("superlatives")
                if (supArr != null) {
                    val seenIds = mutableSetOf<String>()
                    for (i in 0 until supArr.length()) {
                        val s = supArr.optJSONObject(i) ?: continue
                        val sTitle = s.optString("title", "").takeIf { it.isNotEmpty() } ?: continue
                        val names = optStringList(s, "names")
                        if (names.isEmpty()) continue
                        val id = s.optString("id", "").ifEmpty { sTitle }
                        if (!seenIds.add(id)) continue
                        val detail = s.optString("detail", "").takeIf { it.isNotEmpty() }
                        superlatives.add(
                            RecordEntry(
                                label = sTitle,
                                value = "",
                                holder = names.joinToString(", "),
                                detail = detail,
                                tone = "gold",
                            )
                        )
                    }
                }
            }

            PeriodRecords(
                periodKey = key,
                title = title,
                gamesCount = gamesCount,
                entries = entries,
                superlatives = superlatives,
            )
        }
    }
}
