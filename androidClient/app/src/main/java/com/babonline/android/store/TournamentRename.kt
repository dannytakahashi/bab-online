package com.babonline.android.store

/** The host's new name for the tournament, before it begins (c2s renameTournament; the web's pencil). */
object TournamentRename {
    const val TITLE = "Rename Tournament"

    /** server lobbyNaming.MAX_NAME; Kotlin's length counts as JavaScript's does. */
    const val MAX_LENGTH = 50

    /** At most MAX_LENGTH, never half of a surrogate pair. */
    fun clipped(text: String): String =
        if (text.length <= MAX_LENGTH) text
        else text.take(if (text[MAX_LENGTH - 1].isHighSurrogate()) MAX_LENGTH - 1 else MAX_LENGTH)

    fun trimmed(draft: String): String = clipped(draft.trim())

    /** What Save sends: null for an empty name or the name as it is (or a longer default name's cut). */
    fun toSend(draft: String, current: String): String? =
        trimmed(draft).takeIf { it.isNotEmpty() && it != current && it != trimmed(current) }
}
