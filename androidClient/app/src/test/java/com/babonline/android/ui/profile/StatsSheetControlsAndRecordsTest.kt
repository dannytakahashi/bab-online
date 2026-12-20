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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.unit.dp
import com.babonline.android.BabApplication
import com.babonline.android.model.LeaderboardRow
import com.babonline.android.model.PeriodRecords
import com.babonline.android.model.RecordEntry
import com.babonline.android.model.StatsScope
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.ProfileUiState
import com.babonline.android.theme.BabTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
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

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = BabApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class StatsSheetControlsAndRecordsTest {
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

    private fun showNarrow(
        qualifiers: String = "w360dp-h1400dp-port-xhdpi",
        content: @Composable () -> Unit,
    ): ComponentActivity {
        RuntimeEnvironment.setQualifiers(qualifiers)
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent { BabTheme { content() } }
        frames(15)
        return controller.get()
    }

    private fun allNodes(activity: ComponentActivity, merged: Boolean = false): List<SemanticsNode> {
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
        roots.distinct().forEach {
            walk(if (merged) it.semanticsOwner.rootSemanticsNode else it.semanticsOwner.unmergedRootSemanticsNode)
        }
        return out
    }

    private fun tagged(activity: ComponentActivity, tag: String, merged: Boolean = false): SemanticsNode? =
        allNodes(activity, merged = merged).firstOrNull { it.config.getOrNull(SemanticsProperties.TestTag) == tag }

    private fun byText(activity: ComponentActivity, exact: String): List<SemanticsNode> =
        allNodes(activity, merged = false).filter { n ->
            n.config.getOrNull(SemanticsProperties.Text)?.any { it.text == exact } == true
        }

    private fun byContentDesc(activity: ComponentActivity, exact: String): List<SemanticsNode> =
        allNodes(activity, merged = false).filter { n ->
            n.config.getOrNull(SemanticsProperties.ContentDescription)?.any { it == exact } == true
        }

    @Test
    fun formatGamesPlayedUsesSingularAndPlural() {
        assertEquals("0 games played", formatGamesPlayed(0))
        assertEquals("1 game played", formatGamesPlayed(1))
        assertEquals("12 games played", formatGamesPlayed(12))
        assertEquals("1,234 games played", formatGamesPlayed(1234))
    }

    @Test
    fun filterMenuChangesScopeShowsCurrentChoiceAndRemovesScopeRow() {
        var currentScope by mutableStateOf(StatsScope.ALL)
        val selectedScopes = mutableListOf<StatsScope>()
        val activity = showNarrow {
            StatsSheetContent(
                profileState = ProfileUiState(
                    scope = currentScope,
                    leaderboard = listOf(
                        LeaderboardRow(username = "maple", gamesPlayed = 38, winRate = 63.2, rating = 1464, ratingError = 41),
                    ),
                ),
                myUsername = "maple",
                onSelectScope = {
                    selectedScopes.add(it)
                    currentScope = it
                },
                onRefresh = {},
                onInspectUser = {},
                onDismiss = {},
                modifier = Modifier.fillMaxSize().padding(horizontal = 14.dp),
            )
        }

        // No All / Humans / Bots segmented button row on Stats sheet, and no repeated scope label
        assertTrue(byText(activity, "All").isEmpty())
        assertTrue(byText(activity, "Humans").isEmpty())
        assertTrue(byText(activity, "Bots").isEmpty())
        assertTrue(byText(activity, "All games").isEmpty())

        // Filter icon button sits beside Refresh and announces "Games counted, All games"
        assertTrue(byContentDesc(activity, "Games counted, All games").isNotEmpty())
        assertTrue(byContentDesc(activity, "Refresh").isNotEmpty())

        // Open filter menu -> shows All games, Human games, Bot games with check on All games
        tagged(activity, "statsScopeFilterButton")!!.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)

        assertTrue(byText(activity, "All games").isNotEmpty())
        assertTrue(byText(activity, "Human games").isNotEmpty())
        assertTrue(byText(activity, "Bot games").isNotEmpty())
        val allOption = tagged(activity, "statsScopeOption_all", merged = true)!!
        assertTrue(
            "Current scope option should carry the Selected check",
            allOption.config.getOrNull(SemanticsProperties.ContentDescription)?.contains("Selected") == true,
        )
        val humanOption = tagged(activity, "statsScopeOption_human", merged = true)!!
        assertFalse(
            humanOption.config.getOrNull(SemanticsProperties.ContentDescription)?.contains("Selected") == true,
        )

        // Pick Human games -> callback fires, menu closes, TalkBack updates, still no repeated scope text
        humanOption.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)
        assertEquals(listOf(StatsScope.HUMAN), selectedScopes)
        assertTrue(byContentDesc(activity, "Games counted, Human games").isNotEmpty())
        assertTrue(byText(activity, "Human games").isEmpty())

        // Reopen menu -> check moved to Human games
        tagged(activity, "statsScopeFilterButton")!!.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)
        assertTrue(
            tagged(activity, "statsScopeOption_human", merged = true)!!
                .config.getOrNull(SemanticsProperties.ContentDescription)?.contains("Selected") == true,
        )
        assertFalse(
            tagged(activity, "statsScopeOption_all", merged = true)!!
                .config.getOrNull(SemanticsProperties.ContentDescription)?.contains("Selected") == true,
        )

        // Pick Bot games -> callback fires and TalkBack updates
        tagged(activity, "statsScopeOption_bots", merged = true)!!.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)
        assertEquals(listOf(StatsScope.HUMAN, StatsScope.BOTS), selectedScopes)
        assertTrue(byContentDesc(activity, "Games counted, Bot games").isNotEmpty())
    }

    @Test
    fun recordsShowsAllThreePeriodsStackedWithNoPeriodButtonsAndEmptyNote() {
        val periods = listOf(
            PeriodRecords(
                periodKey = "allTime",
                title = "All Time",
                gamesCount = 12,
                entries = listOf(
                    RecordEntry(label = "Highest Score", value = "510 pts", holder = "willow & cedar", tone = "success"),
                ),
            ),
            PeriodRecords(
                periodKey = "thisYear",
                title = "This Year",
                gamesCount = 1,
                entries = listOf(
                    RecordEntry(label = "Highest Score", value = "440 pts", holder = "maple & birch", tone = "success"),
                ),
            ),
            PeriodRecords(
                periodKey = "thisMonth",
                title = "This Month",
                gamesCount = 0,
                entries = emptyList(),
            ),
        )
        val activity = showNarrow(qualifiers = "w360dp-h1800dp-port-xhdpi") {
            StatsSheetContent(
                profileState = ProfileUiState(records = periods),
                myUsername = "maple",
                onSelectScope = {},
                onRefresh = {},
                onInspectUser = {},
                onDismiss = {},
                modifier = Modifier.fillMaxSize().padding(horizontal = 14.dp),
            )
        }

        // Switch to Records tab
        val recordsTabText = byText(activity, "Records").first()
        var clickable: SemanticsNode? = recordsTabText
        while (clickable != null && SemanticsActions.OnClick !in clickable.config) clickable = clickable.parent
        clickable!!.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)

        // All three period headers appear in order (All Time -> This Year -> This Month)
        val allTimeHeader = tagged(activity, "recordsHeader_allTime")
        val thisYearHeader = tagged(activity, "recordsHeader_thisYear")
        val thisMonthHeader = tagged(activity, "recordsHeader_thisMonth")
        assertNotNull(allTimeHeader)
        assertNotNull(thisYearHeader)
        assertNotNull(thisMonthHeader)
        assertTrue(allTimeHeader!!.boundsInRoot.top < thisYearHeader!!.boundsInRoot.top)
        assertTrue(thisYearHeader.boundsInRoot.top < thisMonthHeader!!.boundsInRoot.top)

        // None of the three period headers are selectable/clickable segmented buttons
        for (title in listOf("All Time", "This Year", "This Month")) {
            val titleNodes = byText(activity, title)
            assertEquals("Expected $title once (as section header, not a period button)", 1, titleNodes.size)
            assertNull(
                "$title should not be a selectable button",
                titleNodes.single().parent?.config?.getOrNull(SemanticsProperties.Selected),
            )
        }

        // Game counts appear opposite each period header
        assertEquals(
            "12 games played",
            tagged(activity, "recordsCount_allTime")!!.config.getOrNull(SemanticsProperties.Text)?.joinToString("") { it.text },
        )
        assertEquals(
            "1 game played",
            tagged(activity, "recordsCount_thisYear")!!.config.getOrNull(SemanticsProperties.Text)?.joinToString("") { it.text },
        )
        assertEquals(
            "0 games played",
            tagged(activity, "recordsCount_thisMonth")!!.config.getOrNull(SemanticsProperties.Text)?.joinToString("") { it.text },
        )

        // Empty period says "No games yet"
        val emptyNote = tagged(activity, "recordsEmpty_thisMonth")
        assertNotNull(emptyNote)
        assertEquals(
            "No games yet",
            emptyNote!!.config.getOrNull(SemanticsProperties.Text)?.joinToString("") { it.text },
        )
        assertNull(tagged(activity, "recordsEmpty_allTime"))
        assertNull(tagged(activity, "recordsEmpty_thisYear"))
    }

    @Test
    fun recordsShowRepeatedTitlesAndPeriodsWithoutACount() {
        // Two superlatives with the same title and player must not crash the list, and records
        // show even when the server sent no count for their period
        val twin = RecordEntry(label = "Lucky Duck", value = "", holder = "willow", tone = "gold")
        val activity = showNarrow(qualifiers = "w360dp-h1800dp-port-xhdpi") {
            StatsSheetContent(
                profileState = ProfileUiState(
                    records = listOf(
                        PeriodRecords(
                            periodKey = "allTime",
                            title = "All Time",
                            gamesCount = 0,
                            entries = listOf(
                                RecordEntry(label = "Highest Score", value = "510 pts", holder = "willow & cedar", tone = "success"),
                            ),
                            superlatives = listOf(twin, twin),
                        ),
                    ),
                ),
                myUsername = "maple",
                onSelectScope = {},
                onRefresh = {},
                onInspectUser = {},
                onDismiss = {},
                modifier = Modifier.fillMaxSize().padding(horizontal = 14.dp),
            )
        }
        var clickable: SemanticsNode? = byText(activity, "Records").first()
        while (clickable != null && SemanticsActions.OnClick !in clickable.config) clickable = clickable.parent
        clickable!!.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)

        assertTrue(byText(activity, "510 pts").isNotEmpty())
        assertEquals(2, byText(activity, "Lucky Duck").size)
        assertNull(tagged(activity, "recordsEmpty_allTime"))
    }
}
