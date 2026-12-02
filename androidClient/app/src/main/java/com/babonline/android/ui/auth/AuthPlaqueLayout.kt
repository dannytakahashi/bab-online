package com.babonline.android.ui.auth

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * Where everything stands on the logo plaque. Pure: the plaque is 100 units wide and
 * scales as a whole. The same numbers as the web's (styles/screens.css `.auth-plaque`,
 * screens/splashFit.js).
 */
internal object AuthPlaqueLayout {
    /** left, top, right, bottom */
    data class Box(val left: Double, val top: Double, val right: Double, val bottom: Double) {
        val width get() = right - left
        val height get() = bottom - top
    }

    /** The logo drawing's 723 x 337 frame, 80 wide and centred. */
    val FRAME = Box(10.0, 5.5, 90.0, 5.5 + 80.0 * 337 / 723)
    val HEIGHT = FRAME.top + 0.95 * FRAME.height + 7.5
    val ASPECT = 100 / HEIGHT

    /** The lettering, where the drawing's letters were in the frame. */
    private const val LETTERS_W = 466.72
    private const val LETTERS_H = 282.78
    val LETTERS = (FRAME.left + 0.06087 * FRAME.width).let { x ->
        val y = FRAME.top + 0.06829 * FRAME.height
        val w = 0.64453 * FRAME.width
        Box(x, y, x + w, y + w * LETTERS_H / LETTERS_W)
    }

    /** The jokers' cut-out (566 x 674): the frame's right part, at its full height. */
    val JOKERS = Box(FRAME.right - FRAME.height * 566 / 674, FRAME.top, FRAME.right, FRAME.bottom)

    const val CORNER = 5.0
    const val GOLD_INSET = 1.82
    const val GOLD_CORNER = 3.41
    const val FOREST_INSET = 2.73
    const val FOREST_CORNER = 2.73

    /** The corner suits as the web's font draws them: their size, and their centres from the edges. */
    const val SUIT_SIZE = 2.2
    const val SUIT_AT = 6.25

    /**
     * The one-liner's middle above its baseline, in ems (a Georgia line's, the web's font), so a
     * serif with other metrics stands where the web's does.
     */
    const val MIDDLE = 0.349

    const val SPLASH_ANGLE = -15.0
    /** The one-liner's font size at scale 1. */
    val SPLASH_FONT = 0.058 * FRAME.width
    val ANCHOR_X = FRAME.left + 0.8 * FRAME.width
    val ANCHOR_Y = FRAME.top + 0.86 * FRAME.height

    /** Inside the inner rule, with some air. */
    private const val INSET = 3.3
    val INNER = Box(INSET, INSET, 100 - INSET, HEIGHT - INSET)
    val ONLINE_EDITION = Box(27.4, 30.8, 65.8, 36.9)
    val JOKER_TIP = Box(72.0, 30.0, 74.2, 33.9)

    private const val MAX_LEFT = 8
    private const val MAX_UP_DOWN = 1.5
    /** Only a floor for an odd system font. */
    private const val MIN_PERCENT = 30

    private val cosA = cos(SPLASH_ANGLE * PI / 180)
    private val sinA = sin(SPLASH_ANGLE * PI / 180)

    /** A line's size in ems: its width, and its letters' reach above and below the anchor. */
    data class Ink(val width: Double, val up: Double, val down: Double)

    /** The line's size (of [SPLASH_FONT]) and its move from the anchor. */
    data class Fit(val scale: Double, val dx: Double, val dy: Double)

    /** The turned line's corners. */
    fun corners(ink: Ink, fit: Fit): List<Pair<Double, Double>> {
        val font = SPLASH_FONT * fit.scale
        val half = ink.width * font / 2
        val top = -ink.up * font
        val bottom = ink.down * font
        return listOf(-half to top, half to top, half to bottom, -half to bottom).map { (x, y) ->
            (ANCHOR_X + fit.dx + x * cosA - y * sinA) to (ANCHOR_Y + fit.dy + x * sinA + y * cosA)
        }
    }

    private fun inside(corners: List<Pair<Double, Double>>, b: Box) =
        corners.all { (x, y) -> x >= b.left && x <= b.right && y >= b.top && y <= b.bottom }

    /** Separating axes: the turned line against an upright box. */
    private fun overlaps(corners: List<Pair<Double, Double>>, b: Box): Boolean {
        val box = listOf(b.left to b.top, b.right to b.top, b.right to b.bottom, b.left to b.bottom)
        return listOf(1.0 to 0.0, 0.0 to 1.0, cosA to sinA, -sinA to cosA).all { (ax, ay) ->
            val a = corners.map { (x, y) -> x * ax + y * ay }
            val c = box.map { (x, y) -> x * ax + y * ay }
            a.min() < c.max() && c.min() < a.max()
        }
    }

    fun fits(ink: Ink, fit: Fit): Boolean {
        val c = corners(ink, fit)
        return inside(c, INNER) && !overlaps(c, ONLINE_EDITION) && !overlaps(c, JOKER_TIP)
    }

    /** The biggest size that fits, then the smallest move. */
    fun fit(ink: Ink): Fit {
        for (percent in 100 downTo MIN_PERCENT) {
            var best: Fit? = null
            var bestMove = Int.MAX_VALUE
            val upDown = (MAX_UP_DOWN * 4).toInt()
            for (x in 0..MAX_LEFT * 4) for (y in -upDown..upDown) {
                val move = x + abs(y)
                if (move >= bestMove) continue
                val at = Fit(percent / 100.0, -x / 4.0, y / 4.0)
                if (fits(ink, at)) {
                    best = at
                    bestMove = move
                }
            }
            best?.let { return it }
        }
        return Fit(MIN_PERCENT / 100.0, -MAX_LEFT / 2.0, 0.0)
    }
}

/**
 * The sign-in and register page, in dp, from the space inside the system bars (never the
 * keyboard's, so typing resizes nothing). The plaque hangs from the top at a place that
 * does not depend on the card, so the boot splash can put its own there too.
 */
internal data class AuthPageLayout(val width: Float, val height: Float) {
    private val short get() = height <= 480f
    private val roomy get() = height >= 700f

    val margin get() = MARGIN
    val top get() = if (short) 8f else if (roomy) 44f else 16f
    val gap get() = if (short) 8f else if (roomy) 28f else 16f
    val bottom get() = if (short) 8f else if (roomy) 32f else 16f

    /** The card's width, or less on a short page: a third of its height is the plaque's. */
    val plaqueWidth: Float
        get() {
            val card = max(0f, min(width - 2 * MARGIN, CARD_MAX))
            return min(card, max(MIN_PLAQUE, height / 3 * AuthPlaqueLayout.ASPECT.toFloat()))
        }
    val plaqueHeight get() = plaqueWidth / AuthPlaqueLayout.ASPECT.toFloat()

    companion object {
        const val MARGIN = 24f
        const val CARD_MAX = 380f
        private const val MIN_PLAQUE = 160f
    }
}
