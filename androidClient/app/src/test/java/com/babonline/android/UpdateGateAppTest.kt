package com.babonline.android

import android.Manifest
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.media.SoundPool
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.VibratorManager
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.view.inputmethod.InputMethodManager
import android.view.inspector.WindowInspector
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.AccessibilityAction
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.SemanticsPropertyKey
import androidx.compose.ui.semantics.getOrNull
import com.babonline.android.contract.SocketEvents
import com.babonline.android.model.BidClockState
import com.babonline.android.model.PlayerProfileData
import com.babonline.android.model.TableState
import com.babonline.android.network.ServerConfig
import com.babonline.android.network.SocketService
import com.babonline.android.network.SocketTransport
import com.babonline.android.platform.SoundManager
import com.babonline.android.store.AppScreen
import com.babonline.android.store.TableCue
import com.babonline.android.store.UpdateRequiredNotice
import com.babonline.android.table.CardBitmapCache
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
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
import org.robolectric.shadows.ShadowMediaPlayer
import org.robolectric.util.ReflectionHelpers
import java.time.Duration

/**
 * The update screen in the real [BabApplication] and [MainActivity], without a connection.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = BabApplication::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class UpdateGateAppTest {
    private val app get() = RuntimeEnvironment.getApplication() as BabApplication
    private val notice = UpdateRequiredNotice("Please update", UpdateRequiredNotice.DEFAULT_URL, 1)

    @Before
    fun neverConnect() {
        // MainActivity connects on its first start; nothing here may reach a server.
        ServerConfig.overrideUrl = "http://127.0.0.1:9"
        ReflectionHelpers.setField(app, "connectedOnce", true)
        // Frames follow the clock, or an endless animation never lets the looper go idle.
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
    }

    private fun gate(on: Boolean) = app.store.updateConnection { it.copy(updateRequired = if (on) notice else null) }

    /** Runs what is due on the main thread; [sound]'s own thread too when given. */
    private fun idle(sound: SoundManager? = null, ms: Long = 0) {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))
        sound?.let { shadowOf(ReflectionHelpers.getField<Handler>(it, "handler").looper).idle() }
    }

    // ---------- Application wiring ----------

    @Test
    fun applicationShutsVoiceDownOnScreensWithoutVoice() {
        idle()
        for (screen in listOf(AppScreen.MAIN_ROOM, AppScreen.SIGN_IN, AppScreen.REGISTER)) {
            app.store.setScreen(AppScreen.GAME)
            idle()
            app.store.updateVoice { it.copy(voiceFullNotice = "left over") }
            idle()
            assertEquals("left over", app.store.voice.value.voiceFullNotice)
            app.store.setScreen(screen)
            idle()
            assertNull("$screen", app.store.voice.value.voiceFullNotice)
        }
    }

    @Test
    fun noVibrationWhileGated() {
        val vibrator = shadowOf((app.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator)
        gate(true)
        app.haptics.mediumImpact()
        app.haptics.success()
        assertFalse(vibrator.isVibrating)
        app.haptics.isForeground = false
        app.socketService.onEnterForeground()
        assertTrue("the turn vibration works again after the gate", app.haptics.isForeground)
        gate(false)
        app.haptics.mediumImpact()
        assertTrue(vibrator.isVibrating)
    }

    private fun played(sound: SoundManager): Int =
        ReflectionHelpers.getField<List<*>>(
            shadowOf(ReflectionHelpers.getField<SoundPool>(sound, "soundPool")),
            "playedSounds",
        ).size

    @Test
    fun noTableSoundPlaysWhileGated() {
        val cues = listOf(
            TableCue.DrawCardSound(1),
            TableCue.DealSound,
            TableCue.CardPlayedSound(2, isMine = false, overTrump = false),
            TableCue.TrickWonSound(2, isOurs = true),
            TableCue.HandEndedSound(made = true, isPureSpectator = false),
            TableCue.GameEndedSound("win"),
            TableCue.TurnOpened("g1", 1, "play", 1),
        )
        idle(app.sound)
        fun playAll(): Int {
            val before = played(app.sound)
            for (cue in cues) {
                app.sound.handleCue(cue)
                // Past the turn reminder's 5 s.
                idle(app.sound)
                idle(app.sound, ms = 6_000)
            }
            app.sound.playLocalCardTap()
            idle(app.sound)
            return played(app.sound) - before
        }
        gate(true)
        assertEquals(0, playAll())
        gate(false)
        assertEquals(cues.size + 1, playAll())
    }

    private fun tune(): MediaPlayer? = ReflectionHelpers.getField(app.sound, "tunePlayer")

    @Test
    fun bidClockTuneDoesNotStartOrRestartUnderTheUpdateScreen() {
        ShadowMediaPlayer.setMediaInfoProvider { ShadowMediaPlayer.MediaInfo(30_000, 0) }
        fun runningClock() = BidClockState(1, SystemClock.elapsedRealtime() + 20_000, 30_000)
        app.store.updateTable { TableState(gameId = "g1", bidClock = runningClock()) }

        app.socketService.onEnterForeground()
        idle(app.sound)
        assertNotNull("the tune plays at an ordinary table", tune())
        gate(true)
        app.sound.onPrefsUpdated(true, 0.5f, runningClock())
        repeat(10) { idle(app.sound, ms = 20) }
        assertNull("a settings change while gated lets it fade out", tune())
        gate(false)
        app.sound.syncBidClock(runningClock(), null)
        idle(app.sound)
        assertNotNull(tune())
        app.sound.cancelPendingForSnapshotOrReset(hardStopTune = true)
        idle(app.sound)
        assertNull(tune())

        gate(true)
        app.socketService.onEnterForeground()
        app.sound.syncBidClock(runningClock(), null)
        app.sound.onPrefsUpdated(true, 0.5f, runningClock())
        idle(app.sound)
        assertNull("no tune while gated", tune())

        gate(false)
        app.sound.syncBidClock(runningClock(), null)
        idle(app.sound)
        assertNotNull(tune())
    }

    @Test
    fun theNoticeStopsATuneThatIsPlayingAndEverySoundStillToCome() {
        ShadowMediaPlayer.setMediaInfoProvider { ShadowMediaPlayer.MediaInfo(30_000, 0) }
        val sound = SoundManager(app)
        val socket = object : SocketTransport {
            val listeners = mutableMapOf<String, (Array<out Any?>) -> Unit>()
            override val id = "s1"
            override fun connected() = true
            override fun on(event: String, listener: (Array<out Any?>) -> Unit) { listeners[event] = listener }
            override fun off() = Unit
            override fun emit(event: String, vararg args: Any) = Unit
            override fun connect() = Unit
            override fun disconnect() = Unit
            override fun close() = Unit
        }
        SocketService(app.appScope, app.store, app.credentials, sound = sound, socketFactory = { socket }).connect()
        sound.syncBidClock(BidClockState(1, SystemClock.elapsedRealtime() + 20_000, 30_000), null)
        idle(sound)
        assertNotNull(ReflectionHelpers.getField<MediaPlayer?>(sound, "tunePlayer"))
        // This sound engine knows nothing of the gate: what waits must be cancelled, or it would play after a quick lift.
        sound.handleCue(TableCue.TurnOpened("g1", 1, "play", 1))
        sound.handleCue(TableCue.DrawCardSound(1))
        sound.handleCue(TableCue.DrawCardSound(2))
        idle(sound)
        assertEquals("only the first draw so far", 1, played(sound))
        socket.listeners.getValue(SocketEvents.Server.UPDATE_REQUIRED).invoke(arrayOf(JSONObject()))
        idle(sound)
        idle(sound)
        assertNotNull(app.store.connection.value.updateRequired)
        assertNull(ReflectionHelpers.getField<MediaPlayer?>(sound, "tunePlayer"))
        idle(sound, ms = 6_000)
        assertEquals(1, played(sound))
    }

    @Test
    fun foregroundReturnHandsTheSoundEngineNoBidClockWhileGated() {
        // A sound engine that knows nothing of the gate: the service itself must not hand it the old clock.
        ShadowMediaPlayer.setMediaInfoProvider { ShadowMediaPlayer.MediaInfo(30_000, 0) }
        val sound = SoundManager(app)
        val service = SocketService(app.appScope, app.store, app.credentials, sound = sound)
        app.store.updateTable {
            TableState(gameId = "g1", bidClock = BidClockState(1, SystemClock.elapsedRealtime() + 20_000, 30_000))
        }
        gate(true)
        service.onEnterForeground()
        idle(sound)
        assertNull(ReflectionHelpers.getField<MediaPlayer?>(sound, "tunePlayer"))
        gate(false)
        service.onEnterForeground()
        idle(sound)
        assertNotNull(ReflectionHelpers.getField<MediaPlayer?>(sound, "tunePlayer"))
    }

    // ---------- Microphone prompt ----------

    @Test
    fun aPromptThatCannotBeShownIsNotWaitedFor() {
        var asked = 0
        app.attachMicPermissionRequester(this) { asked++; false }
        app.voiceManager.toggleSelfMute()
        app.voiceManager.toggleSelfMute()
        assertEquals("the second tap asks again", 2, asked)
    }

    @Test
    fun aMicrophoneAnswerGivenUnderTheUpdateScreenIsDelivered() {
        gate(true)
        val activity = launch()
        gate(false)
        app.voiceManager.toggleSelfMute()
        val asked = shadowOf(activity).lastRequestedPermission
        assertEquals(Manifest.permission.RECORD_AUDIO, asked.requestedPermissions.single())
        gate(true)
        answer(activity, PackageManager.PERMISSION_GRANTED)
        assertTrue("stays muted: no call is running", app.store.voice.value.isSelfMuted)
        gate(false)

        // The microphone button still works afterwards: the next tap asks again.
        app.voiceManager.toggleSelfMute()
        assertTrue(shadowOf(activity).lastRequestedPermission !== asked)

        // A refusal shows as listen only, which nothing but the answer itself can set.
        val last = shadowOf(activity).lastRequestedPermission
        gate(true)
        idle()
        assertFalse(app.store.voice.value.isListenOnly)
        answer(activity, PackageManager.PERMISSION_DENIED)
        assertTrue(app.store.voice.value.isListenOnly)

        // While gated no prompt is shown, and that is not waited for either.
        app.voiceManager.toggleSelfMute()
        assertTrue(shadowOf(activity).lastRequestedPermission === last)
        gate(false)
        app.voiceManager.toggleSelfMute()
        assertTrue(shadowOf(activity).lastRequestedPermission !== last)
    }

    private fun answer(activity: MainActivity, result: Int) {
        val request = shadowOf(activity).lastRequestedPermission
        // The system clears this with the answer; left set, the next request would be refused at once.
        ReflectionHelpers.setField(Activity::class.java, activity, "mHasCurrentPermissionsRequest", false)
        @Suppress("DEPRECATION")
        activity.onRequestPermissionsResult(request.requestCode, request.requestedPermissions, intArrayOf(result))
    }

    // ---------- The screen ----------

    private var launched: ActivityController<MainActivity>? = null

    private fun launch(): MainActivity {
        val intent = Intent(app, MainActivity::class.java).putExtra("skipSplash", true)
        val controller = Robolectric.buildActivity(MainActivity::class.java, intent).setup()
        launched = controller
        frames()
        return controller.get()
    }

    /** Compose has one dispatcher per process: a frame still asked for at the end would stop the next test's. */
    @After
    fun leaveNoFramePending() {
        launched?.get()?.let { it.setContentView(View(it)) }
        frames()
    }

    private fun frames() = repeat(5) { idle(ms = 40) }

    private fun nodes(activity: MainActivity): List<SemanticsNode> {
        fun roots(v: View): List<RootForTest> = when {
            v is RootForTest -> listOf(v)
            v is ViewGroup -> (0 until v.childCount).flatMap { roots(v.getChildAt(it)) }
            else -> emptyList()
        }
        fun all(n: SemanticsNode): List<SemanticsNode> = listOf(n) + n.children.flatMap { all(it) }
        // Sheets and dialogs have windows of their own.
        return (listOf(activity.window.decorView) + WindowInspector.getGlobalWindowViews()).distinct().flatMap(::roots).onEach { it.measureAndLayoutForTest() }.flatMap { all(it.semanticsOwner.unmergedRootSemanticsNode) }
    }

    private fun texts(activity: MainActivity) =
        nodes(activity).flatMap { it.config.getOrNull(SemanticsProperties.Text).orEmpty() }.map { it.text }

    @Test
    fun onlyTheUpdateScreenIsComposedAndTheAppComesBackWhenTheGateIsLifted() {
        gate(true)
        val activity = launch()
        assertEquals(listOf("Update BAB Online", "Please update", "Update Now"), texts(activity))

        gate(false)
        frames()
        assertFalse("Update Now" in texts(activity))
        assertTrue("${texts(activity)}", texts(activity).any { it.contains("Sign In") })

        gate(true)
        frames()
        assertEquals(listOf("Update BAB Online", "Please update", "Update Now"), texts(activity))
    }

    /** The action of the control showing [label] (its text or content description). */
    private fun action(
        activity: MainActivity,
        label: String,
        key: SemanticsPropertyKey<AccessibilityAction<() -> Boolean>> = SemanticsActions.OnClick,
    ): () -> Boolean {
        fun shows(n: SemanticsNode): Boolean =
            n.config.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text == label } ||
                label in n.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty()
        var node: SemanticsNode? = nodes(activity).firstOrNull(::shows)
        while (node != null && key !in node.config) node = node.parent
        return checkNotNull(node) { "no $label in ${texts(activity)}" }.config[key].action!!
    }

    private fun press(activity: MainActivity, label: String) {
        action(activity, label)()
        frames()
    }

    private fun pressTag(activity: MainActivity, tag: String) {
        var node: SemanticsNode? = nodes(activity).firstOrNull {
            it.config.getOrNull(SemanticsProperties.TestTag) == tag
        }
        while (node != null && SemanticsActions.OnClick !in node.config) node = node.parent
        checkNotNull(node) { "no tag '$tag' in ${texts(activity)}" }.config[SemanticsActions.OnClick].action!!()
        frames()
    }

    private fun signIn() {
        app.store.updateAuth { it.copy(username = "Ann", isSignedIn = true, isAdmin = true) }
        goTo(AppScreen.MAIN_ROOM)
    }

    private fun goTo(screen: AppScreen) {
        app.store.setScreen(screen)
        // Past the crossfade.
        repeat(3) { frames() }
    }

    @Test
    fun noSheetOrDialogComesBackAfterTheGate() {
        val activity = launch()
        signIn()
        fun check(title: String, open: () -> Unit) {
            open()
            frames()
            assertTrue("$title did not open: ${texts(activity)}", title in texts(activity))
            gate(true)
            frames()
            assertEquals(title, listOf("Update BAB Online", "Please update", "Update Now"), texts(activity))
            gate(false)
            frames()
            assertFalse("$title came back", title in texts(activity))
        }
        fun viewBob() = app.store.updateProfile {
            it.copy(viewedProfileUsername = "Bob", viewedProfile = PlayerProfileData("Bob"))
        }
        check("Leaderboard") { press(activity, "Leaderboard & Records") }
        check("Players") { press(activity, "0 online") }
        check("Settings") { press(activity, "Account Settings") }
        check("Current password") {
            press(activity, "Account Settings")
            pressTag(activity, "settingsChangePasswordRow")
        }
        check("Sign out?") {
            press(activity, "Account Settings")
            pressTag(activity, "settingsSignOutRow")
        }
        check("Game History") {
            press(activity, "Account Settings")
            press(activity, "Game History")
        }
        assertFalse(app.store.gameHistory.state.value.isOpen)
        assertFalse("Settings came back after Game History gate", "Settings" in texts(activity))
        check("Admin Panel") { app.store.updateAdmin { it.copy(isOpen = true) } }
        check("Bob") { viewBob() }
        check("Report Bob") {
            viewBob()
            frames()
            press(activity, "Report")
        }
        check("Block Bob?") {
            viewBob()
            frames()
            press(activity, "Block")
        }
        // Entering a lobby closes the sheets once the deck is drawn, on a background thread: draw it first.
        runBlocking { CardBitmapCache.prewarmAll() }
        goTo(AppScreen.GAME_LOBBY)
        check("Voice Chat") {
            app.store.updateVoice { it.copy(isActive = true) }
            frames()
            action(activity, "Unmute microphone (hold for voice panel)", SemanticsActions.OnLongClick)()
        }
    }

    @Test
    fun thePhotoPickerIsNotOpenedAndItsResultNotUsedWhileGated() {
        val activity = launch()
        signIn()
        press(activity, "Account Settings")
        pressTag(activity, "settingsProfileRow")
        val upload = action(activity, "Upload Photo")
        val photo = Intent().setData(Uri.parse("content://nowhere/1"))

        // A press in the frame the notice arrives in.
        gate(true)
        upload()
        assertNull(shadowOf(activity).nextStartedActivityForResult)

        gate(false)
        upload()
        val picker = shadowOf(activity).nextStartedActivityForResult
        gate(true)
        shadowOf(activity).receiveResult(picker.intent, Activity.RESULT_OK, photo)
        idle()
        assertNull(app.store.profile.value.picNotice)

        gate(false)
        upload()
        shadowOf(activity).receiveResult(shadowOf(activity).nextStartedActivityForResult.intent, Activity.RESULT_OK, photo)
        // The photo is read on a background thread.
        repeat(100) {
            idle()
            if (app.store.profile.value.picSaving) Thread.sleep(50)
        }
        assertEquals("Could not process selected photo.", app.store.profile.value.picNotice)
    }

    @Test
    fun theKeyboardIsClosedByTheUpdateScreen() {
        val activity = launch()
        // No keyboard without it.
        launched!!.windowFocusChanged(true)
        frames()
        val keyboard = shadowOf(activity.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager)
        val field = nodes(activity).first { it.config.contains(SemanticsActions.SetText) }
        field.config[SemanticsActions.OnClick].action!!.invoke()
        frames()
        frames()
        assertTrue(keyboard.isSoftInputVisible)
        gate(true)
        frames()
        assertFalse(keyboard.isSoftInputVisible)
    }

    @Test
    fun backMovesTheTaskToTheBackAndKeepsTheNotice() {
        gate(true)
        val activity = launch()
        activity.onBackPressedDispatcher.onBackPressed()
        idle()
        assertFalse(activity.isFinishing)
        assertNotNull(app.store.connection.value.updateRequired)
    }

    @Test
    fun updateScreenAnnouncesItselfAndTakesTheFocus() {
        gate(true)
        val activity = launch()
        val pane = nodes(activity).mapNotNull { it.config.getOrNull(SemanticsProperties.PaneTitle) }
        assertEquals(listOf("Please update"), pane)
        val title = nodes(activity).single {
            it.config.getOrNull(SemanticsProperties.Text)?.singleOrNull()?.text == "Update BAB Online"
        }
        assertTrue(title.config.contains(SemanticsProperties.Heading))
        assertEquals("focusable, and focused", true, title.config.getOrNull(SemanticsProperties.Focused))
    }

    @Test
    fun talkBackIsToldOfTheScreenTheLinkAndANewMessage() = checkTalkBackEvents()

    @Test
    @Config(qualifiers = "w560dp-h280dp-land")
    fun talkBackIsToldInLandscapeWithTheLargestFontToo() {
        RuntimeEnvironment.setFontScale(2f)
        checkTalkBackEvents()
    }

    private fun checkTalkBackEvents() {
        shadowOf(app.getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager).apply {
            setEnabled(true)
            setTouchExplorationEnabled(true)
            setEnabledAccessibilityServiceList(listOf(AccessibilityServiceInfo()))
        }
        val activity = launch()
        val events = mutableListOf<AccessibilityEvent>()
        activity.findViewById<ViewGroup>(android.R.id.content).accessibilityDelegate = object : View.AccessibilityDelegate() {
            override fun onRequestSendAccessibilityEvent(host: ViewGroup, child: View, event: AccessibilityEvent): Boolean {
                events.add(event)
                return true
            }
        }
        // Compose sends its events on the real clock.
        fun waitFor(what: String, condition: (AccessibilityEvent) -> Boolean) {
            repeat(100) {
                frames()
                if (events.any(condition)) return
                Thread.sleep(50)
            }
            throw AssertionError("no event: $what")
        }
        gate(true)
        waitFor("the screen appears") {
            it.contentChangeTypes == AccessibilityEvent.CONTENT_CHANGE_TYPE_PANE_APPEARED && "Please update" in it.text.map { t -> "$t" }
        }
        waitFor("the focus moves to it") { it.eventType == AccessibilityEvent.TYPE_VIEW_FOCUSED }

        shadowOf(app).checkActivities(true)
        pressUpdate(activity)
        waitFor("the link") {
            it.contentChangeTypes == AccessibilityEvent.CONTENT_CHANGE_TYPE_CONTENT_DESCRIPTION &&
                it.contentDescription == "Open this link to update: ${notice.url}"
        }
        val link = nodes(activity).single { it.config.contains(SemanticsProperties.LiveRegion) }
        assertEquals("in view", link.size.height.toFloat(), link.boundsInRoot.height, 1f)

        app.store.updateConnection { it.copy(updateRequired = notice.copy(message = "Second")) }
        waitFor("a new message") {
            it.contentChangeTypes == AccessibilityEvent.CONTENT_CHANGE_TYPE_PANE_TITLE && "Second" in it.text.map { t -> "$t" }
        }
    }

    private fun pressUpdate(activity: MainActivity) {
        val button = nodes(activity).first { it.config.contains(SemanticsActions.OnClick) }
        button.config[SemanticsActions.OnClick].action!!.invoke()
        frames()
    }

    @Test
    fun theButtonOpensTheStoreAppThenTheWebPageThenShowsTheLink() {
        gate(true)
        val activity = launch()
        pressUpdate(activity)
        val store = shadowOf(activity).nextStartedActivity
        assertEquals("market://details?id=${app.packageName}", store.dataString)
        assertEquals("com.android.vending", store.`package`)
        assertNull(shadowOf(activity).nextStartedActivity)
        assertFalse(notice.url in texts(activity))

        // No Play Store: the checked address in a browser.
        shadowOf(app).checkActivities(true)
        val browser = ComponentName("browser", "Browser")
        val packages = shadowOf(app.packageManager)
        packages.addActivityIfNotPresent(browser)
        packages.addIntentFilterForActivity(
            browser,
            IntentFilter(Intent.ACTION_VIEW).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                addDataScheme("https")
            },
        )
        pressUpdate(activity)
        assertEquals(notice.url, shadowOf(activity).nextStartedActivity.dataString)
        assertFalse(notice.url in texts(activity))

        // No browser either: the link itself, spoken politely.
        packages.removeActivity(browser)
        pressUpdate(activity)
        assertNull(shadowOf(activity).nextStartedActivity)
        assertTrue(notice.url in texts(activity))
        // The delay before the announcement runs on the real clock.
        repeat(100) {
            frames()
            if (nodes(activity).none { it.config.contains(SemanticsProperties.ContentDescription) }) Thread.sleep(50)
        }
        val live = nodes(activity).single { it.config.contains(SemanticsProperties.LiveRegion) }
        assertEquals(LiveRegionMode.Polite, live.config[SemanticsProperties.LiveRegion])
        assertEquals(
            listOf("Open this link to update: ${notice.url}"),
            live.config.getOrNull(SemanticsProperties.ContentDescription),
        )
    }
}
