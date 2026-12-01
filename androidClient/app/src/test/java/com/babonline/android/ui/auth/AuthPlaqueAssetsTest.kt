package com.babonline.android.ui.auth

import androidx.compose.ui.graphics.Color
import com.babonline.android.theme.BabPalette
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/** The plaque's drawing is the web's: the jokers byte for byte, the lettering path for path, the same colours. */
class AuthPlaqueAssetsTest {
    private val repo = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "client/assets/logo-letters.svg").exists() }
    private val main = File(repo, "androidClient/app/src/main")

    @Test
    fun theJokersAreTheWebsFile() {
        assertArrayEquals(
            File(repo, "client/assets/logo-jokers.png").readBytes(),
            File(main, "assets/images/logo-jokers.png").readBytes(),
        )
    }

    private fun root(file: File): Element = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file).documentElement

    private fun paths(root: Element): List<Element> =
        root.getElementsByTagName("path").let { all -> (0 until all.length).map { all.item(it) as Element } }

    @Test
    fun theLetteringIsTheWebsVector() {
        val svg = root(File(repo, "client/assets/logo-letters.svg"))
        val vector = root(File(main, "res/drawable/logo_letters.xml"))
        val (_, _, w, h) = svg.getAttribute("viewBox").split(" ")
        assertEquals(w, vector.getAttribute("android:viewportWidth"))
        assertEquals(h, vector.getAttribute("android:viewportHeight"))
        assertEquals("${w}dp", vector.getAttribute("android:width"))
        assertEquals("${h}dp", vector.getAttribute("android:height"))
        assertEquals(2, paths(svg).size)
        assertEquals(
            paths(svg).map { listOf((it.parentNode as Element).getAttribute("id"), it.getAttribute("fill"), it.getAttribute("fill-rule").lowercase(), it.getAttribute("d")) },
            paths(vector).map { listOf(it.getAttribute("android:name"), it.getAttribute("android:fillColor"), it.getAttribute("android:fillType").lowercase(), it.getAttribute("android:pathData")) },
        )
        // nothing else shapes it: no groups, no other attributes
        assertEquals(0, vector.getElementsByTagName("group").length)
        paths(vector).forEach { assertEquals(4, it.attributes.length) }
    }

    @Test
    fun theColoursAreTheTokens() {
        val tokens = JSONObject(File(repo, "client/tokens/tokens.json").readText())
        val color = if (tokens.has("color")) tokens.getJSONObject("color") else tokens
        fun token(group: String, name: String) =
            Color(0xFF000000L or color.getJSONObject(group).getString(name).removePrefix("#").toLong(16))
        assertEquals(token("plaque", "paper"), BabPalette.PlaquePaper)
        assertEquals(token("plaque", "edge"), BabPalette.PlaqueEdge)
        assertEquals(token("plaque", "rule"), BabPalette.PlaqueRule)
        assertEquals(token("card", "backPaper"), BabPalette.CardBackPaper)
        assertEquals(token("felt", "base"), BabPalette.FeltBase)
    }
}
