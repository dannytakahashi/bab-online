package com.babonline.android.ui.auth

import com.babonline.android.ui.auth.AuthPlaqueLayout.Fit
import com.babonline.android.ui.auth.AuthPlaqueLayout.Ink
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The plaque's geometry and its one-liner's fit, against the web's. */
class AuthPlaqueLayoutTest {
    private val repo = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "client/styles/screens.css").exists() }
    private val css = File(repo, "client/styles/screens.css").readText()
    private val js = File(repo, "client/src/ui/screens/splashFit.js").readText()

    private fun rule(selector: String) =
        Regex("(?m)^" + Regex.escape(selector) + " \\{([^}]*)}").find(css)!!.groupValues[1]

    private fun number(source: String, pattern: String) = Regex(pattern).find(source)!!.groupValues[1].toDouble()

    private fun box(name: String) = Regex("$name = Object.freeze\\(\\[([^\\]]*)]").find(js)!!.groupValues[1]
        .split(",").map { it.trim().toDouble() }.let { (l, t, r, b) -> AuthPlaqueLayout.Box(l, t, r, b) }

    @Test
    fun theProportionsAreTheWebs() {
        val art = rule(".auth-plaque__art")
        assertEquals(number(art, "left: ([\\d.]+)cqw"), AuthPlaqueLayout.FRAME.left, 1e-9)
        assertEquals(number(art, "top: ([\\d.]+)cqw"), AuthPlaqueLayout.FRAME.top, 1e-9)
        assertEquals(number(art, "width: ([\\d.]+)cqw"), AuthPlaqueLayout.FRAME.width, 1e-9)
        assertEquals(723.0 / 337, AuthPlaqueLayout.FRAME.width / AuthPlaqueLayout.FRAME.height, 1e-9)
        assertEquals(number(rule(".auth-plaque__card"), "height: ([\\d.]+)cqw"), AuthPlaqueLayout.HEIGHT, 0.01)
        assertEquals(number(rule(".auth-plaque__card"), "border-radius: ([\\d.]+)cqw"), AuthPlaqueLayout.CORNER, 1e-9)

        val letters = rule(".auth-plaque__letters")
        val frame = AuthPlaqueLayout.FRAME
        assertEquals(frame.left + number(letters, "left: ([\\d.]+)%") * frame.width / 100, AuthPlaqueLayout.LETTERS.left, 1e-9)
        assertEquals(frame.top + number(letters, "top: ([\\d.]+)%") * frame.height / 100, AuthPlaqueLayout.LETTERS.top, 1e-9)
        assertEquals(number(letters, "width: ([\\d.]+)%") * frame.width / 100, AuthPlaqueLayout.LETTERS.width, 1e-9)
        assertEquals(frame.right, AuthPlaqueLayout.JOKERS.right, 1e-9)
        assertEquals(frame.height, AuthPlaqueLayout.JOKERS.height, 1e-9)
        assertEquals(566.0 / 674, AuthPlaqueLayout.JOKERS.width / AuthPlaqueLayout.JOKERS.height, 1e-9)

        val after = Regex("(?m)^\\.auth-plaque__card::after \\{\\s*inset: ([^}]*)}").find(css)!!.value
        assertEquals(number(css.substringAfter(".auth-plaque__card::before"), "inset: ([\\d.]+)cqw"), AuthPlaqueLayout.GOLD_INSET, 1e-9)
        assertEquals(number(css.substringAfter(".auth-plaque__card::before"), "border-radius: ([\\d.]+)cqw"), AuthPlaqueLayout.GOLD_CORNER, 1e-9)
        assertEquals(number(after, "inset: ([\\d.]+)cqw"), AuthPlaqueLayout.FOREST_INSET, 1e-9)
        assertEquals(number(after, "border-radius: ([\\d.]+)cqw"), AuthPlaqueLayout.FOREST_CORNER, 1e-9)
    }

    @Test
    fun theOneLinersPlaceIsTheWebs() {
        val splash = rule(".auth-splash")
        assertEquals(number(splash, "left: calc\\(([\\d.]+)cqw"), AuthPlaqueLayout.ANCHOR_X, 0.01)
        assertEquals(number(splash, "top: calc\\(([\\d.]+)cqw"), AuthPlaqueLayout.ANCHOR_Y, 0.01)
        assertEquals(number(splash, "font-size: calc\\(([\\d.]+)cqw"), AuthPlaqueLayout.SPLASH_FONT, 0.001)
        assertEquals(number(js, "SPLASH_ANGLE = (-?[\\d.]+)"), AuthPlaqueLayout.SPLASH_ANGLE, 0.0)
        assertEquals(box("ONLINE_EDITION"), AuthPlaqueLayout.ONLINE_EDITION)
        assertEquals(box("JOKER_TIP"), AuthPlaqueLayout.JOKER_TIP)
        assertEquals(number(js, "INSET = ([\\d.]+)"), AuthPlaqueLayout.INNER.left, 1e-9)
    }

    /** With the web's line box it is the web's fit: numbers from its fitSplash. */
    @Test
    fun theFitIsTheWebs() {
        WEB_FITS.forEach { (ems, fit) -> assertEquals("$ems", fit, AuthPlaqueLayout.fit(Ink(ems, 0.475, 0.475))) }
    }

    @Test
    fun everyWidthFitsAndOnlyAsSmallAsItMust() {
        var last = 1.0
        for (tenth in 5..330) {
            val ink = Ink(tenth / 10.0, 0.42, 0.6)
            val fit = AuthPlaqueLayout.fit(ink)
            assertTrue("$ink $fit", AuthPlaqueLayout.fits(ink, fit))
            assertTrue("$ink $fit", fit.scale <= last && fit.dx in -8.0..0.0 && fit.dy in -1.5..1.5)
            last = fit.scale
        }
        assertEquals(Fit(1.0, 0.0, 0.0), AuthPlaqueLayout.fit(Ink(7.0, 0.42, 0.6)))
        assertFalse(AuthPlaqueLayout.fits(Ink(17.0, 0.42, 0.6), Fit(1.0, 0.0, 0.0)))
    }

    @Test
    fun thePlaqueIsAsWideAsTheCardOrAThirdOfAShortPage() {
        fun page(w: Int, h: Int) = AuthPageLayout(w.toFloat(), h.toFloat())
        assertEquals(312f, page(360, 568).plaqueWidth, 0.01f)
        assertEquals(363f, page(411, 843).plaqueWidth, 0.01f)
        assertEquals(380f, page(600, 928).plaqueWidth, 0.01f)
        assertEquals(380f, page(1280, 728).plaqueWidth, 0.01f)
        // the room around it
        listOf(page(411, 843) to listOf(44f, 28f, 32f), page(360, 568) to listOf(16f, 16f, 16f), page(592, 336) to listOf(8f, 8f, 8f))
            .forEach { (p, room) -> assertEquals("$p", room, listOf(p.top, p.gap, p.bottom)) }
        for (p in listOf(page(592, 336), page(803, 387), page(411, 368))) {
            assertEquals(p.height / 3, p.plaqueHeight, 0.01f)
            assertTrue(p.plaqueWidth < p.width - 2 * p.margin)
            assertEquals(8f, p.top, 0f)
        }
        // scaled as a whole, and never wider than the page
        for (w in 60..1400 step 20) for (h in 100..1400 step 20) {
            val p = page(w, h)
            assertEquals(AuthPlaqueLayout.ASPECT.toFloat(), if (p.plaqueWidth > 0) p.plaqueWidth / p.plaqueHeight else AuthPlaqueLayout.ASPECT.toFloat(), 0.001f)
            assertTrue(p.plaqueWidth <= w - 2 * p.margin && p.plaqueWidth <= AuthPageLayout.CARD_MAX)
        }
    }

    private companion object {
        val WEB_FITS: List<Pair<Double, Fit>> = listOf(
            5.0 to Fit(1.0, 0.0, 0.0),
            8.0 to Fit(1.0, 0.0, 0.0),
            9.0 to Fit(1.0, 0.0, 0.0),
            10.0 to Fit(0.99, -0.25, -0.5),
            11.0 to Fit(0.92, -0.75, -0.5),
            12.5 to Fit(0.83, -1.25, -0.5),
            14.0 to Fit(0.76, -1.75, -0.5),
            16.0 to Fit(0.68, -2.25, -0.5),
            17.5 to Fit(0.63, -2.5, -0.5),
            19.0 to Fit(0.59, -3.0, -0.5),
        )
    }
}
