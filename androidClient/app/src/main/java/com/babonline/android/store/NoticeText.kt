package com.babonline.android.store

import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

data class NoticeResult(
    val message: String,
    val isError: Boolean = true,
)

/**
 * Player-facing error/status notice mapping matching `iOSClient/State/NoticeText.swift`
 * and `AccountRules.swift` (`PasswordResetNotice`).
 */
object NoticeText {
    const val FALLBACK = "Something went wrong. Try again."
    const val RATE_LIMIT = "Too many requests. Please slow down."
    const val SIGN_IN_AGAIN = "Please sign in again"
    const val CHAT_TOO_LONG = "That message is too long (500 characters max)."
    const val NOT_ACCEPTED = "That wasn't accepted. Try again."
    const val SIGNED_OUT = "You were signed out. Sign in again to keep playing."
    const val VOICE_FULL = "Voice is full (8 people). You can still watch and chat."
    const val SPECTATOR_LOBBY_FULL = "The lobby is full, so you're in the main room."

    private val chatHandlers = setOf("chatMessage", "lobbyChat", "mainRoomChat", "tournamentChat")
    private val infoRejections: Map<String, Set<String>> = mapOf(
        "playerReady" to setOf("The table is full \u2014 you'll watch this game", "The table is full - you'll watch this game"),
        // A spectator's Return to Lobby found the reopened lobby full (play again, server
        // playAgain.SPECTATOR_FULL_MESSAGE): the main room instead
        "joinMainRoom" to setOf(SPECTATOR_LOBBY_FULL),
    )

    fun serverError(obj: JSONObject): NoticeResult {
        val code = obj.optString("code", "").ifEmpty { obj.optString("type", "") }
        val message = obj.optString("message", "").takeIf { it.isNotEmpty() }
        val handler = obj.optString("handler", "").takeIf { it.isNotEmpty() }
        return when (code) {
            "validation", "VALIDATION_ERROR" -> NoticeResult(
                message = if (handler != null && handler in chatHandlers) CHAT_TOO_LONG else NOT_ACCEPTED,
                isError = true,
            )
            "rateLimit", "RATE_LIMIT_ERROR" -> NoticeResult(message = RATE_LIMIT, isError = true)
            "AUTH_ERROR" -> NoticeResult(message = SIGN_IN_AGAIN, isError = true)
            "server" -> NoticeResult(message = FALLBACK, isError = true)
            else -> {
                if (message == null) {
                    NoticeResult(message = FALLBACK, isError = true)
                } else {
                    val isInfo = handler != null && infoRejections[handler]?.contains(message) == true
                    NoticeResult(message = message, isError = !isInfo)
                }
            }
        }
    }

    fun abortText(reason: String?): String? = when (reason) {
        "Tournament cancelled" -> null
        "All players left" -> "The game ended: every player left."
        "All players disconnected" -> "The game ended: every player disconnected."
        else -> "The game ended."
    }

    fun passwordResetText(
        notice: JSONObject?,
        locale: Locale = Locale.getDefault(),
        zoneId: ZoneId = ZoneId.systemDefault(),
    ): String? {
        if (notice == null) return null
        val by = notice.optString("by", "")
        if (by != "link" && by != "admin") return null
        val atRaw = notice.optString("at", "").takeIf { it.isNotEmpty() }
        val whenSuffix = atRaw?.let { formatResetDay(it, locale, zoneId) }?.let { " on $it" } ?: ""
        return if (by == "link") {
            "Your password was reset with a reset link$whenSuffix. If that wasn't you, tell an admin."
        } else {
            "An admin set a new password for your account$whenSuffix. If you didn't ask for that, tell an admin."
        }
    }

    private fun formatResetDay(iso: String, locale: Locale, zoneId: ZoneId): String? = runCatching {
        val instant = Instant.parse(iso)
        if (instant.epochSecond <= 0L) return null
        val fmt = DateTimeFormatter.ofPattern("MMM d", locale).withZone(zoneId)
        fmt.format(instant)
    }.getOrNull()
}

/** The lobby's "Rotate partners" (the web's GameLobby.js ROTATE_LABEL / ROTATE_ON_NOTE). Only the
 *  host has the switch (owner 2026-12-06: a read-only switch confused a player); everyone else
 *  sees [ON_NOTE] while it is on, and nothing while it is off. */
object RotatePartnersCopy {
    const val LABEL = "Rotate partners"
    const val ON_NOTE = "Partners rotate each game."

    enum class Shown { HOST_SWITCH, NOTE, NONE }

    fun shown(isHost: Boolean, on: Boolean): Shown =
        if (isHost) Shown.HOST_SWITCH else if (on) Shown.NOTE else Shown.NONE
}
