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
            mode = mode,
            gybScores = gybScores,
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

    fun parseProfileData(payload: JSONObject): PlayerProfileData? {
        val prof = payload.optJSONObject("profile") ?: return null
        val statsObj = prof.optJSONObject("stats") ?: JSONObject()
        val rawMap = linkedMapOf<String, String>()
        val keys = statsObj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val v = statsObj.opt(k)
            if (v != null && v != JSONObject.NULL) rawMap[k] = v.toString()
        }

        val gamesPlayed = statsObj.optInt("gamesPlayed", statsObj.optInt("games", 0))
        val gamesWon = statsObj.optInt("gamesWon", statsObj.optInt("wins", 0))
        val winRate = statsObj.optDouble("winRate", if (gamesPlayed > 0) (gamesWon * 100.0 / gamesPlayed) else 0.0)
        val totalScore = statsObj.optInt("totalScore", 0)
        val avgScore = statsObj.optDouble("avgScore", if (gamesPlayed > 0) totalScore.toDouble() / gamesPlayed else 0.0)
        val bidsMade = statsObj.optInt("bidsMade", statsObj.optInt("successfulBids", 0))
        val bidsAttempted = statsObj.optInt("bidsAttempted", statsObj.optInt("totalHands", 0))
        val bidRate = statsObj.optDouble("bidSuccessRate", if (bidsAttempted > 0) bidsMade * 100.0 / bidsAttempted else 0.0)

        val stats = PlayerStatsSummary(
            gamesPlayed = gamesPlayed,
            gamesWon = gamesWon,
            winRate = winRate,
            totalScore = totalScore,
            avgScore = avgScore,
            totalBids = statsObj.optInt("totalBids", 0),
            totalTricks = statsObj.optInt("totalTricks", 0),
            bidsMade = bidsMade,
            bidsAttempted = bidsAttempted,
            bidSuccessRate = bidRate,
            setsCaused = statsObj.optInt("setsCaused", 0),
            setsSuffered = statsObj.optInt("setsSuffered", statsObj.optInt("timesSet", 0)),
            avgHsi = statsObj.optDouble("avgHSI", statsObj.optDouble("averageHSI", 0.0)),
            bagsPerGame = statsObj.optDouble("bagsPerGame", statsObj.optDouble("avgBags", 0.0)),
            rainbows = statsObj.optInt("rainbows", 0),
            boresMade = statsObj.optInt("boresMade", 0),
            boresAttempted = statsObj.optInt("boresAttempted", 0),
            rawFields = rawMap,
        )

        val tournObj = prof.optJSONObject("tournaments")
        val cutObj = prof.optJSONObject("cutForABuck")
        val tournaments = if (tournObj != null || cutObj != null) {
            val recentArr = tournObj?.optJSONArray("recent")
            val recent = if (recentArr != null) {
                (0 until recentArr.length()).mapNotNull { i ->
                    val r = recentArr.optJSONObject(i) ?: return@mapNotNull null
                    TournamentRecentResult(
                        tournamentId = r.optString("tournamentId", ""),
                        name = r.optString("name", "Tournament"),
                        rank = r.optInt("rank", 0),
                        playerCount = r.optInt("playerCount", 0),
                        totalScore = r.optInt("totalScore", 0),
                        won = r.optBoolean("won", false),
                        wonCut = r.optBoolean("wonCut", false),
                        date = r.optString("completedAt", r.optString("date", "")).takeIf { it.isNotEmpty() },
                    )
                }
            } else emptyList()
            ProfileTournaments(
                played = tournObj?.optInt("played", 0) ?: 0,
                won = tournObj?.optInt("won", 0) ?: 0,
                cutWins = cutObj?.optInt("wins", 0) ?: 0,
                cutPlayed = cutObj?.optInt("played", 0) ?: 0,
                recent = recent,
            )
        } else null

        val picVal = prof.opt("profilePic")
        val stockPic = (picVal as? Number)?.toInt()

        return PlayerProfileData(
            username = prof.optString("username", ""),
            stockPic = stockPic,
            avatarUrl = payload.optString("avatarUrl", "").takeIf { it.isNotEmpty() },
            stats = stats,
            tournaments = tournaments,
            badges = parseBadges(payload.optJSONArray("badges")),
            scope = StatsScope.fromWire(payload.optString("scope", "human")),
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
                participants = c.optJSONArray("participants")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList(),
                rounds = c.optInt("rounds", 0),
            )
        } ?: existing.cutResult

        val cutObj = payload.optJSONObject("cut")
        val cutState = if (cutObj != null) {
            val participants = cutObj.optJSONArray("participants")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: emptyList()
            val alive = cutObj.optJSONArray("alive")?.let { a -> (0 until a.length()).map { a.optString(it, "") } } ?: participants
            val drawnSlots = mutableMapOf<String, Int>()
            val drawnObj = cutObj.optJSONObject("drawn")
            if (drawnObj != null) {
                val it = drawnObj.keys()
                while (it.hasNext()) {
                    val u = it.next()
                    drawnSlots[u] = drawnObj.optInt(u, 0)
                }
            }
            existing.cut.copy(
                active = true,
                round = cutObj.optInt("round", 1),
                participants = participants,
                alive = alive,
                deckCount = cutObj.optInt("deckCount", 54),
                drawnSlotsByUser = drawnSlots,
            )
        } else existing.cut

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
        val recordsObj = payload.optJSONObject("records") ?: return emptyList()
        val periodGames = payload.optJSONObject("periodGames")
        val periods = listOf(
            "allTime" to "All Time",
            "thisYear" to "This Year",
            "thisMonth" to "This Month",
        )
        return periods.map { (key, title) ->
            val pObj = recordsObj.optJSONObject(key) ?: JSONObject()
            val gamesCount = periodGames?.optInt(key, payload.optInt("totalGames", 0)) ?: payload.optInt("totalGames", 0)
            val entries = mutableListOf<RecordEntry>()
            val superlatives = mutableListOf<RecordEntry>()

            fun addRecord(field: String, label: String, tone: String) {
                val item = pObj.optJSONObject(field) ?: return
                val valStr = item.opt("value")?.takeIf { it != JSONObject.NULL }?.toString()
                    ?: item.opt("score")?.takeIf { it != JSONObject.NULL }?.toString()
                    ?: return
                val holder = item.optString("username", item.optString("player", item.optString("players", "—")))
                val detail = item.optString("detail", "").takeIf { it.isNotEmpty() }
                entries.add(RecordEntry(label = label, value = valStr, holder = holder, detail = detail, tone = tone))
            }

            addRecord("highestScore", "Highest Score", "success")
            addRecord("lowestScore", "Lowest Score", "danger")
            addRecord("biggestWin", "Biggest Win", "warning")
            addRecord("mostBags", "Most Bags", "warning")
            addRecord("leastBags", "Least Bags", "success")

            val supArr = pObj.optJSONArray("superlatives")
            if (supArr != null) {
                for (i in 0 until supArr.length()) {
                    val s = supArr.optJSONObject(i) ?: continue
                    superlatives.add(
                        RecordEntry(
                            label = s.optString("title", s.optString("label", "")),
                            value = s.optString("value", s.optString("stat", "")),
                            holder = s.optString("username", s.optString("winner", "—")),
                            detail = s.optString("detail", s.optString("subtitle", "")).takeIf { it.isNotEmpty() },
                            tone = "gold",
                        )
                    )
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
