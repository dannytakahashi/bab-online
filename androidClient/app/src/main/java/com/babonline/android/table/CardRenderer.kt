package com.babonline.android.table

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.babonline.android.model.Card
import com.babonline.android.model.CardBackColor
import com.babonline.android.model.Rank
import com.babonline.android.model.Suit
import com.babonline.android.theme.BabPalette
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Exact Kotlin port of `iOSClient/BABOnline/SpriteKit/CardTextureGenerator.swift`:
 * - True 4-color deck using custom vector suit paths (immune to Android NotoColorEmoji fallback)
 * - Exact iOS/web Joker art (slate outline, light-blue frame & center panel, 4 white corner
 *   flourishes, boxy double-bar `$` vector path, top-left HI/LO index only on white patch)
 * - Exact iOS/web classic single-ink lattice card back in Red (`#B22222`) & Blue (`#1F4E9B`)
 *   on cream paper (`#FFFDF8`) with beaded border, corner lozenges, double-line diamond trellis,
 *   crossing dots/lozenges, and 4-lozenge harlequin medallion.
 */
object CardBitmapCache {
    private const val W = 300f
    private const val H = 435f
    private const val CORNER = 24f

    // Exact colors from Theme+Roles.swift & tokens.json
    private val FACE_WHITE = Color.parseColor("#FFFFFF")
    private val CARD_BORDER = Color.parseColor("#B3B3B3")
    private val INK_RED = Color.parseColor("#D91A1A")
    private val INK_BLACK = Color.parseColor("#1A1A1A")
    private val INK_BLUE = Color.parseColor("#1F5BD8")
    private val INK_GREEN = Color.parseColor("#0F7A33")
    private val INK_JOKER_FALLBACK = Color.parseColor("#800080")

    private val JOKER_OUTLINE = Color.parseColor("#4D5766")
    private val JOKER_FRAME = Color.parseColor("#C7D7EC")
    private val JOKER_GLYPH = Color.parseColor("#000000")

    private val BACK_PAPER = Color.parseColor("#FFFDF8")
    private val BACK_RED = Color.parseColor("#B22222")
    private val BACK_BLUE = Color.parseColor("#1F4E9B")

    private val faceCache = ConcurrentHashMap<String, ImageBitmap>()
    private val backCache = ConcurrentHashMap<String, ImageBitmap>()
    @Volatile private var prewarmed = false

    fun getFace(card: Card): ImageBitmap =
        faceCache.getOrPut(card.id) { renderFace(card).asImageBitmap() }

    fun getBack(color: CardBackColor, pixelWidth: Int = 300): ImageBitmap {
        val bucket = if (pixelWidth <= 100) 90 else 300
        val key = "${color.name}@$bucket"
        return backCache.getOrPut(key) { renderCardBack(color, bucket).asImageBitmap() }
    }

    suspend fun prewarmAll() {
        if (prewarmed) return
        withContext(Dispatchers.Default) {
            getBack(CardBackColor.RED, 300)
            getBack(CardBackColor.BLUE, 300)
            getBack(CardBackColor.RED, 90)
            getBack(CardBackColor.BLUE, 90)
            for (c in Card.ALL_54) {
                getFace(c)
            }
            prewarmed = true
        }
    }

    private fun suitInk(suit: Suit): Int = when (suit) {
        Suit.SPADES -> INK_BLACK
        Suit.HEARTS -> INK_RED
        Suit.DIAMONDS -> INK_BLUE
        Suit.CLUBS -> INK_GREEN
        Suit.JOKER -> INK_JOKER_FALLBACK
    }

    private fun renderFace(card: Card): Bitmap =
        if (card.isJoker) renderJoker(card.isHiJoker) else renderStandardCard(card)

    private fun drawCardBase(canvas: Canvas, fill: Int, stroke: Int, lineWidth: Float) {
        val rect = RectF(0f, 0f, W, H)
        val clipPath = Path().apply { addRoundRect(rect, CORNER, CORNER, Path.Direction.CW) }
        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = fill
            style = Paint.Style.FILL
        }
        canvas.drawPath(clipPath, fillPaint)
        canvas.save()
        canvas.clipPath(clipPath)
        val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = stroke
            style = Paint.Style.STROKE
            this.strokeWidth = lineWidth
        }
        canvas.drawPath(clipPath, strokePaint)
        canvas.restore()
    }

    // ---------- Standard 4-Color Card ----------

    private fun renderStandardCard(card: Card): Bitmap {
        val bmp = Bitmap.createBitmap(W.toInt(), H.toInt(), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        drawCardBase(canvas, FACE_WHITE, CARD_BORDER, lineWidth = 6f) // 3u visible inside clip

        val ink = suitInk(card.suit)
        val rankStr = card.rank.display
        val rankPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ink
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
            textSize = 44f
            textAlign = Paint.Align.CENTER
        }
        val suitFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ink
            style = Paint.Style.FILL
        }

        val fm = rankPaint.fontMetrics
        val indexCx = 40f
        val rankBaselineY = 20f - fm.ascent
        val smallSuitCy = rankBaselineY + 26f

        // Top-left rank + crisp vector suit
        canvas.drawText(rankStr, indexCx, rankBaselineY, rankPaint)
        drawSuitPath(canvas, card.suit, indexCx, smallSuitCy, 32f, suitFill)

        // Bottom-right rank + crisp vector suit (rotated 180)
        canvas.save()
        canvas.rotate(180f, W / 2f, H / 2f)
        canvas.drawText(rankStr, indexCx, rankBaselineY, rankPaint)
        drawSuitPath(canvas, card.suit, indexCx, smallSuitCy, 32f, suitFill)
        canvas.restore()

        // Large centered vector suit symbol (matching iOS 100u center suit)
        drawSuitPath(canvas, card.suit, W / 2f, H / 2f, 114f, suitFill)

        return bmp
    }

    /**
     * Draws clean geometric vector suit shapes centered at (cx, cy) with height `size`,
     * guaranteeing exact 4-color ink (blue diamonds, green clubs, red hearts, black spades).
     */
    private fun drawSuitPath(canvas: Canvas, suit: Suit, cx: Float, cy: Float, size: Float, paint: Paint) {
        val r = size / 2f
        canvas.save()
        canvas.translate(cx, cy)
        val p = Path()
        when (suit) {
            Suit.DIAMONDS -> {
                val w = r * 0.78f
                val h = r * 0.98f
                p.moveTo(0f, -h)
                p.quadTo(w * 0.42f, -h * 0.32f, w, 0f)
                p.quadTo(w * 0.42f, h * 0.32f, 0f, h)
                p.quadTo(-w * 0.42f, h * 0.32f, -w, 0f)
                p.quadTo(-w * 0.42f, -h * 0.32f, 0f, -h)
                p.close()
                canvas.drawPath(p, paint)
            }
            Suit.HEARTS -> {
                val w = r * 0.94f
                val h = r * 0.92f
                p.moveTo(0f, h)
                p.cubicTo(-w * 0.15f, h * 0.52f, -w, h * 0.18f, -w, -h * 0.34f)
                p.cubicTo(-w, -h * 0.95f, -w * 0.15f, -h * 0.98f, 0f, -h * 0.38f)
                p.cubicTo(w * 0.15f, -h * 0.98f, w, -h * 0.95f, w, -h * 0.34f)
                p.cubicTo(w, h * 0.18f, w * 0.15f, h * 0.52f, 0f, h)
                p.close()
                canvas.drawPath(p, paint)
            }
            Suit.SPADES -> {
                val w = r * 0.92f
                val h = r * 0.96f
                // Inverted heart body
                p.moveTo(0f, -h)
                p.cubicTo(w * 0.16f, -h * 0.54f, w, -h * 0.12f, w, h * 0.30f)
                p.cubicTo(w, h * 0.72f, w * 0.34f, h * 0.78f, w * 0.12f, h * 0.46f)
                p.lineTo(w * 0.14f, h * 0.62f)
                p.quadTo(w * 0.20f, h * 0.88f, w * 0.36f, h * 0.96f)
                p.lineTo(-w * 0.36f, h * 0.96f)
                p.quadTo(-w * 0.20f, h * 0.88f, -w * 0.14f, h * 0.62f)
                p.lineTo(-w * 0.12f, h * 0.46f)
                p.cubicTo(-w * 0.34f, h * 0.78f, -w, h * 0.72f, -w, h * 0.30f)
                p.cubicTo(-w, -h * 0.12f, -w * 0.16f, -h * 0.54f, 0f, -h)
                p.close()
                canvas.drawPath(p, paint)
            }
            Suit.CLUBS -> {
                val lobeR = r * 0.43f
                // Top, left, right clover lobes
                canvas.drawCircle(0f, -r * 0.44f, lobeR, paint)
                canvas.drawCircle(-r * 0.47f, r * 0.12f, lobeR, paint)
                canvas.drawCircle(r * 0.47f, r * 0.12f, lobeR, paint)
                // Center fill + stem
                canvas.drawCircle(0f, 0f, r * 0.26f, paint)
                p.moveTo(0f, r * 0.10f)
                p.lineTo(r * 0.12f, r * 0.55f)
                p.quadTo(r * 0.18f, r * 0.84f, r * 0.36f, r * 0.96f)
                p.lineTo(-r * 0.36f, r * 0.96f)
                p.quadTo(-r * 0.18f, r * 0.84f, -r * 0.12f, r * 0.55f)
                p.close()
                canvas.drawPath(p, paint)
            }
            Suit.JOKER -> {
                canvas.drawCircle(0f, 0f, r * 0.6f, paint)
            }
        }
        canvas.restore()
    }

    // ---------- Exact iOS Joker (CardTextureGenerator.renderJoker) ----------

    private fun strokeLines(canvas: Canvas, color: Int, lineWidth: Float, build: (Path) -> Unit) {
        val p = Path()
        build(p)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            style = Paint.Style.STROKE
            this.strokeWidth = lineWidth
            strokeCap = Paint.Cap.BUTT
            strokeJoin = Paint.Join.ROUND
        }
        canvas.drawPath(p, paint)
    }

    private fun drawJokerDollar(canvas: Canvas, color: Int, lineWidth: Float) {
        // Exact S curve from CardTextureGenerator.swift lines 429-444
        strokeLines(canvas, color, lineWidth) { p ->
            p.moveTo(36.5f, 28.9f)
            p.lineTo(36.5f, 27.2f)
            p.cubicTo(36.5f, 26.1f, 35.7f, 25.5f, 34.6f, 25.5f)
            p.lineTo(29.1f, 25.5f)
            p.cubicTo(28.0f, 25.5f, 27.5f, 26.2f, 27.5f, 27.3f)
            p.lineTo(27.5f, 30.6f)
            p.cubicTo(27.5f, 31.5f, 28.3f, 31.9f, 29.2f, 32.2f)
            p.lineTo(34.3f, 34.2f)
            p.cubicTo(35.7f, 34.7f, 36.5f, 35.5f, 36.5f, 36.7f)
            p.lineTo(36.5f, 38.0f)
            p.cubicTo(36.5f, 39.0f, 35.8f, 39.5f, 34.8f, 39.5f)
            p.lineTo(28.9f, 39.5f)
            p.cubicTo(28.0f, 39.5f, 27.5f, 38.9f, 27.5f, 38.0f)
            p.lineTo(27.5f, 36.6f)
        }
        // Two bars and bottom U-loop
        strokeLines(canvas, color, lineWidth) { p ->
            p.moveTo(29.5f, 23.5f)
            p.lineTo(29.5f, 39.6f)
            p.cubicTo(29.5f, 41.9f, 34.5f, 41.9f, 34.5f, 39.6f)
            p.lineTo(34.5f, 23.5f)
        }
        // Top serifs
        strokeLines(canvas, color, lineWidth) { p ->
            p.moveTo(27.9f, 23.5f); p.lineTo(31.1f, 23.5f)
            p.moveTo(32.9f, 23.5f); p.lineTo(36.1f, 23.5f)
        }
    }

    private fun drawJokerFlourish(canvas: Canvas, color: Int, lineWidth: Float) {
        strokeLines(canvas, color, lineWidth) { p ->
            p.moveTo(6f, 1.5f)
            p.lineTo(1.5f, 1.5f)
            p.lineTo(1.5f, 6f)
        }
        val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            style = Paint.Style.STROKE
            this.strokeWidth = lineWidth
        }
        canvas.drawOval(RectF(2.5f - 0.95f, 2.5f - 0.95f, 2.5f + 0.95f, 2.5f + 0.95f), ringPaint)
    }

    private fun renderJoker(isHigh: Boolean): Bitmap {
        val bmp = Bitmap.createBitmap(W.toInt(), H.toInt(), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)

        // Slate outline (~6u showing inside clip)
        drawCardBase(canvas, FACE_WHITE, JOKER_OUTLINE, lineWidth = 12f)

        // Light-blue inner border
        val innerBorderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = JOKER_FRAME
            style = Paint.Style.STROKE
            strokeWidth = 6.5f
        }
        canvas.drawRoundRect(RectF(25f, 25f, W - 25f, H - 25f), 7f, 7f, innerBorderPaint)

        // Center panel, 4 corner flourishes, and boxy double-bar dollar in exact sprite coords
        val sx = W / 42f
        val sy = H / 60f
        canvas.save()
        canvas.scale(sx, sy)
        canvas.translate(-11f, -2f)

        val panelFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = JOKER_FRAME
            style = Paint.Style.FILL
        }
        canvas.drawRoundRect(RectF(21f, 16f, 43f, 48f), 0.6f, 0.6f, panelFill)

        for ((fx, fy) in listOf(1f to 1f, -1f to 1f, 1f to -1f, -1f to -1f)) {
            canvas.save()
            canvas.translate(if (fx > 0f) 21f else 43f, if (fy > 0f) 16f else 48f)
            canvas.scale(fx, fy)
            drawJokerFlourish(canvas, FACE_WHITE, 0.95f)
            canvas.restore()
        }

        drawJokerDollar(canvas, JOKER_GLYPH, 1.0f)
        canvas.restore()

        // Top-left HI (red) or LO (black) index on white patch cutting the inner border
        // Matches iOS: no bottom-right copy, no "HIGH JOKER" banner; sized so LO never exceeds "10"
        val word = if (isHigh) "HI" else "LO"
        val basePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
            textSize = 40f
        }
        val tenW = basePaint.measureText("10")
        val maxWordW = max(basePaint.measureText("HI"), basePaint.measureText("LO"))
        val fontSize = if (maxWordW > tenW) 40f * tenW / maxWordW else 40f

        val wordPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = if (isHigh) INK_RED else INK_BLACK
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
            textSize = fontSize
        }
        val bounds = Rect()
        wordPaint.getTextBounds(word, 0, word.length, bounds)
        val drawX = 20f
        val baselineY = 16f - wordPaint.fontMetrics.ascent
        val patchRect = RectF(
            drawX + bounds.left - 6f,
            baselineY + bounds.top - 6f,
            drawX + bounds.right + 6f,
            baselineY + bounds.bottom + 6f,
        )
        val patchPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = FACE_WHITE
            style = Paint.Style.FILL
        }
        canvas.drawRect(patchRect, patchPaint)
        canvas.drawText(word, drawX, baselineY, wordPaint)

        return bmp
    }

    // ---------- Exact iOS Card Back (CardTextureGenerator.renderCardBack) ----------

    private fun backInset(d: Float, r: Float): Path = Path().apply {
        addRoundRect(RectF(d, d, W - d, H - d), r, r, Path.Direction.CW)
    }

    private fun addLozenge(p: Path, x: Float, y: Float, a: Float, b: Float) {
        p.moveTo(x, y - b)
        p.lineTo(x + a, y)
        p.lineTo(x, y + b)
        p.lineTo(x - a, y)
        p.close()
    }

    private fun addDot(p: Path, x: Float, y: Float, r: Float) {
        p.addOval(RectF(x - r, y - r, x + r, y + r), Path.Direction.CW)
    }

    private fun backDetail(period: Float, k: Float): Float =
        max(0f, min(1f, (period * k - 3f) / 4f))

    private fun backHint(pitch: Float, k: Float, minPx: Float, cap: Float): Float {
        var f = 1f
        while (pitch * f * k < minPx && f < cap) f *= 2f
        return f
    }

    private fun backBandPoints(d: Float, pitch: Float, cornerGap: Float): List<Pair<Float, Float>> {
        val pts = mutableListOf<Pair<Float, Float>>()
        fun side(x0: Float, y0: Float, x1: Float, y1: Float) {
            val full = hypot((x1 - x0).toDouble(), (y1 - y0).toDouble()).toFloat()
            val len = full - 2f * cornerGap
            val n = max(1, (len / pitch).roundToInt())
            for (i in 0..n) {
                val t = (cornerGap + i * len / n) / full
                pts.add((x0 + (x1 - x0) * t) to (y0 + (y1 - y0) * t))
            }
        }
        side(d, d, W - d, d); side(d, H - d, W - d, H - d)
        side(d, d, d, H - d); side(W - d, d, W - d, H - d)
        return pts
    }

    private fun renderCardBack(color: CardBackColor, pixelWidth: Int): Bitmap {
        val pxW = pixelWidth.coerceAtLeast(30)
        val pxH = ceil(pxW * H / W).toInt()
        val bmp = Bitmap.createBitmap(pxW, pxH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val k = pxW / W
        canvas.scale(k, pxH / H)

        val ink = if (color == CardBackColor.BLUE) BACK_BLUE else BACK_RED
        val m = 16f
        val band = 15f
        val field = m + band + 3.5f
        val beadPitch = 9f
        fun minW(u: Float): Float = max(u, 0.9f / k)

        // 1. Cream paper card + grey edge + ink panel
        drawCardBase(canvas, BACK_PAPER, CARD_BORDER, lineWidth = 6f)
        val inkFill = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = ink; style = Paint.Style.FILL }
        canvas.drawPath(backInset(m, CORNER - m + 1f), inkFill)

        val a = backDetail(beadPitch, k)
        val paperStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = BACK_PAPER
            style = Paint.Style.STROKE
        }
        val paperFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = BACK_PAPER
            style = Paint.Style.FILL
        }

        // Outer band hairline
        paperStroke.alpha = (max(a, 0.35f) * 255).toInt()
        paperStroke.strokeWidth = 1.4f
        canvas.drawPath(backInset(m + 3f, CORNER - m - 2f), paperStroke)

        // Inner band rule
        paperStroke.alpha = 255
        paperStroke.strokeWidth = minW(1.6f)
        canvas.drawPath(backInset(m + band, 4f), paperStroke)

        // Beaded band dots + 4 corner lozenges
        val c = m + 3f + (band - 3f) / 2f
        val beads = Path()
        for ((bx, by) in backBandPoints(c, beadPitch, cornerGap = 6f)) {
            addDot(beads, bx, by, 1.9f)
        }
        paperFill.alpha = ((0.45f + 0.55f * a) * 255).toInt()
        canvas.drawPath(beads, paperFill)

        paperFill.alpha = 255
        val corners = Path()
        for ((x, y) in listOf(c to c, (W - c) to c, c to (H - c), (W - c) to (H - c))) {
            addLozenge(corners, x, y, 4f, 4f)
        }
        canvas.drawPath(corners, paperFill)

        // 2. Diamond trellis clipped to field
        val cx = W / 2f
        val cy = H / 2f
        val baseDx = (W - 2f * field) / 10f
        val baseDy = (H - 2f * field) / 12f
        val f = backHint(baseDx, k, minPx = 5.5f, cap = 4f)
        val dx = baseDx * f
        val dy = baseDy * f
        val ext = ceil(16f / f).toInt()
        val fine = 1.2f * f * k >= 0.5f

        canvas.save()
        canvas.clipPath(backInset(field, 3f))
        val lines = Path()
        val e = ext.toFloat()
        for (n in -ext until ext) {
            val cn = n + 0.5f
            lines.moveTo(cx + dx * (cn + e), cy - dy * e)
            lines.lineTo(cx + dx * (cn - e), cy + dy * e)
            lines.moveTo(cx + dx * (cn - e), cy - dy * e)
            lines.lineTo(cx + dx * (cn + e), cy + dy * e)
        }
        val linePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.BUTT
            strokeJoin = Paint.Join.MITER
        }
        if (fine) {
            linePaint.color = BACK_PAPER
            linePaint.strokeWidth = 3.8f * f
            canvas.drawPath(lines, linePaint)

            linePaint.color = ink
            linePaint.strokeWidth = 1.2f * f
            canvas.drawPath(lines, linePaint)

            val marks = Path()
            for (i in -ext..ext) {
                for (j in (-2 * ext)..(2 * ext)) {
                    val odd = abs(j % 2) == 1
                    val y = cy + dy * j / 2f
                    val xd = cx + dx * (i + if (odd) 0.5f else 0f)
                    val xn = cx + dx * (i + if (odd) 0f else 0.5f)
                    if (abs(y - cy) > H / 2f - field - 4f) continue
                    if (abs(xd - cx) < W / 2f - field - 4f) addDot(marks, xd, y, 1.5f * f)
                    if (abs(xn - cx) < W / 2f - field - 4f) addLozenge(marks, xn, y, 2.6f * f, 3.4f * f)
                }
            }
            canvas.drawPath(marks, paperFill)
        } else {
            linePaint.color = BACK_PAPER
            linePaint.strokeWidth = 2.4f * f
            canvas.drawPath(lines, linePaint)
        }
        canvas.restore()

        // 3. Harlequin lozenge medallion
        val mx = 1.5f * baseDx
        val my = 1.5f * baseDy
        val moat = max(3f, 1.4f / k)
        val moatPath = Path().apply { addLozenge(this, cx, cy, mx + moat, my + moat * baseDy / baseDx) }
        canvas.drawPath(moatPath, inkFill)

        paperStroke.strokeWidth = minW(2.2f)
        val rulePath = Path().apply { addLozenge(this, cx, cy, mx, my) }
        canvas.drawPath(rulePath, paperStroke)

        if (1.1f * k >= 0.4f) {
            paperStroke.strokeWidth = 1.1f
            val innerPath = Path().apply { addLozenge(this, cx, cy, mx - 4.8f, my - 4.8f * baseDy / baseDx) }
            canvas.drawPath(innerPath, paperStroke)
        }

        val pips = Path()
        if (0.32f * baseDx * k >= 1.6f) {
            for ((ox, oy) in listOf(0f to -1f, 1f to 0f, 0f to 1f, -1f to 0f)) {
                addLozenge(pips, cx + ox * baseDx / 2f, cy + oy * baseDy / 2f, 0.32f * baseDx, 0.32f * baseDy)
            }
        } else {
            addLozenge(pips, cx, cy, 0.62f * baseDx, 0.62f * baseDy)
        }
        canvas.drawPath(pips, paperFill)

        return bmp
    }
}

@Composable
fun PlayingCardView(
    card: Card,
    modifier: Modifier = Modifier,
    dimmed: Boolean = false,
    suggested: Boolean = false,
    cornerRadius: Dp = 8.dp,
    elevation: Dp = 4.dp,
    contentDescriptionOverride: String? = card.spokenName,
) {
    val bmp = remember(card.id) { CardBitmapCache.getFace(card) }
    val shape = RoundedCornerShape(cornerRadius)
    Box(
        modifier = modifier
            .shadow(elevation, shape, clip = false)
            .clip(shape)
            .then(
                if (suggested) Modifier.border(3.dp, BabPalette.Gold, shape) else Modifier
            ),
    ) {
        Image(
            bitmap = bmp,
            contentDescription = contentDescriptionOverride,
            contentScale = ContentScale.FillBounds,
            colorFilter = if (dimmed) ColorFilter.tint(BabPalette.CardDimTint, BlendMode.Modulate) else null,
            modifier = Modifier.fillMaxSize(),
        )
    }
}

@Composable
fun CardBackView(
    color: CardBackColor,
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 6.dp,
    elevation: Dp = 3.dp,
    smallHint: Boolean = false,
    decorative: Boolean = false,
) {
    val bmp = remember(color, smallHint) {
        CardBitmapCache.getBack(color, if (smallHint) 90 else 300)
    }
    val shape = RoundedCornerShape(cornerRadius)
    Image(
        bitmap = bmp,
        contentDescription = if (decorative) null else "Face-down card",
        contentScale = ContentScale.FillBounds,
        modifier = modifier
            .shadow(elevation, shape, clip = false)
            .clip(shape),
    )
}
