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
 * Handles 4-player Classic and 3-player Get Your Bid across phones (portrait/landscape),
 * tablets (scaled zoom up to 1.35x), and foldables (book & tabletop hinge splits).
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
    val bidBandRect: TableRect,
    val dockLogSidePanel: Boolean,
    val isCompactWidth: Boolean,
)

object TableLayoutSolver {
    fun compute(
        paneWidthDp: Float,
        paneHeightDp: Float,
        mode: GameMode,
        scoreBarHeightDp: Float = 72f,
        hasHorizontalHingeY: Float? = null,
    ): ComputedTableLayout {
        val w = paneWidthDp.coerceAtLeast(320f)
        val h = paneHeightDp.coerceAtLeast(480f)
        val isTablet = min(w, h) >= 700f
        val zoom = if (isTablet) min(1.35f, (min(w, h) / 680f)).coerceIn(1.05f, 1.35f) else 1.0f

        val topSafe = scoreBarHeightDp + 10f
        val bottomSafe = 12f
        val usableH = (h - topSafe - bottomSafe).coerceAtLeast(340f)

        // Card scale fits 13 cards comfortably across width without crushing hit targets
        val baseCardW = (w * 0.21f).coerceIn(72f, 104f) * zoom
        val maxCardWByHeight = (usableH * 0.22f).coerceIn(66f, 128f)
        val handCardW = min(baseCardW, maxCardWByHeight).coerceIn(64f, 132f)
        val handCardH = handCardW * 1.45f

        val trickCardW = (handCardW * 0.78f).coerceIn(54f, 104f)
        val trickCardH = trickCardW * 1.45f
        val avatarD = (48f * zoom).coerceIn(44f, 64f)

        val handCenterY = h - bottomSafe - handCardH / 2f - 10f

        // Trick cluster sits cleanly between top opponent and player hand (or above horizontal hinge in tabletop pose)
        val topSeatY = topSafe + avatarD / 2f + 16f
        val upperLimitY = topSeatY + avatarD / 2f + 26f
        val lowerLimitY = if (hasHorizontalHingeY != null && hasHorizontalHingeY > upperLimitY + 140f) {
            hasHorizontalHingeY - 16f
        } else {
            handCenterY - handCardH / 2f - 36f
        }
        val trickCenterY = ((upperLimitY + lowerLimitY) / 2f).coerceIn(topSafe + 110f, h - handCardH - 110f)
        val trickCenterX = w / 2f

        val sideMargin = (avatarD / 2f + 18f).coerceAtLeast(38f)
        val seatPositions = buildMap {
            put(RelativeSeat.BOTTOM, TablePoint(w / 2f, handCenterY - handCardH / 2f - 26f))
            put(RelativeSeat.LEFT, TablePoint(sideMargin, trickCenterY))
            put(RelativeSeat.RIGHT, TablePoint(w - sideMargin, trickCenterY))
            if (mode == GameMode.CLASSIC) {
                put(RelativeSeat.TOP, TablePoint(w / 2f, topSeatY))
            }
        }

        val spreadX = (trickCardW * 0.68f).coerceAtMost((w - sideMargin * 2f - trickCardW) / 2.2f).coerceAtLeast(36f)
        val spreadY = (trickCardH * 0.44f).coerceAtLeast(34f)
        val trickSlots = buildMap {
            put(RelativeSeat.BOTTOM, TablePoint(trickCenterX, trickCenterY + spreadY))
            put(RelativeSeat.LEFT, TablePoint(trickCenterX - spreadX, trickCenterY))
            put(RelativeSeat.RIGHT, TablePoint(trickCenterX + spreadX, trickCenterY))
            if (mode == GameMode.CLASSIC) {
                put(RelativeSeat.TOP, TablePoint(trickCenterX, trickCenterY - spreadY))
            }
        }

        val bidW = min(w - 24f, 360f * zoom)
        val bidH = (210f * zoom).coerceAtMost(usableH * 0.45f)
        val bidTop = (handCenterY - handCardH / 2f - bidH - 12f).coerceAtLeast(topSafe + 60f)
        val bidBand = TableRect(
            left = (w - bidW) / 2f,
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
            cardLiftDp = 20f * zoom,
            avatarDiameter = avatarD,
            seatPositions = seatPositions,
            trickSlots = trickSlots,
            trickClusterCenter = TablePoint(trickCenterX, trickCenterY),
            handCenterY = handCenterY,
            bidBandRect = bidBand,
            dockLogSidePanel = (w - 320f) >= 560f,
            isCompactWidth = w < 600f,
        )
    }

    /**
     * Computes x-offsets for a fanned hand of [count] cards so every card stays inside [paneWidthDp]
     * with clean overlap and generous tap targets.
     */
    fun computeHandStep(count: Int, cardWidthDp: Float, paneWidthDp: Float): Float {
        if (count <= 1) return 0f
        val available = (paneWidthDp - 24f - cardWidthDp).coerceAtLeast(40f)
        val idealStep = cardWidthDp * 0.62f
        val maxFitStep = available / (count - 1).toFloat()
        return min(idealStep, maxFitStep).coerceAtLeast(18f)
    }
}
