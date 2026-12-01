package com.babonline.android.voice

import com.babonline.android.model.LobbyState
import com.babonline.android.model.TableState

/**
 * Pure "No voice alone" company calculation matching `iOSClient/Voice/VoiceCompany.swift`.
 * Returns `true` if another human is present, `false` if alone, or `null` to hold (unknown pre-seating state).
 */
object VoiceCompany {
    const val GRACE_MS = 30_000L

    fun hasCompanyInLobby(lobby: LobbyState, myUsername: String?): Boolean {
        val me = myUsername?.lowercase() ?: return false
        return lobby.members.any { !it.isBot && it.username.lowercase() != me } ||
            lobby.expected.any { it.lowercase() != me }
    }

    fun hasCompanyAtTable(
        table: TableState,
        lobby: LobbyState,
        myUsername: String?,
        casualVoiceGameId: String?,
    ): Boolean? {
        val me = myUsername?.lowercase() ?: return false
        // On Play Again score screen, use reopened lobby's members
        if (table.gameId != null && lobby.returnFromGameId == table.gameId) {
            return hasCompanyInLobby(lobby, myUsername)
        }

        // Casual voice spectators count only if this game received voiceSettings
        val hasCasualSpec = table.gameId != null && table.gameId == casualVoiceGameId && (
            table.spectatorCount > table.spectators.size ||
                table.spectators.any { it.username.lowercase() != me }
            )
        if (hasCasualSpec) return true

        if (table.seats.size >= table.seatCount) {
            return table.seats.values.any { seat ->
                seat.controller != "bot" &&
                    !seat.isNativeBot &&
                    seat.ownerUsername != null &&
                    !seat.isGone &&
                    seat.ownerUsername.lowercase() != me
            }
        }

        if (table.entrants.isNotEmpty()) {
            return table.entrants.any { entrant ->
                !entrant.isBot &&
                    entrant.presence != "left" &&
                    entrant.username?.let { it.lowercase() != me } == true
            }
        }

        // Pre-seating draw before positionUpdate: hold neither starting nor stopping
        return null
    }
}
