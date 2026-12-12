package com.babonline.android

import android.view.accessibility.AccessibilityNodeInfo
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.babonline.android.store.VoicePeerUi
import com.babonline.android.theme.BabTheme
import com.babonline.android.ui.game.VoicePeerRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The voice panel's Same room toggle as TalkBack gets it: the real AccessibilityNodeInfo the platform builds
 * (Robolectric's SameRoomControlsTest checks the Compose semantics, not this mapping). One focusable, clickable
 * node, labelled "Same room as <name>", checkable, its checked state following the tap, state read as
 * "On" / "Off", and never also "selected" (TalkBack would then say "Selected" as well).
 */
@RunWith(AndroidJUnit4::class)
class SameRoomAccessibilityAndroidTest {
    @get:Rule
    val composeRule = createComposeRule()

    private fun walk(node: AccessibilityNodeInfo): Sequence<AccessibilityNodeInfo> = sequence {
        yield(node)
        for (i in 0 until node.childCount) node.getChild(i)?.let { yieldAll(walk(it)) }
    }

    private fun houseOf(name: String): AccessibilityNodeInfo {
        val uiAuto = InstrumentationRegistry.getInstrumentation().uiAutomation
        var found: AccessibilityNodeInfo? = null
        for (i in 0 until 50) {
            val label = uiAuto.rootInActiveWindow?.let { root -> walk(root).firstOrNull { it.contentDescription?.toString() == "Same room as $name" } }
            found = generateSequence(label) { it.parent }.firstOrNull { it.isClickable }
            if (found != null) break
            Thread.sleep(100)
        }
        return found ?: throw AssertionError("no clickable node labelled Same room as $name")
    }

    @Test
    fun theHouseToggleReadsAsAnOnOffToggle() {
        var grouped by mutableStateOf(false)
        composeRule.setContent {
            BabTheme {
                Column {
                    VoicePeerRow(
                        peer = VoicePeerUi(socketId = "s-1", username = "Dad", isSameRoom = grouped, sameRoomButton = true),
                        onToggleMute = {},
                        onVolumeChange = {},
                        onToggleSameRoom = { grouped = !grouped },
                    )
                }
            }
        }
        composeRule.waitForIdle()

        val off = houseOf("Dad")
        assertTrue(off.isFocusable)
        assertTrue(off.isCheckable)
        assertFalse(off.isChecked)
        assertFalse("selected would make TalkBack also say Selected", off.isSelected)
        assertEquals("Off", off.stateDescription?.toString())
        val density = InstrumentationRegistry.getInstrumentation().targetContext.resources.displayMetrics.density
        val box = android.graphics.Rect().also { off.getBoundsInScreen(it) }
        assertTrue("48dp touch target, got ${box.width()}x${box.height()}px", box.width() >= (48 * density).toInt() - 1 && box.height() >= (48 * density).toInt() - 1)

        assertTrue(off.performAction(AccessibilityNodeInfo.ACTION_CLICK))
        composeRule.waitForIdle()
        var on = houseOf("Dad")
        for (i in 0 until 50) {
            if (on.isChecked) break
            Thread.sleep(100)
            on = houseOf("Dad")
        }
        assertTrue("the tap through accessibility turns it on", on.isChecked)
        assertFalse(on.isSelected)
        assertEquals("On", on.stateDescription?.toString())
    }
}
