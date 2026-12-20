package com.babonline.android.ui.profile

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.view.inspector.WindowInspector
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import com.babonline.android.BabApplication
import com.babonline.android.model.LeaderboardColumn
import com.babonline.android.model.LeaderboardRow
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.ProfileUiState
import com.babonline.android.theme.BabTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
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

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = BabApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class LeaderboardRatingUiTest {
    private val app get() = RuntimeEnvironment.getApplication() as BabApplication
    private var launched: ActivityController<ComponentActivity>? = null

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

    private fun frames(n: Int = 10) {
        repeat(n) {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(40))
            launched?.get()?.window?.decorView?.let { decor ->
                fun layoutRoots(v: View) {
                    if (v is RootForTest) v.measureAndLayoutForTest()
                    if (v is ViewGroup) {
                        for (i in 0 until v.childCount) layoutRoots(v.getChildAt(i))
                    }
                }
                layoutRoots(decor)
            }
        }
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun showNarrow(content: @Composable () -> Unit): ComponentActivity {
        RuntimeEnvironment.setQualifiers("w360dp-h1200dp-port-xhdpi")
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent { BabTheme { content() } }
        frames(15)
        return controller.get()
    }

    private fun allUnmergedNodes(activity: ComponentActivity): List<SemanticsNode> {
        val roots = mutableListOf<RootForTest>()
        fun collect(v: View) {
            if (v is RootForTest) roots.add(v)
            if (v is ViewGroup) {
                for (i in 0 until v.childCount) collect(v.getChildAt(i))
            }
        }
        val windows = runCatching { WindowInspector.getGlobalWindowViews() }.getOrElse { emptyList() }
        if (windows.isNotEmpty()) windows.forEach(::collect)
        else collect(activity.window.decorView)

        val out = mutableListOf<SemanticsNode>()
        fun walk(n: SemanticsNode) {
            out.add(n)
            n.children.forEach(::walk)
        }
        roots.forEach { walk(it.semanticsOwner.unmergedRootSemanticsNode) }
        return out
    }

    private fun tagged(activity: ComponentActivity, tag: String): SemanticsNode? =
        allUnmergedNodes(activity).firstOrNull { it.config.getOrNull(SemanticsProperties.TestTag) == tag }

    private fun byText(activity: ComponentActivity, exact: String): List<SemanticsNode> =
        allUnmergedNodes(activity).filter { n ->
            n.config.getOrNull(SemanticsProperties.Text)?.any { it.text == exact } == true
        }

    @Test
    fun narrowPhoneLeaderboardShowsRatingInSortMenuExpandedCellTalkBackAndNote() {
        val rows = listOf(
            LeaderboardRow(
                username = "maple",
                gamesPlayed = 48,
                winRate = 64.5,
                pointsPerGame = 368.0,
                bidsPerGame = 35.1,
                tricksPerBid = 1.04,
                setRate = 11.2,
                drag = 14.0,
                avgHsi = 103.5,
                rating = 1464,
                ratingError = 41,
                ratingGames = 48,
            ),
            LeaderboardRow(
                username = "cedar",
                gamesPlayed = 22,
                winRate = 55.0,
                pointsPerGame = 320.0,
                ratingGames = 22,
            ),
            LeaderboardRow(
                username = "birch",
                gamesPlayed = 4,
                winRate = 50.0,
                pointsPerGame = 290.0,
            ),
            LeaderboardRow(
                username = "Population",
                isPopulation = true,
                gamesPlayed = 120,
                winRate = 50.0,
                pointsPerGame = 310.0,
            ),
        )
        val activity = showNarrow {
            StatsSheetContent(
                profileState = ProfileUiState(leaderboard = rows),
                myUsername = "maple",
                onSelectScope = {},
                onRefresh = {},
                onInspectUser = {},
                onDismiss = {},
                modifier = Modifier.fillMaxSize().padding(horizontal = 14.dp),
            )
        }

        // Opens on Win % by default
        assertTrue(byText(activity, "Sort: Win %").isNotEmpty())

        // Rating note sits under the rows
        val noteNode = tagged(activity, "leaderboardRatingNote")
        assertNotNull(noteNode)
        val noteText = noteNode!!.config.getOrNull(SemanticsProperties.Text)?.joinToString(" ") { it.text }
        assertEquals(LeaderboardColumn.RATING_NOTE, noteText)

        // Open Sort menu and pick Rating
        val sortBtn = tagged(activity, "leaderboardSortButton")!!
        sortBtn.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)
        val ratingMenuItem = byText(activity, "Rating").firstOrNull()
        assertNotNull("Expected Rating in Sort menu", ratingMenuItem)
        // Clickable ancestor in DropdownMenuItem
        var clickable: SemanticsNode? = ratingMenuItem
        while (clickable != null && SemanticsActions.OnClick !in clickable.config) {
            clickable = clickable.parent
        }
        assertNotNull(clickable)
        clickable!!.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)

        assertTrue(byText(activity, "Sort: Rating").isNotEmpty())

        // Row values expose exact TalkBack descriptions when sorted by Rating
        val mapleRowVal = tagged(activity, "leaderboardRowValue_false_maple")!!
        assertEquals(
            listOf("Rating 1464, plus or minus 41"),
            mapleRowVal.config.getOrNull(SemanticsProperties.ContentDescription),
        )
        val cedarRowVal = tagged(activity, "leaderboardRowValue_false_cedar")!!
        assertEquals(
            listOf("8 more games until a first rating"),
            cedarRowVal.config.getOrNull(SemanticsProperties.ContentDescription),
        )
        val birchRowVal = tagged(activity, "leaderboardRowValue_false_birch")!!
        assertEquals(
            listOf("No rating"),
            birchRowVal.config.getOrNull(SemanticsProperties.ContentDescription),
        )
        val popRowVal = tagged(activity, "leaderboardRowValue_true_Population")!!
        assertEquals(
            listOf("No rating"),
            popRowVal.config.getOrNull(SemanticsProperties.ContentDescription),
        )

        // The line under a name wraps beside a wide rating: its win % is never cut off
        val details = byText(activity, "48 games \u00B7 368.0 pts/g \u00B7 64.5% win").single()
        val layouts = mutableListOf<TextLayoutResult>()
        details.config[SemanticsActions.GetTextLayoutResult].action!!.invoke(layouts)
        val layout = layouts.single()
        assertTrue("the whole line is shown", (0 until layout.lineCount).none { layout.isLineEllipsized(it) })

        // Expand maple's row and verify expanded Rating cell sits next to Win % on one line with TalkBack
        val mapleRow = tagged(activity, "leaderboardRow_false_maple")!!
        mapleRow.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)

        val ratingCell = tagged(activity, "leaderboardRatingCell_false_maple")
        assertNotNull("Expected Rating cell in expanded row", ratingCell)
        assertEquals(
            listOf("Rating 1464, plus or minus 41"),
            ratingCell!!.config.getOrNull(SemanticsProperties.ContentDescription),
        )
        val winPctLabel = byText(activity, "Win %").firstOrNull()
        assertNotNull("Expected Win % cell in expanded row", winPctLabel)
        val density = activity.resources.displayMetrics.density
        val ratingWidthDp = ratingCell.boundsInRoot.width / density
        // Same horizontal row as Win % and right next to it (at 360dp, each 1/3 cell is ~100dp wide)
        assertTrue(
            "Rating cell should be >= 90dp wide on 360dp phone (got ${ratingWidthDp}dp, density=$density, rating=${ratingCell.boundsInRoot}, winPct=${winPctLabel!!.boundsInRoot}, row=${tagged(activity, "leaderboardRow_false_maple")!!.boundsInRoot}, val=${mapleRowVal.boundsInRoot})",
            ratingWidthDp >= 90f,
        )
        assertTrue(
            "Rating cell should sit to the right of Win % on the same row",
            ratingCell.boundsInRoot.left >= winPctLabel!!.boundsInRoot.right,
        )

        // What the rating means, under the stats
        val explained = tagged(activity, "leaderboardRatingExplained_false_maple")
        assertNotNull("Expected the rating explained in the open row", explained)
        assertTrue(
            explained!!.config[SemanticsProperties.Text].joinToString { it.text }
                .startsWith("Your choices cost about 5 wins in 100."),
        )

        // Expand cedar and birch to verify their expanded TalkBack descriptions too
        tagged(activity, "leaderboardRow_false_cedar")!!.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)
        assertEquals(
            listOf("8 more games until a first rating"),
            tagged(activity, "leaderboardRatingCell_false_cedar")!!
                .config.getOrNull(SemanticsProperties.ContentDescription),
        )

        tagged(activity, "leaderboardRow_false_birch")!!.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)
        assertEquals(
            listOf("No rating"),
            tagged(activity, "leaderboardRatingCell_false_birch")!!
                .config.getOrNull(SemanticsProperties.ContentDescription),
        )
    }
}
