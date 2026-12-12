package com.babonline.android.model

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * When "Take back control" shows: only to the owner of a seat a bot plays, in the states the server's
 * `/active` turns human again (lazyBot or resignBot with the owner connected:
 * docs/claude/server-seats.md, "Rejoin as a lazy or resigned owner, and /active").
 */
class TakeBackControlStateTest {
    private fun seat(pos: Int, controller: String = "human", presence: String = "connected", lazy: Boolean = false) =
        SeatInfo(pos, if (lazy) "🤖 Mary" else "p$pos", ownerUsername = "p$pos", controller = controller, presence = presence, isBot = lazy, isLazy = lazy)

    private fun table(role: String, mySeat: SeatInfo, phase: GamePhase = GamePhase.PLAYING) = TableState(
        gameId = "g",
        phase = phase,
        viewerRole = role,
        myPosition = 1,
        seats = mapOf(1 to mySeat, 2 to seat(2), 3 to seat(3), 4 to seat(4)),
    )

    @Test
    fun aLazyBotAtMySeatShowsIt() {
        // After /lazy or AFK at the seat (playerLazyMode makes the role lazyWatcher)
        assertTrue(table("lazyWatcher", seat(1, "lazyBot", lazy = true)).showTakeBackControl)
        // Back after a resign: a snapshot's lazyWatcher with the resign bot at my seat
        assertTrue(table("lazyWatcher", seat(1, "resignBot", lazy = true)).showTakeBackControl)
        // While bidding too
        assertTrue(table("lazyWatcher", seat(1, "lazyBot", lazy = true), GamePhase.BIDDING).showTakeBackControl)
    }

    @Test
    fun nobodyElseSeesIt() {
        assertFalse("my seat is mine", table("seat", seat(1)).showTakeBackControl)
        assertFalse("a spectator", table("spectator", seat(1)).copy(myPosition = null).showTakeBackControl)
        // Another seat's lazy bot is not mine to take back
        val other = table("seat", seat(1)).let { it.copy(seats = it.seats + (2 to seat(2, "lazyBot", lazy = true))) }
        assertFalse(other.showTakeBackControl)
    }

    @Test
    fun notOnceTheSeatIsGoneOrTheGameIsOver() {
        assertFalse("left for good", table("lazyWatcher", seat(1, "lazyBot", presence = "gone", lazy = true)).showTakeBackControl)
        assertFalse("game over", table("lazyWatcher", seat(1, "lazyBot", lazy = true), GamePhase.ENDED).showTakeBackControl)
        assertFalse(
            "aborted",
            table("lazyWatcher", seat(1, "lazyBot", lazy = true)).copy(abortedReason = "All players left").showTakeBackControl,
        )
    }
}
