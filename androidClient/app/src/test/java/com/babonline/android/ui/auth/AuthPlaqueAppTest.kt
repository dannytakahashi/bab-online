package com.babonline.android.ui.auth

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Typeface
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import com.babonline.android.BabApplication
import com.babonline.android.MainActivity
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.AppScreen
import com.babonline.android.theme.BabTheme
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
import java.time.Duration
import kotlin.math.abs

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

            // the keyboard resizes nothing
            apply(activity, barsOf(w, ime = 220))
            assertEquals(name, frame(logo).size, frame(logos(activity).single()).size)
            checkReachable("$name, keyboard", activity, w, below = 220, screen)
            apply(activity, barsOf(w))
            checkReachable(name, activity, w, below = w.bottom, screen)
            close()
        }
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
        val last = frame(text(activity, if (screen == AppScreen.SIGN_IN) "Create Account" else "Back to Sign In"))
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

    /** [area] in every frame of the splash. Its delays are the wall clock's, its animations the test's. */
    private fun splashFrames(activity: ComponentActivity, w: Window, area: Rect): List<Bitmap> {
        val out = mutableListOf<Bitmap>()
        val end = System.nanoTime() + 20_000_000_000
        while (splashUp(activity, w) && System.nanoTime() < end) {
            out += picture(activity, area)
            Thread.sleep(5)
            idle(60)
        }
        return out
    }

    /** Register has no one-liner, so its plaque is the splash's pixel for pixel, also while it fades. */
    @Test
    fun theSplashSettlesThePlaqueWhereTheSignInShowsIt() {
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
            // the fade is five of these frames
            assertTrue("$w: ${splash.size}", splash.size > 8)
            splash.takeLast(7).forEachIndexed { i, b -> assertSame("$w frame $i of the last 7", b, page) }
            assertFalse("it was not there from the start", splash.first().sameAs(page))
            close()

            // a restored session: the same splash, though no sign-in is under it
            val restored = launch(AppScreen.MAIN_ROOM, skipSplash = false, insets = barsOf(w))
            val over2 = splashFrames(restored, w, plaque)
            assertSame("$w signed in", over2[over2.size - 7], page)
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
        for ((x, y) in listOf(at to at, b.width - at to at, at to b.height - at, b.width - at to b.height - at)) {
            val r = (1.5 * unit).toInt()
            val colors = (-r..r).flatMap { i -> (-r..r).map { k -> b.getPixel((x + i).toInt(), (y + k).toInt()) } }
            assertTrue("a suit at $x, $y", colors.any { light(it) < 195 })
            for (c in colors) {
                val (red, green, blue) = listOf(c shr 16 and 255, c shr 8 and 255, c and 255)
                assertTrue(Integer.toHexString(c), green >= blue - 3 && abs(red - green) < 45 && light(c) > 150)
            }
        }
    }

    private fun light(c: Int) = ((c shr 16 and 255) * 299 + (c shr 8 and 255) * 587 + (c and 255) * 114) / 1000
}
