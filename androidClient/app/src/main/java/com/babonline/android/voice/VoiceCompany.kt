package com.babonline.android.voice

import com.babonline.android.model.GamePhase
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

    /**
     * At an SFU room (tournament lobby or SFU table), company is at least one other member in the
     * roster. Waiting in line passes an empty list -> `false` (alone).
     */
    fun hasCompanyInSfuRoom(members: Collection<String>, myUsername: String?): Boolean {
        val me = myUsername?.lowercase() ?: return false
        return members.any { it.isNotEmpty() && it.lowercase() != me }
    }

    fun hasCompanyAtTable(
        table: TableState,
        lobby: LobbyState,
        myUsername: String?,
        voiceSettingsGameId: String?,
        sfuTableMembers: Collection<String>? = null,
        hasDirectCalls: Boolean = false,
    ): Boolean? {
        val me = myUsername?.lowercase() ?: return false
        // On Play Again score screen, use reopened lobby's members
        if (table.gameId != null && lobby.returnFromGameId == table.gameId) {
            return hasCompanyInLobby(lobby, myUsername)
        }

        // At an SFU table (admitted or waiting in line), company is strictly another person in the
        // SFU roster — including on the score screen until the player leaves. Waiting in line passes
        // an empty list (counts as alone).
        if (sfuTableMembers != null) {
            return hasCompanyInSfuRoom(sfuTableMembers, myUsername)
        }

        // On a tournament table's score screen with no SFU room, seats are no longer a voice room:
        // only open direct calls count as company, so the mic button never stays up reaching nobody.
        if (table.tournamentId != null && table.phase == GamePhase.ENDED) {
            return hasDirectCalls
        }

        // Direct-call table: spectators count only if this game received voiceSettings
        val hasVoiceSpec = table.gameId != null && table.gameId == voiceSettingsGameId && (
            table.spectatorCount > table.spectators.size ||
                table.spectators.any { it.username.lowercase() != me }
            )
        if (hasVoiceSpec) return true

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
