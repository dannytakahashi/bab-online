package com.babonline.android.store

import com.babonline.android.model.GamePhase
import com.babonline.android.model.LobbyState
import com.babonline.android.model.TableState
import com.babonline.android.model.TournamentState

enum class AppScreen {
    SIGN_IN,
    REGISTER,
    MAIN_ROOM,
    GAME_LOBBY,
    TOURNAMENT_LOBBY,
    GAME,
}

sealed interface RestoreDestination {
    data class RejoinGame(val gameId: String) : RestoreDestination
    data class RejoinTournament(val tournamentId: String) : RestoreDestination
    data class RespectateCasualGame(val gameId: String) : RestoreDestination
    data class RejoinTournamentLobby(val tournamentId: String) : RestoreDestination
    data class RejoinGameLobby(val lobbyId: String) : RestoreDestination
    data object MainRoom : RestoreDestination
}

/**
 * Exact 6-step restore routing order matching iOS `RestoreRoute.swift` & Web `ClientSession.onSessionRestored`.
 */
object RestoreRoute {
    fun compute(
        activeGameId: String?,
        activeTournamentId: String?,
        currentScreen: AppScreen,
        table: TableState,
        lobby: LobbyState,
        tournament: TournamentState,
    ): RestoreDestination {
        if (!activeGameId.isNullOrBlank()) {
            return RestoreDestination.RejoinGame(activeGameId)
        }
        if (!activeTournamentId.isNullOrBlank()) {
            return RestoreDestination.RejoinTournament(activeTournamentId)
        }
        if (currentScreen == AppScreen.GAME &&
            table.isPureSpectator &&
            table.tournamentId == null &&
            table.phase != GamePhase.ENDED &&
            !table.gameId.isNullOrBlank()
        ) {
            return RestoreDestination.RespectateCasualGame(table.gameId)
        }
        if (currentScreen == AppScreen.TOURNAMENT_LOBBY &&
            !tournament.isSpectator &&
            tournament.phase != "complete" &&
            !tournament.tournamentId.isNullOrBlank()
        ) {
            return RestoreDestination.RejoinTournamentLobby(tournament.tournamentId)
        }
        if (currentScreen == AppScreen.GAME_LOBBY && !lobby.lobbyId.isNullOrBlank()) {
            return RestoreDestination.RejoinGameLobby(lobby.lobbyId)
        }
        return RestoreDestination.MainRoom
    }

    fun lobbyRefusedMessage(serverMessage: String?): String = when {
        serverMessage?.contains("not found", ignoreCase = true) == true ->
            "The lobby closed while you were offline"
        else -> "Couldn't get back into the lobby"
    }

    fun tournamentRefusedMessage(serverMessage: String?): String = when {
        serverMessage?.contains("not found", ignoreCase = true) == true ->
            "The tournament closed while you were offline"
        serverMessage?.contains("not accepting", ignoreCase = true) == true ->
            "The tournament started without you"
        else -> "Couldn't get back into the tournament"
    }
}

enum class LeaveKind {
    SPECTATOR,
    BOT_FINISHES,
    ENDS_GAME,
    ENDS_TOURNAMENT_TABLE,
    UNSURE,
}

data class LeaveOutcome(
    val kind: LeaveKind,
    val title: String,
    val message: String,
    val confirmLabel: String,
    val isDestructive: Boolean,
)

/**
 * Computes exact leave/exit confirmation copy matching `iOSClient/State/Table/LeaveOutcome.swift`.
 */
object LeaveOutcomeCalculator {
    private val ownerCanReturn = setOf("connected", "grace", "resignable", "away")
    private val mayLeaveUnannounced = setOf("lazyBot", "resignBot")

    fun compute(table: TableState, myUsername: String?, verified: Boolean = false): LeaveOutcome {
        val isTournament = table.tournamentId != null
        if (table.isPureSpectator) {
            return LeaveOutcome(
                kind = LeaveKind.SPECTATOR,
                title = "Stop Watching?",
                message = if (isTournament) "You'll return to the tournament lobby." else "You'll return to the main room.",
                confirmLabel = "Leave",
                isDestructive = false,
            )
        }

        if (table.phase == GamePhase.ENDED) {
            return LeaveOutcome(
                kind = LeaveKind.SPECTATOR,
                title = "Leave Table?",
                message = if (isTournament) "You'll return to the tournament lobby." else "You'll return to the main room.",
                confirmLabel = "Leave",
                isDestructive = false,
            )
        }

        val seatCount = table.mode.seatCount
        // A table not fully seated yet (e.g. during draw) keeps the bot message (never says "only player").
        if (table.seats.size < seatCount) {
            return LeaveOutcome(
                kind = LeaveKind.BOT_FINISHES,
                title = if (isTournament) "Exit Tournament Game?" else "Exit Game?",
                message = "A bot will finish your hand for you.",
                confirmLabel = "Exit Game",
                isDestructive = true,
            )
        }

        val otherOwners = table.seats.values.filter { seat ->
            seat.position != table.myPosition &&
                seat.controller != "bot" &&
                seat.presence in ownerCanReturn &&
                !(myUsername != null && seat.controller == "human" && seat.username.equals(myUsername, ignoreCase = true))
        }

        if (otherOwners.isEmpty()) {
            return if (isTournament) {
                LeaveOutcome(
                    kind = LeaveKind.ENDS_TOURNAMENT_TABLE,
                    title = "Exit Tournament Game?",
                    message = "You're the only player at this table, so leaving ends its game. For this round you score your team's score so far if it's below zero, otherwise 0. You stay in the tournament.",
                    confirmLabel = "Exit Game",
                    isDestructive = true,
                )
            } else {
                LeaveOutcome(
                    kind = LeaveKind.ENDS_GAME,
                    title = "Exit Game?",
                    message = "You're the only player here, so leaving ends the game.",
                    confirmLabel = "Exit Game",
                    isDestructive = true,
                )
            }
        }

        val definitelyPresent = verified || otherOwners.any { it.controller !in mayLeaveUnannounced }
        return if (definitelyPresent) {
            LeaveOutcome(
                kind = LeaveKind.BOT_FINISHES,
                title = if (isTournament) "Exit Tournament Game?" else "Exit Game?",
                message = "A bot will finish your hand for you.",
                confirmLabel = "Exit Game",
                isDestructive = true,
            )
        } else if (isTournament) {
            LeaveOutcome(
                kind = LeaveKind.UNSURE,
                title = "Exit Tournament Game?",
                message = "A bot will finish your hand for you, unless everyone else at this table has left too: then leaving ends its game, and for this round you score your team's score so far if it's below zero, otherwise 0. You stay in the tournament.",
                confirmLabel = "Exit Game",
                isDestructive = true,
            )
        } else {
            LeaveOutcome(
                kind = LeaveKind.UNSURE,
                title = "Exit Game?",
                message = "A bot will finish your hand for you, unless everyone else has left too: then leaving ends the game.",
                confirmLabel = "Exit Game",
                isDestructive = true,
            )
        }
    }
}
