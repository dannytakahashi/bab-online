package com.babonline.android.ui.game

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.Composable
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import com.babonline.android.BabApplication
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.ConnectionUiState
import com.babonline.android.store.SameRoomNotice
import com.babonline.android.store.SameRoomNoticeAction
import com.babonline.android.store.VoicePeerUi
import com.babonline.android.store.VoiceUiState
import com.babonline.android.theme.BabTheme
import com.babonline.android.ui.components.GlobalFloatingOverlays
import com.babonline.android.ui.components.SameRoomNoticePill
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
 * Same room in the voice panel and its pill (docs/claude/voice.md "Same room"): the row's toggle (label "Same
 * room as <name>", selected and On / Off), the tag, the old-client line, and the two-button notice as a polite
 * live region whose buttons run their actions.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = BabApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SameRoomControlsTest {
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

    private fun frames(n: Int = 10) = repeat(n) { shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(40)) }

    private fun show(qualifiers: String = "w411dp-h891dp-port-xhdpi", content: @Composable () -> Unit): ComponentActivity {
        RuntimeEnvironment.setQualifiers(qualifiers)
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent { BabTheme { Column { content() } } }
        frames()
        return controller.get()
    }

    private fun nodes(activity: ComponentActivity): List<SemanticsNode> {
        fun find(v: View): List<RootForTest> = when {
            v is RootForTest -> listOf(v)
            v is ViewGroup -> (0 until v.childCount).flatMap { find(v.getChildAt(it)) }
            else -> emptyList()
        }
        fun all(n: SemanticsNode): List<SemanticsNode> = listOf(n) + n.children.flatMap { all(it) }
        return roots(activity).flatMap { find(it) }.distinct().onEach { it.measureAndLayoutForTest() }
            .flatMap { all(it.semanticsOwner.rootSemanticsNode) }
    }

    /** The activity's window plus every other window (a ModalBottomSheet is its own). */
    private fun roots(activity: ComponentActivity): List<View> {
        val global = ReflectionHelpers.callStaticMethod<Any>(Class.forName("android.view.WindowManagerGlobal"), "getInstance")
        val views = ReflectionHelpers.getField<List<View>>(global, "mViews").toList()
        return listOf(activity.window.decorView) + views.filter { it !== activity.window.decorView }
    }

    private fun sheetRoots(activity: ComponentActivity): List<View> = roots(activity).drop(1)

    private fun contains(root: View, tag: String): Boolean {
        fun find(v: View): List<RootForTest> = when {
            v is RootForTest -> listOf(v)
            v is ViewGroup -> (0 until v.childCount).flatMap { find(v.getChildAt(it)) }
            else -> emptyList()
        }
        fun all(n: SemanticsNode): List<SemanticsNode> = listOf(n) + n.children.flatMap { all(it) }
        return find(root).flatMap { all(it.semanticsOwner.rootSemanticsNode) }
            .any { it.config.getOrNull(SemanticsProperties.TestTag) == tag }
    }

    private fun tagged(activity: ComponentActivity, tag: String) =
        nodes(activity).firstOrNull { it.config.getOrNull(SemanticsProperties.TestTag) == tag }

    private fun texts(activity: ComponentActivity) =
        nodes(activity).flatMap { it.config.getOrNull(SemanticsProperties.Text).orEmpty() }.map { it.text }

    @Test
    fun theRowsToggleIsLabelledSelectedAndTagged() {
        var taps = 0
        val activity = show {
            VoicePeerRow(
                peer = VoicePeerUi(socketId = "s-1", username = "Dad", isSameRoom = true, sameRoomCapable = false, sameRoomButton = true),
                onToggleMute = {},
                onVolumeChange = {},
                onToggleSameRoom = { taps++ },
            )
            VoicePeerRow(
                peer = VoicePeerUi(socketId = "s-2", username = "Gma", sameRoomButton = true),
                onToggleMute = {},
                onVolumeChange = {},
            )
            VoicePeerRow(
                peer = VoicePeerUi(socketId = "s-3", username = "Player"),
                onToggleMute = {},
                onVolumeChange = {},
            )
        }
        val dad = tagged(activity, "voiceSameRoom.Dad")!!
        assertEquals(listOf("Same room as Dad"), dad.config[SemanticsProperties.ContentDescription])
        assertEquals(true, dad.config.getOrNull(SemanticsProperties.Selected))
        assertEquals("On", dad.config.getOrNull(SemanticsProperties.StateDescription))
        dad.config[SemanticsActions.OnClick].action!!.invoke()
        assertEquals(1, taps)

        val gma = tagged(activity, "voiceSameRoom.Gma")!!
        assertEquals(false, gma.config.getOrNull(SemanticsProperties.Selected))
        assertEquals("Off", gma.config.getOrNull(SemanticsProperties.StateDescription))

        // no answer for this room or no name the server knows: no button
        assertNull(tagged(activity, "voiceSameRoom.Player"))
        // the tag and the old-client line on Dad's row only
        assertNotNull(tagged(activity, "voiceSameRoomTag.Dad"))
        assertNull(tagged(activity, "voiceSameRoomTag.Gma"))
        assertTrue(texts(activity).contains("Ask Dad to mute you. Dad's app can't do this yet."))
        assertNull(tagged(activity, "voiceSameRoomOldClient.Gma"))
    }

    @Test
    fun aLongNameKeepsTheTagsWholeOnAPhone() {
        // the longest name (20 characters) as a grouped spectator with an old app: two icon buttons share the line
        val long = "Grandmother_Jo_12345"
        for (qualifiers in listOf("w320dp-h640dp-port-xhdpi", "w360dp-h780dp-port-xhdpi", "w411dp-h891dp-port-xhdpi")) {
            val activity = show(qualifiers) {
                // the voice panel's own padding
                Column(Modifier.padding(horizontal = 16.dp)) {
                    VoicePeerRow(
                        peer = VoicePeerUi(
                            socketId = "s-1", username = long, isSpectator = true,
                            isSameRoom = true, sameRoomCapable = false, sameRoomButton = true,
                        ),
                        onToggleMute = {},
                        onVolumeChange = {},
                    )
                }
            }
            val density = activity.resources.displayMetrics.density
            val name = tagged(activity, "voicePeerName.$long")!!.boundsInRoot
            val watching = tagged(activity, "voiceWatchingTag.$long")!!.boundsInRoot
            val tag = tagged(activity, "voiceSameRoomTag.$long")!!.boundsInRoot
            val button = tagged(activity, "voiceSameRoom.$long")!!.boundsInRoot
            for ((what, r) in listOf("(watching)" to watching, "Same room" to tag)) {
                // one line of 12 sp text, as wide as its words
                assertTrue("$qualifiers $what is one line: $r", r.height < 24 * density)
                assertTrue("$qualifiers $what is not squeezed: $r", r.width > 40 * density)
                assertTrue("$qualifiers $what stays left of the buttons: $r", r.right <= button.left + 0.5f)
            }
            assertFalse("$qualifiers the tags never overlap: $watching $tag", watching.overlaps(tag))
            assertFalse("$qualifiers the name and a tag never overlap", name.overlaps(watching) || name.overlaps(tag))
            assertTrue("$qualifiers the toggle is on screen: $button", button.right <= activity.resources.displayMetrics.widthPixels)
            close()
        }
    }

    @Test
    fun theVoicePanelShowsTheNoticeInItsOwnWindow() {
        val notice = SameRoomNotice(
            id = 9,
            key = "note:Mom",
            text = "Mom marked you as in the same room.",
            actions = listOf(SameRoomNoticeAction("Undo", primary = true) {}),
            durationMs = 300,
        )
        val pressed = mutableListOf<Pair<Long, Int>>()
        val expired = mutableListOf<Long>()
        val activity = show {
            GlobalFloatingOverlays(
                connection = ConnectionUiState(isConnected = true),
                isSignedIn = true,
                restoreRetrying = false,
                toast = null,
                badgeBatch = null,
                onDismissToast = {},
                onDismissBadge = {},
                sameRoomNotice = notice,
                onSameRoomExpired = { expired.add(it) },
                sameRoomNoticeInVoicePanel = true,
            )
            VoicePanelSheet(
                voice = VoiceUiState(),
                onDismiss = {},
                onToggleSelfMute = {},
                onTogglePeerMute = {},
                onSetPeerVolume = { _, _ -> },
                sameRoomNotice = notice,
                onSameRoomAction = { id, index -> pressed.add(id to index) },
            )
        }
        frames(40)
        // drawn in the sheet's window, not under its scrim in the activity's
        assertFalse("no pill under the sheet", contains(activity.window.decorView, "sameRoomNotice"))
        assertTrue("the pill is in the sheet", sheetRoots(activity).any { contains(it, "sameRoomNotice") })
        tagged(activity, "sameRoomNotice.action.0")!!.config[SemanticsActions.OnClick].action!!.invoke()
        assertEquals(listOf(9L to 0), pressed)
        // its time still runs (the overlay's delay runs on real time here: a short notice, waited for)
        val until = System.currentTimeMillis() + 5_000
        while (expired.isEmpty() && System.currentTimeMillis() < until) {
            Thread.sleep(20)
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(20))
        }
        assertEquals(listOf(9L), expired)
    }

    @Test
    fun theNoticeIsAPoliteLiveRegionWithRealButtons() {
        val pressed = mutableListOf<Int>()
        val notice = SameRoomNotice(
            id = 7,
            key = "hint:Dad",
            text = "You and Dad look like you're on the same Wi-Fi. Sitting together?",
            actions = listOf(SameRoomNoticeAction("Same room", primary = true) {}, SameRoomNoticeAction("No thanks") {}),
            durationMs = SameRoomNotice.HINT_MS,
        )
        val activity = show { SameRoomNoticePill(notice = notice, onAction = { pressed.add(it) }) }
        val pill = tagged(activity, "sameRoomNotice")!!
        assertEquals(LiveRegionMode.Polite, pill.config.getOrNull(SemanticsProperties.LiveRegion))
        assertTrue(texts(activity).contains(notice.text))
        assertTrue(texts(activity).containsAll(listOf("Same room", "No thanks")))
        assertFalse("nothing takes focus", nodes(activity).any { it.config.getOrNull(SemanticsProperties.Focused) == true })
        tagged(activity, "sameRoomNotice.action.1")!!.config[SemanticsActions.OnClick].action!!.invoke()
        tagged(activity, "sameRoomNotice.action.0")!!.config[SemanticsActions.OnClick].action!!.invoke()
        assertEquals(listOf(1, 0), pressed)
    }
}
