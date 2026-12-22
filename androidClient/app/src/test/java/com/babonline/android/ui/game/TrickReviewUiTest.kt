package com.babonline.android.ui.game

import android.os.Looper
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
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
import com.babonline.android.model.SnapshotTrickHistoryEntry
import com.babonline.android.model.Suit
import com.babonline.android.model.TableState
import com.babonline.android.model.TeamPair
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.VoiceUiState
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

/**
 * Compose UI tests for looking back at won tricks in [GameScreen]:
 * tap opens latest, arrows step & announce, slide along pile steps & stays open on lift,
 * tapping a hand card closes it AND still lifts/plays the card, a new trick closes it,
 * Back closes it without opening the Leave dialog, and the old "Last trick" pill is gone.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = BabApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TrickReviewUiTest {
    private val app get() = RuntimeEnvironment.getApplication() as BabApplication
    private var launched: ActivityController<ComponentActivity>? = null
    private val playedCards = mutableListOf<Card>()

    @Before
    fun setUp() {
        ServerConfig.overrideUrl = "http://127.0.0.1:9"
        ReflectionHelpers.setField(app, "connectedOnce", true)
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        playedCards.clear()
    }

    @After
    fun tearDown() {
        launched?.get()?.let { it.setContentView(View(it)) }
        frames(5)
        launched?.pause()?.stop()?.destroy()
        launched = null
    }

    private fun idle(ms: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))

    private fun frames(n: Int = 12) {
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

    private fun sampleTable(
        spectator: Boolean = false,
        singleTrick: Boolean = false,
    ): TableState {
        val trick1 = SnapshotTrickHistoryEntry(
            winner = 1,
            lead = 1,
            cards = listOf(
                Card(Suit.CLUBS, Rank.ACE),
                Card(Suit.CLUBS, Rank.FOUR),
                Card(Suit.CLUBS, Rank.SIX),
                Card(Suit.CLUBS, Rank.QUEEN),
            ),
        )
        val trick2 = SnapshotTrickHistoryEntry(
            winner = 4,
            lead = 1,
            cards = listOf(
                Card(Suit.HEARTS, Rank.THREE),
                Card(Suit.HEARTS, Rank.SEVEN),
                Card(Suit.HEARTS, Rank.NINE),
                Card(Suit.HEARTS, Rank.KING),
            ),
        )
        val trick3 = SnapshotTrickHistoryEntry(
            winner = 3,
            lead = 4,
            cards = listOf(
                Card(Suit.DIAMONDS, Rank.TWO),
                Card(Suit.DIAMONDS, Rank.FOUR),
                Card(Suit.DIAMONDS, Rank.TEN),
                Card(Suit.DIAMONDS, Rank.JACK),
            ),
        )
        val history = if (singleTrick) listOf(trick1) else listOf(trick1, trick2, trick3)
        val tricks = if (singleTrick) TeamPair(team1 = 1, team2 = 0) else TeamPair(team1 = 2, team2 = 1)
        return TableState(
            gameId = "g-review",
            mode = GameMode.CLASSIC,
            stage = SnapshotStage.PLAYING,
            phase = GamePhase.PLAYING,
            viewerRole = if (spectator) "spectator" else "seat",
            myPosition = if (spectator) null else 1,
            canAct = !spectator,
            hand = if (spectator) emptyList() else listOf(
                Card(Suit.CLUBS, Rank.TEN),
                Card(Suit.SPADES, Rank.ACE),
                Card(Suit.HEARTS, Rank.KING),
            ),
            handNo = 1,
            handSize = 12,
            dealer = 2,
            dealSeq = 1,
            trump = Card(Suit.SPADES, Rank.FIVE),
            currentTurn = 1,
            turnAction = "play",
            teamBids = TeamPair(team1 = 4, team2 = 3),
            trickNumber = history.size + 1,
            leadPosition = 1,
            tricks = tricks,
            trickHistory = history,
            seats = mapOf(
                1 to SeatInfo(1, "ivy", ownerUsername = "ivy", bid = "2", tricksWon = 1, cardsInHand = 3),
                2 to SeatInfo(2, "kim", ownerUsername = "kim", bid = "2", tricksWon = 0, cardsInHand = 3),
                3 to SeatInfo(3, "hal", ownerUsername = "hal", bid = "2", tricksWon = if (singleTrick) 0 else 1, cardsInHand = 3),
                4 to SeatInfo(4, "jon", ownerUsername = "jon", bid = "1", tricksWon = if (singleTrick) 0 else 1, cardsInHand = 3),
            ),
        )
    }

    private fun show(initial: TableState): Pair<ComponentActivity, MutableState<TableState>> {
        RuntimeEnvironment.setQualifiers("w411dp-h891dp-port-xhdpi")
        val state = mutableStateOf(initial)
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent {
            BabTheme {
                Box(Modifier.fillMaxSize()) {
                    GameScreen(
                        table = state.value,
                        myUsername = "ivy",
                        blockedUsers = emptySet(),
                        hasPlayAgainLobby = false,
                        soundEnabled = false,
                        voice = VoiceUiState(),
                        onDrawCard = {},
                        onSubmitBid = {},
                        onPlayCard = { playedCards.add(it) },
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
                        onWatchHand = {},
                        onToggleSound = {},
                        onToggleVoiceMute = {},
                        onOpenVoicePanel = {},
                        onInspectUser = {},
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
        return controller.get() to state
    }

    private fun dispatchTap(activity: ComponentActivity, xPx: Float, yPx: Float) {
        val root = findRoots(activity.window.decorView).first() as View
        val downTime = android.os.SystemClock.uptimeMillis()
        val down = MotionEvent.obtain(downTime, downTime, MotionEvent.ACTION_DOWN, xPx, yPx, 0)
        val up = MotionEvent.obtain(downTime, downTime + 40L, MotionEvent.ACTION_UP, xPx, yPx, 0)
        root.dispatchTouchEvent(down)
        frames(2)
        root.dispatchTouchEvent(up)
        down.recycle()
        up.recycle()
        frames(6)
    }

    private fun dispatchSlide(activity: ComponentActivity, startX: Float, startY: Float, endX: Float, endY: Float) {
        val root = findRoots(activity.window.decorView).first() as View
        val downTime = android.os.SystemClock.uptimeMillis()
        val down = MotionEvent.obtain(downTime, downTime, MotionEvent.ACTION_DOWN, startX, startY, 0)
        root.dispatchTouchEvent(down)
        down.recycle()
        frames(2)
        val steps = 6
        for (i in 1..steps) {
            val t = i.toFloat() / steps
            val x = startX + (endX - startX) * t
            val y = startY + (endY - startY) * t
            val move = MotionEvent.obtain(downTime, downTime + i * 20L, MotionEvent.ACTION_MOVE, x, y, 0)
            root.dispatchTouchEvent(move)
            move.recycle()
            frames(1)
        }
        val up = MotionEvent.obtain(downTime, downTime + 160L, MotionEvent.ACTION_UP, endX, endY, 0)
        root.dispatchTouchEvent(up)
        up.recycle()
        frames(6)
    }

    @Test
    fun tapOpensLatestArrowsStepAndLastTrickPillIsGone() {
        val (activity, _) = show(sampleTable())

        // Old "Last trick" pill is gone
        assertTrue("Last trick pill must be removed", texts(activity).none { it == "Last trick" || it == "Last" })

        // Pile TalkBack button has expected label, state, and click label
        val pileNode = byTag(activity, "history.pile.team")
        assertNotNull("team pile button exists", pileNode)
        assertNull("opp pile hidden for seat", byTag(activity, "history.pile.opp"))
        assertEquals(listOf("Tricks won by ivy and hal"), pileNode!!.config[SemanticsProperties.ContentDescription])
        assertEquals("2", pileNode.config[SemanticsProperties.StateDescription])
        assertEquals("Show the latest trick", pileNode.config[SemanticsActions.OnClick].label)

        // Tap pile -> opens Trick 3 (latest)
        val pileCenter = pileNode.boundsInRoot.center
        dispatchTap(activity, pileCenter.x, pileCenter.y)

        assertNotNull("trickReview card open", byTag(activity, "trickReview"))
        val title = byTag(activity, "trickReview.title")!!
        assertEquals(listOf("Trick 3, won by hal"), title.config[SemanticsProperties.ContentDescription])
        assertTrue("title is heading", SemanticsProperties.Heading in title.config)
        assertEquals(
            listOf(
                listOf("jon: 2 of Diamonds, led"),
                listOf("ivy: 4 of Diamonds"),
                listOf("kim: 10 of Diamonds"),
                listOf("hal: Jack of Diamonds, won the trick"),
            ),
            (0..3).map { byTag(activity, "trickReview.card.$it")!!.config[SemanticsProperties.ContentDescription] },
        )

        // Next is disabled at latest; Previous steps to Trick 1 and announces it
        val nextBtn = byTag(activity, "trickReview.next")!!
        assertTrue("next disabled at latest", SemanticsProperties.Disabled in nextBtn.config)
        val prevBtn = byTag(activity, "trickReview.previous")!!
        assertFalse("previous enabled", SemanticsProperties.Disabled in prevBtn.config)

        prevBtn.config[SemanticsActions.OnClick].action!!.invoke()
        frames()

        assertEquals(listOf("Trick 1, won by ivy"), byTag(activity, "trickReview.title")!!.config[SemanticsProperties.ContentDescription])
        assertTrue("previous disabled at first", SemanticsProperties.Disabled in byTag(activity, "trickReview.previous")!!.config)
        val announced = byTag(activity, "trickReview.announcer")!!.config[SemanticsProperties.ContentDescription].first()
        assertTrue("announcer speaks new trick: $announced", announced.startsWith("Trick 1, won by ivy."))

        // Next steps back to Trick 3
        byTag(activity, "trickReview.next")!!.config[SemanticsActions.OnClick].action!!.invoke()
        frames()
        assertEquals(listOf("Trick 3, won by hal"), byTag(activity, "trickReview.title")!!.config[SemanticsProperties.ContentDescription])

        // Second tap on pile closes it
        dispatchTap(activity, pileCenter.x, pileCenter.y)
        assertNull("second tap closes", byTag(activity, "trickReview"))
    }

    @Test
    fun singleTrickHidesArrows() {
        val (activity, _) = show(sampleTable(singleTrick = true))
        val pileNode = byTag(activity, "history.pile.team")!!
        dispatchTap(activity, pileNode.boundsInRoot.center.x, pileNode.boundsInRoot.center.y)

        assertNotNull(byTag(activity, "trickReview"))
        assertEquals(listOf("Trick 1, won by ivy"), byTag(activity, "trickReview.title")!!.config[SemanticsProperties.ContentDescription])
        assertNull("no previous arrow for 1 trick", byTag(activity, "trickReview.previous"))
        assertNull("no next arrow for 1 trick", byTag(activity, "trickReview.next"))
    }

    @Test
    fun slideStepsAlongPileAndStaysOpenOnLift() {
        val (activity, _) = show(sampleTable())
        val pileBounds = byTag(activity, "history.pile.team")!!.boundsInRoot
        val px = app.resources.displayMetrics.density
        // Start past slot 1 (around slot 3) and slide left past 8 dp onto slot 0
        dispatchSlide(
            activity,
            startX = pileBounds.left + 36f * px,
            startY = pileBounds.center.y,
            endX = pileBounds.left + 5f * px,
            endY = pileBounds.center.y,
        )
        assertNotNull("card stays open after slide lift", byTag(activity, "trickReview"))
        assertEquals(listOf("Trick 1, won by ivy"), byTag(activity, "trickReview.title")!!.config[SemanticsProperties.ContentDescription])
    }

    @Test
    fun tappingHandCardClosesReviewAndStillLiftsAndPlaysCard() {
        val (activity, _) = show(sampleTable())
        val pileCenter = byTag(activity, "history.pile.team")!!.boundsInRoot.center

        // Open trick review
        dispatchTap(activity, pileCenter.x, pileCenter.y)
        assertNotNull(byTag(activity, "trickReview"))

        // Tap our 10 of Clubs in hand -> closes trick review AND lifts the card in the same tap
        val handCard = merged(activity).first {
            it.config.getOrNull(SemanticsProperties.ContentDescription)?.firstOrNull() == "10 of Clubs"
        }
        val tapX = handCard.boundsInRoot.left + handCard.boundsInRoot.width * 0.2f
        val tapY = handCard.boundsInRoot.center.y
        dispatchTap(activity, tapX, tapY)

        assertNull("tapping hand card closes trick review", byTag(activity, "trickReview"))
        val liftedCard = merged(activity).first {
            it.config.getOrNull(SemanticsProperties.ContentDescription)?.firstOrNull() == "10 of Clubs"
        }
        assertEquals("Selected, tap again to play", liftedCard.config.getOrNull(SemanticsProperties.StateDescription))

        // Re-open trick review, then tap the lifted card again -> closes review AND plays the card
        dispatchTap(activity, pileCenter.x, pileCenter.y)
        assertNotNull(byTag(activity, "trickReview"))
        val liftedBounds = merged(activity).first {
            it.config.getOrNull(SemanticsProperties.ContentDescription)?.firstOrNull() == "10 of Clubs"
        }.boundsInRoot
        dispatchTap(activity, liftedBounds.left + liftedBounds.width * 0.2f, liftedBounds.center.y)

        assertNull("playing card closes trick review", byTag(activity, "trickReview"))
        assertEquals(listOf(Card(Suit.CLUBS, Rank.TEN)), playedCards)
    }

    @Test
    fun newTrickClosesReviewAndBackClosesWithoutAskingToLeave() {
        val (activity, tableState) = show(sampleTable())
        val pileCenter = byTag(activity, "history.pile.team")!!.boundsInRoot.center

        // Open and press Back -> closes review, does NOT show Leave dialog ("Stay" button)
        dispatchTap(activity, pileCenter.x, pileCenter.y)
        assertNotNull(byTag(activity, "trickReview"))
        activity.onBackPressedDispatcher.onBackPressed()
        frames()
        assertNull("Back closes trick review", byTag(activity, "trickReview"))
        assertTrue("Leave dialog not shown", "Stay" !in texts(activity))

        // Re-open, then a new trick is won -> closes review
        dispatchTap(activity, pileCenter.x, pileCenter.y)
        assertNotNull(byTag(activity, "trickReview"))
        val trick4 = SnapshotTrickHistoryEntry(
            winner = 1,
            lead = 3,
            cards = listOf(
                Card(Suit.SPADES, Rank.TWO),
                Card(Suit.SPADES, Rank.FOUR),
                Card(Suit.SPADES, Rank.ACE),
                Card(Suit.SPADES, Rank.KING),
            ),
        )
        tableState.value = tableState.value.copy(
            tricks = TeamPair(team1 = 3, team2 = 1),
            trickHistory = tableState.value.trickHistory + trick4,
            trickNumber = 5,
        )
        frames()
        assertNull("new trick closes trick review", byTag(activity, "trickReview"))
    }

    @Test
    fun spectatorCanOpenOpponentPile() {
        val (activity, _) = show(sampleTable(spectator = true))
        val oppPile = byTag(activity, "history.pile.opp")
        assertNotNull("spectator sees opp pile", oppPile)
        assertEquals(listOf("Tricks won by kim and jon"), oppPile!!.config[SemanticsProperties.ContentDescription])

        dispatchTap(activity, oppPile.boundsInRoot.center.x, oppPile.boundsInRoot.center.y)
        assertNotNull(byTag(activity, "trickReview"))
        assertEquals(listOf("Trick 2, won by jon"), byTag(activity, "trickReview.title")!!.config[SemanticsProperties.ContentDescription])
    }
}
