package com.babonline.android.table

import com.babonline.android.model.GameMode
import com.babonline.android.model.RelativeSeat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TableChromeLayoutTest {
    private class Pane(val w: Float, val h: Float, val mode: GameMode, val font: Float, val barExtra: Float, val rightInset: Float = 0f, val leftInset: Float = 0f) {
        val nav = 24f
        // Status bar, padding and the score bar's lines of text, which grow with the font
        val scoreBar = 24f + 12f + 62f * font + barExtra
        val name = "${w.toInt()}x${h.toInt()} $mode font $font bar ${scoreBar.toInt()} insets $leftInset/$rightInset"

        fun layout(pillDp: Float = 0f) = TableLayoutSolver.compute(
            paneWidthDp = w, paneHeightDp = h, mode = mode, scoreBarHeightDp = scoreBar,
            topInsetDp = 24f, bottomInsetDp = nav, leftInsetDp = leftInset, rightInsetDp = rightInset, bottomPillDp = pillDp,
        )

        fun bidSheet(l: ComputedTableLayout, handSize: Int) = TableChromeLayout.bidSheet(
            l, nav, TableChromeLayout.estimatedBidSheetHeight(l, handSize, font),
        )

        fun assist(
            l: ComputedTableLayout,
            handCount: Int,
            sheet: TableRect?,
            myBox: TableRect? = null,
            pill: TableRect? = null,
            spectator: Boolean = false,
        ) = TableChromeLayout.assistSlot(
            layout = l, mode = mode, scoreBarDp = scoreBar, navBottomDp = nav, fontScale = font, handCount = handCount,
            bidSheet = sheet, myBidBox = myBox, pill = pill, isPureSpectator = spectator, hasMic = !spectator,
        )
    }

    /** 1000x600 and 1280x800 are the panes beside their docked log. */
    private val sizes = listOf(
        360f to 640f, 640f to 360f, 411f to 891f, 891f to 411f, 914f to 411f, 411f to 440f, 600f to 960f, 680f to 600f, 1000f to 600f, 960f to 800f, 1280f to 800f,
    )

    private fun panes() = sizes.flatMap { (w, h) ->
        listOf(1f, 1.5f, 2f).flatMap { font ->
            GameMode.entries.flatMap { mode ->
                listOf(Pane(w, h, mode, font, 0f), Pane(w, h, mode, font, 20f), Pane(w, h, mode, font, -24f), Pane(w, h, mode, font, 0f, rightInset = 48f, leftInset = 36f))
            }
        }
    }

    private fun overlaps(a: TableRect, b: TableRect): Boolean =
        a.left < b.right - 0.01f && b.left < a.right - 0.01f && a.top < b.bottom - 0.01f && b.top < a.bottom - 0.01f

    private fun assertClear(what: String, a: TableRect, b: TableRect) =
        assertTrue("$what: $a over $b", !overlaps(a, b))

    private fun exitRow(p: Pane, l: ComputedTableLayout) =
        TableRect(p.leftInset + 10f, p.scoreBar + 8f, TableChromeLayout.exitRowRight(l, false, p.font) - p.leftInset - 10f, 48f)

    /** Bulb, cap and Chat in a row (wide landscape), else Chat over the cap. */
    private fun controls(p: Pane, l: ComputedTableLayout): TableRect {
        val right = p.w - p.rightInset - 10f
        return when {
            TableChromeLayout.isWideLandscape(l) -> TableRect(right - 136f, p.scoreBar + 8f, 136f, 40f)
            l.isCompactHeight -> TableRect(right - 36f, p.scoreBar + 8f, 36f, 76f)
            else -> TableRect(right - 44f, p.scoreBar + 8f, 44f, 96f)
        }
    }

    private fun sideSeats(p: Pane) = RelativeSeat.entries.filter { it != RelativeSeat.BOTTOM && (it != RelativeSeat.TOP || p.mode == GameMode.CLASSIC) }

    @Test
    fun nothingThrowsAnywhere() {
        for (w in 120..1400 step 40) for (h in 120..1000 step 40) for (font in listOf(1f, 2f)) for (mode in GameMode.entries) {
            for (bar in listOf(0f, 160f)) {
                val p = Pane(w.toFloat(), h.toFloat(), mode, font, bar, rightInset = 48f, leftInset = 36f)
                val l = p.layout(58f)
                for (sheet in listOf(null, p.bidSheet(l, 13))) {
                    val rect = p.assist(l, 13, sheet, TableChromeLayout.myBidBox(l, null)).rect
                    assertTrue("${p.name} $rect", rect.width.isFinite() && rect.top.isFinite() && rect.height > 0f)
                }
                TableChromeLayout.pillSlot(l, mode, false, true, true, p.nav, font)
                val pile = TableChromeLayout.trickPileRect(l, mode, isPlainSpectator = false, iAmDealer = false)
                TableChromeLayout.trickPileHitRect(l, pile, isPlainSpectator = false)
            }
        }
    }

    @Test
    fun landscapePlayDocksBesideTheTrick() {
        for ((w, h) in listOf(891f to 411f, 914f to 411f, 640f to 360f)) {
            for (count in listOf(1, 6, 13)) {
                val p = Pane(w, h, GameMode.CLASSIC, 1f, if (h < 400f) -24f else 0f)
                val l = p.layout()
                val slot = p.assist(l, count, sheet = null)
                assertTrue("${p.name} docks", slot.docked)
                assertTrue("${p.name} right of the trick: $slot", slot.rect.left >= TableChromeLayout.trickRect(l).right)
                assertTrue("${p.name} readable: $slot", slot.rect.width >= 120f && slot.rect.height >= 64f)
            }
        }
    }

    @Test
    fun aDockedCardCoversNothingThatMatters() {
        for (p in panes()) for (count in listOf(1, 2, 8, 13)) {
            val l = p.layout()
            val sheet = p.bidSheet(l, count)
            val myBox = TableChromeLayout.myBidBox(l, null)
            for ((what, slot) in listOf(
                "bidding" to p.assist(l, count, sheet),
                "first lead" to p.assist(l, count, null, myBox),
                "play" to p.assist(l, count, null),
            )) {
                val name = "${p.name} $what $count cards"
                if (slot.docked) {
                    assertTrue("$name in the pane: $slot", slot.rect.left >= 0f && slot.rect.right <= p.w && slot.rect.bottom <= p.h)
                    assertClear("$name hand", slot.rect, TableChromeLayout.handRect(l, count))
                    assertClear("$name Exit", slot.rect, exitRow(p, l))
                    assertClear("$name controls", slot.rect, controls(p, l))
                    for (seat in sideSeats(p)) assertClear("$name bid box $seat", slot.rect, TableChromeLayout.seatBidBox(l, seat))
                    if (what == "bidding") {
                        assertClear("$name sheet", slot.rect, sheet)
                    } else {
                        assertClear("$name trick", slot.rect, TableChromeLayout.trickRect(l))
                        assertClear("$name row", slot.rect, TableChromeLayout.myRow(l, p.mode, false, true, p.font))
                    }
                    if (what == "first lead") assertClear("$name my bid box", slot.rect, myBox)
                }
                // Docked or not: never over the bid sheet (its clock and bids), the hand or my bid box
                if (what == "bidding") assertClear("$name sheet", slot.rect, sheet)
                if (!l.isCompactHeight) assertClear("$name hand", slot.rect, TableChromeLayout.handRect(l, count))
                if (what == "first lead" && !l.isCompactHeight) assertClear("$name my bid box", slot.rect, myBox)
            }
        }
    }

    @Test
    fun tipsAndAdviceGetReadableRoomWhileBidding() {
        for (p in panes().filter { it.mode == GameMode.CLASSIC }) {
            val l = p.layout()
            val rect = p.assist(l, 12, p.bidSheet(l, 12)).rect
            assertTrue("${p.name}: $rect", rect.width >= 104f && rect.height >= 48f)
            // With no side bars and a score bar of the usual height every size has real room at the normal font
            if (p.font == 1f && p.rightInset == 0f && p.barExtra <= 0f) assertTrue("${p.name}: $rect", rect.height >= 64f)
        }
    }

    @Test
    fun landscapeBiddingHoldsATipAndAdvice() {
        for ((w, h) in listOf(780f to 360f, 800f to 360f, 891f to 411f, 914f to 411f)) {
            val p = Pane(w, h, GameMode.CLASSIC, 1f, 0f)
            val l = p.layout()
            val slot = p.assist(l, 12, p.bidSheet(l, 12))
            assertTrue("${p.name}: $slot", slot.docked && slot.rect.height >= 160f)
        }
        // Where a place clear of everything is tall enough, the right seat's avatar and short name stay free too
        val p = Pane(891f, 411f, GameMode.CLASSIC, 1f, 0f)
        val l = p.layout()
        val x = TableChromeLayout.avatarCenterX(l, RelativeSeat.RIGHT) - TableChromeLayout.ringBox(l) / 2f
        assertTrue(p.assist(l, 12, p.bidSheet(l, 12)).rect.right <= x)
    }

    @Test
    fun inPlayADockLeavesTheSidePlatesFree() {
        for ((w, h) in listOf(891f to 411f, 914f to 411f, 640f to 360f, 780f to 360f)) {
            val p = Pane(w, h, GameMode.CLASSIC, 1f, if (h < 400f) -24f else 0f)
            val l = p.layout()
            val slot = p.assist(l, 12, null)
            for (seat in listOf(RelativeSeat.LEFT, RelativeSeat.RIGHT)) {
                val plate = TableChromeLayout.seatPlate(l, seat, 1f)
                val ring = TableChromeLayout.ringBox(l)
                val x = TableChromeLayout.avatarCenterX(l, seat) - ring / 2f
                assertClear("${p.name} $seat", slot.rect, TableRect(x, plate.top, ring, ring))
            }
        }
    }

    @Test
    fun theMicKeepsItsPlaceBesideTheBulb() {
        val phone = Pane(411f, 891f, GameMode.CLASSIC, 1f, 0f).layout()
        // The bulb is 42 wide and 14 from the edge
        assertTrue(TableChromeLayout.myRowRightPad(phone, GameMode.CLASSIC, isPureSpectator = false) >= 14f + 42f)
        assertEquals(14f, TableChromeLayout.myRowRightPad(phone, GameMode.CLASSIC, isPureSpectator = true), 0.1f)
        assertEquals(14f, TableChromeLayout.myRowRightPad(phone, GameMode.GYB, isPureSpectator = false), 0.1f)
        val split = Pane(411f, 440f, GameMode.CLASSIC, 1f, 0f)
        val l = split.layout()
        for (p in listOf(split to l, Pane(411f, 891f, GameMode.CLASSIC, 1f, 0f).let { it to it.layout() })) {
            val bulb = TableRect(p.first.w - 56f, TableChromeLayout.handTop(p.second) - 50f, 42f, 42f)
            assertClear("row bulb", TableChromeLayout.myRow(p.second, GameMode.CLASSIC, false, true, 1f), bulb)
        }
    }

    @Test
    fun portraitPlayKeepsItsPlace() {
        val p = Pane(411f, 891f, GameMode.CLASSIC, 1f, 0f)
        val l = p.layout()
        val slot = p.assist(l, 12, null)
        assertEquals(l.stripTopDp - 6f, slot.rect.bottom, 0.1f)
        assertEquals(AssistSlot.Align.BOTTOM, slot.align)
        assertEquals(380f, slot.rect.width, 0.1f)
        val bidding = p.assist(l, 12, p.bidSheet(l, 12))
        assertEquals(p.scoreBar + 60f, bidding.rect.top, 0.1f)
        assertEquals(58f, bidding.rect.left, 0.1f)
    }

    @Test
    fun pillNeverCoversMyRowOrMyBidBox() {
        for (p in panes()) for (pillH in listOf(48f, 58f, 70f)) for (spectator in listOf(false, true)) {
            val l = p.layout(pillH)
            val slot = TableChromeLayout.pillSlot(l, p.mode, spectator, hasRow = true, hasMic = !spectator, navBottomDp = p.nav, fontScale = p.font)
            val top = l.paneHeight - slot.bottomPad - pillH
            val pill = TableRect(slot.left, top, slot.right - slot.left, pillH)
            val row = TableChromeLayout.myRow(l, p.mode, spectator, !spectator, p.font)
            assertTrue("${p.name} pill has width: $pill", pill.width >= 96f)
            assertClear("${p.name} pill $pillH row", pill, row)
            val box = TableChromeLayout.myBidBox(l, top)
            if (box.top > l.topSafeDp + 12f) assertClear("${p.name} pill $pillH bid box", pill, box)
            assertClear("${p.name} bid box row", box, row)
            assertTrue("${p.name} bid box below the partner", box.top >= l.topSafeDp + 12f)
            // The column over a watched hand or while others bid leaves the box free too
            val column = p.assist(l, 12, null, box, pill, spectator)
            if (column.docked || !l.isCompactHeight) {
                assertClear("${p.name} column bid box", column.rect, box)
                assertClear("${p.name} column pill", column.rect, pill)
                assertClear("${p.name} column pill in play", p.assist(l, 12, null, null, pill, spectator).rect, pill)
            }
            // The trick ends above the pill while the band between the partner and my row holds both
            val room = l.stripTopDp - l.topPlateBottomDp
            if (TableChromeLayout.isWideLandscape(l) && pillH > 48f) continue
            if (room >= pillH + 62f || TableChromeLayout.isWideLandscape(l) && room >= 62f) {
                assertClear("${p.name} pill trick", pill, TableChromeLayout.trickRect(l))
            }
        }
    }

    @Test
    fun splitScreenPillLeavesTheTrickFree() {
        val p = Pane(411f, 440f, GameMode.CLASSIC, 1f, 0f)
        val l = p.layout(48f)
        val slot = TableChromeLayout.pillSlot(l, p.mode, false, hasRow = true, hasMic = true, navBottomDp = p.nav, fontScale = 1f)
        val pill = TableRect(slot.left, l.paneHeight - slot.bottomPad - 48f, slot.right - slot.left, 48f)
        assertClear("trick", pill, TableChromeLayout.trickRect(l))
        // The bid boxes and avatars beside it too
        for (seat in sideSeats(p)) assertClear("$seat", pill, TableChromeLayout.seatBidBox(l, seat))
    }

    /** "Take back control" as drawn: right-aligned in its slot, about as wide as its style needs. */
    private fun takeBackBar(p: Pane, l: ComputedTableLayout, slot: PillSlot, h: Float): TableRect {
        val w = when (TableChromeLayout.takeBackStyle(l, slot, p.font)) {
            TakeBackStyle.STACKED -> 170f * p.font
            TakeBackStyle.INLINE -> 290f * p.font
            TakeBackStyle.BUTTON -> TableChromeLayout.takeBackButtonWidth(p.font)
        }.coerceAtMost(slot.right - slot.left)
        return TableRect(slot.right - w, l.paneHeight - slot.bottomPad - h, w, h)
    }

    @Test
    fun takeBackSitsAgainstMyRow() {
        for (p in panes()) {
            val l = p.layout(58f)
            val slot = TableChromeLayout.takeBackSlot(l, p.mode, hasRow = true, hasMic = true, navBottomDp = p.nav, fontScale = p.font)
            val row = TableChromeLayout.myRow(l, p.mode, false, true, p.font)
            assertTrue("${p.name} against the row", slot.alignEnd)
            assertTrue("${p.name} has width: $slot", slot.right - slot.left >= 96f)
            val bottom = l.paneHeight - slot.bottomPad
            if (TableChromeLayout.isWideLandscape(l)) {
                // Just left of the row, unless a low trick (a tall score bar) is on the bar's line: then past it
                // (or where a side of it holds the button: else it stays by the row, the smallest phones' limit)
                val trick = TableChromeLayout.trickRect(l)
                val button = TableChromeLayout.takeBackButtonWidth(p.font)
                val pill = TableChromeLayout.pillSlot(l, p.mode, false, true, true, p.nav, p.font)
                val trickHasRoom = trick.left - 6f - pill.left >= button || pill.right - (trick.right + 6f) >= button
                if (trick.bottom > bottom - TableChromeLayout.TAKE_BACK_BUTTON_H && trickHasRoom) {
                    assertTrue("${p.name} beside the trick: $slot $trick", slot.left >= trick.right || slot.right <= trick.left)
                } else {
                    assertEquals("${p.name} just left of the row", row.left - 6f, slot.right, 0.01f)
                }
                assertTrue("${p.name} on the row's line: $bottom in $row", bottom > row.top && bottom <= row.bottom + 0.01f)
            } else {
                val pill = TableChromeLayout.pillSlot(l, p.mode, false, true, true, p.nav, p.font)
                assertTrue("${p.name} ends by the row: $slot $row", slot.right <= minOf(row.right, pill.right) + 0.01f)
                // With room above the side seats' bid boxes it ends exactly where the row does
                if (p.font == 1f && p.barExtra == 0f && p.rightInset == 0f) {
                    assertEquals("${p.name} ends with the row: $slot $row", minOf(row.right, pill.right), slot.right, 0.01f)
                }
                assertEquals("${p.name} right above the row", row.top - 2f, bottom, 0.01f)
            }
        }
        // Tall panes: the line over the button; landscape phones: beside it, or the button alone with a big font
        fun style(w: Float, h: Float, font: Float): TakeBackStyle {
            val p = Pane(w, h, GameMode.CLASSIC, font, 0f)
            val l = p.layout(48f)
            return TableChromeLayout.takeBackStyle(l, TableChromeLayout.takeBackSlot(l, p.mode, true, true, p.nav, font), font)
        }
        assertEquals(TakeBackStyle.STACKED, style(360f, 640f, 1f))
        assertEquals(TakeBackStyle.STACKED, style(800f, 1280f, 2f))
        assertEquals(TakeBackStyle.INLINE, style(891f, 411f, 1f))
        assertEquals(TakeBackStyle.INLINE, style(640f, 360f, 1f))
        assertEquals(TakeBackStyle.BUTTON, style(640f, 360f, 2f))
        assertEquals(TakeBackStyle.BUTTON, style(411f, 440f, 1f))
    }

    @Test
    fun takeBackCoversNothingThatMatters() {
        fun height(style: TakeBackStyle, font: Float) =
            if (style == TakeBackStyle.STACKED) TableChromeLayout.takeBackStackedHeight(font) else TableChromeLayout.TAKE_BACK_BUTTON_H
        for (p in panes()) {
            // The style picked with the default pill height, then with the bar's own height (as GameScreen measures it)
            val l0 = p.layout(58f)
            val style0 = TableChromeLayout.takeBackStyle(l0, TableChromeLayout.takeBackSlot(l0, p.mode, true, true, p.nav, p.font), p.font)
            val h0 = height(style0, p.font)
            val l1 = p.layout(h0)
            val style = TableChromeLayout.takeBackStyle(l1, TableChromeLayout.takeBackSlot(l1, p.mode, true, true, p.nav, p.font), p.font)
            assertEquals("${p.name} the style holds once measured", style0, style)
            run {
                val h = h0
                val l = l1
                val slot = TableChromeLayout.takeBackSlot(l, p.mode, hasRow = true, hasMic = true, navBottomDp = p.nav, fontScale = p.font)
                val bar = takeBackBar(p, l, slot, h)
                val what = "${p.name} bar $h"
                assertClear("$what row (pips, HSI, mic)", bar, TableChromeLayout.myRow(l, p.mode, false, true, p.font))
                assertTrue("$what over the hand: $bar", bar.bottom <= TableChromeLayout.handTop(l) + 0.01f)
                val box = TableChromeLayout.myBidBox(l, bar.top)
                if (box.top > l.topSafeDp + 12f) assertClear("$what my bid box", bar, box)
                for (seat in sideSeats(p)) {
                    assertClear("$what $seat bid box", bar, TableChromeLayout.seatBidBox(l, seat))
                    if (seat != RelativeSeat.TOP) assertClear("$what $seat avatar", bar, avatarRing(l, seat))
                }
                val room = l.stripTopDp - l.topPlateBottomDp
                if (room >= h + 62f || TableChromeLayout.isWideLandscape(l) && room >= 62f) {
                    assertClear("$what trick", bar, TableChromeLayout.trickRect(l))
                }
            }
        }
    }

    /**
     * Wide landscape with a tall score bar (a big font): the trick sits low, on the bar's line. The bar goes
     * past it, right of it while the button fits there, else left of it; never over a trick card while either
     * side holds the button. My dealer chip gives way first only where no gap holds the button past both.
     */
    @Test
    fun takeBackNeverCoversALowTrick() {
        val tall = sizes.flatMap { (w, h) ->
            listOf(1f, 1.5f, 2f).flatMap { font ->
                listOf(30f, 55f, 80f).flatMap { extra ->
                    listOf(Pane(w, h, GameMode.CLASSIC, font, extra), Pane(w, h, GameMode.GYB, font, extra, rightInset = 48f, leftInset = 36f))
                }
            }
        } + panes()
        var low = 0
        val overTrick = mutableSetOf<String>()
        val chipStays = mutableListOf<String>()
        for (p in tall) for (count in listOf(0, 1, 7, 13)) {
            val l = p.layout(TableChromeLayout.TAKE_BACK_BUTTON_H)
            if (!TableChromeLayout.isWideLandscape(l)) continue
            val chip = if (count > 0) TableChromeLayout.myDealerChip(l, count) else null
            val slot = TableChromeLayout.takeBackSlot(l, p.mode, true, true, p.nav, p.font, chip)
            val bar = takeBackBar(p, l, slot, TableChromeLayout.TAKE_BACK_BUTTON_H)
            val trick = TableChromeLayout.trickRect(l)
            val what = "${p.name} $count cards: $bar"
            if (trick.bottom > bar.top) low++
            assertClear("$what row", bar, TableChromeLayout.myRow(l, p.mode, false, true, p.font))
            assertTrue("$what over the hand", bar.bottom <= TableChromeLayout.handTop(l) + 0.01f)
            for (seat in sideSeats(p)) {
                assertClear("$what $seat bid box", bar, TableChromeLayout.seatBidBox(l, seat))
                if (seat != RelativeSeat.TOP) assertClear("$what $seat avatar", bar, avatarRing(l, seat))
            }
            // The room either side of the trick on the bar's line, within the pill's slot
            val line = TableChromeLayout.pillSlot(l, p.mode, false, true, true, p.nav, p.font)
            val button = TableChromeLayout.takeBackButtonWidth(p.font)
            val trickHasRoom = trick.left - 6f - line.left >= button || line.right - (trick.right + 6f) >= button
            if (overlaps(bar, trick)) {
                assertTrue("$what over the trick though a side holds the button", !trickHasRoom)
                overTrick += p.name
            } else if (!p.name.startsWith("640x360")) {
                assertTrue("$what has width", slot.right - slot.left >= 96f)
            }
            if (chip != null && overlaps(bar, chip)) {
                assertTrue("$what over the chip, not the trick", !overlaps(bar, trick))
                // The chip then moves to the hand's right end, clear of the bar and my row
                val row = TableChromeLayout.myRow(l, p.mode, false, true, p.font)
                val moved = TableChromeLayout.myDealerChipBeside(l, count, slot, row)
                if (moved == chip) chipStays += what else {
                    assertClear("$what moved chip", bar, moved)
                    assertClear("$what moved chip row", moved, row)
                    val hand = TableChromeLayout.handRect(l, count)
                    assertTrue("$what moved chip at the hand's right end: $moved $hand", moved.right <= hand.right + 0.01f && moved.left > chip.left)
                }
            }
            // At font 1 only the smallest phone gives the chip away
            if (chip != null && p.font == 1f && !p.name.startsWith("640x360")) assertClear("$what chip", bar, chip)
        }
        assertTrue("some panes put the trick on the bar's line", low > 0)
        // Only the smallest phone, under the tallest bars, has no room at all
        assertTrue("over the trick: $overTrick", overTrick.all { it.startsWith("640x360") })
        // ...or a whole hand reaches my row (font 2 with insets): the chip then stays, under the bar
        assertTrue("the chip stays under the bar: $chipStays", chipStays.all { it.startsWith("640x360") || "font 2.0" in it && "13 cards" in it })
        // 891 x 411 at font 2 under a 215 dp score bar (the verifier's render): left of the trick, where the button fits
        val p = Pane(891f, 411f, GameMode.CLASSIC, 2f, 55f)
        val l = p.layout(TableChromeLayout.TAKE_BACK_BUTTON_H)
        val slot = TableChromeLayout.takeBackSlot(l, p.mode, true, true, p.nav, 2f)
        val trick = TableChromeLayout.trickRect(l)
        assertTrue("trick on the bar's line: $trick", trick.bottom > l.paneHeight - slot.bottomPad - TableChromeLayout.TAKE_BACK_BUTTON_H)
        assertTrue("left of the trick: $slot $trick", slot.right <= trick.left)
        assertTrue("the button fits: $slot", slot.right - slot.left >= TableChromeLayout.takeBackButtonWidth(2f))
        // 640 x 360 at font 1 (the verifier's other render): past the trick and the chip of a whole hand
        val q = Pane(640f, 360f, GameMode.CLASSIC, 1f, 0f)
        val m = q.layout(TableChromeLayout.TAKE_BACK_BUTTON_H)
        val chip = TableChromeLayout.myDealerChip(m, 13)
        val bar = takeBackBar(q, m, TableChromeLayout.takeBackSlot(m, q.mode, true, true, q.nav, 1f, chip), TableChromeLayout.TAKE_BACK_BUTTON_H)
        assertClear("640x360 trick", bar, TableChromeLayout.trickRect(m))
        assertClear("640x360 chip", bar, chip)
    }

    /** Wide landscape: the bar is on my dealer chip's line; it goes right of the chip (or left when only that has room). */
    @Test
    fun takeBackNeverCoversMyDealerChip() {
        for (p in panes()) for (count in 1..13) {
            val l = p.layout(48f)
            if (!TableChromeLayout.isWideLandscape(l)) continue
            val chip = TableChromeLayout.myDealerChip(l, count)
            val slot = TableChromeLayout.takeBackSlot(l, p.mode, true, true, p.nav, p.font, chip)
            val bar = takeBackBar(p, l, slot, TableChromeLayout.TAKE_BACK_BUTTON_H)
            // Where no gap on the line holds the button past both a low trick and the chip (a big font, the
            // smallest phone), the chip gives way, never a trick card
            if (overlaps(bar, chip)) {
                val trick = TableChromeLayout.trickRect(l)
                assertTrue("${p.name} $count cards: over the chip, but clear of a low trick $bar", trick.bottom > bar.top && !overlaps(bar, trick))
                assertTrue("${p.name} $count cards: over the chip", p.font > 1f || p.name.startsWith("640x360"))
            }
            assertTrue("${p.name} $count cards: over the hand", bar.bottom <= TableChromeLayout.handTop(l) + 0.01f)
            assertClear("${p.name} $count cards: row", bar, TableChromeLayout.myRow(l, p.mode, false, true, p.font))
        }
        // 891 x 411: with room right of the chip the bar keeps its place by the row
        val p = Pane(891f, 411f, GameMode.CLASSIC, 1f, 0f)
        val l = p.layout(48f)
        val plain = TableChromeLayout.takeBackSlot(l, p.mode, true, true, p.nav, 1f)
        for (count in listOf(1, 8, 13)) {
            val chip = TableChromeLayout.myDealerChip(l, count)
            val slot = TableChromeLayout.takeBackSlot(l, p.mode, true, true, p.nav, 1f, chip)
            assertEquals("$count cards", plain.right, slot.right, 0.01f)
            assertTrue("$count cards", slot.left >= chip.right)
        }
    }

    private fun avatarRing(l: ComputedTableLayout, seat: RelativeSeat): TableRect {
        val ring = TableChromeLayout.ringBox(l)
        val x = TableChromeLayout.avatarCenterX(l, seat)
        val y = l.seatPositions.getValue(seat).y
        return TableRect(x - ring / 2f, y - ring / 2f, ring, ring)
    }

    @Test
    fun partnersBidBoxIsAfterTheName() {
        for (p in panes().filter { it.mode == GameMode.CLASSIC }) {
            val l = p.layout()
            val box = TableChromeLayout.seatBidBox(l, RelativeSeat.TOP)
            if (TableChromeLayout.isCompactPlate(l, RelativeSeat.TOP)) {
                assertTrue("${p.name} $box", box.left >= TableChromeLayout.seatPlate(l, RelativeSeat.TOP, p.font).right)
            } else {
                assertTrue("${p.name} $box", box.left >= TableChromeLayout.avatarCenterX(l, RelativeSeat.TOP) + TableChromeLayout.ringBox(l) / 2f)
            }
            assertTrue("${p.name} in the pane", box.right <= p.w - p.rightInset)
        }
    }

    @Test
    fun trickPileRectMatchesLegacyCoordinatesValueForValue() {
        fun legacyPileY(l: ComputedTableLayout, mode: GameMode, isPlainSpectator: Boolean, iAmDealer: Boolean): Float {
            val handTopY = l.handCenterY - l.handCardHeight / 2f
            val pileHeight = if (mode == GameMode.GYB) 46f else 44f
            val leftSeatBottom = (l.seatPositions[RelativeSeat.LEFT]?.y ?: 0f) + (l.avatarDiameter + 18f) / 2f + 22f
            return when {
                isPlainSpectator && l.isCompactHeight ->
                    maxOf(leftSeatBottom + 4f, l.paneHeight - l.bottomSafeDp - pileHeight - 10f)
                        .coerceAtMost(l.paneHeight - l.bottomSafeDp - pileHeight - 4f)
                isPlainSpectator ->
                    (l.spectatorBottomPlateTopDp - pileHeight - 14f).coerceAtLeast(leftSeatBottom + 8f)
                l.isCompactHeight ->
                    (handTopY - pileHeight - (if (iAmDealer) 22f else 6f)).coerceAtLeast(l.topSafeDp + 72f)
                else ->
                    (handTopY - pileHeight - (if (iAmDealer) 28f else 12f)).coerceAtLeast(l.topSafeDp + 100f)
            }
        }

        for (p in panes()) for (spec in listOf(false, true)) for (dealer in listOf(false, true)) {
            val l = TableLayoutSolver.compute(
                paneWidthDp = p.w, paneHeightDp = p.h, mode = p.mode, scoreBarHeightDp = p.scoreBar,
                topInsetDp = 24f, bottomInsetDp = p.nav, leftInsetDp = p.leftInset, rightInsetDp = p.rightInset,
                isPlainSpectator = spec,
            )
            val rect = TableChromeLayout.trickPileRect(l, p.mode, isPlainSpectator = spec, iAmDealer = dealer)
            assertEquals("${p.name} left", l.leftSafeDp + 10f, rect.left, 0.001f)
            assertEquals("${p.name} top spec=$spec dealer=$dealer", legacyPileY(l, p.mode, spec, dealer), rect.top, 0.001f)
            assertEquals(if (p.mode == GameMode.GYB) 45f else 40f, rect.height, 0.001f)
            val hit = TableChromeLayout.trickPileHitRect(l, rect, isPlainSpectator = spec)
            assertTrue("${p.name} hit width >= 48: $hit", hit.width >= 48f)
            assertTrue("${p.name} hit height >= 48: $hit", hit.height >= 48f)
            if (!spec) {
                assertTrue("${p.name} hit clears hand: $hit vs handTop=${TableChromeLayout.handTop(l)}", hit.bottom <= TableChromeLayout.handTop(l) + 0.01f)
            }
        }
    }

    @Test
    fun trickReviewCardFitsEveryPaneClearOfPileAndHand() {
        val reviewPanes = sizes.flatMap { (w, h) ->
            listOf(1f, 1.3f, 1.5f).flatMap { font ->
                GameMode.entries.flatMap { mode ->
                    listOf(
                        Pane(w, h, mode, font, 0f),
                        Pane(w, h, mode, font, 20f),
                        Pane(w, h, mode, font, -24f),
                        Pane(w, h, mode, font, 0f, rightInset = 48f, leftInset = 36f),
                    )
                }
            }
        }
        val adjGap = TableChromeLayout.TRICK_REVIEW_GAP + 0.5f

        for (p in reviewPanes) {
            for ((isSpec, handCounts) in listOf(false to (1..13).toList(), true to listOf(0))) {
                val l = TableLayoutSolver.compute(
                    paneWidthDp = p.w, paneHeightDp = p.h, mode = p.mode, scoreBarHeightDp = p.scoreBar,
                    topInsetDp = 24f, bottomInsetDp = p.nav, leftInsetDp = p.leftInset, rightInsetDp = p.rightInset,
                    isPlainSpectator = isSpec,
                )
                for (dealer in if (isSpec) listOf(false) else listOf(false, true)) {
                    val pile = TableChromeLayout.trickPileRect(l, p.mode, isPlainSpectator = isSpec, iAmDealer = dealer, maxSlots = 6)
                    val hit = TableChromeLayout.trickPileHitRect(l, pile, isPlainSpectator = isSpec)
                    for (count in handCounts) {
                        for (arrows in listOf(false, true)) {
                            val tag = "${p.name} spec=$isSpec dealer=$dealer hand=$count arrows=$arrows"
                            val place = TableChromeLayout.trickReviewPlace(
                                layout = l,
                                mode = p.mode,
                                pile = hit,
                                handCount = count,
                                arrows = arrows,
                                fontScale = p.font,
                                isPlainSpectator = isSpec,
                                hasMic = !isSpec,
                            )
                            assertNotNull("no place: $tag", place)
                            val card = place!!.rect
                            // Inside the table pane and below the score bar
                            assertTrue("$tag inside left/right: $card in [${l.leftSafeDp}, ${p.w - l.rightSafeDp}]",
                                card.left >= l.leftSafeDp - 0.01f && card.right <= p.w - l.rightSafeDp + 0.01f)
                            assertTrue("$tag below score bar and above bottom safe: $card in [${l.topSafeDp}, ${p.h - l.bottomSafeDp}]",
                                card.top >= l.topSafeDp - 0.01f && card.bottom <= p.h - l.bottomSafeDp + 0.01f)
                            // Clear of the pile and next to it
                            assertClear("$tag pile", card, hit)
                            val expandedPile = TableRect(hit.left - adjGap, hit.top - adjGap, hit.width + 2 * adjGap, hit.height + 2 * adjGap)
                            assertTrue("$tag next to pile: $card vs $hit", overlaps(card, expandedPile))
                            // Clear of the hand
                            if (count > 0) {
                                val hand = TableChromeLayout.handRect(l, count)
                                assertClear("$tag hand", card, hand)
                                assertClear("$tag pile hit vs hand", hit, hand)
                            }
                        }
                    }
                }
            }
        }
    }

    @Test
    fun trickReviewCardPrefersRegularOnWideTabletsAndCompactAbovePileOnPhones() {
        // 1280x800 wide tablet pane: regular size fits cleanly above the pile covering nothing
        val tablet = Pane(1280f, 800f, GameMode.CLASSIC, 1f, 0f).layout()
        val tabletPile = TableChromeLayout.trickPileHitRect(tablet, TableChromeLayout.trickPileRect(tablet, GameMode.CLASSIC, false, false, 4), false)
        val tabletPlace = TableChromeLayout.trickReviewPlace(tablet, GameMode.CLASSIC, tabletPile, handCount = 10, arrows = true, fontScale = 1f)!!
        assertEquals(TrickReviewMetrics.REGULAR, tabletPlace.metrics)
        assertTrue("above pile on tablet", tabletPlace.rect.bottom <= tabletPile.top)

        // 960x800 (beside a 320 dp docked log): compact covers nothing where regular would touch the trick
        val docked = Pane(960f, 800f, GameMode.CLASSIC, 1f, 0f).layout()
        val dockedPile = TableChromeLayout.trickPileHitRect(docked, TableChromeLayout.trickPileRect(docked, GameMode.CLASSIC, false, false, 4), false)
        val dockedPlace = TableChromeLayout.trickReviewPlace(docked, GameMode.CLASSIC, dockedPile, handCount = 10, arrows = true, fontScale = 1f)!!
        assertEquals(TrickReviewMetrics.COMPACT, dockedPlace.metrics)
        assertTrue("above pile beside docked log", dockedPlace.rect.bottom <= dockedPile.top)
        assertClear("clear of trick beside docked log", dockedPlace.rect, TableChromeLayout.trickRect(docked))

        // 360x640 narrow portrait phone: compact size fits cleanly above the pile inside 360 dp
        val narrow = Pane(360f, 640f, GameMode.CLASSIC, 1f, 0f).layout()
        val narrowPile = TableChromeLayout.trickPileHitRect(narrow, TableChromeLayout.trickPileRect(narrow, GameMode.CLASSIC, false, false, 4), false)
        val narrowPlace = TableChromeLayout.trickReviewPlace(narrow, GameMode.CLASSIC, narrowPile, handCount = 10, arrows = true, fontScale = 1f)!!
        assertEquals(TrickReviewMetrics.COMPACT, narrowPlace.metrics)
        assertTrue("fits inside 360 dp: ${narrowPlace.rect}", narrowPlace.rect.left >= 0f && narrowPlace.rect.right <= 360f)
        assertTrue("above pile on 360x640", narrowPlace.rect.bottom <= narrowPile.top)
    }

    @Test
    fun freeRectPrefersTheRightAndFindsNothingInAFullPane() {
        val bounds = TableRect(0f, 0f, 400f, 200f)
        val middle = TableRect(150f, 0f, 100f, 200f)
        val right = TableChromeLayout.largestFreeRect(bounds, listOf(middle), 100f, 60f, preferRightOf = 200f)
        assertNotNull(right)
        assertEquals(256f, right!!.left, 0.1f)
        val left = TableChromeLayout.largestFreeRect(bounds, listOf(middle, TableRect(300f, 0f, 100f, 200f)), 100f, 60f, preferRightOf = 200f)
        assertEquals(0f, left!!.left, 0.1f)
        assertNull(TableChromeLayout.largestFreeRect(bounds, listOf(bounds), 100f, 60f, preferRightOf = 200f))
    }
}
