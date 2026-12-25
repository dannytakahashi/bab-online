package com.babonline.android.ui.game

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import com.babonline.android.BabApplication
import com.babonline.android.model.Card
import com.babonline.android.model.GameMode
import com.babonline.android.model.GamePhase
import com.babonline.android.model.Rank
import com.babonline.android.model.SeatInfo
import com.babonline.android.model.SnapshotStage
import com.babonline.android.model.Suit
import com.babonline.android.model.TableState
import com.babonline.android.model.TeamPair
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.VoiceUiState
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

/**
 * Verifies tournament table seat taps and spectating pill copy in [GameScreen]:
 * - A pure spectator at a tournament table sees the casual tap-to-watch pill copy, switches
 *   watched hands by tapping any seat plate, and returns to Table view via the pill button.
 * - A seated player at a tournament table still opens that player's profile on seat tap.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = BabApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TournamentShoulderUiTest {
    private val app get() = RuntimeEnvironment.getApplication() as BabApplication
    private var launched: ActivityController<ComponentActivity>? = null
    private val watchedSeats = mutableListOf<Int?>()
    private val inspectedUsers = mutableListOf<String>()

    @Before
    fun setUp() {
        ServerConfig.overrideUrl = "http://127.0.0.1:9"
        ReflectionHelpers.setField(app, "connectedOnce", true)
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        watchedSeats.clear()
        inspectedUsers.clear()
    }

    @After
    fun tearDown() {
        launched?.get()?.let { it.setContentView(View(it)) }
        frames(5)
        launched?.pause()?.stop()?.destroy()
        launched = null
    }

    private fun idle(ms: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))

    private fun frames(n: Int = 10) {
        repeat(n) {
            idle(40)
            launched?.get()?.let { act ->
                findRoots(act.window.decorView).forEach { it.measureAndLayoutForTest() }
            }
        }
    }

    private fun findRoots(v: View): List<RootForTest> = when {
        v is RootForTest -> listOf(v)
        v is ViewGroup -> (0 until v.childCount).flatMap { findRoots(v.getChildAt(it)) }
        else -> emptyList()
    }

    private fun all(n: SemanticsNode): List<SemanticsNode> = listOf(n) + n.children.flatMap { all(it) }

    private fun merged(activity: ComponentActivity): List<SemanticsNode> =
        findRoots(activity.window.decorView)
            .onEach { it.measureAndLayoutForTest() }
            .flatMap { all(it.semanticsOwner.rootSemanticsNode) }

    private fun unmerged(activity: ComponentActivity): List<SemanticsNode> =
        findRoots(activity.window.decorView)
            .onEach { it.measureAndLayoutForTest() }
            .flatMap { all(it.semanticsOwner.unmergedRootSemanticsNode) }

    private fun byTag(activity: ComponentActivity, tag: String): SemanticsNode? =
        merged(activity).firstOrNull { it.config.getOrNull(SemanticsProperties.TestTag) == tag }

    private fun texts(activity: ComponentActivity): List<String> =
        unmerged(activity).flatMap { it.config.getOrNull(SemanticsProperties.Text).orEmpty() }.map { it.text }

    private fun tournamentTable(
        spectator: Boolean,
        shoulderPosition: Int? = null,
    ): TableState = TableState(
        gameId = "g-tourn-1",
        tournamentId = "t-1",
        tournamentName = "Club Cup",
        tournamentRound = 1,
        tournamentTotalRounds = 3,
        mode = GameMode.CLASSIC,
        stage = SnapshotStage.PLAYING,
        phase = GamePhase.PLAYING,
        viewerRole = if (spectator) "spectator" else "seat",
        myPosition = if (spectator) null else 1,
        canAct = !spectator,
        hand = if (spectator) emptyList() else listOf(Card(Suit.SPADES, Rank.ACE)),
        shoulderPosition = shoulderPosition,
        shoulderHand = if (shoulderPosition != null) listOf(Card(Suit.HEARTS, Rank.KING)) else emptyList(),
        handNo = 1,
        handSize = 12,
        dealer = 1,
        dealSeq = 1,
        trump = Card(Suit.SPADES, Rank.FIVE),
        currentTurn = 2,
        turnAction = "play",
        teamBids = TeamPair(3, 3),
        seats = mapOf(
            1 to SeatInfo(1, "ann", ownerUsername = "ann", bid = "2", cardsInHand = 6),
            2 to SeatInfo(2, "bob", ownerUsername = "bob", bid = "2", cardsInHand = 6),
            3 to SeatInfo(3, "cat", ownerUsername = "cat", bid = "1", cardsInHand = 6),
            4 to SeatInfo(4, "dan", ownerUsername = "dan", bid = "1", cardsInHand = 6),
        ),
    )

    private fun show(table: TableState): ComponentActivity {
        RuntimeEnvironment.setQualifiers("w411dp-h891dp-port-xhdpi")
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent {
            BabTheme {
                Box(Modifier.fillMaxSize()) {
                    GameScreen(
                        table = table,
                        myUsername = if (table.isPureSpectator) "watcher" else "ann",
                        blockedUsers = emptySet(),
                        hasPlayAgainLobby = false,
                        soundEnabled = false,
                        voice = VoiceUiState(),
                        onDrawCard = {},
                        onSubmitBid = {},
                        onPlayCard = {},
                        onIllegalCardTap = {},
                        onAskHelp = {},
                        onToggleTutorial = {},
                        onDismissHint = {},
                        onDismissTip = {},
                        onSendChat = {},
                        onTakeBackControl = {},
                        onLeaveGame = {},
                        onReturnFromGameEnd = {},
                        onForceResign = {},
                        onDismissIdleOffer = {},
                        onWatchHand = { watchedSeats.add(it) },
                        onToggleSound = {},
                        onToggleVoiceMute = {},
                        onOpenVoicePanel = {},
                        onInspectUser = { inspectedUsers.add(it) },
                        onReportUser = { _, _ -> },
                        onBlockUser = {},
                        onRetrySnapshot = {},
                        onLogOpenChanged = {},
                        onEffectDone = {},
                        onBubbleExpired = {},
                    )
                }
            }
        }
        frames()
        return controller.get()
    }

    @Test
    fun tournamentWatcherSeesCasualPillCopyAndTappingSeatWatchesHand() {
        val activity = show(tournamentTable(spectator = true, shoulderPosition = null))
        val allText = texts(activity)
        assertTrue("Expected tap-to-watch pill copy, got $allText", "Spectating • Tap any seat to watch their hand" in allText)
        assertTrue("Old tournament pill copy must be gone", "Spectating tournament table" !in allText)

        val seat3 = byTag(activity, "seat_plate_3")
        assertNotNull("seat_plate_3 should exist", seat3)
        seat3!!.config[SemanticsActions.OnClick].action!!.invoke()
        frames()

        assertEquals(listOf<Int?>(3), watchedSeats)
        assertTrue("Watcher tap must not open profile", inspectedUsers.isEmpty())
    }

    @Test
    fun tournamentWatcherCanSwitchSeatsAndReturnToTableView() {
        val activity = show(tournamentTable(spectator = true, shoulderPosition = 2))
        val allText = texts(activity)
        assertTrue("Watching bob's hand" in allText)
        assertTrue("Table view" in allText)

        // Tap another seat -> switches watched hand
        byTag(activity, "seat_plate_4")!!.config[SemanticsActions.OnClick].action!!.invoke()
        frames()
        assertEquals(listOf<Int?>(4), watchedSeats)

        // Tap "Table view" -> clears watched hand
        var tvNode: SemanticsNode? = unmerged(activity).first { n ->
            n.config.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text == "Table view" }
        }
        while (tvNode != null && SemanticsActions.OnClick !in tvNode.config) tvNode = tvNode.parent
        tvNode!!.config[SemanticsActions.OnClick].action!!.invoke()
        frames()
        assertEquals(listOf<Int?>(4, null), watchedSeats)
        assertTrue(inspectedUsers.isEmpty())
    }

    @Test
    fun tournamentSeatedPlayerTapStillOpensProfile() {
        val activity = show(tournamentTable(spectator = false))

        byTag(activity, "seat_plate_2")!!.config[SemanticsActions.OnClick].action!!.invoke()
        frames()

        assertEquals(listOf("bob"), inspectedUsers)
        assertTrue("Seated player tap must not emit watchHand", watchedSeats.isEmpty())
    }
}
