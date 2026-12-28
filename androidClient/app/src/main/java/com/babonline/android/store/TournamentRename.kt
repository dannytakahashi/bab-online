package com.babonline.android.store

/** The host's new name for the tournament, before it begins (c2s renameTournament; the web's pencil). */
object TournamentRename {
    const val TITLE = "Rename Tournament"

    /** server lobbyNaming.MAX_NAME; Kotlin's length counts as JavaScript's does. */
    const val MAX_LENGTH = 50

    fun trimmed(draft: String): String = draft.trim().take(MAX_LENGTH)

    /** What Save sends: null for an empty name or the name as it is. */
    fun toSend(draft: String, current: String): String? =
        trimmed(draft).takeIf { it.isNotEmpty() && it != current }
}
