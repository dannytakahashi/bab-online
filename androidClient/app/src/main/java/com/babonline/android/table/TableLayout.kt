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
            (usableH * 0.105f).coerceIn(28f, 36f)
        } else {
            (48f * zoom).coerceIn(44f, 64f)
        }

        val arcPad = if (isCompactHeight) 4f else 8f
        val handCenterY = h - bottomSafe - handCardH / 2f - arcPad
        val handTopY = handCenterY - handCardH / 2f

        // Top seat plate: compact horizontal row in compact landscape (~avatarD + 8dp tall),
        // stacked column + mini fan in portrait/tablet (~avatarD + 66dp tall).
        val topPlateTopMargin = if (isCompactHeight) 4f else 10f
        val topSeatY = topSafe + avatarD / 2f + topPlateTopMargin
        val topPlateBottom = if (mode == GameMode.CLASSIC) {
            if (isCompactHeight) topSeatY + avatarD / 2f + 6f else topSeatY + avatarD / 2f + 58f
        } else {
            topSafe + 8f
        }

        // MySeatStatusStrip sits directly above the hand (~26dp tall).
        val stripHeight = if (isCompactHeight) 24f else 30f
        val stripTop = (handTopY - stripHeight - 4f).coerceAtLeast(topPlateBottom + 8f)

        // Plain spectator bottom plate (compact horizontal row in landscape, stacked + 22dp card fan + glow in portrait).
        // Keep clear above the bottom "Spectating" pill at all font scales (r3-table-3).
        val specPillClearance = if (isCompactHeight) 56f else 64f
        val specBottomPlateH = if (isCompactHeight) avatarD + 14f else avatarD + 72f
        val spectatorBottomPlateTop = (h - bottomSafe - specBottomPlateH - specPillClearance)
            .coerceAtLeast(topPlateBottom + 56f)

        // Trick band: seated players use stripTop directly so spectator clearance never shrinks their trick (r4-table-9).
        val trickBandTop = topPlateBottom + 4f
        val trickBandBottom = (if (isPlainSpectator) min(stripTop, spectatorBottomPlateTop) else stripTop) - 4f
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

        val sideHalfPlate = maxOf(avatarD / 2f + 18f, if (isCompactHeight) 42f else 52f)
        val leftSeatX = (usableLeft + sideHalfPlate).coerceAtMost(trickCenterX - trickCardW * 1.1f)
        val rightSeatX = (usableRight - sideHalfPlate).coerceAtLeast(trickCenterX + trickCardW * 1.1f)
        val seatPositions = buildMap {
            put(RelativeSeat.BOTTOM, TablePoint(trickCenterX, spectatorBottomPlateTop + avatarD / 2f + 4f))
            put(RelativeSeat.LEFT, TablePoint(leftSeatX, trickCenterY))
            put(RelativeSeat.RIGHT, TablePoint(rightSeatX, trickCenterY))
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
            topPlateBottomDp = topPlateBottom,
            stripTopDp = stripTop,
            spectatorBottomPlateTopDp = spectatorBottomPlateTop,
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
