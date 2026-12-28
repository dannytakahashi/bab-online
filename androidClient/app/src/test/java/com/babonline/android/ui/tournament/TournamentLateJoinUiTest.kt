package com.babonline.android.ui.tournament

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.view.inspector.WindowInspector
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.AnnotatedString
import com.babonline.android.BabApplication
import com.babonline.android.model.TournamentActiveGame
import com.babonline.android.model.TournamentPlayer
import com.babonline.android.model.TournamentState
import com.babonline.android.model.TournamentSummary
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.VoiceUiState
import com.babonline.android.theme.BabTheme
import com.babonline.android.ui.mainroom.TournamentSummaryCard
import org.junit.After
import org.junit.Assert.assertEquals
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
class TournamentLateJoinUiTest {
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
            val windows = runCatching { WindowInspector.getGlobalWindowViews() }.getOrElse { emptyList() }
            val targets = if (windows.isNotEmpty()) windows else listOfNotNull(launched?.get()?.window?.decorView)
            targets.forEach { decor ->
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

    private fun tagged(activity: ComponentActivity, tag: String, merged: Boolean = true): SemanticsNode? =
        allNodes(activity, merged = merged).firstOrNull { it.config.getOrNull(SemanticsProperties.TestTag) == tag }

    private fun nodeText(node: SemanticsNode?): String? =
        node?.config?.getOrNull(SemanticsProperties.Text)?.joinToString("") { it.text }

    private fun byText(activity: ComponentActivity, exact: String): List<SemanticsNode> =
        allNodes(activity, merged = false).filter { n ->
            n.config.getOrNull(SemanticsProperties.Text)?.any { it.text == exact } == true
        }

    private fun byContentDescription(activity: ComponentActivity, desc: String): SemanticsNode? =
        allNodes(activity, merged = true).firstOrNull { n ->
            n.config.getOrNull(SemanticsProperties.ContentDescription)?.any { it == desc } == true
        }

    private fun click(node: SemanticsNode) {
        val action = node.config.getOrNull(SemanticsActions.OnClick)?.action
            ?: error("Node is not clickable: ${node.config}")
        action.invoke()
        frames(8)
    }

    @Test
    fun mainRoomTournamentCardShowsSpectateBeforeJoinDuringRunningRoundsAndSpectateOnlyInCut() {
        var summary by mutableStateOf(TournamentSummary(id = "t1", name = "Friday Cup", playerCount = 6, phase = "lobby"))
        var joins = 0
        var spectates = 0

        val activity = showNarrow {
            TournamentSummaryCard(
                tournament = summary,
                enabled = true,
                onJoin = { joins++ },
                onSpectate = { spectates++ },
            )
        }

        // Lobby: Join only
        assertNotNull(tagged(activity, "mainRoom.tournament.join.t1"))
        assertNull(tagged(activity, "mainRoom.tournament.spectate.t1"))

        // Running phases: Spectate (left) then Join (right)
        for (phase in listOf("starting", "round_active", "between_rounds")) {
            summary = summary.copy(phase = phase, cut = false)
            frames(8)
            val spec = tagged(activity, "mainRoom.tournament.spectate.t1")
            val join = tagged(activity, "mainRoom.tournament.join.t1")
            assertNotNull("Spectate must show in $phase", spec)
            assertNotNull("Join must show in $phase", join)
            assertTrue(
                "Spectate must appear to the left of Join in $phase",
                spec!!.boundsInRoot.left < join!!.boundsInRoot.left,
            )
        }
        click(tagged(activity, "mainRoom.tournament.join.t1")!!)
        click(tagged(activity, "mainRoom.tournament.spectate.t1")!!)
        assertEquals(1, joins)
        assertEquals(1, spectates)

        // Cut for a Buck: Spectate only
        summary = summary.copy(phase = "round_active", cut = true)
        frames(8)
        assertNotNull(tagged(activity, "mainRoom.tournament.spectate.t1"))
        assertNull(tagged(activity, "mainRoom.tournament.join.t1"))

        // Complete: Spectate only
        summary = summary.copy(phase = "complete", cut = false)
        frames(8)
        assertNotNull(tagged(activity, "mainRoom.tournament.spectate.t1"))
        assertNull(tagged(activity, "mainRoom.tournament.join.t1"))
    }

    @Test
    fun tournamentLobbyLateJoinButtonsCaptionsDebounceAndSpectatorToReadyTransition() {
        val botGame = TournamentActiveGame(gameId = "g1", humanPlayers = listOf("ann", "ben", "cy"), botCount = 1, status = "active")
        val fullGame = TournamentActiveGame(gameId = "g2", humanPlayers = listOf("ann", "ben", "cy", "dan"), botCount = 0, status = "active")
        var state by mutableStateOf(
            TournamentState(
                tournamentId = "t1",
                name = "Friday Cup",
                phase = "round_active",
                currentRound = 1,
                totalRounds = 4,
                isSpectator = true,
                activeGames = listOf(botGame),
                players = listOf(TournamentPlayer("s1", "ann", ready = false, connected = true, isCreator = true)),
                creatorUsername = "ann",
            ),
        )
        var clockMs = 1_000L
        var joinTaps = 0
        var readyTaps = 0

        val activity = showNarrow {
            TournamentLobbyScreen(
                tournament = state,
                myUsername = "zoe",
                canSendActions = true,
                blockedUsers = emptySet(),
                voice = VoiceUiState(),
                onLeave = {},
                onCancelTournament = {},
                onToggleReady = { readyTaps++ },
                onSetRounds = {},
                onBegin = {},
                onBeginNextRound = {},
                onJoinTournament = { joinTaps++ },
                onSpectateGame = {},
                onCutDraw = { _, _ -> },
                onSendChat = {},
                onToggleVoiceMute = {},
                onOpenVoicePanel = {},
                onInspectUser = {},
                onReportUser = { _, _ -> },
                onBlockUser = {},
                nowElapsedMs = { clockMs },
            )
        }

        // Spectator in round_active with bot seat
        assertEquals("Join Tournament", nodeText(tagged(activity, "tournament.actionButton")))
        assertEquals("You take over a bot's seat right away.", nodeText(tagged(activity, "tournament.actionCaption")))

        // Tap once -> fires; second tap within 3 s -> ignored; tap at +3 s -> fires
        click(tagged(activity, "tournament.actionButton")!!)
        assertEquals(1, joinTaps)
        clockMs += 2_999L
        click(tagged(activity, "tournament.actionButton")!!)
        assertEquals(1, joinTaps)
        clockMs += 1L
        click(tagged(activity, "tournament.actionButton")!!)
        assertEquals(2, joinTaps)

        // Spectator, round_active, no bot (not last round)
        state = state.copy(activeGames = listOf(fullGame), currentRound = 1, totalRounds = 4)
        frames(8)
        assertEquals("Join Tournament", nodeText(tagged(activity, "tournament.actionButton")))
        assertEquals("Every seat is taken. You play from the next round.", nodeText(tagged(activity, "tournament.actionCaption")))

        // Spectator, round_active, no bot (last round)
        state = state.copy(currentRound = 4, totalRounds = 4)
        frames(8)
        assertEquals("Every seat is taken, and this is the last round.", nodeText(tagged(activity, "tournament.actionCaption")))

        // Member sitting out with a bot seat
        state = state.copy(
            isSpectator = false,
            currentRound = 1,
            activeGames = listOf(botGame),
            players = state.players + TournamentPlayer("s2", "zoe", ready = false, connected = true),
        )
        frames(8)
        assertEquals("Take a Bot's Seat", nodeText(tagged(activity, "tournament.actionButton")))
        assertEquals("You are sitting this round out.", nodeText(tagged(activity, "tournament.actionCaption")))

        // Spectator between rounds -> Join -> becomes member -> Ready button shows
        state = state.copy(isSpectator = true, phase = "between_rounds", activeGames = emptyList())
        frames(8)
        assertEquals("Join Tournament", nodeText(tagged(activity, "tournament.actionButton")))
        assertEquals("A round you missed gets a random middle score from that round.", nodeText(tagged(activity, "tournament.actionCaption")))

        state = state.copy(isSpectator = false)
        frames(8)
        assertEquals("Ready", nodeText(tagged(activity, "tournament.actionButton")))
        click(tagged(activity, "tournament.actionButton")!!)
        assertEquals(1, readyTaps)

        // Leave dialog uses updated copy
        click(byContentDescription(activity, "Leave Tournament")!!)
        assertTrue(
            "Leave dialog should show updated message",
            byText(activity, "You won't be among the winners unless you join again.").isNotEmpty(),
        )
    }

    @Test
    fun onlyTheHostRenamesAndOnlyBeforeTheTournamentBegins() {
        var state by mutableStateOf(
            TournamentState(
                tournamentId = "t1",
                name = "The Fifth Annual Virtual Family Invitational Cup 2",
                phase = "lobby",
                players = listOf(TournamentPlayer("s1", "ann", ready = false, connected = true, isCreator = true)),
                creatorUsername = "ann",
            ),
        )
        var canSend by mutableStateOf(true)
        val renames = mutableListOf<String>()
        val activity = showNarrow {
            TournamentLobbyScreen(
                tournament = state,
                myUsername = "ann",
                canSendActions = canSend,
                blockedUsers = emptySet(),
                voice = VoiceUiState(),
                onLeave = {},
                onCancelTournament = {},
                onToggleReady = {},
                onSetRounds = {},
                onRename = { renames += it },
                onBegin = {},
                onBeginNextRound = {},
                onSpectateGame = {},
                onCutDraw = { _, _ -> },
                onSendChat = {},
                onToggleVoiceMute = {},
                onOpenVoicePanel = {},
                onInspectUser = {},
                onReportUser = { _, _ -> },
                onBlockUser = {},
            )
        }
        fun field() = tagged(activity, "tournament.rename.field")
        fun type(text: String) {
            field()!!.config[SemanticsActions.SetText].action!!.invoke(AnnotatedString(text))
            frames(8)
        }

        // a long name gives way to the pencil
        val pencil = tagged(activity, "tournament.rename")!!
        assertTrue("the pencil keeps its room", pencil.boundsInRoot.width / activity.resources.displayMetrics.density >= 36f)
        click(pencil)
        assertEquals(state.name, field()!!.config[SemanticsProperties.EditableText].text)
        // the name as it is: the dialog closes and nothing is sent
        click(tagged(activity, "tournament.rename.save")!!)
        assertNull(field())
        assertTrue(renames.isEmpty())

        click(tagged(activity, "tournament.rename")!!)
        type("   ")
        assertTrue("an empty name cannot be saved", tagged(activity, "tournament.rename.save")!!.config.contains(SemanticsProperties.Disabled))
        type("z".repeat(60))
        assertEquals("a long paste is cut, not dropped", "z".repeat(50), field()!!.config[SemanticsProperties.EditableText].text)
        type("  Friday night ")
        canSend = false
        frames(8)
        assertTrue("Save waits for the connection", tagged(activity, "tournament.rename.save")!!.config.contains(SemanticsProperties.Disabled))
        canSend = true
        frames(8)
        click(tagged(activity, "tournament.rename.save")!!)
        assertEquals(listOf("Friday night"), renames)
        assertNull(field())

        // the tournament begins under the open dialog: it goes, and so does the pencil
        click(tagged(activity, "tournament.rename")!!)
        assertNotNull(field())
        state = state.copy(phase = "round_active")
        frames(8)
        assertNull(field())
        assertNull(tagged(activity, "tournament.rename"))

        // back in a lobby the dialog stays closed; another host: no pencil
        state = state.copy(phase = "lobby")
        frames(8)
        assertNotNull(tagged(activity, "tournament.rename"))
        assertNull(field())
        state = state.copy(
            creatorUsername = "ben",
            players = listOf(
                TournamentPlayer("s1", "ann", ready = false, connected = true),
                TournamentPlayer("s2", "ben", ready = false, connected = true, isCreator = true),
            ),
        )
        frames(8)
        assertNull(tagged(activity, "tournament.rename"))
    }
}
