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

/**
 * How "Take back control" is drawn: the line "A bot is playing for you." over the button (tall panes),
 * beside it (short wide panes, where the bar is one button high), or the button alone (no room for the line).
 */
enum class TakeBackStyle { STACKED, INLINE, BUTTON }

/** Sizes (dp) for the trick review card. */
data class TrickReviewMetrics(
    val cardWidth: Float,
    val column: Float,
    val arrow: Float,
    val pad: Float = 8f,
    val titleGap: Float = 6f,
    val nameGap: Float = 4f,
) {
    val cardHeight: Float get() = cardWidth * 1.45f

    companion object {
        val COMPACT = TrickReviewMetrics(cardWidth = 42f, column = 57f, arrow = 40f)
        val REGULAR = TrickReviewMetrics(cardWidth = 60f, column = 80f, arrow = 44f)
    }
}

/** Placed trick review card: its chosen [metrics] and table-pane rectangle [rect] (dp). */
data class TrickReviewPlace(
    val metrics: TrickReviewMetrics,
    val rect: TableRect,
)

/**
 * Pure geometry (dp) of what floats over the table: bid boxes, the Watching and /lazy pill, the tip
 * and advice column, the won-trick piles and the trick review card. Text widths are estimates that
 * grow with the font scale.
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

    /** Right edge of Exit and, with spectators, their chip. */
    fun exitRowRight(layout: ComputedTableLayout, hasSpectatorChip: Boolean, fontScale: Float): Float {
        val exitRight = layout.leftSafeDp + 10f + 40f + 24f * fontScale
        return if (hasSpectatorChip) exitRight + 8f + maxOf(48f, 39f + 14f * fontScale) else exitRight
    }

    // --- Won-trick piles and trick review card ---

    const val TRICK_REVIEW_SLIDE_DP = 8f
    const val TRICK_REVIEW_GAP = 6f
    const val TRICK_REVIEW_SIDE_INSET = 6f
    const val TRICK_PILE_MIN_TARGET = 48f

    /**
     * Visual rectangle of the won-trick piles (`TrickHistoryPiles` in `TableCanvas.kt`), value for value.
     * Classic: 2 rows (OPP on top, TEAM below), 9x13 dp slots, 2 dp gap, 2 dp row padding, 6 dp row gap (40 dp drawn, 44 dp nominal).
     * GYB: 3 rows (OPP2, OPP, TEAM top-to-bottom), 8x9 dp slots, 2 dp gap, 2 dp row padding, 3 dp row gap (45 dp drawn, 46 dp nominal).
     */
    fun trickPileRect(
        layout: ComputedTableLayout,
        mode: GameMode,
        isPlainSpectator: Boolean,
        iAmDealer: Boolean,
        maxSlots: Int = 13,
    ): TableRect {
        val handTopY = handTop(layout)
        val pileHeight = if (mode == GameMode.GYB) 46f else 44f
        val leftSeatBottom = (layout.seatPositions[RelativeSeat.LEFT]?.y ?: 0f) + (layout.avatarDiameter + 18f) / 2f + 22f
        val pileY = when {
            isPlainSpectator && layout.isCompactHeight -> {
                // Landscape plain spectator (r5-table-7): sit below left seat nameplate, near bottom-left
                maxOf(leftSeatBottom + 4f, layout.paneHeight - layout.bottomSafeDp - pileHeight - 10f)
                    .coerceAtMost(layout.paneHeight - layout.bottomSafeDp - pileHeight - 4f)
            }
            isPlainSpectator -> {
                (layout.spectatorBottomPlateTopDp - pileHeight - 14f)
                    .coerceAtLeast(leftSeatBottom + 8f)
            }
            layout.isCompactHeight -> {
                (handTopY - pileHeight - (if (iAmDealer) 22f else 6f))
                    .coerceAtLeast(layout.topSafeDp + 72f)
            }
            else -> {
                (handTopY - pileHeight - (if (iAmDealer) 28f else 12f))
                    .coerceAtLeast(layout.topSafeDp + 100f)
            }
        }
        val slots = maxSlots.coerceIn(1, 13)
        val slotStep = if (mode == GameMode.GYB) 10f else 11f
        val drawnWidth = 2f + slots * slotStep
        val drawnHeight = if (mode == GameMode.GYB) 45f else 40f
        return TableRect(
            left = layout.leftSafeDp + 10f,
            top = pileY,
            width = drawnWidth,
            height = drawnHeight,
        )
    }

    /** Exact rectangle of one row in `TrickHistoryPiles` for [slots] slots (1..13). */
    fun trickRowRect(pile: TableRect, mode: GameMode, row: TrickReview.Row, slots: Int): TableRect {
        val order = TrickReview.visualRowOrder(mode)
        val rowIndex = order.indexOf(row).coerceAtLeast(0)
        val clampedSlots = slots.coerceIn(1, 13)
        return if (mode == GameMode.GYB) {
            val rowH = 13f
            val rowGap = 3f
            TableRect(pile.left, pile.top + rowIndex * (rowH + rowGap), 2f + clampedSlots * 10f, rowH)
        } else {
            val rowH = 17f
            val rowGap = 6f
            TableRect(pile.left, pile.top + rowIndex * (rowH + rowGap), 2f + clampedSlots * 11f, rowH)
        }
    }

    /** Exact rectangle of one trick slot (0-based [index]) inside [row] of `TrickHistoryPiles`. */
    fun trickSlotRect(pile: TableRect, mode: GameMode, row: TrickReview.Row, index: Int): TableRect {
        val rowRect = trickRowRect(pile, mode, row, (index + 1).coerceAtLeast(1))
        return if (mode == GameMode.GYB) {
            TableRect(rowRect.left + 2f + index * 10f, rowRect.top + 2f, 8f, 9f)
        } else {
            TableRect(rowRect.left + 2f + index * 11f, rowRect.top + 2f, 9f, 13f)
        }
    }

    /**
     * Touch target covering the whole won-trick pile block: at least 48 x 48 dp,
     * never covering the player's hand.
     */
    fun trickPileHitRect(
        layout: ComputedTableLayout,
        pile: TableRect,
        isPlainSpectator: Boolean,
    ): TableRect {
        val targetW = maxOf(pile.width, TRICK_PILE_MIN_TARGET)
        val targetH = maxOf(pile.height, TRICK_PILE_MIN_TARGET)
        val maxRight = (layout.paneWidth - layout.rightSafeDp).coerceAtLeast(layout.leftSafeDp + targetW)
        val left = pile.left.coerceAtMost(maxRight - targetW).coerceAtLeast(layout.leftSafeDp)
        val maxBottom = if (!isPlainSpectator) {
            handTop(layout)
        } else {
            layout.paneHeight - layout.bottomSafeDp
        }
        val top = (pile.centerY - targetH / 2f)
            .coerceAtMost(maxBottom - targetH)
            .coerceAtLeast(layout.topSafeDp)
        return TableRect(left = left, top = top, width = targetW, height = targetH)
    }

    /** Card dimensions (dp) for [TrickReviewMetrics] at [fontScale] with [cards] columns and optional [arrows]. */
    fun trickReviewCardSize(
        metrics: TrickReviewMetrics,
        cards: Int,
        fontScale: Float,
        arrows: Boolean,
    ): Pair<Float, Float> {
        val line = 16f * fontScale.coerceAtLeast(1f)
        val width = cards * metrics.column + if (arrows) 2f * metrics.arrow else 2f * metrics.pad
        val height = 2f * metrics.pad + 2f * line + metrics.titleGap + metrics.cardHeight + metrics.nameGap
        return width to height
    }

    /**
     * Places the trick review card next to [pile], never over [pile] or [hand], inside the table
     * pane and below the score bar.
     *
     * First choice: directly above the pile, or beside it (left or right), where it covers none of
     * [soft] (all trick slots occupied or not, visible seats, my row) — trying regular size first,
     * then compact. Otherwise (most phones): directly above the pile, on whichever of the two
     * horizontal edges covers less of [soft]; only when there is not enough vertical room above the
     * pile (short landscape panes), beside the pile clear of the pile and hand.
     */
    fun trickReviewPlace(
        layout: ComputedTableLayout,
        mode: GameMode,
        pile: TableRect,
        handCount: Int,
        arrows: Boolean,
        fontScale: Float,
        isPlainSpectator: Boolean = false,
        hasMic: Boolean = true,
    ): TrickReviewPlace? {
        val cards = mode.seatCount
        val innerLeft = layout.leftSafeDp + TRICK_REVIEW_SIDE_INSET
        val innerRight = (layout.paneWidth - layout.rightSafeDp - TRICK_REVIEW_SIDE_INSET).coerceAtLeast(innerLeft + 1f)
        val innerTop = layout.topSafeDp
        val innerBottom = (layout.paneHeight - layout.bottomSafeDp).coerceAtLeast(innerTop + 1f)
        val inner = TableRect(innerLeft, innerTop, innerRight - innerLeft, innerBottom - innerTop)

        val hand = if (handCount > 0 && !isPlainSpectator) handRect(layout, handCount) else null
        val soft = buildList {
            // Count every trick slot whether currently occupied or empty so the card never jumps as cards land.
            for (pt in layout.trickSlots.values) {
                add(TableRect(pt.x - layout.trickCardWidth / 2f, pt.y - layout.trickCardHeight / 2f, layout.trickCardWidth, layout.trickCardHeight))
            }
            for (slot in seatSlots(mode)) {
                add(seatPlate(layout, slot, fontScale))
            }
            if (isPlainSpectator) {
                add(seatPlate(layout, RelativeSeat.BOTTOM, fontScale))
            } else {
                add(myRow(layout, mode, isPureSpectator = false, hasMic = hasMic, fontScale = fontScale))
            }
        }

        val primary = buildList {
            add(TrickReviewMetrics.REGULAR)
            add(TrickReviewMetrics.COMPACT)
            val compactW = trickReviewCardSize(TrickReviewMetrics.COMPACT, cards, fontScale, arrows).first
            if (compactW > inner.width) {
                val arrowW = if (arrows) minOf(40f, (inner.width * 0.14f).coerceAtLeast(32f)) else 0f
                val sideW = if (arrows) 2f * arrowW else 2f * TrickReviewMetrics.COMPACT.pad
                val colW = ((inner.width - sideW) / cards).coerceAtLeast(36f)
                val cardW = minOf(TrickReviewMetrics.COMPACT.cardWidth, (colW - 6f).coerceAtLeast(28f))
                add(TrickReviewMetrics(cardWidth = cardW, column = colW, arrow = if (arrows) arrowW else TrickReviewMetrics.COMPACT.arrow))
            }
        }

        placeTrickReviewCard(
            pile = pile,
            options = primary.map { it to trickReviewCardSize(it, cards, fontScale, arrows) },
            hand = hand,
            soft = soft,
            inner = inner,
        )?.let { return it }

        // Tight height fallback only when regular/compact cannot fit above or beside the pile
        // (e.g., short split-screen panes with large font scales and side insets).
        val aboveAvailH = (pile.top - TRICK_REVIEW_GAP - inner.top).coerceAtLeast(0f)
        val besideAvailH = ((hand?.top ?: inner.bottom) - inner.top).coerceAtLeast(0f)
        val base = primary.last()
        val line = 16f * fontScale.coerceAtLeast(1f)
        val tightOptions = listOf(aboveAvailH, besideAvailH).distinct().mapNotNull { targetH ->
            if (targetH < 64f) return@mapNotNull null
            val pad = 4f
            val titleGap = 2f
            val nameGap = 2f
            val availCardH = (targetH - 2f * pad - 2f * line - titleGap - nameGap).coerceAtLeast(18f)
            val cardW = minOf(base.cardWidth, (availCardH / 1.45f).coerceAtLeast(14f))
            val m = TrickReviewMetrics(
                cardWidth = cardW,
                column = base.column,
                arrow = base.arrow,
                pad = pad,
                titleGap = titleGap,
                nameGap = nameGap,
            )
            m to trickReviewCardSize(m, cards, fontScale, arrows)
        }
        return placeTrickReviewCard(
            pile = pile,
            options = tightOptions,
            hand = hand,
            soft = soft,
            inner = inner,
        )
    }

    internal fun placeTrickReviewCard(
        pile: TableRect,
        options: List<Pair<TrickReviewMetrics, Pair<Float, Float>>>,
        hand: TableRect?,
        soft: List<TableRect>,
        inner: TableRect,
    ): TrickReviewPlace? {
        var bestAbove: TrickReviewPlace? = null
        var bestBeside: TrickReviewPlace? = null

        for ((metrics, size) in options) {
            val (w, h) = size
            if (w > inner.width + 0.01f || h > inner.height + 0.01f) continue

            fun clampX(x: Float): Float = x.coerceIn(inner.left, (inner.right - w).coerceAtLeast(inner.left))

            val aboveY = pile.top - TRICK_REVIEW_GAP - h
            val besideBottom = if (hand != null) minOf(pile.bottom, hand.top) else minOf(pile.bottom, inner.bottom)
            val besideY = (besideBottom - h).coerceAtLeast(inner.top)

            val spots = buildList {
                if (aboveY >= inner.top - 0.01f) {
                    val y = aboveY.coerceAtLeast(inner.top)
                    add(TableRect(clampX(pile.left), y, w, h) to true)
                    add(TableRect(clampX(pile.right - w), y, w, h) to true)
                }
                val leftX = pile.left - TRICK_REVIEW_GAP - w
                if (leftX >= inner.left - 0.01f && besideY + h <= inner.bottom + 0.01f && besideY < pile.bottom && besideY + h > pile.top) {
                    add(TableRect(leftX.coerceAtLeast(inner.left), besideY, w, h) to false)
                }
                val rightX = pile.right + TRICK_REVIEW_GAP
                if (rightX + w <= inner.right + 0.01f && besideY + h <= inner.bottom + 0.01f && besideY < pile.bottom && besideY + h > pile.top) {
                    add(TableRect(rightX, besideY, w, h) to false)
                }
            }

            var leastAbove: Pair<Float, TrickReviewPlace>? = null
            var leastBeside: Pair<Float, TrickReviewPlace>? = null

            for ((rect, isAbove) in spots) {
                if (coveredArea(rect, listOf(pile)) > 0.5f) continue
                if (hand != null && coveredArea(rect, listOf(hand)) > 0.5f) continue
                val cost = coveredArea(rect, soft)
                if (cost <= 0.5f) return TrickReviewPlace(metrics, rect)
                if (isAbove) {
                    if (leastAbove == null || cost < leastAbove.first - 0.5f) {
                        leastAbove = cost to TrickReviewPlace(metrics, rect)
                    }
                } else {
                    if (leastBeside == null || cost < leastBeside.first - 0.5f) {
                        leastBeside = cost to TrickReviewPlace(metrics, rect)
                    }
                }
            }
            if (leastAbove != null) bestAbove = leastAbove.second
            if (leastBeside != null) bestBeside = leastBeside.second
        }
        return bestAbove ?: bestBeside
    }

    private fun coveredArea(rect: TableRect, keeps: List<TableRect>): Float {
        var total = 0f
        for (k in keeps) {
            val ix = minOf(rect.right, k.right) - maxOf(rect.left, k.left)
            val iy = minOf(rect.bottom, k.bottom) - maxOf(rect.top, k.top)
            if (ix > 0f && iy > 0f) total += ix * iy
        }
        return total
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
