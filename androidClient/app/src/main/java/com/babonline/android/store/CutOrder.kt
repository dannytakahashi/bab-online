package com.babonline.android.store

import com.babonline.android.model.CutForABuckState

/**
 * Pure player ordering for Cut for a Buck (matching `CutOrder` in
 * `iOSClient/BABOnline/State/CutForABuck.swift` and `listOrder` on web).
 */
object CutOrder {
    /** Ring order: rotated so `me` comes first (6 o'clock), then clockwise. */
    fun ring(players: List<String>, me: String?): List<String> {
        if (me.isNullOrEmpty()) return players
        val idx = players.indexOfFirst { it.equals(me, ignoreCase = true) }
        return if (idx > 0) players.drop(idx) + players.take(idx) else players
    }

    /**
     * List order: `me` first, then everyone still in (ring order), then the ones out,
     * the latest first (ties in ring order). When [verdictPending] is true, players eliminated
     * by the current revealed round (not those who left) stay among the living until the cards
     * finish turning.
     */
    fun list(cut: CutForABuckState?, me: String?, verdictPending: Boolean): List<String> {
        if (cut == null) return emptyList()
        val order = ring(cut.ringPlayers, me)
        val revealRound = cut.lastRevealRound
        fun isMe(u: String): Boolean = !me.isNullOrEmpty() && u.equals(me, ignoreCase = true)
        fun outRound(u: String): Int {
            if (isMe(u)) return Int.MAX_VALUE
            val round = cut.eliminatedRounds.entries
                .firstOrNull { it.key.equals(u, ignoreCase = true) }?.value
                ?: return Int.MAX_VALUE
            val left = cut.leftPlayers.any { it.equals(u, ignoreCase = true) }
            if (verdictPending && !left && revealRound != null && round == revealRound) {
                return Int.MAX_VALUE
            }
            return round
        }
        return order
            .mapIndexed { place, name -> Triple(name, place, outRound(name)) }
            .sortedWith { a, b ->
                val aMe = isMe(a.first)
                val bMe = isMe(b.first)
                when {
                    aMe != bMe -> if (aMe) -1 else 1
                    a.third != b.third -> b.third.compareTo(a.third)
                    else -> a.second.compareTo(b.second)
                }
            }
            .map { it.first }
    }
}
