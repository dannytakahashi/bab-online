package com.babonline.android.ui.mainroom

import android.content.Context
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
import com.babonline.android.BabApplication
import com.babonline.android.model.LobbySummary
import com.babonline.android.network.ServerConfig
import com.babonline.android.platform.CredentialStore
import com.babonline.android.push.GamePushAskCopy
import com.babonline.android.store.MainRoomUiState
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
class GamePushAskUiTest {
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

    private fun tagged(activity: ComponentActivity, tag: String): SemanticsNode? =
        allNodes(activity, merged = false).firstOrNull { it.config.getOrNull(SemanticsProperties.TestTag) == tag }

    private fun byText(activity: ComponentActivity, exact: String): List<SemanticsNode> =
        allNodes(activity, merged = false).filter { n ->
            n.config.getOrNull(SemanticsProperties.Text)?.any { it.text == exact } == true
        }

    @Test
    fun cardShowsOverEmptyRoomWith48DpButtonsAndNotNowRemovesIt() {
        var showAsk by mutableStateOf(true)
        var notNowCount = 0
        val activity = showNarrow {
            MainRoomScreen(
                state = MainRoomUiState(),
                myUsername = "maple",
                isAdmin = false,
                canSendActions = true,
                blockedUsers = emptySet(),
                showPushAsk = showAsk,
                onPushAskTurnOn = {},
                onPushAskNotNow = {
                    notNowCount += 1
                    showAsk = false
                },
                onCreateLobby = {},
                onCreateTournament = {},
                onJoinLobby = {},
                onSpectateGame = {},
                onJoinTournament = {},
                onSpectateTournament = {},
                onSendChat = {},
                onDraftChange = {},
                onOpenStats = {},
                onOpenPlayers = {},
                onOpenSettings = {},
                onOpenAdmin = {},
                onInspectUser = {},
                onReportUser = { _, _ -> },
                onBlockUser = {},
            )
        }

        val card = tagged(activity, GamePushAskCopy.TAG_CARD)
        val notNow = tagged(activity, GamePushAskCopy.TAG_NOT_NOW)
        val turnOn = tagged(activity, GamePushAskCopy.TAG_TURN_ON)
        val emptyMsg = byText(activity, "No games available").firstOrNull()

        assertNotNull(card)
        assertNotNull(notNow)
        assertNotNull(turnOn)
        assertNotNull(emptyMsg)
        assertTrue(byText(activity, GamePushAskCopy.TITLE).isNotEmpty())
        assertTrue(byText(activity, GamePushAskCopy.DETAIL).isNotEmpty())

        // Card sits above the empty room placeholder
        assertTrue(card!!.boundsInRoot.bottom <= emptyMsg!!.boundsInRoot.top)

        // Buttons are at least 48 dp tall (96 px at xhdpi) and Not Now is to the left of Turn On
        val density = activity.resources.displayMetrics.density
        assertTrue("Not Now must be >= 48dp tall", notNow!!.boundsInRoot.height / density >= 48f)
        assertTrue("Turn On must be >= 48dp tall", turnOn!!.boundsInRoot.height / density >= 48f)
        assertTrue("Not Now should sit to the left of Turn On", notNow.boundsInRoot.right <= turnOn.boundsInRoot.left)

        // Tapping Not Now removes the card and keeps the empty room
        notNow.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)
        assertEquals(1, notNowCount)
        assertNull(tagged(activity, GamePushAskCopy.TAG_CARD))
        assertTrue(byText(activity, "No games available").isNotEmpty())
    }

    @Test
    fun cardShowsAboveLobbyRowsAndTurnOnTriggersCallback() {
        var showAsk by mutableStateOf(true)
        var turnOnCount = 0
        val activity = showNarrow {
            MainRoomScreen(
                state = MainRoomUiState(
                    lobbies = listOf(
                        LobbySummary(
                            id = "lob-1",
                            name = "Willow's Table",
                            playerCount = 1,
                            capacity = 4,
                            memberUsernames = listOf("willow"),
                        ),
                    ),
                ),
                myUsername = "maple",
                isAdmin = false,
                canSendActions = true,
                blockedUsers = emptySet(),
                showPushAsk = showAsk,
                onPushAskTurnOn = {
                    turnOnCount += 1
                    showAsk = false
                },
                onPushAskNotNow = {},
                onCreateLobby = {},
                onCreateTournament = {},
                onJoinLobby = {},
                onSpectateGame = {},
                onJoinTournament = {},
                onSpectateTournament = {},
                onSendChat = {},
                onDraftChange = {},
                onOpenStats = {},
                onOpenPlayers = {},
                onOpenSettings = {},
                onOpenAdmin = {},
                onInspectUser = {},
                onReportUser = { _, _ -> },
                onBlockUser = {},
            )
        }

        val card = tagged(activity, GamePushAskCopy.TAG_CARD)
        val lobbyName = byText(activity, "Willow's Table").firstOrNull()
        assertNotNull(card)
        assertNotNull(lobbyName)
        assertTrue("Card must sit above lobby rows", card!!.boundsInRoot.bottom <= lobbyName!!.boundsInRoot.top)

        val turnOn = tagged(activity, GamePushAskCopy.TAG_TURN_ON)!!
        turnOn.config[SemanticsActions.OnClick].action?.invoke()
        frames(10)
        assertEquals(1, turnOnCount)
        assertNull(tagged(activity, GamePushAskCopy.TAG_CARD))
        assertTrue(byText(activity, "Willow's Table").isNotEmpty())
    }

    @Test
    fun credentialStorePersistsExactSharedPreferencesKeys() {
        val prefs = app.getSharedPreferences("bab_online_prefs", Context.MODE_PRIVATE)
        prefs.edit().clear().commit()

        val store = CredentialStore(app)
        assertFalse(store.loadNewGamePushAskDue())
        assertFalse(store.loadNewGamePushAskAnswered())

        store.saveNewGamePushAskDue(true)
        store.saveNewGamePushAskAnswered(true)

        assertTrue(prefs.getBoolean("newGamePushAskDue", false))
        assertTrue(prefs.getBoolean("newGamePushAskAnswered", false))
        assertTrue(store.loadNewGamePushAskDue())
        assertTrue(store.loadNewGamePushAskAnswered())
    }
}
