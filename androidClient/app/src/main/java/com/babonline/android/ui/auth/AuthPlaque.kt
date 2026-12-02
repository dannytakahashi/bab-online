package com.babonline.android.ui.auth

import android.graphics.BlurMaskFilter
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.BoxWithConstraintsScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.CacheDrawScope
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.RadialGradientShader
import androidx.compose.ui.graphics.Shader
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.graphics.vector.VectorPath
import androidx.compose.ui.platform.LocalFontFamilyResolver
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import com.babonline.android.R
import com.babonline.android.model.Suit
import com.babonline.android.theme.BabMotion
import com.babonline.android.theme.BabPalette
import com.babonline.android.ui.components.rememberAssetBitmap
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.roundToInt

internal const val LOGO_LABEL = "BAB Online"

/** The page inside the bars and cutouts, the same for sign-in, register and the boot splash. */
@Composable
internal fun AuthPageFrame(content: @Composable BoxWithConstraintsScope.(AuthPageLayout) -> Unit) {
    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .windowInsetsPadding(WindowInsets.systemBars.union(WindowInsets.displayCutout)),
    ) {
        content(AuthPageLayout(maxWidth.value, maxHeight.value))
    }
}

internal fun Modifier.authPagePadding(page: AuthPageLayout): Modifier =
    padding(start = page.margin.dp, end = page.margin.dp, top = page.top.dp, bottom = page.bottom.dp)

/**
 * The logo: a cream plaque with the vector lettering, the hand-drawn jokers and, on the
 * sign-in, a one-liner that plays in once. All of it is drawn from the plaque's width, so
 * it scales as a whole and the font scale never reaches it.
 */
@Composable
internal fun AuthPlaque(page: AuthPageLayout, modifier: Modifier = Modifier, phrase: String? = null) {
    val vector = ImageVector.vectorResource(R.drawable.logo_letters)
    val letters = remember(vector) { Letters(vector) }
    val jokers = rememberAssetBitmap("images/logo-jokers.png")
    remember(jokers) { jokers?.asAndroidBitmap()?.setHasMipMap(true) }
    val serif = serifTypeface(FontWeight.Normal, FontStyle.Normal)
    Box(
        modifier
            .size(page.plaqueWidth.dp, page.plaqueHeight.dp)
            // one picture for TalkBack, nothing inside it
            .clearAndSetSemantics {
                contentDescription = LOGO_LABEL
                role = Role.Image
            }
            .shadow(12.dp, RoundedCornerShape((page.plaqueWidth * AuthPlaqueLayout.CORNER / 100).dp), clip = false)
            .drawWithCache {
                val card = cardBrush()
                val artShadow = artShadow(letters, jokers)
                onDrawBehind {
                    drawCard(card)
                    drawSuits(serif)
                    artShadow?.let { (bitmap, at, paint) ->
                        drawContext.canvas.nativeCanvas.drawBitmap(bitmap, at.x, at.y, paint)
                    }
                    drawArt(letters, jokers)
                }
            },
    ) {
        if (phrase != null) SplashLine(phrase, Modifier.matchParentSize())
    }
}

@Composable
private fun SplashLine(phrase: String, modifier: Modifier) {
    val typeface = serifTypeface(FontWeight.Bold, FontStyle.Italic)
    val fit = remember(phrase, typeface) { AuthPlaqueLayout.fit(measureSplash(phrase, typeface)) }
    var visible by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { visible = true }
    val scale by animateFloatAsState(
        targetValue = if (visible) 1f else 0.85f,
        animationSpec = tween(durationMillis = BabMotion.SLOW_MS, easing = BabMotion.EmphasizedEasing),
        label = "phraseScale",
    )
    val x = AuthPlaqueLayout.ANCHOR_X + fit.dx
    val y = AuthPlaqueLayout.ANCHOR_Y + fit.dy
    Spacer(
        modifier
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
                transformOrigin = TransformOrigin((x / 100).toFloat(), (y / AuthPlaqueLayout.HEIGHT).toFloat())
            }
            .drawWithCache {
                val unit = size.width / 100f
                val font = (AuthPlaqueLayout.SPLASH_FONT * fit.scale).toFloat() * unit
                val ink = textPaint(typeface, font, BabPalette.FeltBase).apply { textAlign = Paint.Align.CENTER }
                val halo = Paint(ink).apply {
                    setShadowLayer(blurRadius(2 * unit * DESIGN), 0f, 0f, BabPalette.CardBackPaper.toArgb())
                }
                val edge = Paint(ink).apply { color = BabPalette.CardBackPaper.toArgb() }
                onDrawBehind {
                    val canvas = drawContext.canvas.nativeCanvas
                    canvas.save()
                    canvas.translate(x.toFloat() * unit, y.toFloat() * unit)
                    canvas.rotate(AuthPlaqueLayout.SPLASH_ANGLE.toFloat())
                    val baseline = AuthPlaqueLayout.MIDDLE.toFloat() * font
                    canvas.drawText(phrase, 0f, baseline, halo)
                    canvas.drawText(phrase, 0f, baseline + unit * DESIGN, edge)
                    canvas.drawText(phrase, 0f, baseline, ink)
                    canvas.restore()
                }
            },
    )
}

/** The plaque's fixed sizes are dp at 440 wide: one of them in units. */
private const val DESIGN = 100f / 440f

/** The system's serif (Georgia is not on Android), with the bold-text setting's weight. */
@Composable
private fun serifTypeface(weight: FontWeight, style: FontStyle): Typeface {
    val typeface by LocalFontFamilyResolver.current.resolve(FontFamily.Serif, weight, style)
    return typeface as Typeface
}

private const val MEASURE_EM = 200f

/** One setup for measuring and drawing; unhinted, so a fit holds at every size. */
private fun textPaint(typeface: Typeface, size: Float, color: Color = Color.Black): Paint =
    Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
        this.typeface = typeface
        this.color = color.toArgb()
        textSize = size
        hinting = Paint.HINTING_OFF
    }

internal fun measureSplash(phrase: String, typeface: Typeface): AuthPlaqueLayout.Ink {
    val em = MEASURE_EM
    val paint = textPaint(typeface, em)
    val advance = paint.measureText(phrase)
    val bounds = android.graphics.Rect().also { paint.getTextBounds(phrase, 0, phrase.length, it) }
    // drawn centred on its advance: the farther end of the letters counts
    val reach = max(abs(bounds.left - advance / 2), abs(bounds.right - advance / 2))
    return AuthPlaqueLayout.Ink(
        width = 2.0 * max(reach, advance / 2) / em,
        up = -bounds.top / em - AuthPlaqueLayout.MIDDLE,
        down = bounds.bottom / em + AuthPlaqueLayout.MIDDLE,
    )
}

/** Skia's radius for a CSS blur of this standard deviation. */
private fun blurRadius(sigma: Float): Float = max(0.1f, (sigma - 0.5f) / 0.57735f)

/** radial-gradient(ellipse 60% 110% at 50% 50%, ...) */
private fun cardBrush() = object : ShaderBrush() {
    override fun createShader(size: Size): Shader {
        val rx = max(1f, size.width * 0.6f)
        val center = Offset(size.width / 2, size.height / 2)
        return RadialGradientShader(
            center = center,
            radius = rx,
            colors = listOf(BabPalette.CardBackPaper, BabPalette.PlaquePaper, BabPalette.PlaqueEdge),
            colorStops = listOf(0f, 0.72f, 1f),
        ).apply { setLocalMatrix(Matrix().apply { setScale(1f, size.height * 1.1f / rx, center.x, center.y) }) }
    }
}

private fun DrawScope.drawCard(brush: ShaderBrush) {
    val unit = size.width / 100f
    drawRoundRect(brush, cornerRadius = CornerRadius(AuthPlaqueLayout.CORNER.toFloat() * unit))
    fun rule(inset: Double, corner: Double, width: Float, color: Color) {
        val edge = inset.toFloat() * unit + width / 2
        drawRoundRect(
            color,
            topLeft = Offset(edge, edge),
            size = Size(size.width - 2 * edge, size.height - 2 * edge),
            cornerRadius = CornerRadius(corner.toFloat() * unit - width / 2),
            style = Stroke(width),
        )
    }
    val line = unit * DESIGN
    rule(
        AuthPlaqueLayout.GOLD_INSET, AuthPlaqueLayout.GOLD_CORNER,
        max(0.75f * density, 1.5f * line), BabPalette.PlaqueRule.copy(alpha = 0.75f),
    )
    rule(
        AuthPlaqueLayout.FOREST_INSET, AuthPlaqueLayout.FOREST_CORNER,
        max(0.5f * density, line), BabPalette.FeltBase.copy(alpha = 0.30f),
    )
}

/** Sized and centred by their ink: which font has the suits differs from phone to phone. */
private fun DrawScope.drawSuits(typeface: Typeface) {
    val unit = size.width / 100f
    val inset = AuthPlaqueLayout.SUIT_AT.toFloat() * unit
    val paint = textPaint(typeface, MEASURE_EM, BabPalette.FeltBase.copy(alpha = 0.34f))
    val ink = android.graphics.Rect()
    fun draw(suit: Suit, x: Float, y: Float) {
        val glyph = suit.textSymbol
        paint.textSize = MEASURE_EM
        paint.getTextBounds(glyph, 0, glyph.length, ink)
        val scale = AuthPlaqueLayout.SUIT_SIZE.toFloat() * unit / max(1, max(ink.width(), ink.height()))
        paint.textSize = MEASURE_EM * scale
        drawContext.canvas.nativeCanvas.drawText(glyph, x - ink.exactCenterX() * scale, y - ink.exactCenterY() * scale, paint)
    }
    draw(Suit.SPADES, inset, inset)
    draw(Suit.HEARTS, size.width - inset, inset)
    draw(Suit.DIAMONDS, inset, size.height - inset)
    draw(Suit.CLUBS, size.width - inset, size.height - inset)
}

/** The jokers, then the lettering over them. */
private fun DrawScope.drawArt(letters: Letters, jokers: ImageBitmap?) {
    val unit = size.width / 100f
    val j = AuthPlaqueLayout.JOKERS
    if (jokers != null) {
        drawImage(
            jokers,
            dstOffset = IntOffset((j.left * unit).roundToInt(), (j.top * unit).roundToInt()),
            dstSize = IntSize((j.width * unit).roundToInt(), (j.height * unit).roundToInt()),
        )
    }
    val l = AuthPlaqueLayout.LETTERS
    translate((l.left * unit).toFloat(), (l.top * unit).toFloat()) {
        scale((l.width * unit).toFloat() / letters.width, (l.height * unit).toFloat() / letters.height, Offset.Zero) {
            for ((path, brush) in letters.paths) drawPath(path, brush)
        }
    }
}

/**
 * The lettering's paths. Not a VectorPainter: it keeps the bitmap of its largest size, so
 * after a rotation the smaller lettering was soft and its edge left lines on the plaque.
 */
private class Letters(vector: ImageVector) {
    val width = vector.viewportWidth
    val height = vector.viewportHeight
    val paths: List<Pair<Path, Brush>> = vector.root.filterIsInstance<VectorPath>().mapNotNull { node ->
        node.fill?.let { brush ->
            PathParser().addPathNodes(node.pathData).toPath().apply { fillType = node.pathFillType } to brush
        }
    }
}

private data class ArtShadow(val bitmap: android.graphics.Bitmap, val at: Offset, val paint: Paint)

/** One shadow for the jokers and letters together (none of the letters on the cards). */
private fun CacheDrawScope.artShadow(letters: Letters, jokers: ImageBitmap?): ArtShadow? {
    val w = ceil(size.width).toInt()
    val h = ceil(size.height).toInt()
    if (w < 1 || h < 1) return null
    val line = size.width / 100f * DESIGN
    val art = ImageBitmap(w, h)
    CanvasDrawScope().draw(this, layoutDirection, Canvas(art), size) { drawArt(letters, jokers) }
    val blur = Paint().apply { maskFilter = BlurMaskFilter(blurRadius(1.5f * line), BlurMaskFilter.Blur.NORMAL) }
    val offset = IntArray(2)
    val shadow = art.asAndroidBitmap().extractAlpha(blur, offset)
    return ArtShadow(
        shadow,
        Offset(offset[0].toFloat(), offset[1] + 2 * line),
        Paint().apply { color = Color.Black.copy(alpha = 0.16f).toArgb() },
    )
}
