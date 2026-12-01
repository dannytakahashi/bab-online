package com.babonline.android.ui.game

import com.babonline.android.model.GamePhase
import com.babonline.android.model.TableLogEntry
import com.babonline.android.model.TableState

/**
 * What TalkBack hears at the table: each new bid, trick and score line once, and the turn prompt when
 * a turn of mine opens. A log that was there first (joining mid-game, a resync) is never read out.
 */
class TableAnnouncer {
    private var gameId: String? = null
    private var lastLogId: Long? = null
    private var lastPromptKey: String? = null
    private val waiting = mutableListOf<String>()
    private var odd = false

    /** Takes in the table's newest state; true when there is something to speak. */
    fun update(table: TableState): Boolean {
        if (table.gameId != gameId) {
            gameId = table.gameId
            lastLogId = null
            lastPromptKey = null
            waiting.clear()
        }
        waiting += newLines(table.log).map { it.message.trim('-', ' ') }

        val prompt = turnPrompt(table)
        // The turn is part of the key: my next turn is a new prompt even when the words are the same
        val key = prompt?.let { "${table.dealSeq}|${table.trickNumber}|$it" }
        if (key != lastPromptKey) {
            lastPromptKey = key
            if (prompt != null) waiting += prompt
        }
        return waiting.isNotEmpty()
    }

    /** Everything new as one text, never equal to the one before (an equal text is not spoken again). */
    fun take(): String {
        val text = waiting.joinToString(". ")
        waiting.clear()
        odd = !odd
        return if (odd) text + ZERO_WIDTH_SPACE else text
    }

    private fun newLines(log: List<TableLogEntry>): List<TableLogEntry> {
        val seen = log.indexOfLast { it.id == lastLogId }
        lastLogId = log.lastOrNull()?.id
        if (seen < 0) return emptyList()
        return log.drop(seen + 1).filter { it.type in SPOKEN_TYPES }
    }

    companion object {
        const val ZERO_WIDTH_SPACE = "​"
        private val SPOKEN_TYPES = setOf("bid", "trick", "score")

        fun turnPrompt(table: TableState): String? = when {
            table.phase == GamePhase.ENDED || table.unreadableReason != null -> null
            table.myTurnToBid && table.bidClock != null -> "Your turn to bid, bid clock running"
            table.myTurnToBid -> "Your turn to bid"
            table.myTurnToPlay -> "Your turn to play"
            else -> null
        }
    }
}
