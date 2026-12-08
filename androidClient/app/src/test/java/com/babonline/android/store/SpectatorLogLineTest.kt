package com.babonline.android.store

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** A stored spectator line comes back as the spectator row after a rejoin (owner 2026-12-07). */
class SpectatorLogLineTest {
    @Test
    fun aSeatlessChatLineIsASpectatorsSplitAtTheFirstColon() {
        assertEquals("lou" to "watching: from the rail", TableReducer.spectatorLineOf("chat", null, "lou: watching: from the rail"))
    }

    @Test
    fun aSeatsOrABotsChatLineIsNot() {
        assertNull(TableReducer.spectatorLineOf("chat", 2, "kim: gl"))
    }

    @Test
    fun otherLinesAreNot() {
        assertNull(TableReducer.spectatorLineOf("system", null, "kim: bid 3"))
        assertNull(TableReducer.spectatorLineOf("chat", null, "no separator here"))
        assertNull(TableReducer.spectatorLineOf("chat", null, ": no name"))
    }
}
