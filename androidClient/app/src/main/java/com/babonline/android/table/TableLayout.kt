package com.babonline.android.table

import com.babonline.android.model.GameMode
import com.babonline.android.model.RelativeSeat
import kotlin.math.min

data class TablePoint(val x: Float, val y: Float)

data class TableRect(val left: Float, val top: Float, val width: Float, val height: Float) {
    val right: Float get() = left + width
    val bottom: Float get() = top + height
    val centerX: Float get() = left + width / 2f
    val centerY: Float get() = top + height / 2f

    fun contains(point: TablePoint): Boolean =
        point.x in left..right && point.y in top..bottom
}

/**
 * Pure Kotlin geometry solver for the BAB Online card table.
 * Handles 4-player Classic and 3-player Get Your Bid across portrait phones,
 * landscape phones, short split-screen panes, and tablets, respecting measured
 * ScoreBar chrome and system window insets (status bar, navigation bar, display cutouts).
 * All coordinates are in dp with origin at top-left of the table pane.
 */
data class ComputedTableLayout(
    val paneWidth: Float,
    val paneHeight: Float,
    val zoom: Float,
    val handCardWidth: Float,
    val handCardHeight: Float,
    val trickCardWidth: Float,
    val trickCardHeight: Float,
    val cardLiftDp: Float,
    val avatarDiameter: Float,
    val seatPositions: Map<RelativeSeat, TablePoint>,
    val trickSlots: Map<RelativeSeat, TablePoint>,
    val trickClusterCenter: TablePoint,
    val handCenterY: Float,
    val topSafeDp: Float,
    val bottomSafeDp: Float,
    val leftSafeDp: Float,
    val rightSafeDp: Float,
    val topPlateBottomDp: Float,
    val stripTopDp: Float,
    val spectatorBottomPlateTopDp: Float,
    val bidBandRect: TableRect,
    val dockLogSidePanel: Boolean,
    val isCompactWidth: Boolean,
    val isCompactHeight: Boolean,
)

object TableLayoutSolver {
    fun shouldDockLog(totalWidthDp: Float, totalHeightDp: Float): Boolean =
        (totalWidthDp - 320f) >= 560f && totalHeightDp >= 520f

    fun compute(
        paneWidthDp: Float,
        paneHeightDp: Float,
        mode: GameMode,
        scoreBarHeightDp: Float = 72f,
        topInsetDp: Float = 0f,
        bottomInsetDp: Float = 0f,
        leftInsetDp: Float = 0f,
        rightInsetDp: Float = 0f,
        isPlainSpectator: Boolean = false,
        bottomPillDp: Float = 0f,
    ): ComputedTableLayout {
        val w = paneWidthDp.coerceAtLeast(240f)
        val h = paneHeightDp.coerceAtLeast(240f)
        val isTablet = min(w, h) >= 700f
        val zoom = if (isTablet) min(1.35f, (min(w, h) / 680f)).coerceIn(1.05f, 1.35f) else 1.0f

        // scoreBarHeightDp already includes statusBarsPadding when measured from ScoreBar;
        // topInsetDp is used as a minimum floor when scoreBarHeightDp is unmeasured or default.
        val effectiveTopBar = maxOf(scoreBarHeightDp, topInsetDp + 52f)
        val topSafe = effectiveTopBar + 6f
        val bottomSafe = bottomInsetDp + 8f
        val usableH = (h - topSafe - bottomSafe).coerceAtLeast(140f)
        val isCompactHeight = usableH < 400f

        // Adaptive card scale: generous on portrait/tablet, scaled cleanly on phone landscape/short panes
        val baseCardW = (w * 0.21f).coerceIn(46f, 104f) * zoom
        val heightFrac = if (isCompactHeight) 0.16f else 0.21f
        val minCardW = if (isCompactHeight) 36f else 62f
        val maxCardWByHeight = (usableH * heightFrac).coerceIn(minCardW, 128f)
        val handCardW = min(baseCardW, maxCardWByHeight).coerceIn(minCardW, 132f)
        val handCardH = handCardW * 1.45f

        val avatarD = if (isCompactHeight) {
            (usableH * 0.105f).coerceIn(28f, 34f)
        } else {
            (42f * zoom).coerceIn(40f, 58f)
        }

        // D8: Straight, flat horizontal hand row (no arc drop)
        val handCenterY = h - bottomSafe - handCardH / 2f
        val handTopY = handCenterY - handCardH / 2f

        // Top seat plate (D1/D2): compact horizontal row in compact landscape,
        // stacked avatar + horseshoe pips + name + compact card fan in portrait/tablet.
        val topPlateTopMargin = if (isCompactHeight) 4f else 12f
        val topSeatY = topSafe + avatarD / 2f + topPlateTopMargin
        val topPlateBottom = if (mode == GameMode.CLASSIC) {
            if (isCompactHeight) topSeatY + avatarD / 2f + 8f else topSeatY + avatarD / 2f + 54f
        } else {
            topSafe + 8f
        }

        // D4: MySeatRow (my pips pill + HSI tag + voice mic) sits cleanly above the hand.
        val stripHeight = if (isCompactHeight) 34f else 48f
        val stripTop = (handTopY - stripHeight - 8f).coerceAtLeast(topPlateBottom + 8f)

        // Plain spectator bottom plate (compact horizontal row in landscape, stacked fan + avatar + pips + name in portrait).
        // Keep clear above the bottom "Spectating" pill at all font scales (r3-table-3, r5-table-7).
        val specPillClearance = if (isCompactHeight) 56f else 66f
        val specBottomPlateH = if (isCompactHeight) avatarD + 22f else avatarD + 76f
        val spectatorBottomPlateTop = (h - bottomSafe - specBottomPlateH - specPillClearance)
            .coerceAtLeast(topPlateBottom + 48f)

        // Trick band: seated players use stripTop directly so spectator clearance never shrinks their trick (r4-table-9).
        val trickBandTop = topPlateBottom + 6f
        val isCompactWidth = w < 600f
        // The Watching and /lazy pill sits above my row and the trick ends above it; in wide landscape it sits beside the row.
        val pillTop = if (isCompactHeight && !isCompactWidth) stripTop else stripTop - bottomPillDp
        val trickBandBottom = (if (isPlainSpectator) min(stripTop, spectatorBottomPlateTop) else pillTop) - 6f
        val trickBandH = (trickBandBottom - trickBandTop).coerceAtLeast(48f)

        // Size trick cards so top & bottom trick cards fit inside [trickBandTop, trickBandBottom] without overlap!
        val desiredTrickW = (handCardW * 0.76f).coerceIn(if (isCompactHeight) 30f else 52f, 102f)
        val desiredTrickH = desiredTrickW * 1.45f
        val maxTrickHForBand = if (mode == GameMode.CLASSIC) {
            (trickBandH * 0.48f).coerceAtLeast(32f)
        } else {
            (trickBandH * 0.72f).coerceAtLeast(36f)
        }
        val trickCardH = min(desiredTrickH, maxTrickHForBand).coerceAtLeast(32f)
        val trickCardW = trickCardH / 1.45f

        val trickCenterY = (trickBandTop + trickBandBottom) / 2f

        val usableLeft = leftInsetDp
        val usableRight = w - rightInsetDp
        val usableW = (usableRight - usableLeft).coerceAtLeast(200f)
        val trickCenterX = usableLeft + usableW / 2f

        val sideHalfPlate = maxOf(avatarD / 2f + 16f, if (isCompactHeight) 38f else 52f)
        val leftSeatX = (usableLeft + sideHalfPlate).coerceAtMost(trickCenterX - trickCardW * 1.1f)
        val rightSeatX = (usableRight - sideHalfPlate).coerceAtLeast(trickCenterX + trickCardW * 1.1f)

        // D7 & B3: Side seats sit HIGH (~1/3 of screen height in portrait, clear of trick cards & controls).
        // Always clamp max first then min so empty ranges on 8-inch tablets / 540dpi / split-screen can never throw (B3).
        val sideSeatY = when {
            !isCompactHeight -> (topSafe + usableH * 0.25f)
                .coerceAtMost(trickCenterY - trickCardH * 0.35f)
                .coerceAtLeast(topSafe + 104f)
            isCompactWidth -> (topSafe + maxOf(88f, usableH * 0.42f))
                .coerceAtMost(stripTop - avatarD / 2f - 18f)
                .coerceAtLeast(topSafe + 54f)
            else -> (topSafe + usableH * 0.36f)
                .coerceAtMost(stripTop - avatarD / 2f - 18f)
                .coerceAtLeast(topSafe + 54f)
        }

        val ringBoxHalf = (avatarD + 18f) / 2f
        val bottomSeatCenterY = if (isCompactHeight) {
            spectatorBottomPlateTop + ringBoxHalf
        } else {
            spectatorBottomPlateTop + 28f + ringBoxHalf
        }
        val seatPositions = buildMap {
            put(RelativeSeat.BOTTOM, TablePoint(trickCenterX, bottomSeatCenterY))
            put(RelativeSeat.LEFT, TablePoint(leftSeatX, sideSeatY))
            put(RelativeSeat.RIGHT, TablePoint(rightSeatX, sideSeatY))
            if (mode == GameMode.CLASSIC) {
                put(RelativeSeat.TOP, TablePoint(trickCenterX, topSeatY))
            }
        }

        val maxSpreadX = ((rightSeatX - leftSeatX) / 2f - sideHalfPlate - trickCardW * 0.55f).coerceAtLeast(16f)
        val spreadX = (trickCardW * 0.72f).coerceAtMost(maxSpreadX).coerceAtLeast(16f)
        // Spread vertically cleanly inside trickBandH so TOP and BOTTOM trick cards never cover each other
        val maxSpreadY = ((trickBandH - trickCardH) / 2f).coerceAtLeast(0f)
        val idealSpreadY = if (mode == GameMode.CLASSIC) trickCardH * 0.52f else trickCardH * 0.36f
        val spreadY = min(idealSpreadY, maxSpreadY)
        // If band is ultra-short (e.g. 640x360) and 2*spreadY < trickCardH, add slight horizontal stagger so rank corners stay legible
        val overlapStaggerX = if (mode == GameMode.CLASSIC && spreadY * 2f < trickCardH) trickCardW * 0.22f else 0f

        val trickSlots = buildMap {
            put(RelativeSeat.BOTTOM, TablePoint(trickCenterX + overlapStaggerX, trickCenterY + spreadY))
            put(RelativeSeat.LEFT, TablePoint(trickCenterX - spreadX, trickCenterY))
            put(RelativeSeat.RIGHT, TablePoint(trickCenterX + spreadX, trickCenterY))
            if (mode == GameMode.CLASSIC) {
                put(RelativeSeat.TOP, TablePoint(trickCenterX - overlapStaggerX, trickCenterY - spreadY))
            }
        }

        val bidW = min(usableW - 24f, 360f * zoom)
        val bidH = (210f * zoom).coerceAtMost((handTopY - topSafe - 8f).coerceAtLeast(120f))
        val bidTop = (handTopY - bidH - 8f).coerceAtLeast(topSafe + 4f)
        val bidBand = TableRect(
            left = trickCenterX - bidW / 2f,
            top = bidTop,
            width = bidW,
            height = bidH,
        )

        return ComputedTableLayout(
            paneWidth = w,
            paneHeight = h,
            zoom = zoom,
            handCardWidth = handCardW,
            handCardHeight = handCardH,
            trickCardWidth = trickCardW,
            trickCardHeight = trickCardH,
            cardLiftDp = (if (isCompactHeight) 12f else 20f) * zoom,
            avatarDiameter = avatarD,
            seatPositions = seatPositions,
            trickSlots = trickSlots,
            trickClusterCenter = TablePoint(trickCenterX, trickCenterY),
            handCenterY = handCenterY,
            topSafeDp = topSafe,
            bottomSafeDp = bottomSafe,
            leftSafeDp = leftInsetDp,
            rightSafeDp = rightInsetDp,
            topPlateBottomDp = topPlateBottom,
            stripTopDp = stripTop,
            spectatorBottomPlateTopDp = spectatorBottomPlateTop,
            bidBandRect = bidBand,
            dockLogSidePanel = shouldDockLog(w, h),
            isCompactWidth = isCompactWidth,
            isCompactHeight = isCompactHeight,
        )
    }

    /**
     * Computes x-offsets for a fanned hand of [count] cards so every card stays inside [paneWidthDp]
     * with clean overlap and generous tap targets.
     */
    fun computeHandStep(count: Int, cardWidthDp: Float, paneWidthDp: Float): Float {
        if (count <= 1) return 0f
        val available = (paneWidthDp - 24f - cardWidthDp).coerceAtLeast(32f)
        val idealStep = cardWidthDp * 0.62f
        val maxFitStep = available / (count - 1).toFloat()
        return min(idealStep, maxFitStep).coerceAtLeast(14f)
    }
}
