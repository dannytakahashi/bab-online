package com.babonline.android.ui.game

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import com.babonline.android.BabApplication
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.SameRoomNotice
import com.babonline.android.store.SameRoomNoticeAction
import com.babonline.android.store.VoicePeerUi
import com.babonline.android.theme.BabTheme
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

    private fun show(content: @Composable () -> Unit): ComponentActivity {
        RuntimeEnvironment.setQualifiers("w411dp-h891dp-port-xhdpi")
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
        return find(activity.window.decorView).onEach { it.measureAndLayoutForTest() }
            .flatMap { all(it.semanticsOwner.rootSemanticsNode) }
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
