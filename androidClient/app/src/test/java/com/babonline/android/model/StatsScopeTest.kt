package com.babonline.android.model

import com.babonline.android.store.ProfileUiState
import org.junit.Assert.assertEquals
import org.junit.Test

/** The games counted: All / Humans / Bots, All until the player picks another (owner 2026-12-19). */
class StatsScopeTest {
    @Test
    fun allIsFirstAndTheDefault() {
        assertEquals(listOf("All", "Humans", "Bots"), StatsScope.entries.map { it.label })
        assertEquals(StatsScope.ALL, StatsScope.fromWire(null))
        assertEquals(StatsScope.ALL, StatsScope.fromWire("everything"))
        assertEquals(StatsScope.ALL, ProfileUiState().scope)
    }

    @Test
    fun aSavedChoiceStays() {
        assertEquals(StatsScope.HUMAN, StatsScope.fromWire("human"))
        assertEquals(StatsScope.BOTS, StatsScope.fromWire("bots"))
    }
}
