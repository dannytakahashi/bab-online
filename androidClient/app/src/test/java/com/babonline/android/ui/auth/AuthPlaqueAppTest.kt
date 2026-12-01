package com.babonline.android.ui.auth

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Looper
import android.provider.Settings
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.InternalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.platform.WindowRecomposerPolicy
import androidx.compose.ui.platform.createLifecycleAwareWindowRecomposer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.core.graphics.Insets
import androidx.core.graphics.PathParser
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import com.babonline.android.BabApplication
import com.babonline.android.MainActivity
import com.babonline.android.model.Suit
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.AppScreen
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabTheme
import kotlinx.coroutines.Dispatchers
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.util.ReflectionHelpers
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.hypot
import kotlin.math.roundToInt
import java.io.File
import java.time.Duration

/** The plaque in the real app, and as it is drawn. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = BabApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class AuthPlaqueAppTest {
    private val app get() = RuntimeEnvironment.getApplication() as BabApplication
    private var launched: ActivityController<out ComponentActivity>? = null

    @Before
    fun neverConnect() {
        ServerConfig.overrideUrl = "http://127.0.0.1:9"
        ReflectionHelpers.setField(app, "connectedOnce", true)
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
    }

    @After
    fun leaveNoFramePending() = close()

    private fun close() {
        launched?.get()?.let { it.setContentView(View(it)) }
        frames(5)
        launched?.pause()?.stop()?.destroy()
        launched = null
    }

    private fun idle(ms: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))

    private fun frames(n: Int) = repeat(n) { idle(40) }

    private fun launch(screen: AppScreen = AppScreen.SIGN_IN, skipSplash: Boolean = true, insets: WindowInsetsCompat? = null): MainActivity {
        app.store.setScreen(screen)
        val intent = Intent(app, MainActivity::class.java).putExtra("skipSplash", skipSplash)
        val controller = Robolectric.buildActivity(MainActivity::class.java, intent).setup()
        launched = controller
        frames(1)
        insets?.let { apply(controller.get(), it) }
        frames(1)
        return controller.get()
    }

    private fun apply(activity: ComponentActivity, insets: WindowInsetsCompat) {
        ViewCompat.dispatchApplyWindowInsets(activity.window.decorView, insets)
        frames(2)
    }

    private fun px(dp: Int) = (dp * app.resources.displayMetrics.density).toInt()

    /** Bars of these dp, and a keyboard. */
    private fun insets(top: Int = 24, bottom: Int = 48, right: Int = 0, cutoutLeft: Int = 0, ime: Int = 0): WindowInsetsCompat =
        WindowInsetsCompat.Builder()
            .setInsets(WindowInsetsCompat.Type.statusBars(), Insets.of(0, px(top), 0, 0))
            .setInsets(WindowInsetsCompat.Type.navigationBars(), Insets.of(0, 0, px(right), px(bottom)))
            .setInsets(WindowInsetsCompat.Type.displayCutout(), Insets.of(px(cutoutLeft), 0, 0, 0))
            .setInsets(WindowInsetsCompat.Type.ime(), Insets.of(0, 0, 0, px(ime)))
            .build()

    private fun nodes(activity: ComponentActivity): List<SemanticsNode> {
        fun roots(v: View): List<RootForTest> = when {
            v is RootForTest -> listOf(v)
            v is ViewGroup -> (0 until v.childCount).flatMap { roots(v.getChildAt(it)) }
            else -> emptyList()
        }
        fun all(n: SemanticsNode): List<SemanticsNode> = listOf(n) + n.children.flatMap { all(it) }
        return roots(activity.window.decorView).onEach { it.measureAndLayoutForTest() }
            .flatMap { all(it.semanticsOwner.rootSemanticsNode) }
    }

    private fun logos(activity: ComponentActivity) =
        nodes(activity).filter { "BAB Online" in it.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() }

    /** Where a node is laid out, whether or not it is scrolled out of view. */
    private fun frame(n: SemanticsNode): Rect {
        val at = n.positionInRoot
        return Rect(at.x, at.y, at.x + n.size.width, at.y + n.size.height)
    }

    private fun text(activity: ComponentActivity, text: String): SemanticsNode =
        nodes(activity).first { n -> n.config.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text == text } }

    private fun picture(view: View): Bitmap =
        Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }

    private data class Window(val w: Int, val h: Int, val bottom: Int = 48, val right: Int = 0, val cutoutLeft: Int = 0)

    private val windows = listOf(
        Window(360, 640), Window(640, 360, bottom = 0, right = 48, cutoutLeft = 32), Window(411, 891, bottom = 24),
        Window(891, 411, bottom = 0, right = 48, cutoutLeft = 40), Window(411, 440), Window(600, 1000), Window(1280, 800),
    )

    private fun resize(w: Window, fontScale: Float = 1f) {
        RuntimeEnvironment.setQualifiers("w${w.w}dp-h${w.h}dp-${if (w.w > w.h) "land" else "port"}-xhdpi")
        RuntimeEnvironment.setFontScale(fontScale)
    }

    private fun barsOf(w: Window, ime: Int = 0) = insets(bottom = w.bottom, right = w.right, cutoutLeft = w.cutoutLeft, ime = ime)

    /** The frame the plaque should have, from the pure layout. */
    private fun expected(w: Window): Rect {
        val d = app.resources.displayMetrics.density
        val page = AuthPageLayout(w.w.toFloat() - w.right - w.cutoutLeft, w.h.toFloat() - 24 - w.bottom)
        val left = (w.cutoutLeft + (page.width - page.plaqueWidth) / 2) * d
        val top = (24 + page.top) * d
        return Rect(left, top, left + page.plaqueWidth * d, top + page.plaqueHeight * d)
    }

    private fun assertNear(message: String, a: Rect, b: Rect, px: Float = 1.5f) {
        listOf(a.left to b.left, a.top to b.top, a.right to b.right, a.bottom to b.bottom).forEach { (x, y) ->
            assertEquals("$message: $a, expected $b", y, x, px)
        }
    }

    @Test
    fun onEveryWindowThePlaqueIsTheOneLogoAndEverythingIsReachable() {
        for (w in windows) for (fontScale in listOf(1f, 2f)) for (screen in listOf(AppScreen.SIGN_IN, AppScreen.REGISTER)) {
            val name = "$screen ${w.w}x${w.h} font $fontScale"
            resize(w, fontScale)
            val activity = launch(screen, insets = barsOf(w))
            frames(12)
            val logo = logos(activity).single()
            assertEquals(name, Role.Image, logo.config[SemanticsProperties.Role])
            assertEquals("$name: nothing inside", emptyList<SemanticsNode>(), logo.children)
            assertTrue(name, nodes(activity).flatMap { it.config.getOrNull(SemanticsProperties.Text).orEmpty() }.none { it.text in SPLASH_PHRASES })
            assertNear(name, frame(logo), expected(w))
            assertCardWidth(name, activity, w, screen)

            // the keyboard resizes nothing
            apply(activity, barsOf(w, ime = 220))
            assertEquals(name, frame(logo).size, frame(logos(activity).single()).size)
            checkReachable("$name, keyboard", activity, w, below = 220, screen)
            apply(activity, barsOf(w))
            checkReachable(name, activity, w, below = w.bottom, screen)
            close()
        }
    }

    private fun lastButton(activity: ComponentActivity, screen: AppScreen) =
        frame(text(activity, if (screen == AppScreen.SIGN_IN) "Create Account" else "Back to Sign In"))

    /** The card and the plaque are one width, unless the page is short. Its buttons are 24 dp in from its edges. */
    private fun assertCardWidth(name: String, activity: ComponentActivity, w: Window, screen: AppScreen) {
        val button = lastButton(activity, screen)
        val logo = frame(logos(activity).single())
        val (left, right) = button.left - px(24) to button.right + px(24)
        assertEquals(name, left - logo.left, logo.right - right, 1.5f)
        if (w.h >= 600) assertEquals(name, left, logo.left, 1.5f) else assertTrue(name, left < logo.left)
    }

    /** Scrolled to the end the last control shows whole, scrolled back the whole plaque. */
    private fun checkReachable(name: String, activity: ComponentActivity, w: Window, below: Int, screen: AppScreen) {
        fun scroll(by: Float) {
            val page = nodes(activity).first { SemanticsProperties.VerticalScrollAxisRange in it.config }
            page.config[SemanticsActions.ScrollBy].action!!(0f, by)
            frames(20)
        }
        val bottom = px(w.h - below)
        scroll(10_000f)
        val last = lastButton(activity, screen)
        assertTrue("$name: $last, page to $bottom", last.bottom <= bottom + 1)
        scroll(-10_000f)
        val logo = frame(logos(activity).single())
        assertTrue("$name: $logo", logo.top >= px(24) && (logo.bottom <= bottom + 1 || below == 220))
        assertTrue("$name: $logo", logo.left >= px(w.cutoutLeft) && logo.right <= px(w.w - w.right))
    }

    private fun assertSame(message: String, a: Bitmap, b: Bitmap) {
        for (y in 0 until a.height) for (x in 0 until a.width) {
            val p = a.getPixel(x, y)
            val q = b.getPixel(x, y)
            val off = listOf(16, 8, 0).maxOf { abs((p shr it and 255) - (q shr it and 255)) }
            assertTrue("$message at $x, $y: ${Integer.toHexString(p)} ${Integer.toHexString(q)}", off <= 3)
        }
    }

    private fun picture(activity: ComponentActivity, area: Rect): Bitmap {
        val b = Bitmap.createBitmap(area.width.toInt(), area.height.toInt(), Bitmap.Config.ARGB_8888)
        activity.window.decorView.draw(Canvas(b).apply { translate(-area.left, -area.top) })
        return b
    }

    private fun splashUp(activity: ComponentActivity, w: Window) =
        logos(activity).any { it.size.width == px(w.w) && it.size.height == px(w.h) }

    /** [area] every 30 ms of the splash. */
    private fun splashFrames(activity: ComponentActivity, w: Window, area: Rect): List<Bitmap> {
        val out = mutableListOf<Bitmap>()
        while (splashUp(activity, w) && out.size < 100) {
            out += picture(activity, area)
            idle(30)
        }
        return out
    }

    /**
     * Compose's effects on the main looper, so their delays run on the test's clock like the
     * animations (they are the wall clock's otherwise, and a slow machine sees another splash).
     */
    @OptIn(InternalComposeUiApi::class)
    private fun onTheTestsClock(block: () -> Unit) = WindowRecomposerPolicy.withFactory(
        { view -> view.createLifecycleAwareWindowRecomposer(AndroidUiDispatcher.CurrentThread + Dispatchers.Main) },
        block,
    )

    /** Register has no one-liner, so its plaque is the splash's pixel for pixel, also while it fades. */
    @Test
    fun theSplashSettlesThePlaqueWhereTheSignInShowsIt() = onTheTestsClock {
        for (w in windows) {
            resize(w)
            val activity = launch(AppScreen.REGISTER, skipSplash = false, insets = barsOf(w))
            // one node over the whole screen, so the page under it is not read either
            val over = logos(activity).single { it.size.width == px(w.w) && it.size.height == px(w.h) }
            assertEquals(Role.Image, over.config[SemanticsProperties.Role])
            assertEquals(emptyList<SemanticsNode>(), over.children)
            val plaque = frame(logos(activity).single { it.id != over.id })
            val splash = splashFrames(activity, w, plaque)
            frames(5)
            val page = picture(activity, plaque)
            assertEquals(plaque, frame(logos(activity).single()))
            // the last 360 ms: some of it settled, then the fade's 300
            assertTrue("$w: ${splash.size}", splash.size in 35..60)
            splash.takeLast(12).forEachIndexed { i, b -> assertSame("$w frame $i of the last 12", b, page) }
            assertFalse("it was not there from the start", splash.first().sameAs(page))
            assertFalse("it plays in", splash[20].sameAs(page))
            close()

            // a restored session: the same splash, though no sign-in is under it
            val restored = launch(AppScreen.MAIN_ROOM, skipSplash = false, insets = barsOf(w))
            val hand = splashFrames(restored, w, Rect(plaque.left, plaque.top, plaque.right, plaque.bottom + px(148)))
            val settled = hand[hand.size - 14]
            assertSame("$w signed in", Bitmap.createBitmap(settled, 0, 0, page.width, page.height), page)
            // the aces are in the open: some way under the plaque, none behind it
            fun cards(from: Int, to: Int) = (page.height + px(from) until page.height + px(to)).sumOf { y ->
                (settled.width / 2 - px(80) until settled.width / 2 + px(80)).count { x -> light(settled.getPixel(x, y)) > 200 }
            }
            assertEquals("$w", 0, cards(from = 4, to = 12))
            assertTrue("$w the hand: ${cards(from = 12, to = 148)}", cards(from = 12, to = 148) > px(100) * px(60))
            close()
        }
    }

    private val serif get() = Typeface.create(Typeface.SERIF, Typeface.BOLD_ITALIC)

    private fun drawPlaque(width: Float, phrase: String?): Bitmap {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent {
            BabTheme { Box(Modifier.fillMaxSize()) { AuthPlaque(AuthPageLayout(width + 48, 2000f), phrase = phrase) } }
        }
        frames(15)
        val root = controller.get().window.decorView
        val at = frame(logos(controller.get()).single())
        val all = picture(root)
        val origin = IntArray(2)
        (root.findViewById<ViewGroup>(android.R.id.content).getChildAt(0)).getLocationInWindow(origin)
        return Bitmap.createBitmap(all, origin[0] + at.left.toInt(), origin[1] + at.top.toInt(), at.width.toInt(), at.height.toInt())
            .also { close() }
    }

    private fun channels(c: Int) = listOf(c shr 16 and 255, c shr 8 and 255, c and 255)

    private fun off(a: Int, b: Int) = channels(a).zip(channels(b)).maxOf { (p, q) -> abs(p - q) }

    private fun mix(a: Int, b: Int, t: Double): Int =
        channels(a).zip(channels(b)) { p, q -> (p + (q - p) * t).roundToInt() }.let { (r, g, bl) -> android.graphics.Color.rgb(r, g, bl) }

    /** A bitmap's alpha, for this test's own picture of what should be drawn. */
    private class Mask(val w: Int, val h: Int, draw: (Canvas) -> Unit) {
        private val pixels = IntArray(w * h).also { p ->
            Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { draw(Canvas(it)) }.getPixels(p, 0, w, 0, 0, w, h)
        }

        operator fun get(x: Int, y: Int) = if (x in 0 until w && y in 0 until h) pixels[y * w + x] ushr 24 else 0
        private fun around(x: Int, y: Int, r: Int) = (-r..r).asSequence().flatMap { i -> (-r..r).asSequence().map { k -> get(x + i, y + k) } }
        fun inside(x: Int, y: Int, r: Int = 1) = get(x, y) == 255 && around(x, y, r).all { it == 255 }
        fun away(x: Int, y: Int, r: Int = 2) = get(x, y) == 0 && around(x, y, r).all { it == 0 }
    }

    private fun shape(b: Bitmap, box: AuthPlaqueLayout.Box, unit: Double, bitmap: Bitmap) = Mask(b.width, b.height) {
        val (l, t) = (box.left * unit).toFloat() to (box.top * unit).toFloat()
        it.drawBitmap(bitmap, null, RectF(l, t, l + (box.width * unit).toFloat(), t + (box.height * unit).toFloat()), Paint(Paint.FILTER_BITMAP_FLAG))
    }

    /** The web's lettering, in its place on a plaque of this size. */
    private fun lettering(b: Bitmap, unit: Double): List<Pair<Int, Mask>> {
        val repo = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "client/assets/logo-letters.svg").exists() }
        val svg = File(repo, "client/assets/logo-letters.svg").readText()
        return Regex("<path[^>]*>").findAll(svg).map { it.value }.map { tag ->
            fun attribute(name: String) = Regex("\\s$name=\"([^\"]*)\"").find(tag)!!.groupValues[1]
            val path = PathParser.createPathFromPathData(attribute("d")).apply { fillType = Path.FillType.EVEN_ODD }
            val box = AuthPlaqueLayout.LETTERS
            val scale = (box.width * unit / 466.72).toFloat()
            android.graphics.Color.parseColor(attribute("fill")) to Mask(b.width, b.height) {
                it.translate((box.left * unit).toFloat(), (box.top * unit).toFloat())
                it.scale(scale, scale)
                it.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG))
            }
        }.toList()
    }

    /** Against this test's own picture of the web's files, not what the app draws elsewhere. */
    @Test
    fun theLetteringTheJokersAndTheirShadowAreDrawnInTheirPlaces() {
        resize(Window(411, 891))
        val jokersFile = BitmapFactory.decodeStream(app.assets.open("images/logo-jokers.png"))
        for (width in listOf(232f, 380f)) {
            val b = drawPlaque(width, null)
            val unit = b.width / 100.0
            val layers = lettering(b, unit)
            val jokers = shape(b, AuthPlaqueLayout.JOKERS, unit, jokersFile)
            val j = AuthPlaqueLayout.JOKERS
            val cards = Bitmap.createScaledBitmap(jokersFile, (j.width * unit).roundToInt(), (j.height * unit).roundToInt(), true)
            val (jx, jy) = (j.left * unit).roundToInt() to (j.top * unit).roundToInt()
            val ink = IntArray(2)
            var paper = 0
            val shade = mutableListOf<Int>()
            val cardsOff = mutableListOf<Int>()
            for (y in 0 until b.height) for (x in 0 until b.width) {
                val c = b.getPixel(x, y)
                layers.forEachIndexed { i, (color, mask) ->
                    if (mask.inside(x, y)) {
                        ink[i]++
                        assertTrue("$width: lettering $i at $x, $y: ${Integer.toHexString(c)}", off(c, color) <= 24)
                    }
                }
                val offLetters = layers.all { it.second.away(x, y) }
                if (jokers.inside(x, y) && offLetters && x - jx in 0 until cards.width && y - jy in 0 until cards.height) {
                    cardsOff += off(c, cards.getPixel(x - jx, y - jy))
                }
                val (u, v) = x / unit to y / unit
                if (offLetters && jokers.away(x, y) && u in 9.0..91.0 && v in 5.5..AuthPlaqueLayout.HEIGHT - 5.5) {
                    paper++
                    assertTrue("$width: paper at $x, $y: ${Integer.toHexString(c)}", light(c) > 160)
                    // what the art's shadow falls on: under the lettering's edges
                    val up = (2 * unit * 100 / 440).roundToInt() + 2
                    if (layers.any { it.second.inside(x, y - up, 0) }) shade += light(paperAt(u, v)) - light(c)
                }
            }
            assertTrue("$width: ${ink.toList()} $paper", ink[0] > 3000 && ink[1] > 100 && paper > 3000)
            assertTrue("$width: the jokers are ${cardsOff.average()} off", cardsOff.size > 3000 && cardsOff.average() < 12)
            assertTrue("$width: the shadow is ${shade.average()}", shade.size > 100 && shade.average() > 8)
        }
    }

    /** The card's gradient, as the web's radial-gradient(ellipse 60% 110% at 50% 50%, ...). */
    private fun paperAt(u: Double, v: Double): Int {
        val t = hypot((u - 50) / 60, (v / AuthPlaqueLayout.HEIGHT - 0.5) / 1.1)
        val (a, b, c) = listOf(BabPalette.CardBackPaper, BabPalette.PlaquePaper, BabPalette.PlaqueEdge).map { it.toArgb() }
        return if (t < 0.72) mix(a, b, t / 0.72) else mix(b, c, ((t - 0.72) / 0.28).coerceAtMost(1.0))
    }

    @Test
    fun thePaperAndItsTwoRulesAreDrawn() {
        resize(Window(411, 891))
        val b = drawPlaque(380f, null)
        val unit = b.width / 100.0
        fun at(x: Int, y: Int) = b.getPixel(x, y)
        for ((u, v) in listOf(8.0 to 24.0, 93.0 to 24.0, 50.0 to 4.3, 50.0 to 44.6, 14.0 to 4.0, 86.0 to 4.0, 12.0 to 44.5, 93.0 to 38.0)) {
            val (x, y) = (u * unit).toInt() to (v * unit).toInt()
            assertTrue("paper at $u, $v: ${Integer.toHexString(at(x, y))}", off(at(x, y), paperAt(u, v)) <= 4)
        }
        // on each side, halfway and off the corners: the whole pixel row in the rule
        fun rule(name: String, inset: Double, color: Int, alpha: Double) {
            val i = ceil(inset * unit).toInt()
            for (t in listOf(0.3, 0.5, 0.7)) {
                val (x, y) = (b.width * t).toInt() to (b.height * t).toInt()
                for ((px, py) in listOf(x to i, x to b.height - 1 - i, i to y, b.width - 1 - i to y)) {
                    val want = mix(paperAt(px / unit, py / unit), color, alpha)
                    assertTrue("$name at $px, $py: ${Integer.toHexString(at(px, py))} ${Integer.toHexString(want)}", off(at(px, py), want) <= 8)
                }
            }
        }
        rule("gold", AuthPlaqueLayout.GOLD_INSET, BabPalette.PlaqueRule.toArgb(), 0.75)
        rule("forest", AuthPlaqueLayout.FOREST_INSET, BabPalette.FeltBase.toArgb(), 0.30)
    }

    /** Felt green, bold italic, turned, at its anchor, with the cream halo: against this test's own letters. */
    @Test
    fun theOneLinerIsDrawnAsItShouldBe() {
        resize(Window(411, 891))
        val bare = drawPlaque(380f, null)
        val unit = bare.width / 100.0
        for (phrase in SPLASH_PHRASES) {
            val b = drawPlaque(380f, phrase)
            val fit = AuthPlaqueLayout.fit(measureSplash(phrase, serif))
            val font = (AuthPlaqueLayout.SPLASH_FONT * fit.scale * unit).toFloat()
            val letters = Mask(b.width, b.height) {
                it.translate(((AuthPlaqueLayout.ANCHOR_X + fit.dx) * unit).toFloat(), ((AuthPlaqueLayout.ANCHOR_Y + fit.dy) * unit).toFloat())
                it.rotate(-15f)
                val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG)
                paint.typeface = serif
                paint.textSize = font
                paint.textAlign = Paint.Align.CENTER
                paint.hinting = Paint.HINTING_OFF
                it.drawText(phrase, 0f, 0.349f * font, paint)
            }
            var ink = 0
            val halo = mutableListOf<Int>()
            for (y in 0 until b.height) for (x in 0 until b.width) {
                val c = b.getPixel(x, y)
                if (letters.inside(x, y)) {
                    ink++
                    assertTrue("$phrase at $x, $y: ${Integer.toHexString(c)}", off(c, BabPalette.FeltBase.toArgb()) <= 12)
                } else if (letters.away(x, y, 1)) {
                    assertTrue("$phrase: no ink at $x, $y", light(bare.getPixel(x, y)) - light(c) < 40)
                }
                // clear of the letters and of the light edge under them
                if (letters.away(x, y, 2) && !letters.away(x, y, 4) && light(bare.getPixel(x, y)) > 215) halo += light(c) - light(bare.getPixel(x, y))
            }
            assertTrue("$phrase: $ink", ink > 20)
            assertTrue("$phrase: the halo is ${halo.average()}", halo.size > 200 && halo.average() > 0.1)
        }
    }

    /** What the one-liner adds, edge to edge, as it plays in. */
    private fun playIn(bare: Bitmap, phrase: String): List<Int> {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent {
            BabTheme { Box(Modifier.fillMaxSize()) { AuthPlaque(AuthPageLayout(428f, 2000f), phrase = phrase) } }
        }
        val widths = (0 until 40).map {
            idle(20)
            val at = frame(logos(controller.get()).single())
            val b = picture(controller.get(), at)
            val xs = (0 until bare.width).filter { x -> (bare.height / 2 until bare.height).any { y -> light(bare.getPixel(x, y)) - light(b.getPixel(x, y)) > 60 } }
            if (xs.isEmpty()) 0 else xs.last() - xs.first()
        }
        close()
        return widths.filter { it > 0 }
    }

    @Test
    fun theOneLinerGrowsIntoItsPlaceOnce() {
        resize(Window(411, 891))
        val widths = playIn(drawPlaque(380f, null), SPLASH_PHRASES[0])
        assertTrue("$widths", widths.first() < 0.93 * widths.last())
        assertTrue("$widths", widths.zipWithNext().all { (a, b) -> b >= a - 1 } && widths.takeLast(15).toSet().size == 1)
    }

    /** The system's "remove animations". */
    @Test
    fun theOneLinerIsJustThereWithoutAnimations() {
        Settings.Global.putFloat(app.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 0f)
        resize(Window(411, 891))
        val widths = playIn(drawPlaque(380f, null), SPLASH_PHRASES[0])
        assertEquals("$widths", 1, widths.drop(2).toSet().size)
    }

    /** The screens show the drawn plaque: the sign-in with one of the lines, register with none. */
    @Test
    fun theSignInHasALineAndRegisterNone() {
        val w = Window(411, 891, bottom = 24)
        resize(w)
        val lines = SPLASH_PHRASES.map { drawPlaque(363f, it) }
        val bare = drawPlaque(363f, null)
        fun shown(screen: AppScreen): Bitmap {
            val activity = launch(screen, insets = barsOf(w))
            frames(20)
            return picture(activity, frame(logos(activity).single())).also { close() }
        }
        // off the corners, where the page shows
        fun same(a: Bitmap, b: Bitmap) = a.width == b.width && a.height == b.height &&
            (16 until a.height - 16).all { y -> (16 until a.width - 16).all { x -> off(a.getPixel(x, y), b.getPixel(x, y)) <= 3 } }
        val signIn = shown(AppScreen.SIGN_IN)
        assertEquals(1, lines.count { same(it, signIn) })
        assertFalse(same(bare, signIn))
        assertTrue(same(bare, shown(AppScreen.REGISTER)))
    }

    @Test
    fun theFontScaleDoesNotReachThePlaque() {
        resize(Window(411, 891))
        val one = drawPlaque(363f, SPLASH_PHRASES[14])
        resize(Window(411, 891), fontScale = 2f)
        val two = drawPlaque(363f, SPLASH_PHRASES[14])
        assertTrue(one.sameAs(two))
    }

    @Test
    fun everyPhraseFitsAsMeasuredInItsFont() {
        for (phrase in SPLASH_PHRASES) {
            val ink = measureSplash(phrase, serif)
            val fit = AuthPlaqueLayout.fit(ink)
            assertTrue("$phrase: $fit", AuthPlaqueLayout.fits(ink, fit))
            assertTrue("$phrase: $fit is readable", fit.scale >= 0.6)
        }
        // what it is for: the long ones do not fit as they are
        assertFalse(AuthPlaqueLayout.fits(measureSplash(SPLASH_PHRASES[14], serif), AuthPlaqueLayout.Fit(1.0, 0.0, 0.0)))
        // a short one stands where the owner put it
        assertEquals(AuthPlaqueLayout.Fit(1.0, 0.0, 0.0), AuthPlaqueLayout.fit(measureSplash("out of boolats!", serif)))
        // the sans is another width: the fit measures the font it is drawn in
        assertTrue(abs(measureSplash(SPLASH_PHRASES[14], serif).width - measureSplash(SPLASH_PHRASES[14], Typeface.SANS_SERIF).width) > 0.3)
    }

    /** The same, judged by the drawn letters: inside the inner rule, on the paper and not on the drawing. */
    @Test
    fun theDrawnPhrasesStayOnThePaper() {
        resize(Window(411, 891))
        val jokers = BitmapFactory.decodeStream(app.assets.open("images/logo-jokers.png"))
        for (width in listOf(160f, 232f, 312f, 380f)) {
            val bare = drawPlaque(width, null)
            val unit = bare.width / 100.0
            for (phrase in SPLASH_PHRASES) {
                val drawn = drawPlaque(width, phrase)
                var letters = 0
                for (y in 0 until bare.height) for (x in 0 until bare.width) {
                    if (light(bare.getPixel(x, y)) - light(drawn.getPixel(x, y)) < 60) continue
                    letters++
                    val where = "$phrase at $width: $x, $y"
                    val (u, v) = (x + 0.5) / unit to (y + 0.5) / unit
                    val rule = AuthPlaqueLayout.FOREST_INSET + 0.3
                    assertTrue("$where is inside the rule", u > rule && u < 100 - rule && v > rule && v < AuthPlaqueLayout.HEIGHT - rule)
                    assertTrue("$where is off the lettering", light(bare.getPixel(x, y)) > 120)
                    val j = AuthPlaqueLayout.JOKERS
                    if (u > j.left && u < j.right && v > j.top && v < j.bottom) {
                        val (jx, jy) = (u - j.left) / j.width * jokers.width to (v - j.top) / j.height * jokers.height
                        val alpha = jokers.getPixel(jx.toInt().coerceIn(0, jokers.width - 1), jy.toInt().coerceIn(0, jokers.height - 1)) ushr 24
                        assertTrue("$where is off the jokers", alpha < 128)
                    }
                }
                assertTrue("$phrase is drawn", letters > 20)
            }
        }
    }

    /** The suits are the text form: one faint green, never an emoji's colours. */
    @Test
    fun theCornerSuitsAreText() {
        resize(Window(411, 891))
        val b = drawPlaque(380f, null)
        val unit = b.width / 100.0
        val at = AuthPlaqueLayout.SUIT_AT * unit
        val corners = listOf(at to at, b.width - at to at, at to b.height - at, b.width - at to b.height - at)
        val suits = listOf(Suit.SPADES, Suit.HEARTS, Suit.DIAMONDS, Suit.CLUBS)
        for ((corner, suit) in corners.zip(suits)) {
            val (x, y) = corner
            val likeness = suits.associateWith { suitLikeness(b, x, y, unit, it) }
            assertEquals("$likeness", suit, likeness.maxBy { it.value }.key)
            assertTrue("$likeness", likeness.getValue(suit) > 0.75)
            val r = (1.5 * unit).toInt()
            val colors = (-r..r).flatMap { i -> (-r..r).map { k -> b.getPixel((x + i).toInt(), (y + k).toInt()) } }
            assertTrue("a suit at $x, $y", colors.any { light(it) < 195 })
            for (c in colors) {
                val (red, green, blue) = listOf(c shr 16 and 255, c shr 8 and 255, c and 255)
                assertTrue(Integer.toHexString(c), green >= blue - 3 && abs(red - green) < 45 && light(c) > 150)
            }
        }
    }

    /** How much of the ink at [cx], [cy] and of this suit, [AuthPlaqueLayout.SUIT_SIZE] big, is the same. */
    private fun suitLikeness(b: Bitmap, cx: Double, cy: Double, unit: Double, suit: Suit): Double {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.SERIF; textSize = 200f }
        val path = Path().also { paint.getTextPath(suit.textSymbol, 0, suit.textSymbol.length, 0f, 0f, it) }
        val box = RectF().also { path.computeBounds(it, true) }
        val scale = (AuthPlaqueLayout.SUIT_SIZE * unit / maxOf(box.width(), box.height())).toFloat()
        val mask = Mask(b.width, b.height) {
            it.translate(cx.toFloat(), cy.toFloat())
            it.scale(scale, scale)
            it.translate(-box.centerX(), -box.centerY())
            it.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG))
        }
        var both = 0
        var any = 0
        val r = (1.6 * unit).toInt()
        for (y in cy.toInt() - r..cy.toInt() + r) for (x in cx.toInt() - r..cx.toInt() + r) {
            val drawn = light(paperAt(x / unit, y / unit)) - light(b.getPixel(x, y)) > 25
            val wanted = mask[x, y] > 127
            if (drawn && wanted) both++
            if (drawn || wanted) any++
        }
        return both.toDouble() / any
    }

    private fun light(c: Int) = ((c shr 16 and 255) * 299 + (c shr 8 and 255) * 587 + (c and 255) * 114) / 1000
}
