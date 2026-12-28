package com.babonline.android.store

import com.babonline.android.model.TournamentActiveGame
import com.babonline.android.model.TournamentState
import com.babonline.android.model.TournamentSummary

/**
 * Pure rules and copy for the tournament lobby's action slot, main-room tournament card buttons,
 * and tournament leave confirmation wording (matching `client/src/state/tournamentSlot.js` and
 * `iOSClient/BABOnline/State/TournamentLobbySlot.swift`).
 */
object TournamentLobbySlot {
    const val JOIN_DEBOUNCE_MS = 3_000L

    enum class Action {
        READY,
        UNREADY,
        BEGIN,
        JOIN,
        SEAT,
    }

    data class Slot(
        val action: Action,
        val label: String,
        val caption: String? = null,
    ) {
        val isLateJoin: Boolean get() = action == Action.JOIN || action == Action.SEAT
    }

    object Copy {
        const val READY = "Ready"
        const val UNREADY = "Unready"
        const val BEGIN_TOURNAMENT = "Begin Tournament"
        const val BEGIN_NEXT_ROUND = "Begin Next Round"
        const val START_WITH_READY = "Start with ready players"
        const val SIT_OUT_NOTE = "Players who aren't ready sit this round out."
        const val JOIN = "Join Tournament"
        const val TAKE_SEAT = "Take a Bot's Seat"
        const val JOIN_SEAT = "You take over a bot's seat right away."
        const val JOIN_NEXT_ROUND = "Every seat is taken. You play from the next round."
        const val JOIN_LAST_ROUND = "Every seat is taken, and this is the last round."
        const val MISSED_ROUNDS = "A round you missed gets a random middle score from that round."
        const val SITTING_OUT = "You are sitting this round out."

        const val LEAVE_SPECTATOR = "You go back to the main room."
        const val LEAVE_ENDS_ALONE = "The tournament ends, since nobody else has joined."
        const val LEAVE_REJOIN_WHILE_WAITING = "You can join again while it's waiting to start."
        const val LEAVE_OUT_OF_CUT = "You'll be out of cut for a buck."
        const val LEAVE_ENDS_NOBODY_CONNECTED = "The tournament ends, since nobody else is connected."
        const val LEAVE_OUT_UNLESS_BACK = "You won't be among the winners unless you join again."
        const val LEAVE_NEW_HOST = "Another player becomes the host."
    }

    /** Main room: running phases that offer Spectate (and Join unless Cut for a Buck). */
    fun canSpectateInMainRoom(tournament: TournamentSummary): Boolean =
        tournament.phase == "starting" ||
            tournament.phase == "round_active" ||
            tournament.phase == "between_rounds" ||
            tournament.phase == "cut" ||
            tournament.cut ||
            tournament.phase == "complete"

    /** Main room: phases where Join is shown (lobby, or running rounds outside Cut for a Buck). */
    fun canJoinInMainRoom(tournament: TournamentSummary): Boolean {
        if (tournament.phase == "lobby") return true
        if (tournament.phase == "cut" || tournament.cut) return false
        return tournament.phase == "starting" ||
            tournament.phase == "round_active" ||
            tournament.phase == "between_rounds"
    }

    /** Main room: whether Spectate is shown on the tournament summary card. */
    fun showsSpectateInMainRoom(tournament: TournamentSummary): Boolean =
        tournament.phase != "lobby"

    fun hasBotSeat(activeGames: List<TournamentActiveGame>): Boolean =
        activeGames.any { it.status == "active" && it.botCount > 0 }

    fun isAtRoundTable(activeGames: List<TournamentActiveGame>, username: String?): Boolean =
        !username.isNullOrEmpty() && activeGames.any { g ->
            g.humanPlayers.any { it.equals(username, ignoreCase = true) }
        }

    fun isReadyPhase(phase: String): Boolean =
        phase == "lobby" || phase == "between_rounds"

    /**
     * Late-join / take-bot-seat slot for someone not currently playing a table in the round.
     * Matches `lateSlot` in `client/src/state/tournamentSlot.js` and `TournamentLobbySlot.late` on iOS.
     */
    fun lateSlot(
        phase: String,
        isSpectator: Boolean,
        activeGames: List<TournamentActiveGame>,
        me: String?,
        currentRound: Int,
        totalRounds: Int,
    ): Slot? {
        val botSeat = hasBotSeat(activeGames)
        if (isSpectator) {
            return when (phase) {
                "lobby" -> Slot(Action.JOIN, Copy.JOIN, caption = null)
                "between_rounds" -> Slot(Action.JOIN, Copy.JOIN, caption = Copy.MISSED_ROUNDS)
                "round_active" -> when {
                    botSeat -> Slot(Action.JOIN, Copy.JOIN, caption = Copy.JOIN_SEAT)
                    activeGames.isEmpty() -> Slot(Action.JOIN, Copy.JOIN, caption = null)
                    currentRound >= totalRounds -> Slot(Action.JOIN, Copy.JOIN, caption = Copy.JOIN_LAST_ROUND)
                    else -> Slot(Action.JOIN, Copy.JOIN, caption = Copy.JOIN_NEXT_ROUND)
                }
                else -> null
            }
        }
        if (phase != "round_active" || me.isNullOrEmpty() || !botSeat) return null
        if (isAtRoundTable(activeGames, me)) return null
        return Slot(Action.SEAT, Copy.TAKE_SEAT, caption = Copy.SITTING_OUT)
    }

    /**
     * Full bottom action-bar slot for `TournamentLobbyScreen`, or `null` when hidden.
     */
    fun compute(tournament: TournamentState, myUsername: String?): Slot? {
        if (!isReadyPhase(tournament.phase) || tournament.isSpectator) {
            return lateSlot(
                phase = tournament.phase,
                isSpectator = tournament.isSpectator,
                activeGames = tournament.activeGames,
                me = myUsername,
                currentRound = tournament.currentRound,
                totalRounds = tournament.totalRounds,
            )
        }
        val amHost = tournament.isHost(myUsername)
        val amReady = tournament.myReady(myUsername)
        val canBegin = amHost && (tournament.allConnectedReady || (tournament.readyDeadlinePassed && tournament.readyConnectedCount > 0))
        val unreadyCount = (tournament.connectedCount - tournament.readyConnectedCount).coerceAtLeast(0)

        if (canBegin) {
            val beginLabel = when {
                tournament.phase == "lobby" -> Copy.BEGIN_TOURNAMENT
                tournament.readyDeadlinePassed && unreadyCount > 0 -> Copy.START_WITH_READY
                else -> Copy.BEGIN_NEXT_ROUND
            }
            val caption = if (tournament.phase == "between_rounds" && tournament.readyDeadlinePassed && unreadyCount > 0) {
                Copy.SIT_OUT_NOTE
            } else {
                null
            }
            return Slot(Action.BEGIN, beginLabel, caption = caption)
        }

        val statusText = when {
            unreadyCount > 0 && tournament.readyDeadlinePassed -> Copy.SIT_OUT_NOTE
            unreadyCount > 0 -> "Waiting for $unreadyCount ${if (unreadyCount == 1) "player" else "players"} to ready up"
            !amHost && amReady -> "Waiting for ${tournament.creatorUsername ?: "the host"} to begin"
            else -> null
        }
        return if (amReady) {
            Slot(Action.UNREADY, Copy.UNREADY, caption = statusText)
        } else {
            Slot(Action.READY, Copy.READY, caption = statusText)
        }
    }

    /**
     * Leave / Stop Watching confirmation message (matches web `tournamentConfirm.js` & iOS `TournamentLobbyMenu`).
     */
    fun leaveConfirmMessage(tournament: TournamentState, myUsername: String?): String {
        val amHost = tournament.isHost(myUsername)
        val othersPresent = tournament.players.count { !it.username.equals(myUsername, ignoreCase = true) }
        val othersConnected = tournament.players.count { it.connected && !it.username.equals(myUsername, ignoreCase = true) }
        val newHostSuffix = if (amHost && othersConnected > 0) " ${Copy.LEAVE_NEW_HOST}" else ""
        return when {
            tournament.isSpectator -> Copy.LEAVE_SPECTATOR
            tournament.phase == "lobby" && othersPresent == 0 -> Copy.LEAVE_ENDS_ALONE
            tournament.phase == "lobby" ->
                Copy.LEAVE_REJOIN_WHILE_WAITING + if (amHost) " ${Copy.LEAVE_NEW_HOST}" else ""
            tournament.phase == "cut" ->
                "${Copy.LEAVE_OUT_OF_CUT}$newHostSuffix"
            tournament.phase == "between_rounds" && othersConnected == 0 ->
                Copy.LEAVE_ENDS_NOBODY_CONNECTED
            else ->
                "${Copy.LEAVE_OUT_UNLESS_BACK}$newHostSuffix"
        }
    }
}
