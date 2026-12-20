package com.babonline.android.ui.profile

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import com.babonline.android.BabApplication
import com.babonline.android.model.GameHistory
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.GameHistoryListPhase
import com.babonline.android.store.GameHistoryUiState
import com.babonline.android.theme.BabTheme
import org.json.JSONArray
import org.json.JSONObject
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

/** The coach on Game History's game and hand pages. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = BabApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class GameHistoryCoachUiTest {
    private val app get() = RuntimeEnvironment.getApplication() as BabApplication
    private var launched: ActivityController<ComponentActivity>? = null

    private val intro = "Your costliest choices, and what the Mary bot would do. " +
        "The percentage is how much each one lowered your team's chance to win."
    private val none = "None of your choices cost much in this game."
    private val footer = "Only you can see this."
    private val ledSpoken = "Hand of 2, trick 1. You led the jack of hearts. The Mary bot leads the 2 of spades. " +
        "It lowered your team's chance to win by 23 percent."
    private val bidSpoken = "Hand of 1, bid. You bid 0. The Mary bot bids a bore. " +
        "It lowered your team's chance to win by 4 percent."

    @Before
    fun setUp() {
        ServerConfig.overrideUrl = "http://127.0.0.1:9"
        ReflectionHelpers.setField(app, "connectedOnce", true)
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
    }

    @After
    fun tearDown() {
        launched?.get()?.let { it.setContentView(View(it)) }
        frames(5)
        launched?.pause()?.stop()?.destroy()
        launched = null
    }

    private fun roots(v: View): List<RootForTest> = buildList {
        if (v is RootForTest) add(v)
        if (v is ViewGroup) for (i in 0 until v.childCount) addAll(roots(v.getChildAt(i)))
    }

    private fun pageRoots() = launched?.get()?.window?.decorView?.let(::roots).orEmpty()

    private fun frames(n: Int = 10) {
        repeat(n) {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(40))
            pageRoots().forEach { it.measureAndLayoutForTest() }
        }
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun nodes(): List<SemanticsNode> {
        fun walk(n: SemanticsNode): List<SemanticsNode> = listOf(n) + n.children.flatMap(::walk)
        return pageRoots().flatMap { walk(it.semanticsOwner.unmergedRootSemanticsNode) }
    }

    private fun byText(text: String) =
        nodes().filter { n -> n.config.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text == text } }

    private fun bySpoken(spoken: String) =
        nodes().single { it.config.getOrNull(SemanticsProperties.ContentDescription) == listOf(spoken) }

    private fun press(node: SemanticsNode) {
        var n: SemanticsNode? = node
        while (n != null && SemanticsActions.OnClick !in n.config) n = n.parent
        n!!.config[SemanticsActions.OnClick].action!!.invoke()
        frames()
    }

    private fun card(suit: String, rank: String) = JSONObject().put("suit", suit).put("rank", rank)

    private fun detail(coach: JSONArray?): GameHistory.Detail {
        fun trick(vararg cards: JSONObject) =
            JSONObject().put("lead", 1).put("winner", 1).put("cards", JSONArray(cards.toList()))

        fun row(no: Int, size: Int, took: Int) = JSONObject()
            .put("handNo", no).put("handSize", size).put("trump", card("clubs", "K")).put("dealer", 4)
            .put("bids", JSONArray(listOf("0", "1", "0", "0")))
            .put("took", JSONArray(listOf(took, 0, 0, 0)))
            .put("points", JSONArray(listOf(took, -10)))
            .put("scores", JSONArray(listOf(took, -10 * no)))

        val jacks = trick(card("hearts", "J"), card("hearts", "3"), card("hearts", "4"), card("hearts", "5"))
        val spades = trick(card("spades", "9"), card("spades", "3"), card("spades", "4"), card("spades", "5"))
        return GameHistory.parseDetail(
            JSONObject()
                .put("gameId", "g1").put("completedAt", 1764244800000L)
                .put("names", JSONArray(listOf("Ann", "Bo", "Cy", "Dan")))
                .put("position", 1).put("scores", JSONArray(listOf(1, -20)))
                .put("scorecard", JSONArray(listOf(row(1, 2, 2), row(2, 1, 1))))
                .put(
                    "hands",
                    JSONArray(
                        listOf(
                            JSONObject().put("handNo", 1).put("tricks", JSONArray(listOf(jacks, spades))),
                            JSONObject().put("handNo", 2).put("tricks", JSONArray(listOf(spades))),
                        ),
                    ),
                )
                .apply { if (coach != null) put("coach", coach) },
        )!!
    }

    private fun openGame(coach: JSONArray?) {
        RuntimeEnvironment.setQualifiers("w360dp-h1000dp-port-xhdpi")
        val detail = detail(coach)
        val state = GameHistoryUiState(
            isOpen = true,
            phase = GameHistoryListPhase.Loaded,
            games = listOf(detail.game),
            details = mapOf("g1" to detail),
        )
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent {
            BabTheme { GameHistorySheet(state, {}, {}, {}, {}, {}) }
        }
        frames(15)
        press(byText("with Cy \u00B7 vs Bo & Dan").single())
    }

    @Test
    fun theGamePageListsTheMovesAndARowOpensItsHand() {
        openGame(
            JSONArray()
                .put(JSONObject().put("handNo", 1).put("cost", 23).put("trick", 1).put("card", card("spades", "2")))
                .put(JSONObject().put("handNo", 2).put("cost", 4).put("bid", "B")),
        )
        assertTrue(SemanticsProperties.Heading in byText("Coach").single().config)
        assertEquals(1, byText(intro).size)
        assertEquals(1, byText(footer).size)

        val led = bySpoken(ledSpoken)
        val bid = bySpoken(bidSpoken)
        assertTrue("the order sent", led.boundsInRoot.bottom <= bid.boundsInRoot.top)
        val min = 48 * app.resources.displayMetrics.density
        listOf(led, bid).forEach {
            assertEquals(Role.Button, it.config[SemanticsProperties.Role])
            assertTrue("a full touch target", it.size.height >= min)
        }

        press(bid)
        assertEquals(1, byText("Hand 2 of 2").size)
        // The hand page has that hand's move only, not a button, with no intro or footer
        assertEquals(1, byText("Coach").size)
        assertFalse(SemanticsActions.OnClick in bySpoken(bidSpoken).config)
        assertTrue(byText(intro).isEmpty() && byText(footer).isEmpty())
        assertTrue(nodes().none { it.config.getOrNull(SemanticsProperties.ContentDescription) == listOf(ledSpoken) })
    }

    @Test
    fun anEmptyCoachSaysNothingCostMuch() {
        openGame(JSONArray())
        assertEquals(listOf(1, 1, 1), listOf("Coach", none, footer).map { byText(it).size })
        assertTrue(byText(intro).isEmpty())

        press(nodes().single { it.config.getOrNull(SemanticsProperties.TestTag) == "scorecard_row_1" })
        assertEquals(1, byText("Hand 1 of 2").size)
        assertTrue(byText("Coach").isEmpty())
    }

    @Test
    fun noCoachShowsNothing() {
        openGame(null)
        assertEquals(1, byText("Tap a hand to see every trick.").size)
        assertTrue(listOf("Coach", none, footer).all { byText(it).isEmpty() })
    }
}
