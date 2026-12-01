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
    ): ComputedTableLayout {
        val w = paneWidthDp.coerceAtLeast(240f)
        val h = paneHeightDp.coerceAtLeast(240f)
        val isTablet = min(w, h) >= 700f
        val zoom = if (isTablet) min(1.35f, (min(w, h) / 680f)).coerceIn(1.05f, 1.35f) else 1.0f

        // scoreBarHeightDp already includes statusBarsPadding when measured from ScoreBar;
        // topInsetDp is used as a minimum floor when scoreBarHeightDp is unmeasured or default.
        val effectiveTopBar = maxOf(scoreBarHeightDp, topInsetDp + 56f)
        val topSafe = effectiveTopBar + 8f
        val bottomSafe = bottomInsetDp + 10f
        val usableH = (h - topSafe - bottomSafe).coerceAtLeast(140f)
        val isCompactHeight = usableH < 400f

        // Adaptive card scale: stays generous on portrait/tablet and scales cleanly on landscape/short panes
        val baseCardW = (w * 0.21f).coerceIn(48f, 104f) * zoom
        val heightFrac = if (isCompactHeight) 0.19f else 0.21f
        val minCardW = if (isCompactHeight) 42f else 62f
        val maxCardWByHeight = (usableH * heightFrac).coerceIn(minCardW, 128f)
        val handCardW = min(baseCardW, maxCardWByHeight).coerceIn(minCardW, 132f)
        val handCardH = handCardW * 1.45f

        val trickCardW = (handCardW * 0.76f).coerceIn(if (isCompactHeight) 34f else 52f, 102f)
        val trickCardH = trickCardW * 1.45f
        val avatarD = if (isCompactHeight) {
            (usableH * 0.11f).coerceIn(32f, 44f)
        } else {
            (48f * zoom).coerceIn(44f, 64f)
        }

        val arcPad = 8f
        val handCenterY = h - bottomSafe - handCardH / 2f - arcPad

        // Top seat plate top is drawn at (topSeatY - avatarD / 2f - 10f); guarantee it starts below topSafe.
        val topPlateTopMargin = 10f
        val topSeatY = topSafe + avatarD / 2f + topPlateTopMargin + 2f
        val topPlateClearance = if (mode == GameMode.CLASSIC) {
            topSeatY + avatarD / 2f + (if (isCompactHeight) 36f else 54f)
        } else {
            topSafe + 16f
        }
        val handTopClearance = handCenterY - handCardH / 2f - (if (isCompactHeight) 24f else 44f)
        val trickCenterY = if (handTopClearance > topPlateClearance) {
            (topPlateClearance + handTopClearance) / 2f
        } else {
            (topSafe + handCenterY - handCardH / 2f) / 2f
        }

        val usableLeft = leftInsetDp
        val usableRight = w - rightInsetDp
        val usableW = (usableRight - usableLeft).coerceAtLeast(200f)
        val trickCenterX = usableLeft + usableW / 2f

        val sideHalfPlate = maxOf(avatarD / 2f + 16f, 44f)
        val leftSeatX = (usableLeft + sideHalfPlate).coerceAtMost(trickCenterX - trickCardW)
        val rightSeatX = (usableRight - sideHalfPlate).coerceAtLeast(trickCenterX + trickCardW)
        val seatPositions = buildMap {
            put(RelativeSeat.BOTTOM, TablePoint(trickCenterX, (handCenterY - handCardH / 2f - 24f).coerceAtLeast(topSafe + 24f)))
            put(RelativeSeat.LEFT, TablePoint(leftSeatX, trickCenterY))
            put(RelativeSeat.RIGHT, TablePoint(rightSeatX, trickCenterY))
            if (mode == GameMode.CLASSIC) {
                put(RelativeSeat.TOP, TablePoint(trickCenterX, topSeatY))
            }
        }

        val maxSpreadX = ((rightSeatX - leftSeatX) / 2f - sideHalfPlate - trickCardW * 0.55f).coerceAtLeast(18f)
        val spreadX = (trickCardW * 0.68f).coerceAtMost(maxSpreadX).coerceAtLeast(18f)
        val maxSpreadY = ((handTopClearance - topPlateClearance) / 2f - trickCardH * 0.5f).coerceAtLeast(12f)
        val spreadY = (trickCardH * 0.42f).coerceAtMost(maxSpreadY).coerceAtLeast(12f)
        val trickSlots = buildMap {
            put(RelativeSeat.BOTTOM, TablePoint(trickCenterX, trickCenterY + spreadY))
            put(RelativeSeat.LEFT, TablePoint(trickCenterX - spreadX, trickCenterY))
            put(RelativeSeat.RIGHT, TablePoint(trickCenterX + spreadX, trickCenterY))
            if (mode == GameMode.CLASSIC) {
                put(RelativeSeat.TOP, TablePoint(trickCenterX, trickCenterY - spreadY))
            }
        }

        val bidW = min(usableW - 24f, 360f * zoom)
        val bidH = (210f * zoom).coerceAtMost(usableH * 0.52f)
        val bidTop = (handCenterY - handCardH / 2f - bidH - 10f).coerceAtLeast(topSafe + 8f)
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
            cardLiftDp = (if (isCompactHeight) 14f else 20f) * zoom,
            avatarDiameter = avatarD,
            seatPositions = seatPositions,
            trickSlots = trickSlots,
            trickClusterCenter = TablePoint(trickCenterX, trickCenterY),
            handCenterY = handCenterY,
            topSafeDp = topSafe,
            bottomSafeDp = bottomSafe,
            bidBandRect = bidBand,
            dockLogSidePanel = shouldDockLog(w, h),
            isCompactWidth = w < 600f,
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
