package com.babonline.android.ui.profile

import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.view.inspector.WindowInspector
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.Density
import com.babonline.android.BabApplication
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.AuthUiState
import com.babonline.android.store.ProfileUiState
import com.babonline.android.store.PushUiState
import com.babonline.android.store.SoundPrefsState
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
class SettingsScreenTest {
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

    private fun frames(n: Int = 10) = repeat(n) {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(40))
    }

    private fun show(
        fontScale: Float = 1f,
        qualifiers: String = "w360dp-h1200dp-port-xhdpi",
        content: @Composable () -> Unit,
    ): ComponentActivity {
        RuntimeEnvironment.setQualifiers(qualifiers)
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent {
            val base = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(base.density, fontScale = fontScale)) {
                BabTheme { content() }
            }
        }
        frames()
        return controller.get()
    }

    private fun nodes(activity: ComponentActivity, merged: Boolean = true): List<SemanticsNode> {
        fun find(v: View): List<RootForTest> = when {
            v is RootForTest -> listOf(v)
            v is ViewGroup -> (0 until v.childCount).flatMap { find(v.getChildAt(it)) }
            else -> emptyList()
        }
        fun all(n: SemanticsNode): List<SemanticsNode> = listOf(n) + n.children.flatMap { all(it) }
        return (listOf(activity.window.decorView) + WindowInspector.getGlobalWindowViews())
            .distinct()
            .flatMap(::find)
            .distinct()
            .onEach { it.measureAndLayoutForTest() }
            .flatMap {
                val root = if (merged) it.semanticsOwner.rootSemanticsNode else it.semanticsOwner.unmergedRootSemanticsNode
                all(root)
            }
    }

    private fun tagged(activity: ComponentActivity, tag: String): SemanticsNode? =
        nodes(activity, merged = true).firstOrNull { it.config.getOrNull(SemanticsProperties.TestTag) == tag }

    private fun allTexts(activity: ComponentActivity): List<String> =
        nodes(activity, merged = false)
            .flatMap { it.config.getOrNull(SemanticsProperties.Text).orEmpty() }
            .map { it.text }

    private fun clickTag(activity: ComponentActivity, tag: String) {
        val node = checkNotNull(tagged(activity, tag)) { "Missing tag $tag" }
        node.config[SemanticsActions.OnClick].action!!.invoke()
        frames()
    }

    private fun clickText(activity: ComponentActivity, text: String) {
        var node: SemanticsNode? = nodes(activity, merged = false).firstOrNull { n ->
            n.config.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text == text } ||
                text in n.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty()
        }
        while (node != null && SemanticsActions.OnClick !in node.config) node = node.parent
        checkNotNull(node) { "Missing clickable '$text' in ${allTexts(activity)}" }
            .config[SemanticsActions.OnClick].action!!.invoke()
        frames()
    }

    private fun setFieldText(activity: ComponentActivity, label: String, value: String) {
        val field = nodes(activity, merged = true).firstOrNull { n ->
            SemanticsActions.SetText in n.config &&
                n.config.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text == label }
        } ?: error("Missing text field labeled '$label'")
        field.config[SemanticsActions.SetText].action!!.invoke(AnnotatedString(value))
        frames()
    }

    @Test
    fun topLevelListsGroupsAndRowsInOrderWithNoAdminButtonForAdmins() {
        val activity = show {
            SettingsScreen(
                auth = AuthUiState(isSignedIn = true, username = "ann", isAdmin = true),
                profileState = ProfileUiState(),
                soundPrefs = SoundPrefsState(soundEnabled = true, volume = 0.7f, vibrateOnTurn = true),
                pushState = PushUiState(isAvailable = true, enabled = false),
                blockedUsers = emptySet(),
                onSelectScope = {},
                onPickPhoto = {},
                onSelectStockAvatar = {},
                onUpdateSoundEnabled = {},
                onUpdateVolume = {},
                onUpdateVibrateOnTurn = {},
                onToggleNewGamePush = {},
                onOpenNotificationSettings = {},
                onChangePassword = { _, _ -> },
                onUnblockUser = {},
                onDeleteAccount = {},
                onSignOut = {},
                onOpenGameHistory = {},
                onDismiss = {},
            )
        }

        val texts = allTexts(activity)
        assertFalse("Open Admin Panel must be removed", "Open Admin Panel" in texts)
        assertFalse("Old title must not appear", "Account & Settings" in texts)
        assertFalse("Old group label must not appear", "Sound & Haptics" in texts)
        assertFalse("Old Notifications heading must not appear", "Notifications" in texts)

        assertTrue("Expected title 'Settings' in $texts", "Settings" in texts)

        val expectedBodyOrder = listOf(
            "ann",
            "Profile, statistics and badges",
            "Game History",
            "This device",
            "Table sounds",
            "Card, turn and trick sounds",
            "Vibrate on my turn",
            "Notify me when someone starts a game",
            "Account",
            "Change Password",
            "Blocked Users",
            "About",
            "Privacy Policy",
            "Terms of Use",
            "Sign Out",
            "Delete Account",
        )
        var lastIdx = -1
        for (label in expectedBodyOrder) {
            val idx = texts.indexOf(label)
            assertTrue("Expected '$label' in $texts", idx >= 0)
            assertTrue("Expected '$label' ($idx) after previous ($lastIdx) in $texts", idx > lastIdx)
            lastIdx = idx
        }

        // Verify section headings carry heading semantics for TalkBack
        val headings = nodes(activity, merged = true)
            .filter { SemanticsProperties.Heading in it.config }
            .flatMap { it.config.getOrNull(SemanticsProperties.Text).orEmpty() }
            .map { it.text }
        assertTrue("This device should be a heading: $headings", "This device" in headings)
        assertTrue("Account should be a heading: $headings", "Account" in headings)
        assertTrue("About should be a heading: $headings", "About" in headings)
    }

    @Test
    fun signOutAsksFirstCancelDoesNothingAndConfirmDismissesThenSignsOut() {
        val events = mutableListOf<String>()
        val activity = show {
            SettingsScreen(
                auth = AuthUiState(isSignedIn = true, username = "ann"),
                profileState = ProfileUiState(),
                soundPrefs = SoundPrefsState(),
                pushState = PushUiState(isAvailable = true),
                blockedUsers = emptySet(),
                onSelectScope = {},
                onPickPhoto = {},
                onSelectStockAvatar = {},
                onUpdateSoundEnabled = {},
                onUpdateVolume = {},
                onUpdateVibrateOnTurn = {},
                onChangePassword = { _, _ -> },
                onUnblockUser = {},
                onDeleteAccount = {},
                onSignOut = { events.add("signOut") },
                onOpenGameHistory = {},
                onDismiss = { events.add("dismiss") },
            )
        }

        // Tapping Sign Out opens dialog without signing out
        clickTag(activity, "settingsSignOutRow")
        assertTrue("Sign out?" in allTexts(activity))
        assertNotNull(tagged(activity, "signOutConfirmButton"))
        assertTrue(events.isEmpty())

        // Cancel dismisses dialog and does not sign out
        clickText(activity, "Cancel")
        assertFalse("Sign out?" in allTexts(activity))
        assertTrue(events.isEmpty())

        // Confirm closes Settings and then calls onSignOut once
        clickTag(activity, "settingsSignOutRow")
        clickTag(activity, "signOutConfirmButton")
        assertEquals(listOf("dismiss", "signOut"), events)
    }

    @Test
    fun backStepsSubScreenToSettingsToMainRoom() {
        var dismissedCount = 0
        val activity = show {
            SettingsScreen(
                auth = AuthUiState(isSignedIn = true, username = "ann"),
                profileState = ProfileUiState(),
                soundPrefs = SoundPrefsState(),
                pushState = PushUiState(isAvailable = true),
                blockedUsers = emptySet(),
                onSelectScope = {},
                onPickPhoto = {},
                onSelectStockAvatar = {},
                onUpdateSoundEnabled = {},
                onUpdateVolume = {},
                onUpdateVibrateOnTurn = {},
                onChangePassword = { _, _ -> },
                onUnblockUser = {},
                onDeleteAccount = {},
                onSignOut = {},
                onOpenGameHistory = {},
                onDismiss = { dismissedCount += 1 },
            )
        }

        // Navigate into Profile -> system Back returns to Settings (not dismissed)
        clickTag(activity, "settingsProfileRow")
        assertTrue("Profile" in allTexts(activity))
        assertEquals(0, dismissedCount)

        activity.onBackPressedDispatcher.onBackPressed()
        frames()
        assertTrue("Settings" in allTexts(activity))
        assertEquals(0, dismissedCount)

        // Navigate into Blocked Users -> app bar Back returns to Settings
        clickTag(activity, "settingsBlockedUsersRow")
        assertTrue("No blocked users" in allTexts(activity))
        clickText(activity, "Back")
        assertTrue("Settings" in allTexts(activity))
        assertEquals(0, dismissedCount)

        // System Back from top-level Settings dismisses to Main Room
        activity.onBackPressedDispatcher.onBackPressed()
        frames()
        assertEquals(1, dismissedCount)
    }

    @Test
    fun volumeSliderShowsOnlyWhileTableSoundsIsOnAndAllThreeSwitchesInvokeCallbacks() {
        var soundPrefs by mutableStateOf(SoundPrefsState(soundEnabled = true, volume = 0.6f, vibrateOnTurn = true))
        var pushState by mutableStateOf(PushUiState(isAvailable = true, enabled = false))
        val soundChanges = mutableListOf<Boolean>()
        val vibrateChanges = mutableListOf<Boolean>()
        val pushChanges = mutableListOf<Boolean>()

        val activity = show {
            SettingsScreen(
                auth = AuthUiState(isSignedIn = true, username = "ann"),
                profileState = ProfileUiState(),
                soundPrefs = soundPrefs,
                pushState = pushState,
                blockedUsers = emptySet(),
                onSelectScope = {},
                onPickPhoto = {},
                onSelectStockAvatar = {},
                onUpdateSoundEnabled = {
                    soundChanges.add(it)
                    soundPrefs = soundPrefs.copy(soundEnabled = it)
                },
                onUpdateVolume = { soundPrefs = soundPrefs.copy(volume = it) },
                onUpdateVibrateOnTurn = {
                    vibrateChanges.add(it)
                    soundPrefs = soundPrefs.copy(vibrateOnTurn = it)
                },
                onToggleNewGamePush = {
                    pushChanges.add(it)
                    pushState = pushState.copy(enabled = it)
                },
                onChangePassword = { _, _ -> },
                onUnblockUser = {},
                onDeleteAccount = {},
                onSignOut = {},
                onOpenGameHistory = {},
                onDismiss = {},
            )
        }

        // All three switches are merged Role.Switch rows
        val tableSwitch = tagged(activity, "settingsTableSoundsSwitch")!!
        val vibrateSwitch = tagged(activity, "settingsVibrateSwitch")!!
        val pushSwitch = tagged(activity, "newGamePushSwitch")!!
        assertEquals(Role.Switch, tableSwitch.config.getOrNull(SemanticsProperties.Role))
        assertEquals(Role.Switch, vibrateSwitch.config.getOrNull(SemanticsProperties.Role))
        assertEquals(Role.Switch, pushSwitch.config.getOrNull(SemanticsProperties.Role))

        // Slider is present while Table sounds is ON
        assertNotNull(tagged(activity, "settingsVolumeSlider"))

        // Toggle Table sounds OFF -> callback called and volume slider disappears
        clickTag(activity, "settingsTableSoundsSwitch")
        assertEquals(listOf(false), soundChanges)
        assertNull(tagged(activity, "settingsVolumeSlider"))

        // Toggle Table sounds back ON -> slider reappears
        clickTag(activity, "settingsTableSoundsSwitch")
        assertEquals(listOf(false, true), soundChanges)
        assertNotNull(tagged(activity, "settingsVolumeSlider"))

        // Toggle Vibrate and Push switches
        clickTag(activity, "settingsVibrateSwitch")
        assertEquals(listOf(false), vibrateChanges)
        clickTag(activity, "newGamePushSwitch")
        assertEquals(listOf(true), pushChanges)
    }

    @Test
    fun blockedUsersSummaryFormatsZeroOneTwoAndThreeNamesAndSubScreenUnblocks() {
        assertEquals("None", blockedUsersSummary(emptySet()))
        assertEquals("kim", blockedUsersSummary(setOf("kim")))
        assertEquals("kim and lee", blockedUsersSummary(setOf("lee", "kim")))
        assertEquals("3 people", blockedUsersSummary(setOf("lee", "kim", "zoe")))

        var blocked by mutableStateOf(setOf("lee", "kim"))
        val unblocked = mutableListOf<String>()
        val activity = show {
            SettingsScreen(
                auth = AuthUiState(isSignedIn = true, username = "ann"),
                profileState = ProfileUiState(),
                soundPrefs = SoundPrefsState(),
                pushState = PushUiState(isAvailable = true),
                blockedUsers = blocked,
                onSelectScope = {},
                onPickPhoto = {},
                onSelectStockAvatar = {},
                onUpdateSoundEnabled = {},
                onUpdateVolume = {},
                onUpdateVibrateOnTurn = {},
                onChangePassword = { _, _ -> },
                onUnblockUser = {
                    unblocked.add(it)
                    blocked = blocked - it
                },
                onDeleteAccount = {},
                onSignOut = {},
                onOpenGameHistory = {},
                onDismiss = {},
            )
        }

        assertTrue("kim and lee" in allTexts(activity))
        clickTag(activity, "settingsBlockedUsersRow")
        val subTexts = allTexts(activity)
        assertTrue("You don't see their chat, and they can't see yours." in subTexts)
        assertTrue("kim" in subTexts)
        assertTrue("lee" in subTexts)

        clickText(activity, "Unblock")
        assertEquals(listOf("kim"), unblocked)
    }

    @Test
    fun changePasswordEnforcesValidityRuleAndUsesUpdatedLabels() {
        var submitted: Pair<String, String>? = null
        val activity = show {
            SettingsScreen(
                auth = AuthUiState(isSignedIn = true, username = "ann"),
                profileState = ProfileUiState(),
                soundPrefs = SoundPrefsState(),
                pushState = PushUiState(isAvailable = true),
                blockedUsers = emptySet(),
                onSelectScope = {},
                onPickPhoto = {},
                onSelectStockAvatar = {},
                onUpdateSoundEnabled = {},
                onUpdateVolume = {},
                onUpdateVibrateOnTurn = {},
                onChangePassword = { c, n -> submitted = c to n },
                onUnblockUser = {},
                onDeleteAccount = {},
                onSignOut = {},
                onOpenGameHistory = {},
                onDismiss = {},
            )
        }

        clickTag(activity, "settingsChangePasswordRow")
        val texts = allTexts(activity)
        assertTrue("Current password" in texts)
        assertTrue("New password (at least 8 characters)" in texts)
        assertTrue("New password again" in texts)
        assertTrue("Your other devices will be signed out." in texts)
        assertFalse("Update Password" in texts)

        fun isSubmitEnabled(): Boolean =
            SemanticsProperties.Disabled !in tagged(activity, "changePasswordSubmit")!!.config

        // Empty -> disabled
        assertFalse(isSubmitEnabled())

        // Too short (<8) -> disabled
        setFieldText(activity, "Current password", "oldpass123")
        setFieldText(activity, "New password (at least 8 characters)", "short77")
        setFieldText(activity, "New password again", "short77")
        assertFalse(isSubmitEnabled())

        // Same as current -> disabled
        setFieldText(activity, "New password (at least 8 characters)", "oldpass123")
        setFieldText(activity, "New password again", "oldpass123")
        assertFalse(isSubmitEnabled())

        // Mismatch -> disabled
        setFieldText(activity, "New password (at least 8 characters)", "newpass1234")
        setFieldText(activity, "New password again", "newpass9999")
        assertFalse(isSubmitEnabled())

        // Valid -> enabled and submits
        setFieldText(activity, "New password again", "newpass1234")
        assertTrue(isSubmitEnabled())
        clickTag(activity, "changePasswordSubmit")
        assertEquals("oldpass123" to "newpass1234", submitted)
    }

    @Test
    fun deleteAccountHasNoCancelButtonAndClearsPasswordOnBack() {
        val activity = show {
            SettingsScreen(
                auth = AuthUiState(isSignedIn = true, username = "ann"),
                profileState = ProfileUiState(),
                soundPrefs = SoundPrefsState(),
                pushState = PushUiState(isAvailable = true),
                blockedUsers = emptySet(),
                onSelectScope = {},
                onPickPhoto = {},
                onSelectStockAvatar = {},
                onUpdateSoundEnabled = {},
                onUpdateVolume = {},
                onUpdateVibrateOnTurn = {},
                onChangePassword = { _, _ -> },
                onUnblockUser = {},
                onDeleteAccount = {},
                onSignOut = {},
                onOpenGameHistory = {},
                onDismiss = {},
            )
        }

        clickTag(activity, "settingsDeleteAccountRow")
        assertFalse("Delete Account must not have a Cancel button", "Cancel" in allTexts(activity))
        assertTrue(SemanticsProperties.Disabled in tagged(activity, "deleteAccountSubmit")!!.config)

        setFieldText(activity, "Confirm password", "secret123")
        assertFalse(SemanticsProperties.Disabled in tagged(activity, "deleteAccountSubmit")!!.config)

        // Back leaves Delete Account and clears the typed password
        activity.onBackPressedDispatcher.onBackPressed()
        frames()
        assertTrue("Settings" in allTexts(activity))

        // Re-entering Delete Account has an empty password field (button disabled again)
        clickTag(activity, "settingsDeleteAccountRow")
        assertTrue(
            "Typed password must be cleared after leaving Delete Account",
            SemanticsProperties.Disabled in tagged(activity, "deleteAccountSubmit")!!.config,
        )
    }

    @Test
    fun everyRowIsAtLeast48DpAtFontScale200() {
        val activity = show(fontScale = 2.0f, qualifiers = "w360dp-h2400dp-port-xhdpi") {
            SettingsScreen(
                auth = AuthUiState(isSignedIn = true, username = "ann"),
                profileState = ProfileUiState(),
                soundPrefs = SoundPrefsState(soundEnabled = true, volume = 0.8f, vibrateOnTurn = true),
                pushState = PushUiState(isAvailable = true, enabled = false, permissionDenied = true),
                blockedUsers = setOf("kim", "lee"),
                onSelectScope = {},
                onPickPhoto = {},
                onSelectStockAvatar = {},
                onUpdateSoundEnabled = {},
                onUpdateVolume = {},
                onUpdateVibrateOnTurn = {},
                onChangePassword = { _, _ -> },
                onUnblockUser = {},
                onDeleteAccount = {},
                onSignOut = {},
                onOpenGameHistory = {},
                onDismiss = {},
            )
        }

        // At xhdpi (density = 2.0), 48dp == 96px
        val rowTags = listOf(
            "settingsProfileRow",
            "settingsGameHistoryRow",
            "settingsTableSoundsSwitch",
            "settingsVibrateSwitch",
            "newGamePushSwitch",
            "openNotificationSettingsButton",
            "settingsChangePasswordRow",
            "settingsBlockedUsersRow",
            "settingsSignOutRow",
            "settingsDeleteAccountRow",
        )
        for (tag in rowTags) {
            val node = checkNotNull(tagged(activity, tag)) { "Missing row tag $tag" }
            assertTrue(
                "Row '$tag' height ${node.boundsInRoot.height}px should be >= 96px (48dp) at fontScale 2.0",
                node.boundsInRoot.height >= 96f,
            )
        }
    }
}
