package com.babonline.android.model

import com.babonline.android.network.SocketParsers
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The main room's card for a game: who is watching, by name (owner 2026-12-26). */
class InProgressGameTest {
    private fun text(watchers: List<String>?, count: Int = 1): String? {
        val entry = JSONObject().put("gameId", "g1").put("spectatorCount", count)
        if (watchers != null) entry.put("watchers", JSONArray(watchers))
        return SocketParsers.parseInProgressGame(entry)?.watchingText
    }

    @Test
    fun `names who is watching`() {
        assertEquals("ann watching", text(listOf("ann")))
        assertEquals("ann and bob watching", text(listOf("ann", "bob")))
        assertEquals("ann, bob and cat watching", text(listOf("ann", "bob", "cat")))
        assertEquals("ann, bob and 2 more watching", text(listOf("ann", "bob", "cat", "dan")))
        assertNull(text(emptyList()))
    }

    @Test
    fun `an older server gives the count, and nobody is no words`() {
        assertEquals("2 watching", text(null, count = 2))
        assertNull(text(null, count = 0))
    }
}
