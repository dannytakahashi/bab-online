package com.babonline.android.store

import com.babonline.android.model.AssistHint
import com.babonline.android.model.AssistState
import com.babonline.android.model.GamePhase
import com.babonline.android.model.TableState

/**
 * Pure /help and /tutorial copy & liveness rules matching iOS `AssistHint.swift` and `Tutorial.swift`.
 */
object AssistRules {
    const val DEFAULT_FREE_USES = 3
    const val FOOTER_BOT = "What our strongest bot would play"
    const val FOOTER_QUICK = "Quick suggestion: rules only, the server is busy."
    const val LATE_LINE = "Help: that turn had passed before the answer came (only you see this)"
    const val ASK_LABEL = "Ask a bot for advice"
    const val WELCOME_TIP_ID = "T.welcome"
    const val TUTORIAL_ROW_LABEL = "Tutorial: "
    const val PRIVATE_NOTE = " (only you see this)"
    const val HIDDEN_WELCOME_LOG_LINE =
        "Tutorial: Tips will appear above your cards. Only you see them. Close one with \u00d7, or tap the graduation cap to stop them. (only you see this)"

    private val confidenceLabels = mapOf(
        "only" to "Only legal card",
        "certain" to "Sure thing",
        "clear" to "Clear choice",
        "close" to "Close call",
        "any" to "Any card works",
        "quick" to "Quick suggestion",
    )

    fun confidenceLabel(hint: AssistHint): String? =
        if (hint.kind == "status" || hint.kind == "tip") null else hint.confidence?.let { confidenceLabels[it] }

    fun isWelcome(hint: AssistHint): Boolean = hint.kind == "tip" && hint.tipId == WELCOME_TIP_ID

    /** A tip's private log line, its text or else its title; the log's first one also ends with [PRIVATE_NOTE]. */
    fun tipLogLine(tip: AssistHint): String = TUTORIAL_ROW_LABEL + (tip.reasons.firstOrNull() ?: tip.headline)

    fun isFreeHelpGame(table: TableState): Boolean =
        table.assistState.unlimited || table.seats.values.any { it.controller == "bot" }

    /**
     * Footer shown below a /help or tutorial advice card (null for `status` and `tip` hints).
     */
    fun footer(hint: AssistHint, tutorial: Boolean = false): String? {
        if (hint.kind == "status" || hint.kind == "tip") return null
        val lead = if (hint.confidence == "quick") FOOTER_QUICK else FOOTER_BOT
        if (hint.watchedPosition != null) return lead
        if (hint.unlimited || hint.source == "tutorial" || (tutorial && !hint.counted)) return lead
        if (hint.confidence == "only") return "Not counted"
        val tail = when {
            !hint.counted -> "Asked again this turn: not counted"
            hint.uses <= hint.freeUses -> "Help ${hint.uses} of ${hint.freeUses} free"
            else -> "Help ${hint.uses}: this game counts as bot-assisted for you"
        }
        return "$lead \u00b7 $tail"
    }

    /**
     * Command-list description for `/help` in the game chat slash-command picker.
     */
    fun helpDescription(state: AssistState, freeHelpGame: Boolean): String {
        if (freeHelpGame || state.unlimited) return ASK_LABEL
        if (state.tutorial) {
            return if (state.assisted) "$ASK_LABEL (this game is bot-assisted for you)" else ASK_LABEL
        }
        return when {
            state.assisted || state.uses > state.freeUses -> "$ASK_LABEL (this game is bot-assisted for you)"
            state.uses >= state.freeUses -> "$ASK_LABEL (the next one makes this game bot-assisted)"
            else -> "$ASK_LABEL (${state.uses} of ${state.freeUses} free used)"
        }
    }

    data class TurnKey(
        val stage: String,
        val currentTurn: Int?,
        val bidCount: Int?,
        val cardIndex: Int?,
    )

    fun parseTurnKey(key: String?): TurnKey? {
        if (key.isNullOrEmpty()) return null
        val parts = key.split("|")
        if (parts.size != 5) return null
        return TurnKey(
            stage = parts[1],
            currentTurn = parts[2].toIntOrNull(),
            bidCount = parts[3].toIntOrNull(),
            cardIndex = parts[4].toIntOrNull(),
        )
    }

    private fun cardIndex(table: TableState): Int? {
        if (table.phase != GamePhase.PLAYING || table.trickNumber < 1) return null
        return (table.trickNumber - 1) * table.seatCount + table.currentTrick.size
    }

    /**
     * Checks whether a bid or card [hint] is still valid for the current [table] turn.
     */
    fun isLive(hint: AssistHint, table: TableState): Boolean {
        if (hint.kind == "status" || hint.kind == "tip") return true
        val targetSeat = if (hint.watchedPosition != null) {
            if (!table.isPureSpectator || table.shoulderPosition != hint.watchedPosition) return false
            hint.watchedPosition
        } else {
            if (table.viewerRole != "seat" || table.myPosition == null || table.pending != null) return false
            table.myPosition
        }
        if (table.currentTurn != targetSeat) return false
        val key = parseTurnKey(hint.turnKey)
        if (key?.currentTurn != null && key.currentTurn != targetSeat) return false
        return when (hint.kind) {
            "bid" -> {
                if (table.phase != GamePhase.BIDDING) return false
                if (table.bidsByPosition[targetSeat] != null) return false
                if (key != null) {
                    val bidCount = table.bidsByPosition.values.count { it != null }
                    if (key.stage != "BIDDING" || key.bidCount != bidCount) return false
                }
                true
            }
            "card" -> {
                if (table.phase != GamePhase.PLAYING) return false
                if (table.currentTrick.any { it.position == targetSeat }) return false
                if (key != null) {
                    if (key.stage != "PLAYING") return false
                    val idx = cardIndex(table)
                    if (idx != null && key.cardIndex != null && key.cardIndex != idx) return false
                }
                true
            }
            else -> true
        }
    }

    /**
     * Whether an existing hint should survive a turn change. Status hints and hints without a
     * matching turnKey end at the turn change.
     */
    fun stillLiveOnTurnUpdate(hint: AssistHint, table: TableState): Boolean =
        hint.kind != "status" && hint.kind != "tip" && parseTurnKey(hint.turnKey) != null && isLive(hint, table)
}
