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

data class LeaveOutcome(
    val title: String,
    val message: String,
    val confirmLabel: String,
    val isDestructive: Boolean,
)

/**
 * Computes exact leave/exit confirmation copy matching `iOSClient/State/Table/LeaveOutcome.swift`.
 */
object LeaveOutcomeCalculator {
    fun compute(table: TableState, myUsername: String?): LeaveOutcome {
        if (table.isPureSpectator) {
            return LeaveOutcome(
                title = "Stop Watching?",
                message = "You'll return to the main room.",
                confirmLabel = "Leave",
                isDestructive = false,
            )
        }

        val otherHumansActive = table.seats.values.any { seat ->
            seat.position != table.myPosition &&
                !seat.isBot &&
                !seat.isNativeBot &&
                !seat.isGone &&
                seat.controller == "human" &&
                !seat.username.equals(myUsername, ignoreCase = true)
        }

        val isTournament = table.tournamentId != null
        return when {
            isTournament && !otherHumansActive -> LeaveOutcome(
                title = "Exit Tournament Game?",
                message = "You're the only human player left at this table. Leaving ends the table early and you score at most 0 for this round.",
                confirmLabel = "Exit Game",
                isDestructive = true,
            )
            isTournament -> LeaveOutcome(
                title = "Exit Tournament Game?",
                message = "A bot will finish your hand, and you'll score at most 0 for this round (your team's running score if below zero, otherwise 0).",
                confirmLabel = "Exit Game",
                isDestructive = true,
            )
            !otherHumansActive -> LeaveOutcome(
                title = "Exit Game?",
                message = "You're the only player here, so leaving ends the game.",
                confirmLabel = "Exit Game",
                isDestructive = true,
            )
            else -> LeaveOutcome(
                title = "Exit Game?",
                message = "A bot will finish your hand for you.",
                confirmLabel = "Exit Game",
                isDestructive = true,
            )
        }
    }
}
