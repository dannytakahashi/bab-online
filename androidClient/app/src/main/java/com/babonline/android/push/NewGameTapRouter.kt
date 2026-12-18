package com.babonline.android.push

import com.babonline.android.model.InProgressGame
import com.babonline.android.model.LobbySummary
import com.babonline.android.store.AppScreen
import com.babonline.android.store.RestoreDestination
import org.json.JSONObject

data class PendingNewGameTap(
    val lobbyId: String,
    val createdAtElapsedMs: Long,
    val host: String? = null,
)

sealed interface NewGameFailureNote {
    data object NotOpenAnymore : NewGameFailureNote
    data class AlreadyStarted(val spectatableGameId: String?) : NewGameFailureNote
}

/**
 * Pure state machine for tapping a "new game" push notification (`kind=newGame`, `lobbyId`):
 * - Signed in and in the main room -> join that lobby immediately via the existing `joinLobby` path.
 * - Not signed in yet / still connecting -> remember it (expires after 10 minutes) and join once in the main room.
 * - Already in a lobby, game, tournament, or watching -> ignore (just open the app).
 * - Refused join -> stay in main room with `"That game isn't open anymore."` or
 *   `"That game has already started."` (with a Watch action if a spectatable game matches).
 */
class NewGameTapRouter(
    private val nowElapsedMs: () -> Long,
    private val onJoinLobby: (lobbyId: String) -> Unit,
    private val onShowNotOpen: (message: String) -> Unit,
    private val onShowAlreadyStarted: (message: String, watchGameId: String?) -> Unit,
) {
    private var pendingTap: PendingNewGameTap? = null
    private var inFlightLobbyId: String? = null
    private var inFlightHost: String? = null
    private val seenLobbyPlayers = mutableMapOf<String, Set<String>>()

    val pendingLobbyIdForTest: String? get() = pendingTap?.lobbyId
    val inFlightLobbyIdForTest: String? get() = inFlightLobbyId

    /** Records lobby member usernames seen in main-room snapshots so started games can be matched. */
    fun observeMainRoomLobbies(lobbies: List<LobbySummary>) {
        for (lobby in lobbies) {
            val names = lobby.allNames.map { it.lowercase() }.filter { it.isNotEmpty() }.toSet()
            if (names.isNotEmpty()) {
                seenLobbyPlayers[lobby.id] = names
            }
        }
        // Keep map bounded
        if (seenLobbyPlayers.size > 64) {
            val keep = lobbies.map { it.id }.toSet()
            val iter = seenLobbyPlayers.keys.iterator()
            while (iter.hasNext() && seenLobbyPlayers.size > 64) {
                if (iter.next() !in keep) iter.remove()
            }
        }
    }

    /**
     * Handles launch/onNewIntent extras. Returns true if recognized as a `newGame` notification tap.
     */
    fun onNotificationIntent(
        kind: String?,
        lobbyId: String?,
        isUpdateGated: Boolean,
        isSignedIn: Boolean,
        canSendMainRoomActions: Boolean,
        screen: AppScreen,
        host: String? = null,
    ): Boolean {
        val targetLobbyId = extractLobbyId(kind, lobbyId) ?: return false
        val trimmedHost = host?.trim()?.takeIf { it.isNotEmpty() }
        if (isUpdateGated) return true

        // Already in a lobby, game, tournament, or watching: just open the app.
        if (isSignedIn && isBusyScreen(screen)) {
            return true
        }

        // Signed in and ready in the main room: join immediately.
        if (isSignedIn && canSendMainRoomActions && screen == AppScreen.MAIN_ROOM) {
            pendingTap = null
            startJoin(targetLobbyId, trimmedHost)
            return true
        }

        // Not signed in yet or still connecting: remember it (10-minute expiry).
        pendingTap = PendingNewGameTap(
            lobbyId = targetLobbyId,
            createdAtElapsedMs = nowElapsedMs(),
            host = trimmedHost,
        )
        return true
    }

    /**
     * Called when auth/restore computes a destination: if the user is already being routed
     * into an active lobby, game, or tournament, drop any pending notification tap.
     */
    fun onAuthDestination(destination: RestoreDestination) {
        if (destination != RestoreDestination.MainRoom) {
            pendingTap = null
        }
    }

    /**
     * Called when the player lands in the main room (`mainRoomJoined`).
     * Fires any unexpired pending tap.
     */
    fun onEnteredMainRoom(
        isUpdateGated: Boolean,
        isSignedIn: Boolean,
        canSendMainRoomActions: Boolean,
        screen: AppScreen,
    ) {
        val pending = pendingTap ?: return
        pendingTap = null
        if (isUpdateGated || !isSignedIn || !canSendMainRoomActions || screen != AppScreen.MAIN_ROOM) {
            return
        }
        val ageMs = nowElapsedMs() - pending.createdAtElapsedMs
        if (ageMs < 0L || ageMs > PENDING_TTL_MS) {
            return
        }
        startJoin(pending.lobbyId, pending.host)
    }

    private fun startJoin(lobbyId: String, host: String? = null) {
        inFlightLobbyId = lobbyId
        inFlightHost = host
        onJoinLobby(lobbyId)
    }

    /** Called when `lobbyCreated` or `spectatorJoined` succeeds. */
    fun onJoinSucceeded() {
        inFlightLobbyId = null
        inFlightHost = null
    }

    /**
     * Intercepts a `serverError` for `handler == "joinLobby"` when a push-triggered join is in flight.
     * Returns `true` if claimed (so the generic error toast should be suppressed).
     */
    fun onJoinLobbyError(
        errorPayload: JSONObject,
        inProgressGames: List<InProgressGame>,
    ): Boolean {
        val lobbyId = inFlightLobbyId ?: return false
        val host = inFlightHost
        inFlightLobbyId = null
        inFlightHost = null

        val note = classifyFailure(
            lobbyId = lobbyId,
            errorPayload = errorPayload,
            inProgressGames = inProgressGames,
            knownPlayers = seenLobbyPlayers[lobbyId],
            host = host,
        )
        when (note) {
            NewGameFailureNote.NotOpenAnymore ->
                onShowNotOpen(NOTE_NOT_OPEN)
            is NewGameFailureNote.AlreadyStarted ->
                onShowAlreadyStarted(NOTE_ALREADY_STARTED, note.spectatableGameId)
        }
        return true
    }

    fun onDisconnected() {
        inFlightLobbyId = null
        inFlightHost = null
    }

    fun onSignedOut() {
        inFlightLobbyId = null
        inFlightHost = null
        pendingTap = null
        seenLobbyPlayers.clear()
    }

    fun clearAll() {
        inFlightLobbyId = null
        inFlightHost = null
        pendingTap = null
    }

    companion object {
        const val KIND_NEW_GAME = "newGame"
        const val EXTRA_KIND = "kind"
        const val EXTRA_LOBBY_ID = "lobbyId"
        const val EXTRA_HOST = "host"
        const val PENDING_TTL_MS = 10 * 60 * 1000L // 10 minutes
        const val NOTE_NOT_OPEN = "That game isn't open anymore."
        const val NOTE_ALREADY_STARTED = "That game has already started."

        fun extractLobbyId(kind: String?, lobbyId: String?): String? {
            if (kind != KIND_NEW_GAME) return null
            return lobbyId?.trim()?.takeIf { it.isNotEmpty() }
        }

        fun isBusyScreen(screen: AppScreen): Boolean =
            screen == AppScreen.GAME_LOBBY ||
                screen == AppScreen.TOURNAMENT_LOBBY ||
                screen == AppScreen.GAME

        fun classifyFailure(
            lobbyId: String,
            errorPayload: JSONObject,
            inProgressGames: List<InProgressGame>,
            knownPlayers: Set<String>? = null,
            host: String? = null,
        ): NewGameFailureNote {
            val rawMessage = errorPayload.optString("message", "")
            val payloadGameId = errorPayload.optString("gameId", "").takeIf { it.isNotEmpty() && !errorPayload.isNull("gameId") }

            val matchedById = inProgressGames.firstOrNull { g ->
                g.lobbyId == lobbyId || g.gameId == lobbyId || (payloadGameId != null && g.gameId == payloadGameId)
            }?.gameId

            val matchedByPlayers = if (matchedById == null && !knownPlayers.isNullOrEmpty()) {
                inProgressGames.firstOrNull { g ->
                    val seatNames = g.players.map { it.username.lowercase() }.toSet()
                    knownPlayers.all { it in seatNames }
                }?.gameId
            } else {
                null
            }

            val trimmedHost = host?.trim()?.takeIf { it.isNotEmpty() }
            val matchedByHost = if (matchedById == null && matchedByPlayers == null && trimmedHost != null) {
                inProgressGames.firstOrNull { g ->
                    g.players.any { it.username.equals(trimmedHost, ignoreCase = true) }
                }?.gameId
            } else {
                null
            }

            val spectatableGameId = matchedById ?: matchedByPlayers ?: matchedByHost ?: payloadGameId
            val messageIndicatesStarted =
                rawMessage.contains("already started", ignoreCase = true) ||
                    rawMessage.contains("has started", ignoreCase = true) ||
                    rawMessage.contains("game started", ignoreCase = true)

            return if (spectatableGameId != null || messageIndicatesStarted) {
                NewGameFailureNote.AlreadyStarted(spectatableGameId)
            } else {
                NewGameFailureNote.NotOpenAnymore
            }
        }
    }
}
