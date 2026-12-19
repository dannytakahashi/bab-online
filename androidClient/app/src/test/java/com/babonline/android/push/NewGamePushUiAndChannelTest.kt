package com.babonline.android.push

import android.Manifest
import android.app.NotificationManager
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.unit.Density
import com.babonline.android.BabApplication
import com.babonline.android.network.ServerConfig
import com.babonline.android.store.ConnectionUiState
import com.babonline.android.store.PushUiState
import com.babonline.android.store.ToastAction
import com.babonline.android.store.ToastNotice
import com.babonline.android.theme.BabTheme
import com.babonline.android.ui.components.GlobalFloatingOverlays
import com.babonline.android.ui.profile.NewGameNotificationsSection
import com.google.firebase.messaging.RemoteMessage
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
class NewGamePushUiAndChannelTest {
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

    private fun frames(n: Int = 10) = repeat(n) { shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(40)) }

    private fun show(fontScale: Float = 1f, content: @Composable () -> Unit): ComponentActivity {
        RuntimeEnvironment.setQualifiers("w360dp-h740dp-port-xhdpi")
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        launched = controller
        controller.get().setContent {
            val base = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(base.density, fontScale = fontScale)) {
                BabTheme { Column { content() } }
            }
        }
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
        return find(activity.window.decorView).distinct().onEach { it.measureAndLayoutForTest() }
            .flatMap { all(it.semanticsOwner.rootSemanticsNode) }
    }

    private fun tagged(activity: ComponentActivity, tag: String) =
        nodes(activity).firstOrNull { it.config.getOrNull(SemanticsProperties.TestTag) == tag }

    @Test
    fun notificationChannelNewGamesIsCreatedOnAppStart() {
        val nm = app.getSystemService(NotificationManager::class.java)
        assertNotNull(nm)
        val channel = nm.getNotificationChannel(PushConfig.CHANNEL_ID_NEW_GAMES)
        assertNotNull("Expected notification channel 'new_games'", channel)
        assertEquals("New games", channel.name.toString())
        assertEquals(NotificationManager.IMPORTANCE_HIGH, channel.importance)
    }

    @Test
    fun foregroundNewGameMessageShowsNothing() {
        val nm = app.getSystemService(NotificationManager::class.java)
        val shadowNm = shadowOf(nm)
        nm.cancelAll()

        val svc = Robolectric.buildService(BabFirebaseMessagingService::class.java).create().get()
        val msg = RemoteMessage.Builder("sender@fcm.googleapis.com")
            .setMessageId("m-1")
            .addData("kind", "newGame")
            .addData("lobbyId", "lobby-fg")
            .build()
        svc.onMessageReceived(msg)

        assertTrue("Foreground newGame push must not post any notification", shadowNm.allNotifications.isEmpty())
    }

    @Test
    fun settingsSwitchAndDeniedBannerWorkWithTalkBackAndLargestFont() {
        var toggledTo: Boolean? = null
        var openedSettings = false
        val activity = show(fontScale = 2.0f) {
            NewGameNotificationsSection(
                pushState = PushUiState(
                    isAvailable = true,
                    enabled = false,
                    permissionDenied = true,
                ),
                onToggle = { toggledTo = it },
                onOpenNotificationSettings = { openedSettings = true },
            )
        }

        val switchNode = tagged(activity, "newGamePushSwitch")
        assertNotNull(switchNode)
        assertEquals(Role.Switch, switchNode!!.config.getOrNull(SemanticsProperties.Role))
        assertEquals(ToggleableState.Off, switchNode.config.getOrNull(SemanticsProperties.ToggleableState))
        val switchText = switchNode.config.getOrNull(SemanticsProperties.Text)?.joinToString(" ") { it.text }.orEmpty()
        assertTrue(switchText.contains("Notify me when someone starts a game"))
        // Touch target >= 48dp at xhdpi (96px)
        assertTrue("Switch row height should be >= 48dp", switchNode.boundsInRoot.height >= 96f)
        switchNode.config[SemanticsActions.OnClick].action?.invoke()
        assertEquals(true, toggledTo)

        val deniedNode = tagged(activity, "newGamePushDeniedNote")
        assertNotNull(deniedNode)
        assertEquals(LiveRegionMode.Polite, deniedNode!!.config.getOrNull(SemanticsProperties.LiveRegion))
        val deniedText = deniedNode.config.getOrNull(SemanticsProperties.Text)?.joinToString(" ") { it.text }.orEmpty()
        assertEquals("Allow notifications for BAB Online in Settings to get these.", deniedText)
        assertTrue("Denied note must stay visible within width", deniedNode.boundsInRoot.width > 0f)

        val openBtn = tagged(activity, "openNotificationSettingsButton")
        assertNotNull(openBtn)
        assertTrue("Settings button height should be >= 48dp", openBtn!!.boundsInRoot.height >= 96f)
        openBtn.config[SemanticsActions.OnClick].action?.invoke()
        assertTrue(openedSettings)
    }

    @Test
    fun alreadyStartedToastOffersWatchAction() {
        var watched = false
        var dismissed = false
        val activity = show(fontScale = 1.5f) {
            GlobalFloatingOverlays(
                connection = ConnectionUiState(isConnected = true, isSessionReady = true),
                isSignedIn = true,
                restoreRetrying = false,
                toast = ToastNotice(
                    id = 1L,
                    message = "That game has already started.",
                    isError = false,
                    action = ToastAction("Watch") { watched = true },
                ),
                badgeBatch = null,
                onDismissToast = { dismissed = true },
                onDismissBadge = {},
            )
        }

        val actionBtn = tagged(activity, "globalToastAction")
        assertNotNull(actionBtn)
        actionBtn!!.config[SemanticsActions.OnClick].action?.invoke()
        assertTrue(dismissed)
        assertTrue(watched)
    }

    @Test
    fun switchRemainsEnabledToTurnOffWhenUnavailableWhileOn() {
        var toggledTo: Boolean? = null
        val activity = show {
            NewGameNotificationsSection(
                pushState = PushUiState(
                    isAvailable = false,
                    enabled = true,
                    busy = false,
                ),
                onToggle = { toggledTo = it },
                onOpenNotificationSettings = {},
            )
        }

        val switchNode = tagged(activity, "newGamePushSwitch")
        assertNotNull(switchNode)
        assertFalse("Switch must remain enabled to turn off", SemanticsProperties.Disabled in switchNode!!.config)
        assertEquals(ToggleableState.On, switchNode.config.getOrNull(SemanticsProperties.ToggleableState))
        switchNode.config[SemanticsActions.OnClick].action?.invoke()
        assertEquals(false, toggledTo)
    }

    @Test
    fun foregroundTestMessagePostsNotificationOnNewGamesChannelWithTestPushTag() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val nm = app.getSystemService(NotificationManager::class.java)
        val shadowNm = shadowOf(nm)
        nm.cancelAll()

        val svc = Robolectric.buildService(BabFirebaseMessagingService::class.java).create().get()
        val msg = RemoteMessage.Builder("sender@fcm.googleapis.com")
            .setMessageId("m-test-1")
            .addData("kind", "test")
            .build()
        svc.onMessageReceived(msg)

        val posted = shadowNm.getNotification(
            BabFirebaseMessagingService.TEST_NOTIFICATION_TAG,
            BabFirebaseMessagingService.TEST_NOTIFICATION_ID,
        )
        assertNotNull("Expected foreground test notification with tag 'test-push'", posted)
        assertEquals(PushConfig.CHANNEL_ID_NEW_GAMES, posted!!.channelId)
        assertEquals("BAB Online", posted.extras.getString("android.title"))
        assertEquals(
            "Test notification: game notifications work on this device.",
            posted.extras.getString("android.text"),
        )
    }

    @Test
    fun sendTestNotificationRowShowsOnlyWithSwitchOnAndCapAndDisplaysResultLiveRegion() {
        // 1. Hidden when switch is off even if serverCanTest is true
        var activity = show {
            NewGameNotificationsSection(
                pushState = PushUiState(isAvailable = true, enabled = false, serverCanTest = true),
                onToggle = {},
                onOpenNotificationSettings = {},
            )
        }
        assertNull(tagged(activity, "sendTestPushRow"))
        tearDown()

        // 2. Hidden when switch is on but serverCanTest is false (older server)
        activity = show {
            NewGameNotificationsSection(
                pushState = PushUiState(isAvailable = true, enabled = true, serverCanTest = false),
                onToggle = {},
                onOpenNotificationSettings = {},
            )
        }
        assertNull(tagged(activity, "sendTestPushRow"))
        tearDown()

        // 3. Shown when enabled && serverCanTest; click triggers callback; result line uses Polite live region
        var sentCount = 0
        activity = show(fontScale = 2.0f) {
            NewGameNotificationsSection(
                pushState = PushUiState(
                    isAvailable = true,
                    enabled = true,
                    serverCanTest = true,
                    testResultMessage = PushRegistrationController.TEST_SENT_LINE,
                    testResultIsSent = true,
                ),
                onToggle = {},
                onOpenNotificationSettings = {},
                onSendTestNotification = { sentCount += 1 },
            )
        }
        val row = tagged(activity, "sendTestPushRow")
        assertNotNull(row)
        assertTrue("Row height should be >= 48dp", row!!.boundsInRoot.height >= 96f)
        row.config[SemanticsActions.OnClick].action?.invoke()
        assertEquals(1, sentCount)

        val resultNote = tagged(activity, "testPushResultNote")
        assertNotNull(resultNote)
        assertEquals(LiveRegionMode.Polite, resultNote!!.config.getOrNull(SemanticsProperties.LiveRegion))
        val resultText = resultNote.config.getOrNull(SemanticsProperties.Text)?.joinToString(" ") { it.text }.orEmpty()
        assertEquals("Sent. It should arrive in a few seconds.", resultText)
        assertNull(tagged(activity, "openNotificationSettingsButton"))
        tearDown()

        // 4. When notifications/channel are off in OS Settings, shows note + Open Notification Settings button
        var openedSettings = false
        activity = show {
            NewGameNotificationsSection(
                pushState = PushUiState(
                    isAvailable = true,
                    enabled = true,
                    serverCanTest = true,
                    testResultMessage = PushRegistrationController.TEST_NOTIFICATIONS_OFF_LINE,
                    testResultIsSent = false,
                    testResultNeedsSettings = true,
                ),
                onToggle = {},
                onOpenNotificationSettings = { openedSettings = true },
            )
        }
        val offNote = tagged(activity, "testPushResultNote")
        assertNotNull(offNote)
        assertEquals(
            "Notifications are off for BAB Online in Android Settings.",
            offNote!!.config.getOrNull(SemanticsProperties.Text)?.joinToString(" ") { it.text }.orEmpty(),
        )
        val openBtn = tagged(activity, "openNotificationSettingsButton")
        assertNotNull(openBtn)
        openBtn!!.config[SemanticsActions.OnClick].action?.invoke()
        assertTrue(openedSettings)
    }

    @Test
    fun areNewGameNotificationsEnabledDetectsDisabledChannel() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        PushConfig.createNotificationChannel(app)
        assertTrue(PushConfig.areNewGameNotificationsEnabled(app))

        val nm = app.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            android.app.NotificationChannel(
                PushConfig.CHANNEL_ID_NEW_GAMES,
                PushConfig.CHANNEL_NAME_NEW_GAMES,
                NotificationManager.IMPORTANCE_NONE,
            ),
        )
        assertFalse(PushConfig.areNewGameNotificationsEnabled(app))
    }
}
