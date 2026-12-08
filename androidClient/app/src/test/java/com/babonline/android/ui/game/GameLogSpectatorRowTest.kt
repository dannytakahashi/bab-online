package com.babonline.android.ui.game

import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.view.inspector.WindowInspector
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import com.babonline.android.BabApplication
import com.babonline.android.model.GameMode
import com.babonline.android.model.LogFaultInfo
import com.babonline.android.model.SeatInfo
import com.babonline.android.model.TableLogEntry
import com.babonline.android.model.TableState
import com.babonline.android.network.ServerConfig
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
import kotlin.math.roundToInt

/**
 * A spectator's line in the table's game log (owner 2026-12-07: spectator chat is hard to notice):
 * the fault/help/tutorial chrome in the spectator green, the badge's eye, read as "name, watching: message",
 * and the chat row's long-press menu kept.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = BabApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class GameLogSpectatorRowTest {
    private val app get() = RuntimeEnvironment.getApplication() as BabApplication
    private var launched: ActivityController<ComponentActivity>? = null

    @Before
    fun neverConnect() {
        ServerConfig.overrideUrl = "http://127.0.0.1:9"
        ReflectionHelpers.setField(app, "connectedOnce", true)
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
    }

    @After
    fun close() {
        launched?.get()?.let { it.setContentView(View(it)) }
        frames(5)
        launched?.pause()?.stop()?.destroy()
        launched = null
    }

    private fun idle(ms: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))

    private fun frames(n: Int = 10) = repeat(n) { idle(40) }

    private val table = TableState(
        gameId = "g-log",
        mode = GameMode.CLASSIC,
        viewerRole = "seat",
        myPosition = 1,
        seats = mapOf(
            1 to SeatInfo(1, "ann", ownerUsername = "ann"),
            2 to SeatInfo(2, "bob", ownerUsername = "bob"),
            3 to SeatInfo(3, "cat", ownerUsername = "cat"),
            4 to SeatInfo(4, "dan", ownerUsername = "dan"),
        ),
        log = listOf(
            TableLogEntry(id = 1, message = "bob was set (bid 3, took 1)", fault = LogFaultInfo(position = 2, bid = 3, took = 1)),
            TableLogEntry(id = 2, message = "nice lead", type = "chat", username = "ann", position = 1),
            TableLogEntry(id = 3, message = "go bob", type = "chat", username = "zed", isSpectator = true),
            // a seat owner watching (lazy): the server sends isSpectator with no position
            TableLogEntry(id = 4, message = "back soon", type = "chat", username = "cat", isSpectator = true),
        ),
    )

    private var inspected: String? = null

    private fun show(): ComponentActivity {
        RuntimeEnvironment.setQualifiers("w411dp-h891dp-port-xhdpi")
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent {
            BabTheme {
                Box(Modifier.fillMaxSize()) {
                    GameLogPanel(
                        table = table,
                        blockedUsers = emptySet(),
                        myUsername = "ann",
                        soundEnabled = true,
                        showCloseButton = false,
                        onToggleSound = {},
                        onClose = {},
                        onSendChat = {},
                        onInspectUser = { inspected = it },
                        onReportUser = { _, _ -> },
                        onBlockUser = {},
                    )
                }
            }
        }
        frames()
        return controller.get()
    }

    private fun roots(activity: ComponentActivity): List<RootForTest> {
        fun find(v: View): List<RootForTest> = when {
            v is RootForTest -> listOf(v)
            v is ViewGroup -> (0 until v.childCount).flatMap { find(v.getChildAt(it)) }
            else -> emptyList()
        }
        // The long-press menu is a popup with a window of its own.
        return (listOf(activity.window.decorView) + WindowInspector.getGlobalWindowViews()).distinct().flatMap(::find)
            .onEach { it.measureAndLayoutForTest() }
    }

    private fun all(n: SemanticsNode): List<SemanticsNode> = listOf(n) + n.children.flatMap { all(it) }

    /** What TalkBack sees: merged nodes. */
    private fun merged(activity: ComponentActivity) = roots(activity).flatMap { all(it.semanticsOwner.rootSemanticsNode) }

    private fun unmerged(activity: ComponentActivity) = roots(activity).flatMap { all(it.semanticsOwner.unmergedRootSemanticsNode) }

    private fun spectatorRows(activity: ComponentActivity) =
        merged(activity).filter { it.config.getOrNull(SemanticsProperties.TestTag) == "logSpectatorRow" }

    private fun texts(activity: ComponentActivity) =
        unmerged(activity).flatMap { it.config.getOrNull(SemanticsProperties.Text).orEmpty() }.map { it.text }

    @Test
    fun aSpectatorsLineIsOneRowReadAsWatching() {
        val activity = show()
        val rows = spectatorRows(activity)
        assertEquals(
            listOf(listOf("zed, watching: go bob"), listOf("cat, watching: back soon")),
            rows.map { it.config[SemanticsProperties.ContentDescription] },
        )
        rows.forEach { row ->
            // the eye is decorative and the visible text is not read a second time
            assertNull(row.config.getOrNull(SemanticsProperties.Text))
            assertTrue("long press kept", SemanticsActions.OnLongClick in row.config)
        }
        // a seated player's chat and the fault row are as before
        assertTrue(texts(activity).toString(), "ann: " in texts(activity) && "nice lead" in texts(activity))
        assertTrue(texts(activity).toString(), "bob was set (bid 3, took 1)" in texts(activity))
        assertTrue("go bob" !in texts(activity))
    }

    @Test
    fun theLongPressMenuStillOpensTheSpectatorsProfile() {
        val activity = show()
        spectatorRows(activity).first().config[SemanticsActions.OnLongClick].action!!.invoke()
        frames()
        assertTrue(texts(activity).toString(), texts(activity).containsAll(listOf("View Profile", "Report", "Block")))
        var node: SemanticsNode? = unmerged(activity).first { n ->
            n.config.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text == "View Profile" }
        }
        while (node != null && SemanticsActions.OnClick !in node.config) node = node.parent
        node!!.config[SemanticsActions.OnClick].action!!.invoke()
        frames()
        assertEquals("zed", inspected)
    }

    private fun channels(c: Int) = listOf(c shr 16 and 255, c shr 8 and 255, c and 255)

    private fun off(a: Int, b: Int) = channels(a).zip(channels(b)).maxOf { (p, q) -> abs(p - q) }

    private fun mix(base: Color, top: Color, alpha: Float): Int {
        val (r, g, b) = channels(base.toArgb()).zip(channels(top.toArgb())) { p, q -> (p + (q - p) * alpha).roundToInt() }
        return android.graphics.Color.rgb(r, g, b)
    }

    @Test
    fun theRowWearsTheSpectatorGreenAndTheMessageIsPlain() {
        val activity = show()
        val row = spectatorRows(activity).first()
        val root = activity.window.decorView
        val picture = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also { root.draw(Canvas(it)) }
        val origin = IntArray(2)
        (root.findViewById<ViewGroup>(android.R.id.content).getChildAt(0)).getLocationInWindow(origin)
        val left = origin[0] + row.positionInRoot.x.roundToInt()
        val top = origin[1] + row.positionInRoot.y.roundToInt()
        val w = row.size.width
        val h = row.size.height
        val px = app.resources.displayMetrics.density
        val green = BabPalette.Success.toArgb()

        // the ground: the green at 0.12 on the panel, the full row width
        val ground = mix(BabPalette.Surface1, BabPalette.Success, 0.12f)
        assertTrue("ground near the end", off(picture.getPixel(left + w - (4 * px).roundToInt(), top + h / 2), ground) <= 3)
        // the 3 dp bar at the leading edge (8 dp padding, then the bar)
        val bar = picture.getPixel(left + (9.5f * px).roundToInt(), top + h / 2)
        assertTrue("bar ${Integer.toHexString(bar)}", off(bar, green) <= 3)

        // the name and the eye are green, the message is the primary text colour
        var greenInk = 0
        var plainInk = 0
        for (y in top until top + h) for (x in left + (14 * px).roundToInt() until left + w) {
            val c = picture.getPixel(x, y)
            if (off(c, green) <= 12) greenInk++
            if (off(c, BabPalette.TextPrimary.toArgb()) <= 12) plainInk++
        }
        assertTrue("green ink $greenInk", greenInk > 10)
        assertTrue("plain ink $plainInk", plainInk > 10)
    }
}
