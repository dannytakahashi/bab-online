package com.babonline.android.table

import com.babonline.android.model.GameMode
import com.babonline.android.model.RelativeSeat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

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
    fun fullLayoutMatrixStaysInBoundsWithoutPlateTrickOrStripOverlap() {
        val cases = listOf(
            // Full 6-viewport review matrix + cutout & 3-btn nav variants
            PaneCase("360x640 small portrait", 360f, 640f, GameMode.CLASSIC, scoreBarH = 98f, topInset = 24f, bottomInset = 48f),
            PaneCase("411x891 Pixel portrait + 3-btn nav", 411f, 891f, GameMode.CLASSIC, scoreBarH = 114f, topInset = 42f, bottomInset = 48f),
            PaneCase("411x891 Pixel portrait GYB", 411f, 891f, GameMode.GYB, scoreBarH = 114f, topInset = 42f, bottomInset = 24f),
            PaneCase("891x411 Pixel landscape Classic", 891f, 411f, GameMode.CLASSIC, scoreBarH = 86f, topInset = 0f, bottomInset = 24f, leftInset = 36f),
            PaneCase("891x411 Pixel landscape GYB", 891f, 411f, GameMode.GYB, scoreBarH = 86f, topInset = 0f, bottomInset = 24f, leftInset = 36f),
            PaneCase("640x360 short phone landscape", 640f, 360f, GameMode.CLASSIC, scoreBarH = 74f, topInset = 0f, bottomInset = 24f),
            PaneCase("780x360 Galaxy S landscape", 780f, 360f, GameMode.CLASSIC, scoreBarH = 74f, topInset = 0f, bottomInset = 24f),
            PaneCase("600x960 small tablet portrait", 600f, 960f, GameMode.CLASSIC, scoreBarH = 88f, topInset = 24f, bottomInset = 24f),
            PaneCase("1280x800 tablet landscape (minus docked log)", 960f, 800f, GameMode.CLASSIC, scoreBarH = 88f, topInset = 24f, bottomInset = 24f),
            PaneCase("1280x800 tablet landscape GYB", 960f, 800f, GameMode.GYB, scoreBarH = 88f, topInset = 24f, bottomInset = 24f),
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

            // 1. Hand stays fully above navigation bar inset (including arc drop)
            val arcPad = if (l.isCompactHeight) 4f else 8f
            val handBottom = l.handCenterY + l.handCardHeight / 2f + arcPad
            assertTrue(
                "${c.name}: hand bottom ($handBottom) must fit above nav bar (${c.h - c.bottomInset})",
                handBottom <= c.h - c.bottomInset + 0.5f,
            )
            val handTop = l.handCenterY - l.handCardHeight / 2f
            assertTrue("${c.name}: hand top ($handTop) below top safe (${l.topSafeDp})", handTop > l.topSafeDp)

            // 2. Top seat (Classic) clears ScoreBar AND clears TOP trick card completely (`table-2`)
            if (c.mode == GameMode.CLASSIC) {
                val topPt = l.seatPositions[RelativeSeat.TOP]!!
                val topMargin = if (l.isCompactHeight) 4f else 10f
                val topPlateTop = topPt.y - l.avatarDiameter / 2f - topMargin
                assertTrue("${c.name}: top plate ($topPlateTop) must clear ScoreBar (${l.topSafeDp})", topPlateTop >= l.topSafeDp - 0.5f)

                val topTrickPt = l.trickSlots[RelativeSeat.TOP]!!
                val topTrickTop = topTrickPt.y - l.trickCardHeight / 2f
                assertTrue(
                    "${c.name}: TOP trick card top ($topTrickTop) must clear partner plate bottom (${l.topPlateBottomDp})",
                    topTrickTop >= l.topPlateBottomDp - 0.5f,
                )

                // Top and bottom trick cards either clear vertically OR are horizontally staggered (`table-2`)
                val botTrickPt = l.trickSlots[RelativeSeat.BOTTOM]!!
                val topTrickBottom = topTrickPt.y + l.trickCardHeight / 2f
                val botTrickTop = botTrickPt.y - l.trickCardHeight / 2f
                val verticalOverlap = topTrickBottom - botTrickTop
                val horizontalStagger = abs(botTrickPt.x - topTrickPt.x)
                assertTrue(
                    "${c.name}: TOP and BOTTOM trick cards overlap vertically ($verticalOverlap dp) with no stagger ($horizontalStagger dp)",
                    verticalOverlap <= 1f || horizontalStagger >= l.trickCardWidth * 0.2f,
                )
                assertEquals(4, l.seatPositions.size)
                assertEquals(4, l.trickSlots.size)
            } else {
                assertNull("${c.name}: GYB has no TOP seat", l.seatPositions[RelativeSeat.TOP])
                assertNull("${c.name}: GYB has no TOP trick slot", l.trickSlots[RelativeSeat.TOP])
                assertEquals(3, l.seatPositions.size)
            }

            // 3. BOTTOM trick card clears MySeatStatusStrip for seated players (`table-2`, `r4-table-9`)
            val botTrickPt = l.trickSlots[RelativeSeat.BOTTOM]!!
            val botTrickBottom = botTrickPt.y + l.trickCardHeight / 2f
            assertTrue(
                "${c.name}: BOTTOM trick card bottom ($botTrickBottom) must clear stripTop (${l.stripTopDp})",
                botTrickBottom <= l.stripTopDp + 0.5f,
            )

            // 3b. Plain spectator layout: BOTTOM trick card clears spectator bottom plate, and plate clears Spectating pill (`r3-table-3`, `r4-table-9`)
            val spec = TableLayoutSolver.compute(
                paneWidthDp = c.w,
                paneHeightDp = c.h,
                mode = c.mode,
                scoreBarHeightDp = c.scoreBarH,
                topInsetDp = c.topInset,
                bottomInsetDp = c.bottomInset,
                leftInsetDp = c.leftInset,
                rightInsetDp = c.rightInset,
                isPlainSpectator = true,
            )
            val specBotTrickPt = spec.trickSlots[RelativeSeat.BOTTOM]!!
            val specBotTrickBottom = specBotTrickPt.y + spec.trickCardHeight / 2f
            assertTrue(
                "${c.name} (spectator): BOTTOM trick card bottom ($specBotTrickBottom) must clear spectator bottom plate (${spec.spectatorBottomPlateTopDp})",
                specBotTrickBottom <= spec.spectatorBottomPlateTopDp + 0.5f,
            )
            val expectedSpecPlateH = if (spec.isCompactHeight) spec.avatarDiameter + 14f else spec.avatarDiameter + 72f
            val expectedPillTop = c.h - c.bottomInset - (if (spec.isCompactHeight) 52f else 56f)
            assertTrue(
                "${c.name} (spectator): spectator bottom plate (${spec.spectatorBottomPlateTopDp + expectedSpecPlateH}) must clear Spectating pill ($expectedPillTop)",
                spec.spectatorBottomPlateTopDp + expectedSpecPlateH <= expectedPillTop + 0.5f,
            )
            // Seated trick cards must never be smaller than plain spectator trick cards (r4-table-9)
            assertTrue(
                "${c.name}: seated trickCardHeight (${l.trickCardHeight}) must be >= spectator (${spec.trickCardHeight})",
                l.trickCardHeight >= spec.trickCardHeight - 0.1f,
            )

            // 4. Left & right seats respect horizontal cutouts and clear side trick cards
            val leftPt = l.seatPositions[RelativeSeat.LEFT]!!
            val rightPt = l.seatPositions[RelativeSeat.RIGHT]!!
            assertTrue("${c.name}: left seat (${leftPt.x}) clears left cutout (${c.leftInset})", leftPt.x > c.leftInset)
            assertTrue("${c.name}: right seat (${rightPt.x}) clears right cutout (${c.w - c.rightInset})", rightPt.x < c.w - c.rightInset)
            assertTrue("${c.name}: left seat < right seat", leftPt.x < rightPt.x)

            // 5. 13-card hand fits inside pane width
            val step = TableLayoutSolver.computeHandStep(13, l.handCardWidth, l.paneWidth)
            val totalW = l.handCardWidth + step * 12f
            assertTrue("${c.name}: 13-card hand fits width ($totalW <= ${c.w})", totalW <= c.w)
        }

        // Docking rules across the matrix
        assertFalse("891x411 landscape phone does not dock log", TableLayoutSolver.shouldDockLog(891f, 411f))
        assertFalse("640x360 landscape phone does not dock log", TableLayoutSolver.shouldDockLog(640f, 360f))
        assertFalse("600x960 small tablet portrait does not dock log", TableLayoutSolver.shouldDockLog(600f, 960f))
        assertTrue("1280x800 tablet landscape docks log", TableLayoutSolver.shouldDockLog(1280f, 800f))
    }

    @Test
    fun b3CrashViewportsComputeWithoutCoerceInException() {
        // B3: 8-inch tablet GYB, split-screen GYB, 540dpi / font-scale 1.3 landscape, and ultra-short panes
        // previously threw IllegalArgumentException from coerceIn(min, max) when max < min.
        val crashCases = listOf(
            PaneCase("1000x600 8-inch tablet GYB", 1000f, 600f, GameMode.GYB, scoreBarH = 88f, topInset = 24f, bottomInset = 24f),
            PaneCase("1000x600 8-inch tablet Classic", 1000f, 600f, GameMode.CLASSIC, scoreBarH = 88f, topInset = 24f, bottomInset = 24f),
            PaneCase("411x550 split-screen GYB", 411f, 550f, GameMode.GYB, scoreBarH = 114f, topInset = 24f, bottomInset = 48f),
            PaneCase("720x540 540dpi Classic", 720f, 540f, GameMode.CLASSIC, scoreBarH = 120f, topInset = 24f, bottomInset = 48f),
            PaneCase("720x540 540dpi GYB", 720f, 540f, GameMode.GYB, scoreBarH = 120f, topInset = 24f, bottomInset = 48f),
            PaneCase("640x360 tall ScoreBar font-1.3 Classic", 640f, 360f, GameMode.CLASSIC, scoreBarH = 120f, topInset = 0f, bottomInset = 48f, leftInset = 32f, rightInset = 48f),
            PaneCase("600x260 ultra-short pane", 600f, 260f, GameMode.GYB, scoreBarH = 96f, topInset = 0f, bottomInset = 24f),
        )
        for (c in crashCases) {
            for (isSpec in listOf(false, true)) {
                val l = TableLayoutSolver.compute(
                    paneWidthDp = c.w,
                    paneHeightDp = c.h,
                    mode = c.mode,
                    scoreBarHeightDp = c.scoreBarH,
                    topInsetDp = c.topInset,
                    bottomInsetDp = c.bottomInset,
                    leftInsetDp = c.leftInset,
                    rightInsetDp = c.rightInset,
                    isPlainSpectator = isSpec,
                )
                assertTrue("${c.name} (spec=$isSpec): trickCardHeight > 0", l.trickCardHeight > 0f)
                assertTrue("${c.name} (spec=$isSpec): handCardHeight > 0", l.handCardHeight > 0f)
                assertEquals("${c.name}: leftSafeDp preserved", c.leftInset, l.leftSafeDp, 0.01f)
                assertEquals("${c.name}: rightSafeDp preserved", c.rightInset, l.rightSafeDp, 0.01f)
            }
        }
    }

    @Test
    fun r4Table9PlainSpectatorTrickCardsShrinkStrictlyBelowSeatedOnTightPortrait() {
        // On a tight non-compact Classic portrait pane (360x580 + 3-btn nav), the seated player's strip
        // sits lower than the plain spectator's full bottom avatar plate, so seated trick cards MUST stay
        // strictly larger (not clamped by spectator clearance). Reverting isPlainSpectator fails this test.
        val seated = TableLayoutSolver.compute(
            paneWidthDp = 360f,
            paneHeightDp = 580f,
            mode = GameMode.CLASSIC,
            scoreBarHeightDp = 98f,
            topInsetDp = 24f,
            bottomInsetDp = 48f,
            isPlainSpectator = false,
        )
        val spec = TableLayoutSolver.compute(
            paneWidthDp = 360f,
            paneHeightDp = 580f,
            mode = GameMode.CLASSIC,
            scoreBarHeightDp = 98f,
            topInsetDp = 24f,
            bottomInsetDp = 48f,
            isPlainSpectator = true,
        )
        assertTrue(
            "Seated trickCardHeight (${seated.trickCardHeight}) must strictly exceed plain spectator (${spec.trickCardHeight}) on 360x580 Classic (r4-table-9)",
            seated.trickCardHeight > spec.trickCardHeight + 5f,
        )
    }

    @Test
    fun d1BoreSeatPipsCountTeamTricksWonNotIndividualSeat() {
        val boreSeat = com.babonline.android.model.SeatInfo(
            position = 1,
            username = "ann",
            bid = "B",
            tricksWon = 3,
        )
        val spec = SeatPipsSpec.from(boreSeat, handSize = 8, teamTricksWon = 7)!!
        assertTrue(spec.isBore)
        assertEquals(8, spec.need)
        assertEquals("On a bore, filled pips must count team tricks won (7), not individual tricks (3)", 7, spec.won)

        val numericSeat = com.babonline.android.model.SeatInfo(
            position = 2,
            username = "bob",
            bid = "4",
            tricksWon = 2,
        )
        val numSpec = SeatPipsSpec.from(numericSeat, handSize = 8, teamTricksWon = 6)!!
        assertFalse(numSpec.isBore)
        assertEquals(4, numSpec.need)
        assertEquals("Numeric bid pips count individual tricks won (2)", 2, numSpec.won)
    }
}
