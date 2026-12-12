package com.babonline.android.table

import com.babonline.android.model.GameMode
import com.babonline.android.model.RelativeSeat

/** Where the tip and advice column goes; its content sits in the middle, or at the top or bottom edge. */
data class AssistSlot(val rect: TableRect, val align: Align, val docked: Boolean) {
    /** Little height: tighter cards, so the advice's bid or card shows. */
    val tight: Boolean get() = docked || rect.height < 100f

    enum class Align { TOP, CENTER, BOTTOM }
}

/** Horizontal room and bottom padding of the Watching pill or the "Take back control" bar; [alignEnd]: against my row. */
data class PillSlot(val left: Float, val right: Float, val bottomPad: Float, val alignEnd: Boolean = false)

enum class LastTrickPill { BESIDE_FULL, BESIDE_SHORT, BELOW }

/**
 * How "Take back control" is drawn: the line "A bot is playing for you." over the button (tall panes),
 * beside it (short wide panes, where the bar is one button high), or the button alone (no room for the line).
 */
enum class TakeBackStyle { STACKED, INLINE, BUTTON }

/**
 * Pure geometry (dp) of what floats over the table: bid boxes, the Watching and /lazy pill, the tip
 * and advice column, the Last trick pill. Text widths are estimates that grow with the font scale.
 */
object TableChromeLayout {
    const val BID_BOX_W = 52f
    const val BID_BOX_H = 32f
    const val MIC_SIZE = 44f
    const val COMPACT_PLATE_W = 172f
    const val STACKED_PLATE_W = 120f
    private const val GAP = 6f

    fun isCompactPlate(layout: ComputedTableLayout, slot: RelativeSeat): Boolean =
        layout.isCompactHeight && (slot == RelativeSeat.TOP || slot == RelativeSeat.BOTTOM)

    fun plateWidth(layout: ComputedTableLayout, slot: RelativeSeat): Float =
        if (isCompactPlate(layout, slot)) COMPACT_PLATE_W else STACKED_PLATE_W

    /** The seat plate's left edge, clamped into the pane. */
    fun plateLeft(layout: ComputedTableLayout, slot: RelativeSeat): Float {
        val w = plateWidth(layout, slot)
        val x = layout.seatPositions.getValue(slot).x - w / 2f
        return x.coerceIn(
            layout.leftSafeDp + 2f,
            (layout.paneWidth - layout.rightSafeDp - w - 2f).coerceAtLeast(layout.leftSafeDp + 2f),
        )
    }

    fun avatarCenterX(layout: ComputedTableLayout, slot: RelativeSeat): Float =
        plateLeft(layout, slot) +
            (if (isCompactPlate(layout, slot)) ringBox(layout) else STACKED_PLATE_W) / 2f

    /** Avatar with its trick-pip ring. */
    fun ringBox(layout: ComputedTableLayout): Float = layout.avatarDiameter + 18f

    /** A seat's bid box. The compact plate draws its own after the name; its rect is the furthest right it gets. */
    fun seatBidBox(layout: ComputedTableLayout, slot: RelativeSeat): TableRect {
        val pt = layout.seatPositions.getValue(slot)
        val ring = ringBox(layout)
        if (isCompactPlate(layout, slot)) {
            return TableRect(plateLeft(layout, slot) + COMPACT_PLATE_W, pt.y - BID_BOX_H / 2f, BID_BOX_W + 4f, BID_BOX_H)
        }
        val minX = layout.leftSafeDp + 8f
        val maxX = (layout.paneWidth - layout.rightSafeDp - BID_BOX_W - 8f).coerceAtLeast(minX)
        val avatarX = avatarCenterX(layout, slot)
        return when (slot) {
            RelativeSeat.TOP, RelativeSeat.BOTTOM -> TableRect(
                (avatarX + ring / 2f + 10f).coerceAtMost(maxX - 48f).coerceAtLeast(minX),
                pt.y - BID_BOX_H / 2f, BID_BOX_W, BID_BOX_H,
            )
            RelativeSeat.LEFT, RelativeSeat.RIGHT -> TableRect(
                (avatarX - BID_BOX_W / 2f).coerceIn(minX, maxX),
                pt.y + ring / 2f + 24f, BID_BOX_W, BID_BOX_H,
            )
        }
    }

    fun seatPlate(layout: ComputedTableLayout, slot: RelativeSeat, fontScale: Float): TableRect {
        val ring = ringBox(layout)
        val top = layout.seatPositions.getValue(slot).y - ring / 2f
        val nameH = if (isCompactPlate(layout, slot)) 0f else 16f * fontScale
        return TableRect(plateLeft(layout, slot), top, plateWidth(layout, slot), ring + nameH)
    }

    /** What a side seat's plate draws: the avatar with its ring and dealer chip, and the name below it. */
    private fun sidePlateParts(layout: ComputedTableLayout, slot: RelativeSeat, fontScale: Float, nameChars: Int): List<TableRect> {
        val plate = seatPlate(layout, slot, fontScale)
        val x = avatarCenterX(layout, slot)
        val ring = ringBox(layout)
        val nameW = minOf(STACKED_PLATE_W, 4f + 7f * fontScale * nameChars)
        return listOf(
            TableRect(if (slot == RelativeSeat.RIGHT) x - ring / 2f else x - ring / 2f - 18f, plate.top, ring + 18f, ring),
            TableRect(x - nameW / 2f, plate.top + ring, nameW, plate.height - ring),
        )
    }

    fun handTop(layout: ComputedTableLayout): Float = layout.handCenterY - layout.handCardHeight / 2f

    fun handRect(layout: ComputedTableLayout, count: Int): TableRect {
        val usableW = (layout.paneWidth - layout.leftSafeDp - layout.rightSafeDp).coerceAtLeast(200f)
        val step = TableLayoutSolver.computeHandStep(count, layout.handCardWidth, usableW)
        val w = layout.handCardWidth + step * (count - 1).coerceAtLeast(0)
        return TableRect(layout.leftSafeDp + (usableW - w) / 2f, handTop(layout), w, layout.handCardHeight)
    }

    fun trickRect(layout: ComputedTableLayout): TableRect {
        val left = layout.trickSlots.values.minOf { it.x } - layout.trickCardWidth / 2f
        val right = layout.trickSlots.values.maxOf { it.x } + layout.trickCardWidth / 2f
        val top = layout.trickSlots.values.minOf { it.y } - layout.trickCardHeight / 2f
        val bottom = layout.trickSlots.values.maxOf { it.y } + layout.trickCardHeight / 2f
        return TableRect(left, top, right - left, bottom - top)
    }

    /** Space right of my row: the /help bulb's slot in Classic, kept so the mic never jumps. */
    fun myRowRightPad(layout: ComputedTableLayout, mode: GameMode, isPureSpectator: Boolean): Float {
        val reserveBulb = !isPureSpectator && mode == GameMode.CLASSIC && !isWideLandscape(layout)
        return layout.rightSafeDp + (if (reserveBulb) 64f else 14f)
    }

    /** My (or the watched player's) pips, HSI and mic row at its widest. */
    fun myRow(layout: ComputedTableLayout, mode: GameMode, isPureSpectator: Boolean, hasMic: Boolean, fontScale: Float): TableRect {
        val hsiW = 14f + 60f * fontScale
        val infoW = if (layout.isCompactHeight) 55f + 6f + hsiW else maxOf(55f, hsiW)
        val w = infoW + (if (hasMic) 6f + MIC_SIZE else 0f)
        val right = layout.paneWidth - myRowRightPad(layout, mode, isPureSpectator)
        return TableRect(right - w, layout.stripTopDp, w, if (layout.isCompactHeight) MIC_SIZE else 48f)
    }

    /**
     * The pill sits above my row, and the trick makes room for it ([TableLayoutSolver.compute]'s
     * bottomPillDp); a short wide pane has no height to spare, so there it sits left of the row.
     */
    fun pillSlot(
        layout: ComputedTableLayout,
        mode: GameMode,
        isPureSpectator: Boolean,
        hasRow: Boolean,
        hasMic: Boolean,
        navBottomDp: Float,
        fontScale: Float,
    ): PillSlot {
        val left = layout.leftSafeDp
        val right = layout.paneWidth - layout.rightSafeDp
        // Past the side seats' avatars and bid boxes
        val sideClear = avatarCenterX(layout, RelativeSeat.LEFT) + BID_BOX_W / 2f + GAP
        return when {
            !hasRow -> PillSlot(left, right, navBottomDp + 16f)
            isWideLandscape(layout) -> PillSlot(
                left = sideClear,
                right = (myRow(layout, mode, isPureSpectator, hasMic, fontScale).left - GAP).coerceAtLeast(sideClear + 96f),
                bottomPad = navBottomDp + layout.handCardHeight + 6f,
            )
            layout.isCompactHeight -> PillSlot(
                sideClear,
                // Short of the right seat's avatar and bid box too (insets can differ on the two sides)
                minOf(layout.paneWidth - sideClear, avatarCenterX(layout, RelativeSeat.RIGHT) - BID_BOX_W / 2f - GAP)
                    .coerceAtLeast(sideClear + 96f),
                layout.paneHeight - layout.stripTopDp + 2f,
            )
            else -> PillSlot(left, right, layout.paneHeight - layout.stripTopDp + 2f)
        }
    }

    /**
     * "Take back control" while a bot plays my seat: the pill's place, but against my seat. Where the pill
     * sits above my row (portrait, tablets, short split screens) its right edge is my row's, right above the
     * pips, HSI and mic; in wide landscape it ends just left of the row, on the row's line. Above the hand,
     * clear of the mic, the side seats and the trick (the trick makes room as for the pill).
     */
    fun takeBackSlot(
        layout: ComputedTableLayout,
        mode: GameMode,
        hasRow: Boolean,
        hasMic: Boolean,
        navBottomDp: Float,
        fontScale: Float,
        dealerChip: TableRect? = null,
    ): PillSlot {
        val slot = pillSlot(layout, mode, false, hasRow, hasMic, navBottomDp, fontScale)
        if (!hasRow) return slot
        // Beside the row: its bottom on the hand's top edge, never over the cards, the trick (low when a tall
        // score bar squeezes the felt) nor my dealer chip (at the hand's left end): of the gaps they leave on
        // the bar's line, the one nearest the row where the button fits. Where none fits, a trick card matters
        // more than the chip: a gap past the trick alone; where the trick leaves no room either (a small phone
        // under a tall score bar), past the chip only, so the button keeps its one line
        if (isWideLandscape(layout)) {
            val beside = slot.copy(bottomPad = maxOf(slot.bottomPad, layout.paneHeight - handTop(layout)), alignEnd = true)
            val barTop = layout.paneHeight - beside.bottomPad - TAKE_BACK_BUTTON_H
            val trick = trickRect(layout)
            if (listOfNotNull(trick, dealerChip).none { onBarLine(it, beside, barTop) }) return beside
            val fits = { gap: Pair<Float, Float> -> gap.second - gap.first >= takeBackButtonWidth(fontScale) }
            val pastChip = gapsBetween(beside, barTop, listOfNotNull(dealerChip))
            val (left, right) = gapsBetween(beside, barTop, listOfNotNull(trick, dealerChip)).lastOrNull(fits)
                ?: gapsBetween(beside, barTop, listOf(trick)).takeIf { onBarLine(trick, beside, barTop) }?.lastOrNull(fits)
                ?: pastChip.lastOrNull(fits)
                ?: pastChip.maxByOrNull { it.second - it.first }
                ?: return beside
            return beside.copy(left = left, right = right)
        }
        val rowRight = myRow(layout, mode, false, hasMic, fontScale).right
        var left = slot.left
        var right = minOf(slot.right, rowRight)
        // Side seats low enough to reach a one-button bar (short panes, big fonts): stay between their bid boxes
        if (sideSeatsBottom(layout) + GAP > layout.paneHeight - slot.bottomPad - TAKE_BACK_BUTTON_H) {
            left = maxOf(left, avatarCenterX(layout, RelativeSeat.LEFT) + BID_BOX_W / 2f + GAP)
            right = minOf(right, avatarCenterX(layout, RelativeSeat.RIGHT) - BID_BOX_W / 2f - GAP)
        }
        return slot.copy(left = left, right = right.coerceAtLeast(left + 96f), alignEnd = true)
    }

    private fun onBarLine(r: TableRect, slot: PillSlot, barTop: Float): Boolean =
        r.bottom > barTop && r.right + GAP > slot.left && r.left - GAP < slot.right

    /** The free stretches (left to right) of [slot] on the bar's line, past whatever of [rects] reaches it. */
    private fun gapsBetween(slot: PillSlot, barTop: Float, rects: List<TableRect>): List<Pair<Float, Float>> {
        val gaps = mutableListOf<Pair<Float, Float>>()
        var from = slot.left
        for (r in rects.filter { onBarLine(it, slot, barTop) }.sortedBy { it.left }) {
            if (r.left - GAP > from) gaps += from to r.left - GAP
            from = maxOf(from, r.right + GAP)
        }
        if (slot.right > from) gaps += from to slot.right
        return gaps
    }

    /** The lowest edge of the side seats' bid boxes (below their avatars). */
    private fun sideSeatsBottom(layout: ComputedTableLayout): Float =
        listOf(RelativeSeat.LEFT, RelativeSeat.RIGHT).maxOf { seatBidBox(layout, it).bottom }

    /**
     * Tall panes: the line over the button, where that stays below the side seats' bid boxes. Else one
     * button high: the line beside the button while the slot has room for both, else the button alone.
     */
    fun takeBackStyle(layout: ComputedTableLayout, slot: PillSlot, fontScale: Float): TakeBackStyle {
        val bottom = layout.paneHeight - slot.bottomPad
        return when {
            !layout.isCompactHeight && bottom - takeBackStackedHeight(fontScale) >= sideSeatsBottom(layout) + GAP -> TakeBackStyle.STACKED
            slot.right - slot.left >= TAKE_BACK_INLINE_W * fontScale -> TakeBackStyle.INLINE
            else -> TakeBackStyle.BUTTON
        }
    }

    /** The stacked bar at its tallest: padding, two lines of the 12 sp caption, the 48 dp button. */
    fun takeBackStackedHeight(fontScale: Float): Float = 6f + 28f * fontScale + TAKE_BACK_BUTTON_H

    /** The button's touch height, which is the one-line bar's height. */
    const val TAKE_BACK_BUTTON_H = 48f

    /**
     * The bar with the button alone, at its widest (sent: with the spinner): about 151 dp at font scale 1
     * and 207 dp at 1.5 as drawn, the label growing with the font and the padding not. The on-device test
     * (TableComponentsAndroidTest) holds the drawn bar to it.
     */
    fun takeBackButtonWidth(fontScale: Float): Float = 42f + 112f * fontScale

    /** My dealer chip, drawn at the left end of my hand ([CardTableSurface]'s "D"). */
    fun myDealerChip(layout: ComputedTableLayout, handCount: Int): TableRect = TableRect(
        handRect(layout, handCount).left.coerceAtLeast(layout.leftSafeDp + 10f),
        (handTop(layout) - 22f).coerceAtLeast(layout.topSafeDp + 8f),
        18f,
        18f,
    )

    /**
     * My dealer chip while "Take back control" is up: at the hand's left end ([myDealerChip]), or at its right
     * end where the bar's slot takes the left end (wide landscape, a low trick leaving no gap past both) and
     * the right end is clear of the slot and of my row ([row]).
     */
    fun myDealerChipBeside(layout: ComputedTableLayout, handCount: Int, takeBack: PillSlot, row: TableRect): TableRect {
        val left = myDealerChip(layout, handCount)
        if (!isWideLandscape(layout)) return left
        val barTop = layout.paneHeight - takeBack.bottomPad - TAKE_BACK_BUTTON_H
        if (!onBarLine(left, takeBack, barTop)) return left
        val right = left.copy(left = (handRect(layout, handCount).right - left.width).coerceAtLeast(left.left))
        val clearOfRow = right.right + GAP <= row.left || right.top >= row.bottom || right.bottom <= row.top
        return if (!onBarLine(right, takeBack, barTop) && clearOfRow) right else left
    }

    /** About the width of the bar with its line (two short lines) beside the button, at font scale 1. */
    const val TAKE_BACK_INLINE_W = 280f

    /** My (or the watched player's) bid box: above my row, and above the pill when one is up. */
    fun myBidBox(layout: ComputedTableLayout, pillTopDp: Float?): TableRect {
        val aboveRow = layout.stripTopDp - BID_BOX_H - 4f
        val top = if (pillTopDp == null) aboveRow else minOf(aboveRow, pillTopDp - BID_BOX_H - 2f)
        return TableRect(
            layout.trickClusterCenter.x - BID_BOX_W / 2f,
            top.coerceAtLeast(layout.topSafeDp + 12f),
            BID_BOX_W,
            BID_BOX_H,
        )
    }

    /** "Last trick" goes beside Exit only where it ends before the partner's dealer chip. */
    fun lastTrickPill(
        layout: ComputedTableLayout,
        mode: GameMode,
        hasSpectatorChip: Boolean,
        fontScale: Float,
    ): LastTrickPill {
        val shortPortrait = !layout.isCompactHeight && layout.paneHeight <= 680f
        if (!isWideLandscape(layout) && !shortPortrait) return LastTrickPill.BELOW
        if (mode == GameMode.GYB) return LastTrickPill.BESIDE_FULL
        val start = exitRowRight(layout, hasSpectatorChip, fontScale) + 8f
        val dealerChipLeft = avatarCenterX(layout, RelativeSeat.TOP) - ringBox(layout) / 2f - 18f
        return when {
            start + maxOf(48f, 20f + 52f * fontScale) <= dealerChipLeft - 2f -> LastTrickPill.BESIDE_FULL
            start + maxOf(48f, 14f + 21f * fontScale) <= dealerChipLeft - 2f -> LastTrickPill.BESIDE_SHORT
            else -> LastTrickPill.BELOW
        }
    }

    /** Right edge of Exit and, with spectators, their chip. */
    fun exitRowRight(layout: ComputedTableLayout, hasSpectatorChip: Boolean, fontScale: Float): Float {
        val exitRight = layout.leftSafeDp + 10f + 40f + 24f * fontScale
        return if (hasSpectatorChip) exitRight + 8f + maxOf(48f, 39f + 14f * fontScale) else exitRight
    }

    fun isWideLandscape(layout: ComputedTableLayout): Boolean = layout.isCompactHeight && !layout.isCompactWidth

    /**
     * The tip and advice column. Portrait: above the bid sheet, else between the trick and my row.
     * Short panes, and panes with no room above the sheet: the largest free place beside the table's
     * middle, clear of the trick, the hand, my row, every bid box, the bid sheet and the buttons. While
     * bidding it may go over a seat's avatar and name where that gives a short place much more height.
     */
    fun assistSlot(
        layout: ComputedTableLayout,
        mode: GameMode,
        scoreBarDp: Float,
        navBottomDp: Float,
        fontScale: Float,
        handCount: Int,
        bidSheet: TableRect?,
        myBidBox: TableRect?,
        pill: TableRect? = null,
        isPureSpectator: Boolean = false,
        hasMic: Boolean = true,
        hasSpectatorChip: Boolean = false,
        sideNameChars: Int = 18,
    ): AssistSlot {
        val centerX = layout.paneWidth / 2f
        if (!layout.isCompactHeight && bidSheet == null) {
            val lowest = minOf(layout.stripTopDp, pill?.top ?: Float.MAX_VALUE) - 6f
            val room = (lowest - (layout.trickClusterCenter.y + layout.trickCardHeight * 0.45f) - 4f).coerceAtLeast(52f)
            // No card is on the table yet while my bid box is up, so the column may move above it
            val bottom = minOf(lowest, (myBidBox?.top ?: Float.MAX_VALUE) - 4f)
            val w = minOf(380f, layout.paneWidth)
            return AssistSlot(TableRect(centerX - w / 2f, bottom - room, w, room), AssistSlot.Align.BOTTOM, docked = false)
        }
        if (!layout.isCompactHeight && bidSheet != null) {
            val top = scoreBarDp + 60f
            val room = bidSheet.top - top - 8f
            if (room >= 64f) {
                val left = layout.leftSafeDp + 58f
                val w = minOf(380f, layout.paneWidth - layout.rightSafeDp - 58f - left)
                val areaCenter = (left + layout.paneWidth - layout.rightSafeDp - 58f) / 2f
                return AssistSlot(TableRect(areaCenter - w / 2f, top, w, room), AssistSlot.Align.TOP, docked = false)
            }
        }

        val chromeTop = scoreBarDp + 8f
        val right = layout.paneWidth - layout.rightSafeDp
        val handTop = handTop(layout)
        val hand = handRect(layout, handCount)
        val lift = if (bidSheet == null) layout.cardLiftDp else 0f
        val controls = when {
            isWideLandscape(layout) -> TableRect(right - 10f - 136f, chromeTop, 136f, 44f)
            layout.isCompactHeight -> TableRect(right - 10f - MIC_SIZE, chromeTop, MIC_SIZE, 84f)
            else -> TableRect(right - 10f - 44f, chromeTop, 44f, 148f)
        }
        val exitRight = exitRowRight(layout, hasSpectatorChip, fontScale)
        val exitRow = TableRect(layout.leftSafeDp + 10f, chromeTop, exitRight - layout.leftSafeDp - 10f, 48f)
        val hard = buildList {
            add(TableRect(hand.left, hand.top - lift, hand.width, hand.height + lift))
            add(controls)
            add(exitRow)
            for (slot in seatSlots(mode)) add(seatBidBox(layout, slot))
            if (bidSheet != null) {
                add(bidSheet)
            } else {
                add(trickRect(layout))
                add(myRow(layout, mode, isPureSpectator, hasMic, fontScale))
                if (!isWideLandscape(layout)) add(TableRect(right - 14f - 42f, handTop - 50f, 42f, 42f))
                if (myBidBox != null) add(myBidBox)
            }
            if (pill != null) add(pill)
        }
        val soft = buildList {
            for (slot in seatSlots(mode)) {
                if (slot == RelativeSeat.TOP) add(seatPlate(layout, slot, fontScale))
                else addAll(sidePlateParts(layout, slot, fontScale, sideNameChars))
            }
            if (bidSheet == null) {
                add(TableRect(exitRight, chromeTop, 28f + 52f * fontScale, 48f)) // Last trick
                add(TableRect(layout.leftSafeDp + 10f, handTop - 66f, 147f, 60f)) // trick tracks
                add(TableRect(hand.left, handTop - 22f, 18f, 18f)) // my dealer chip
            }
        }
        val bounds = TableRect(
            layout.leftSafeDp + 8f,
            chromeTop,
            right - layout.leftSafeDp - 16f,
            layout.paneHeight - navBottomDp - 8f - chromeTop,
        )
        // The narrow tall sizes are for a tip and advice together while bidding; in play the dock would change sides as the hand shrinks
        fun firstFree(obstacles: List<TableRect>, vararg minSizes: Pair<Float, Float>): TableRect? = minSizes
            .filter { (_, minH) -> bidSheet != null || minH < 130f }
            .firstNotNullOfOrNull { (minW, minH) ->
                largestFreeRect(bounds, obstacles, minW, minH, preferRightOf = layout.trickClusterCenter.x)
            }
        val clear = firstFree(hard + soft, 120f to 160f, 140f to 96f, 120f to 64f)
        val overPlates = if (clear == null || bidSheet != null && clear.height < 160f) {
            firstFree(hard, 104f to 130f, 120f to 64f, 104f to 64f, 104f to 48f)
        } else null
        val free = overPlates?.takeIf { clear == null || it.height >= clear.height + 40f } ?: clear
        if (free != null) {
            val w = minOf(free.width, 300f)
            val left = if (free.centerX >= layout.trickClusterCenter.x) free.right - w else free.left
            return AssistSlot(TableRect(left, free.top, w, free.height), AssistSlot.Align.CENTER, docked = true)
        }

        // Nothing free: above the sheet, never over it (the score bar's lower edge gives way before the bids do),
        // between Exit and the buttons; or between the partner and my row
        val areaLeft = maxOf(layout.leftSafeDp + 72f, exitRight + GAP)
        val areaRight = right - 72f
        val w = minOf(380f, areaRight - areaLeft).coerceAtLeast(120f)
        val bottom: Float
        val top: Float
        if (bidSheet != null) {
            bottom = bidSheet.top - GAP
            top = minOf(bottom - 52f, scoreBarDp + 60f)
        } else {
            top = layout.topPlateBottomDp + 4f
            bottom = maxOf(layout.stripTopDp - GAP, top + 52f)
        }
        return AssistSlot(
            TableRect((areaLeft + areaRight - w) / 2f, top, w, bottom - top),
            if (bidSheet != null) AssistSlot.Align.BOTTOM else AssistSlot.Align.TOP,
            docked = false,
        )
    }

    /** Before the sheet is measured: its height with the clock, for a hand of [handSize]. */
    fun estimatedBidSheetHeight(layout: ComputedTableLayout, handSize: Int, fontScale: Float): Float {
        val rows = if (handSize > 6) 2 else 1
        return if (layout.isCompactHeight) {
            14f + maxOf(5f, 4f + 15f * fontScale) + 5f + rows * 32f + (rows - 1) * 4f + 5f + 48f
        } else {
            20f + 6f + 8f + rows * 40f + (rows - 1) * 6f + 8f + 48f + 6f + maxOf(40f, 10f + 18f * fontScale)
        }
    }

    fun bidSheet(layout: ComputedTableLayout, navBottomDp: Float, sheetHeightDp: Float): TableRect {
        val usableW = layout.paneWidth - layout.leftSafeDp - layout.rightSafeDp
        val w = minOf(380f, usableW) - 24f
        val bottom = layout.paneHeight - navBottomDp - layout.handCardHeight - bidSheetBottomGap(layout)
        return TableRect(layout.leftSafeDp + (usableW - w) / 2f, bottom - sheetHeightDp, w, sheetHeightDp)
    }

    fun bidSheetBottomGap(layout: ComputedTableLayout): Float = if (layout.isCompactHeight) 6f else 12f

    private fun seatSlots(mode: GameMode): List<RelativeSeat> =
        if (mode == GameMode.CLASSIC) listOf(RelativeSeat.LEFT, RelativeSeat.TOP, RelativeSeat.RIGHT)
        else listOf(RelativeSeat.LEFT, RelativeSeat.RIGHT)

    /** The largest empty rectangle of at least [minW] x [minH], right of [preferRightOf] when one is there. */
    internal fun largestFreeRect(
        bounds: TableRect,
        obstacles: List<TableRect>,
        minW: Float,
        minH: Float,
        preferRightOf: Float,
    ): TableRect? {
        val blocked = obstacles.map { TableRect(it.left - GAP, it.top - GAP, it.width + 2 * GAP, it.height + 2 * GAP) }
        val xs = (blocked.flatMap { listOf(it.left, it.right) } + bounds.left + bounds.right)
            .filter { it >= bounds.left && it <= bounds.right }.distinct().sorted()
        var best: TableRect? = null
        // Past this size more room adds nothing: the cards are short and 300 dp wide at most
        fun value(r: TableRect): Float =
            minOf(r.width, 300f) * minOf(r.height, 220f) + (if (r.centerX >= preferRightOf) 100_000f else 0f)
        for (i in xs.indices) for (j in i + 1 until xs.size) {
            val x0 = xs[i]
            val x1 = xs[j]
            if (x1 - x0 < minW) continue
            var y = bounds.top
            val inWay = blocked.filter { it.left < x1 && it.right > x0 }.sortedBy { it.top }
            for (next in inWay.map { it.top to it.bottom } + (bounds.bottom to bounds.bottom)) {
                val gapBottom = minOf(next.first, bounds.bottom)
                if (gapBottom - y >= minH) {
                    val r = TableRect(x0, y, x1 - x0, gapBottom - y)
                    if (best == null || value(r) > value(best!!)) best = r
                }
                y = maxOf(y, next.second)
            }
        }
        return best
    }
}
