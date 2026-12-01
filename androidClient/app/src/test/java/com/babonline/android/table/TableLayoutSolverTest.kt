package com.babonline.android.table

import com.babonline.android.model.GameMode
import com.babonline.android.model.RelativeSeat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TableLayoutSolverTest {
    private data class PaneCase(
        val name: String,
        val w: Float,
        val h: Float,
        val mode: GameMode,
        val scoreBarH: Float = 72f,
        val topInset: Float = 0f,
        val bottomInset: Float = 0f,
        val leftInset: Float = 0f,
        val rightInset: Float = 0f,
    )

    @Test
    fun portraitLandscapeCutoutSplitScreenAndTabletLayoutsStayInBoundsWithoutOverlap() {
        val cases = listOf(
            PaneCase("small portrait", 360f, 760f, GameMode.CLASSIC, scoreBarH = 104f, topInset = 28f, bottomInset = 48f),
            PaneCase("Pixel 8 portrait cutout + 3-btn nav", 411f, 914f, GameMode.CLASSIC, scoreBarH = 114f, topInset = 42f, bottomInset = 48f),
            PaneCase("Pixel 8 portrait GYB", 411f, 914f, GameMode.GYB, scoreBarH = 114f, topInset = 42f, bottomInset = 24f),
            PaneCase("Pixel 8 landscape cutout", 915f, 411f, GameMode.CLASSIC, scoreBarH = 74f, topInset = 0f, bottomInset = 24f, leftInset = 36f),
            PaneCase("Pixel 8 landscape GYB", 915f, 411f, GameMode.GYB, scoreBarH = 74f, topInset = 0f, bottomInset = 24f, leftInset = 36f),
            PaneCase("short split-screen", 380f, 390f, GameMode.CLASSIC, scoreBarH = 72f, bottomInset = 16f),
            PaneCase("tablet Classic", 1024f, 768f, GameMode.CLASSIC, scoreBarH = 88f, topInset = 24f, bottomInset = 24f),
            PaneCase("tablet GYB", 1024f, 768f, GameMode.GYB, scoreBarH = 88f, topInset = 24f, bottomInset = 24f),
        )

        for (c in cases) {
            val l = TableLayoutSolver.compute(
                paneWidthDp = c.w,
                paneHeightDp = c.h,
                mode = c.mode,
                scoreBarHeightDp = c.scoreBarH,
                topInsetDp = c.topInset,
                bottomInsetDp = c.bottomInset,
                leftInsetDp = c.leftInset,
                rightInsetDp = c.rightInset,
            )

            // 1. Hand stays fully above navigation bar inset (including 8dp fan arc drop)
            val handBottom = l.handCenterY + l.handCardHeight / 2f + 8f
            assertTrue("${c.name}: hand bottom ($handBottom) must fit above nav bar (${c.h - c.bottomInset})", handBottom <= c.h - c.bottomInset + 0.5f)
            val handTop = l.handCenterY - l.handCardHeight / 2f
            assertTrue("${c.name}: hand top ($handTop) below top safe (${l.topSafeDp})", handTop > l.topSafeDp)

            // 2. Top seat (Classic) sits cleanly BELOW measured ScoreBar (plate top = seatY - avatarD/2 - 10)
            if (c.mode == GameMode.CLASSIC) {
                val topPt = l.seatPositions[RelativeSeat.TOP]!!
                val topPlateTop = topPt.y - l.avatarDiameter / 2f - 10f
                assertTrue("${c.name}: top plate ($topPlateTop) must clear ScoreBar (${l.topSafeDp})", topPlateTop >= l.topSafeDp)
                assertEquals(4, l.seatPositions.size)
                assertEquals(4, l.trickSlots.size)
            } else {
                assertNull("${c.name}: GYB has no TOP seat", l.seatPositions[RelativeSeat.TOP])
                assertNull("${c.name}: GYB has no TOP trick slot", l.trickSlots[RelativeSeat.TOP])
                assertEquals(3, l.seatPositions.size)
            }

            // 3. Left & right seats respect horizontal display cutout insets and never cross center
            val leftPt = l.seatPositions[RelativeSeat.LEFT]!!
            val rightPt = l.seatPositions[RelativeSeat.RIGHT]!!
            assertTrue("${c.name}: left seat (${leftPt.x}) clears left cutout (${c.leftInset})", leftPt.x > c.leftInset)
            assertTrue("${c.name}: right seat (${rightPt.x}) clears right cutout (${c.w - c.rightInset})", rightPt.x < c.w - c.rightInset)
            assertTrue("${c.name}: left seat < right seat", leftPt.x < rightPt.x)

            // 4. 13-card hand fits inside pane width
            val step = TableLayoutSolver.computeHandStep(13, l.handCardWidth, l.paneWidth)
            val totalW = l.handCardWidth + step * 12f
            assertTrue("${c.name}: 13-card hand fits width ($totalW <= ${c.w})", totalW <= c.w)
        }

        // Landscape phone (915x411) must NOT dock the 320dp log side panel
        assertFalse("Landscape phone does not dock log", TableLayoutSolver.shouldDockLog(915f, 411f))
        // Tablet (1024x768) DOES dock the 320dp log side panel
        assertTrue("Tablet docks log", TableLayoutSolver.shouldDockLog(1024f, 768f))
    }
}
