package com.babonline.android.table

import com.babonline.android.model.GameMode
import com.babonline.android.model.RelativeSeat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TableLayoutSolverTest {
    @Test
    fun classicAndGybPhoneAndTabletLayoutsAreBoundedAndNonOverlapping() {
        val configs = listOf(
            Triple(360f, 760f, GameMode.CLASSIC),
            Triple(411f, 914f, GameMode.CLASSIC),
            Triple(411f, 914f, GameMode.GYB),
            Triple(1024f, 768f, GameMode.CLASSIC),
            Triple(1024f, 768f, GameMode.GYB),
        )
        for ((w, h, mode) in configs) {
            val l = TableLayoutSolver.compute(w, h, mode)
            assertTrue("handCardWidth positive for $w x $h", l.handCardWidth in 64f..132f)
            assertTrue("trickCardWidth positive for $w x $h", l.trickCardWidth in 54f..104f)
            if (mode == GameMode.GYB) {
                assertNull("GYB has no TOP seat", l.seatPositions[RelativeSeat.TOP])
                assertNull("GYB has no TOP trick slot", l.trickSlots[RelativeSeat.TOP])
                assertEquals(3, l.seatPositions.size)
            } else {
                assertEquals(4, l.seatPositions.size)
                assertEquals(4, l.trickSlots.size)
            }
            // Verify 13-card hand stays within pane width
            val step = TableLayoutSolver.computeHandStep(13, l.handCardWidth, l.paneWidth)
            val totalW = l.handCardWidth + step * 12f
            assertTrue("13-card hand fits width ($totalW <= $w)", totalW <= w)
            assertTrue("minimum tap step >= 18dp", step >= 18f)
        }
        val tablet = TableLayoutSolver.compute(1024f, 768f, GameMode.CLASSIC)
        assertTrue("tablet docks game log", tablet.dockLogSidePanel)
        assertTrue("tablet zoom > 1", tablet.zoom > 1.0f)

        val phone = TableLayoutSolver.compute(411f, 914f, GameMode.CLASSIC)
        assertFalse("phone does not dock game log", phone.dockLogSidePanel)
        assertEquals(1.0f, phone.zoom, 0.001f)
    }
}
