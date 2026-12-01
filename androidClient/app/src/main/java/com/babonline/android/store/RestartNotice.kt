package com.babonline.android.store

import com.babonline.android.model.GamePhase

/**
 * Tracks what the player was in when `serverShutdown` arrived and returns the
 * one explanatory alert if the reconnect lands with that place gone, matching
 * `iOSClient/State/RestartNotice.swift`.
 */
class RestartNoticeTracker {
    enum class Place {
        SEAT,
        SPECTATING,
        LOBBY,
        TOURNAMENT,
        TOURNAMENT_GAME,
    }

    var place: Place? = null
        private set
    private var atElapsedMs: Long? = null
    /** True from `serverShutdown` until the socket actually reconnects on a new connection. */
    private var awaitingReconnect: Boolean = false

    val isPending: Boolean get() = place != null

    fun shutdown(place: Place?, nowElapsedMs: Long) {
        val existingPlace = this.place
        val existingAt = this.atElapsedMs
        awaitingReconnect = true
        if (existingPlace != null && existingAt != null &&
            (nowElapsedMs - existingAt) in 0L until WINDOW_MS &&
            (place == null || place == existingPlace)
        ) {
            this.atElapsedMs = nowElapsedMs
            return
        }
        this.place = place
        this.atElapsedMs = if (place == null) null else nowElapsedMs
    }

    fun onReconnected() {
        awaitingReconnect = false
    }

    fun lost(nowElapsedMs: Long): String? {
        val p = place
        val t = atElapsedMs
        clear()
        if (p == null || t == null) return null
        val elapsed = nowElapsedMs - t
        if (elapsed < 0L || elapsed > WINDOW_MS) return null
        return message(p)
    }

    /**
     * Clears the pending notice only after a reconnect has occurred, so ordinary
     * traffic from the dying server before disconnect cannot cancel it (`state-5`).
     */
    fun survived() {
        if (awaitingReconnect) return
        clear()
    }

    private fun clear() {
        place = null
        atElapsedMs = null
        awaitingReconnect = false
    }

    companion object {
        const val WINDOW_MS = 120_000L

        fun message(place: Place): String = when (place) {
            Place.SEAT ->
                "Your game ended because the server restarted for an update. It won't count toward your stats."
            Place.SPECTATING ->
                "The game you were watching ended because the server restarted for an update."
            Place.LOBBY ->
                "Your lobby closed because the server restarted for an update."
            Place.TOURNAMENT ->
                "Your tournament ended because the server restarted for an update."
            Place.TOURNAMENT_GAME ->
                "Your tournament ended because the server restarted for an update. The unfinished game won't count toward your stats."
        }

        fun placeFor(
            screen: AppScreen,
            isPureSpectator: Boolean,
            phase: GamePhase,
            inTournament: Boolean,
            tournamentComplete: Boolean = false,
        ): Place? = when (screen) {
            AppScreen.SIGN_IN, AppScreen.REGISTER, AppScreen.MAIN_ROOM -> null
            AppScreen.GAME_LOBBY -> Place.LOBBY
            AppScreen.TOURNAMENT_LOBBY -> if (tournamentComplete) null else Place.TOURNAMENT
            AppScreen.GAME -> {
                val finished = phase == GamePhase.ENDED
                if (isPureSpectator) {
                    if (finished) null else Place.SPECTATING
                } else if (finished) {
                    if (inTournament && !tournamentComplete) Place.TOURNAMENT else null
                } else {
                    if (inTournament) Place.TOURNAMENT_GAME else Place.SEAT
                }
            }
        }
    }
}
