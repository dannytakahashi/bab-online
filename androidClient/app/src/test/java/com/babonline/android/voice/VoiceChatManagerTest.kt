package com.babonline.android.voice

import android.Manifest
import android.app.Application
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import com.babonline.android.model.GamePhase
import com.babonline.android.model.TableState
import com.babonline.android.store.AppScreen
import com.babonline.android.store.BabAppStore
import com.babonline.android.store.UpdateRequiredNotice
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowAudioManager
import org.robolectric.shadows.ShadowSystemClock
import org.robolectric.util.ReflectionHelpers
import org.webrtc.AudioSource
import org.webrtc.AudioTrack
import org.webrtc.MediaConstraints
import org.webrtc.MediaStream
import org.webrtc.MediaStreamTrack
import org.webrtc.PeerConnection
import org.webrtc.PeerConnectionFactory
import org.webrtc.RtpSender
import java.time.Duration

/**
 * The real [VoiceChatManager] and [AndroidAudioRouter], without native WebRTC: Robolectric instruments org.webrtc, so
 * its native methods do nothing, and the shadows below hand out objects with a made-up native pointer.
 */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(
    sdk = [34],
    application = Application::class,
    instrumentedPackages = ["org.webrtc"],
    shadows = [FakePeerConnectionFactory::class, FakePeerConnectionFactoryBuilder::class, FakeNativePeerConnection::class],
)
class VoiceChatManagerTest {

    private class Harness(val scope: TestScope) {
        val context: Application = RuntimeEnvironment.getApplication()
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val shadowAudio: ShadowAudioManager = shadowOf(audio)
        val store = BabAppStore()
        var micPrompts = 0
        val voice = VoiceChatManager(
            context = context,
            scope = scope.backgroundScope,
            store = store,
            getMySocketId = { "a-me" },
            getMyUsername = { "me" },
            emitOffer = { _, _, _, _ -> },
            emitAnswer = { _, _, _ -> },
            emitIceCandidate = { _, _, _, _ -> },
            emitGetIceServers = {},
            requestMicPermission = { micPrompts++; true },
        )
        val inCall: Boolean get() = audio.mode == AudioManager.MODE_IN_COMMUNICATION
        val silenced: Boolean get() = store.voice.value.isFocusLost
        val running: Boolean get() = store.voice.value.isActive
        val muted: Boolean get() = store.voice.value.isSelfMuted

        /** A mesh call with Bo; the 4 s are the ICE server request nobody answers. */
        fun callBo() {
            advance(4_100)
            voice.onVoicePeerList(listOf("b-bo" to "bo"))
            advance(4_100)
        }

        fun openTable() {
            store.setScreen(AppScreen.GAME)
            voice.setWanted(true, true)
            callBo()
        }

        fun home(ms: Long = 5_000) {
            voice.onBackgroundChanged(true)
            advance(ms)
        }

        fun back() {
            voice.onBackgroundChanged(false)
            advance(100)
        }

        /** Another app takes audio focus: for good (the user pressed play there) or for a moment (a phone call). */
        fun loseFocus(change: Int = AudioManager.AUDIOFOCUS_LOSS) {
            val request = shadowAudio.lastAudioFocusRequest.audioFocusRequest
            val listener: AudioManager.OnAudioFocusChangeListener =
                ReflectionHelpers.callInstanceMethod(request, "getOnAudioFocusChangeListener")
            listener.onAudioFocusChange(change)
            advance(100)
        }

        /** What SocketService does when the socket is back and a voice spectator rejoins the table. */
        fun respectate() {
            voice.shutdown()
            voice.setWanted(false, false)
            voice.ensureStarted()
            callBo()
        }

        /** Players right now, next to voice itself; isMusicActive counts all of these. */
        fun playing(vararg usages: Int) {
            shadowAudio.setActivePlaybackConfigurationsFor(
                (usages.toList() + AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .map { AudioAttributes.Builder().setUsage(it).build() },
            )
            shadowAudio.setIsMusicActive(usages.isNotEmpty())
        }

        fun advance(ms: Long) {
            ShadowSystemClock.advanceBy(Duration.ofMillis(ms))
            scope.advanceTimeBy(ms)
            scope.runCurrent()
        }
    }

    @Test
    fun coldStartWithMusicPlayingStillStartsVoice() = runTest {
        val h = Harness(this)
        h.shadowAudio.setIsMusicActive(true)
        h.back()
        h.openTable()
        assertTrue(h.running)
        assertFalse(h.silenced)
        assertTrue("focus claimed for the call", h.inCall)
    }

    @Test
    fun musicStartedDuringACallAwayWinsUntilATap() = runTest {
        val h = Harness(this)
        h.openTable()
        h.home()
        assertFalse("nothing is held at Home", h.inCall)
        h.shadowAudio.setIsMusicActive(true)
        h.back()
        assertTrue(h.silenced)
        assertFalse(h.inCall)
        h.voice.toggleSelfMute()
        assertFalse(h.silenced)
        assertTrue(h.inCall)

        // That tap paused the music, so from here on it only resumes by itself
        h.home()
        h.back()
        assertFalse(h.silenced)
        assertTrue(h.inCall)
    }

    @Test
    fun musicStartedAwayFromALobbyWhereNoVoiceRanSilencesNothing() = runTest {
        val h = Harness(this)
        h.store.setScreen(AppScreen.GAME_LOBBY)
        h.voice.setWanted(true, false)
        h.home()
        h.shadowAudio.setIsMusicActive(true)
        h.back()
        h.voice.setWanted(true, true)
        h.callBo()
        assertTrue(h.running)
        assertFalse(h.silenced)
        assertTrue(h.inCall)
    }

    @Test
    fun returningToACallWithNoMusicTakesFocusAgain() = runTest {
        val h = Harness(this)
        h.openTable()
        h.home(500)
        h.back()
        assertFalse(h.silenced)
        assertTrue(h.inCall)

        // A quick return invents no paused music
        h.home()
        h.shadowAudio.setIsMusicActive(true)
        h.back()
        assertTrue(h.silenced)
    }

    @Test
    fun musicPausedByVoiceItselfDoesNotSilenceVoiceOnReturn() = runTest {
        val h = Harness(this)
        h.shadowAudio.setIsMusicActive(true)
        h.openTable()
        // Paused by our claim; asking again after a phone call must not forget that
        h.shadowAudio.setIsMusicActive(false)
        h.loseFocus(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        h.voice.sfuPeerConnectionOpened()
        repeat(2) {
            h.home()
            h.shadowAudio.setIsMusicActive(true)
            h.back()
            assertFalse(h.silenced)
            assertTrue(h.inCall)
            h.shadowAudio.setIsMusicActive(false)
        }

        // The user stopped the music while away, so voice found none when it claimed again
        h.home()
        h.back()
        assertTrue(h.inCall)
        h.home()
        h.shadowAudio.setIsMusicActive(true)
        h.back()
        assertTrue("music started while away wins", h.silenced)
    }

    @Test
    fun claimingAgainBeforeThePausedMusicResumesDoesNotForgetIt() = runTest {
        val h = Harness(this)
        h.shadowAudio.setIsMusicActive(true)
        h.openTable()
        h.shadowAudio.setIsMusicActive(false)

        // A quick Home and return
        h.home(500)
        h.back()
        h.home()
        h.shadowAudio.setIsMusicActive(true)
        h.back()
        assertFalse(h.silenced)
        h.shadowAudio.setIsMusicActive(false)

        // The only other player's call is rebuilt
        h.voice.onVoicePeerLeft("b-bo")
        h.advance(200)
        assertFalse(h.inCall)
        h.voice.sfuPeerConnectionOpened()
        assertTrue(h.inCall)
        h.home()
        h.shadowAudio.setIsMusicActive(true)
        h.back()
        assertFalse(h.silenced)
    }

    @Test
    fun aRestoreKeepsThatVoicePausedTheMusic() = runTest {
        val h = Harness(this)
        h.shadowAudio.setIsMusicActive(true)
        h.openTable()
        h.shadowAudio.setIsMusicActive(false)
        h.voice.shutdown()
        h.voice.setWanted(false, false)
        h.voice.ensureStarted()
        h.advance(4_100)
        assertTrue(h.running)

        // Away before the new call opens
        h.home()
        h.shadowAudio.setIsMusicActive(true)
        h.back()
        assertFalse(h.silenced)
    }

    @Test
    fun musicStartedAwayWinsOverARestoreThatRanAway() = runTest {
        val h = Harness(this)
        h.openTable()
        h.home()
        h.shadowAudio.setIsMusicActive(true)
        h.respectate()
        h.back()
        assertTrue(h.silenced)
        assertFalse(h.inCall)

        // Leaving while away ends that: the next room starts as usual
        h.voice.resumeAudioFocus()
        h.home()
        h.store.setScreen(AppScreen.MAIN_ROOM)
        h.voice.shutdown()
        h.store.setScreen(AppScreen.GAME_LOBBY)
        h.voice.setWanted(true, false)
        h.back()
        assertFalse(h.silenced)
    }

    @Test
    fun tableSoundsAreNotMusic() = runTest {
        val h = Harness(this)
        h.playing(AudioAttributes.USAGE_GAME)
        h.openTable()
        h.playing()
        h.home()
        h.playing(AudioAttributes.USAGE_MEDIA)
        h.back()
        assertTrue("music started while away wins", h.silenced)
        h.voice.resumeAudioFocus()
        assertFalse(h.silenced)

        // Nor does a table sound already playing on the return count, once the music is off
        h.playing()
        h.home()
        h.back()
        h.home()
        h.playing(AudioAttributes.USAGE_GAME)
        h.back()
        assertFalse(h.silenced)

        // Music under a table sound is still music
        h.home()
        h.playing(AudioAttributes.USAGE_GAME, AudioAttributes.USAGE_UNKNOWN)
        h.back()
        assertTrue(h.silenced)
    }

    @Test
    fun musicPausedInOneRoomSaysNothingAboutTheNext() = runTest {
        val h = Harness(this)
        h.shadowAudio.setIsMusicActive(true)
        h.openTable()
        h.store.setScreen(AppScreen.MAIN_ROOM)
        h.voice.shutdown()
        h.shadowAudio.setIsMusicActive(false)

        // Voice runs but nobody is called yet, so nothing is claimed here
        h.store.setScreen(AppScreen.GAME_LOBBY)
        h.voice.setWanted(true, true)
        h.advance(4_100)
        assertTrue(h.running)
        h.home()
        h.shadowAudio.setIsMusicActive(true)
        h.back()
        assertTrue(h.silenced)
    }

    @Test
    fun aRestoreKeepsTheMusicTheUserChose() = runTest {
        val h = Harness(this)
        h.openTable()
        h.loseFocus()
        assertTrue(h.silenced)

        h.respectate()
        assertTrue(h.running)
        assertTrue(h.silenced)
        assertFalse("the new call takes no focus", h.inCall)
        h.voice.resumeAudioFocus()
        assertFalse(h.silenced)
        assertTrue(h.inCall)

        // Without that choice a restore starts as usual, after a phone call too
        h.loseFocus(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        h.respectate()
        assertFalse(h.silenced)
        assertTrue(h.inCall)
    }

    @Test
    fun aLobbysTemporaryShutdownKeepsTheMusicTheUserChose() = runTest {
        for (screen in listOf(AppScreen.GAME_LOBBY, AppScreen.TOURNAMENT_LOBBY)) {
            val h = Harness(this)
            h.openTable()
            h.loseFocus()
            h.store.setScreen(screen)
            h.respectate()
            assertTrue("$screen", h.silenced)
        }
    }

    @Test
    fun leavingTheRoomForgetsTheLoss() = runTest {
        val h = Harness(this)
        h.openTable()
        h.loseFocus()
        h.voice.shutdown()
        h.store.setScreen(AppScreen.MAIN_ROOM)
        h.voice.shutdown() // BabApplication's screen guard
        h.openTable()
        assertTrue(h.running)
        assertFalse(h.silenced)
        assertTrue(h.inCall)
    }

    @Test
    fun signOutForgetsTheLoss() = runTest {
        val h = Harness(this)
        h.openTable()
        h.loseFocus()
        h.voice.forgetSessionOnSignOut()
        h.openTable()
        assertFalse(h.silenced)
        assertTrue(h.inCall)
    }

    @Test
    fun theUpdateScreenForgetsTheLossOnARoomScreenToo() = runTest {
        val h = Harness(this)
        h.openTable()
        h.loseFocus()
        h.voice.shutdown() // updateRequired: before the notice is set
        h.store.updateConnection { it.copy(updateRequired = UpdateRequiredNotice("Please update.", "https://play.google.com/", 1)) }
        h.advance(100)
        h.store.updateConnection { it.copy(updateRequired = null) }
        h.openTable()
        assertTrue(h.running)
        assertFalse(h.silenced)
        assertTrue(h.inCall)
    }

    @Test
    fun shutdownEndsCallModeAndAnOpenMicPrompt() = runTest {
        val h = Harness(this)
        h.openTable()
        assertTrue(h.inCall)
        h.voice.toggleSelfMute()
        assertEquals(1, h.micPrompts)

        h.voice.shutdown()
        assertFalse(h.inCall)
        assertFalse(h.running)
        assertNotNull(h.shadowAudio.lastAbandonedAudioFocusRequest)

        // The answer comes late, into the next voice: nothing unmutes by itself
        h.openTable()
        shadowOf(h.context).grantPermissions(Manifest.permission.RECORD_AUDIO)
        h.voice.onMicPermissionResult(true)
        assertTrue(h.muted)
        h.voice.toggleSelfMute()
        assertFalse("one tap unmutes", h.muted)
    }

    @Test
    fun theMicWorksWhenAPromptOpenAtShutdownIsNeverAnswered() = runTest {
        val h = Harness(this)
        h.openTable()
        h.voice.toggleSelfMute()
        h.voice.shutdown()
        h.openTable()
        h.voice.toggleSelfMute()
        assertEquals("the tap asks again", 2, h.micPrompts)
        shadowOf(h.context).grantPermissions(Manifest.permission.RECORD_AUDIO)
        h.voice.onMicPermissionResult(true)
        assertFalse(h.muted)
    }

    @Test
    fun aLaterPeerListCancelsTheAloneGrace() = runTest {
        val h = Harness(this)
        h.store.setScreen(AppScreen.TOURNAMENT_LOBBY)
        h.voice.ensureStarted()
        h.advance(4_100)
        assertTrue(h.running)

        h.voice.onTournamentVoiceStatusMeshOrGone("tournamentVoiceStatus")
        h.advance(10_000)
        h.voice.onVoicePeerList(listOf("b-bo" to "bo"), isTournamentLobby = true)
        h.advance(40_000)
        assertTrue("voice goes on with company", h.running)
    }

    @Test
    fun aloneInATournamentLobbyVoiceStopsAfterTheGrace() = runTest {
        val h = Harness(this)
        h.store.setScreen(AppScreen.TOURNAMENT_LOBBY)
        h.voice.ensureStarted()
        h.advance(4_100)
        h.voice.onTournamentVoiceStatusMeshOrGone("tournamentVoiceStatus")
        h.advance(29_000)
        assertTrue(h.running)
        h.advance(2_000)
        assertFalse(h.running)
    }

    @Test
    fun anEmptyPeerListLeavesTheAloneGraceRunning() = runTest {
        val h = Harness(this)
        h.store.setScreen(AppScreen.TOURNAMENT_LOBBY)
        h.voice.ensureStarted()
        h.advance(4_100)
        h.voice.onVoicePeerList(emptyList(), isTournamentLobby = true)
        h.advance(31_000)
        assertFalse(h.running)
    }

    @Test
    fun aTablesPeerListDoesNotStartVoiceOnItsOwn() = runTest {
        val h = Harness(this)
        h.store.setScreen(AppScreen.GAME)
        h.voice.setWanted(true, false)
        h.voice.onVoicePeerList(listOf("b-bo" to "bo"))
        h.advance(4_100)
        assertFalse(h.running)
    }

    @Test
    fun anSfuFailureIsReportedThroughTheErrorReporter() = runTest {
        val reports = mutableListOf<String>()
        val voice = VoiceChatManager(
            context = RuntimeEnvironment.getApplication(),
            scope = backgroundScope,
            store = BabAppStore(),
            getMySocketId = { "a-me" },
            getMyUsername = { "me" },
            emitOffer = { _, _, _, _ -> },
            emitAnswer = { _, _, _ -> },
            emitIceCandidate = { _, _, _, _ -> },
            emitGetIceServers = {},
            emitSfu = { _, _ -> error("simulated send failure") },
            requestMicPermission = { false },
            onReportError = { kind, message -> reports.add("$kind: $message") },
        )
        voice.ensureStarted()
        advanceTimeBy(4_100)
        runCurrent()
        voice.onSfuRoster(
            JSONObject(
                """{"tournamentId":"T1","bootId":"b1","rev":1,"status":"admitted","cap":100,"graceMs":38000,
                "self":{"sessionId":null,"trackName":null,"state":"live"},
                "members":[{"username":"ann","sessionId":"pub-ann","trackName":"mic","state":"live"}]}""",
            ),
        )
        runCurrent()
        assertEquals(listOf("sfu: simulated send failure"), reports)
    }

    // ---------- Same room (docs/claude/voice.md "Same room") ----------

    /** A remote track whose enabled state the test reads (the native one does nothing under Robolectric). */
    private class RecordingTrack : AudioTrack(1L) {
        var on: Boolean = true
        override fun setEnabled(enable: Boolean): Boolean {
            on = enable
            return true
        }
        override fun enabled(): Boolean = on
        override fun setVolume(volume: Double) {}
    }

    private class FakeSameRoom(
        override var available: Boolean = true,
        val group: MutableSet<String> = mutableSetOf(),
        val capable: MutableMap<String, Boolean> = mutableMapOf(),
        val room: MutableSet<String> = mutableSetOf(),
    ) : SameRoomView {
        override fun isSameRoom(username: String) = group.any { it.equals(username, true) }
        override fun capableOf(username: String): Boolean? = capable[username.lowercase()]
        override fun inRoom(username: String) = room.any { it.equals(username, true) }
    }

    /** Bo's call delivers its audio track (as libwebrtc's onAddStream does). */
    private fun Harness.boTrack(): RecordingTrack {
        val track = RecordingTrack()
        FakeWebRtcObservers.last().onAddStream(MediaStream(1L).apply { audioTracks.add(track) })
        advance(10)
        return track
    }

    @Test
    fun sameRoomTurnsAMeshPeerDownWithoutTouchingTheManualMute() = runTest {
        val h = Harness(this)
        h.openTable()
        val bo = h.boTrack()
        assertTrue(bo.on)
        val boRow = { h.store.voice.value.peers.single { it.username == "bo" } }
        assertFalse(boRow().sameRoomButton)
        assertFalse(h.store.voice.value.sameRoomAvailable)

        // the server answered for this room, Bo in it: the button shows, nothing turned down yet
        val same = FakeSameRoom(room = mutableSetOf("bo"), capable = mutableMapOf("bo" to false))
        h.voice.setSameRoom(same)
        assertTrue(h.store.voice.value.sameRoomAvailable)
        assertTrue(boRow().sameRoomButton)
        assertFalse(boRow().isSameRoom)
        assertTrue(bo.on)

        // grouped: not played, the speaking dot and the call untouched, the manual mute still off
        same.group.add("BO")
        h.voice.setSameRoom(same)
        assertFalse(bo.on)
        assertTrue(boRow().isSameRoom)
        assertEquals(false, boRow().sameRoomCapable)
        assertFalse(boRow().isMuted)

        // a manual mute and unmute meanwhile never plays a Same room peer
        h.voice.togglePeerMute("bo")
        h.voice.togglePeerMute("bo")
        assertFalse(bo.on)
        assertFalse(boRow().isMuted)

        // out of the group: the manual choice comes back (unmuted: plays)
        same.group.clear()
        h.voice.setSameRoom(same)
        assertTrue(bo.on)

        // muted by hand, grouped, ungrouped: stays muted
        h.voice.togglePeerMute("bo")
        same.group.add("bo")
        h.voice.setSameRoom(same)
        same.group.clear()
        h.voice.setSameRoom(same)
        assertFalse(bo.on)
        assertTrue(boRow().isMuted)
    }

    @Test
    fun sameRoomOutlivesTheVoiceSessionAndANewCallStartsSilent() = runTest {
        val h = Harness(this)
        h.openTable()
        h.voice.setSameRoom(FakeSameRoom(group = mutableSetOf("bo"), room = mutableSetOf("bo")))
        // voice ends (no voice alone, play again) and comes back: a new call to Bo is never played
        h.voice.shutdown()
        h.advance(100)
        h.openTable()
        val bo = h.boTrack()
        assertFalse(bo.on)
        assertTrue(h.store.voice.value.peers.single { it.username == "bo" }.isSameRoom)
        // sign-out forgets it
        h.voice.forgetSessionOnSignOut()
        h.advance(100)
        h.openTable()
        val bo2 = h.boTrack()
        assertTrue(bo2.on)
        assertFalse(h.store.voice.value.sameRoomAvailable)
    }

    @Test
    fun sameRoomTurnsAnSfuPullDown() = runTest {
        val h = Harness(this)
        h.store.setScreen(AppScreen.TOURNAMENT_LOBBY)
        h.voice.ensureStarted()
        h.advance(4_100)
        h.voice.onSfuRoster(
            JSONObject(
                """{"tournamentId":"T1","bootId":"b1","rev":1,"status":"admitted","cap":100,"graceMs":38000,
                "self":{"sessionId":null,"trackName":null,"state":"live"},
                "members":[{"username":"Ann","sessionId":"pub-ann","trackName":"mic","state":"live"}]}""",
            ),
        )
        h.advance(10)
        val same = FakeSameRoom(group = mutableSetOf("ann"), room = mutableSetOf("ann"))
        h.voice.setSameRoom(same)
        val ann = RecordingTrack()
        h.voice.sfuTrackPulled("Ann", ann)
        assertFalse("a pulled track of a Same room member starts silent", ann.on)
        val row = h.store.voice.value.peers.single { it.username == "Ann" }
        assertTrue(row.isSameRoom)
        assertTrue(row.sameRoomButton)
        // a manual mute then unmute never plays a grouped SFU member
        h.voice.togglePeerMute("Ann")
        assertFalse(ann.on)
        h.voice.togglePeerMute("Ann")
        assertFalse("unmuting a grouped SFU member keeps them silent", ann.on)
        same.group.clear()
        h.voice.setSameRoom(same)
        assertTrue(ann.on)
    }

    @Test
    fun unavailableLastMeshPeerAtEndedTournamentTableReleasesAudioAndStopsVoice() = runTest {
        val h = Harness(this)
        h.store.updateTable {
            TableState(gameId = "tg1", tournamentId = "t1", phase = GamePhase.PLAYING)
        }
        h.openTable()
        assertTrue("mesh peer is initially available", h.voice.hasMeshPeers)
        assertTrue("voice is active", h.running)
        assertTrue("audio focus is held", h.inCall)

        // Table moves to its score screen (ENDED) with no SFU room
        h.store.updateTable { it.copy(phase = GamePhase.ENDED) }

        // First ICE failure restarts (a-me < b-bo); second ICE failure marks Bo unavailable
        FakeWebRtcObservers.last().onIceConnectionChange(PeerConnection.IceConnectionState.FAILED)
        h.advance(4_100)
        assertTrue("restarting peer is still counted", h.voice.hasMeshPeers)

        FakeWebRtcObservers.last().onIceConnectionChange(PeerConnection.IceConnectionState.FAILED)
        h.advance(100)

        assertTrue("Bo should now be marked unavailable", h.store.voice.value.peers.single().isUnavailable)
        assertFalse("hasMeshPeers ignores unavailable peers", h.voice.hasMeshPeers)
        assertFalse("sfuPeerConnectionClosed releases audio focus once no live calls remain", h.inCall)

        // updateCompany(false) stops voice after the 30 s grace period
        h.advance(30_500)
        assertFalse("mic button goes away after grace period with no live direct calls", h.running)
    }
}

/** The PeerConnection observers the fake factory handed out, newest last (Same room tests feed tracks through them). */
internal object FakeWebRtcObservers {
    val list = mutableListOf<PeerConnection.Observer>()
    fun last(): PeerConnection.Observer = list.last()
}

@Implements(PeerConnectionFactory::class)
internal class FakePeerConnectionFactory {
    @Implementation
    fun createPeerConnection(config: PeerConnection.RTCConfiguration, observer: PeerConnection.Observer): PeerConnection {
        FakeWebRtcObservers.list.add(observer)
        return ReflectionHelpers.callConstructor(
            PeerConnection::class.java,
            ReflectionHelpers.ClassParameter.from(Long::class.javaPrimitiveType, 1L),
        )
    }

    @Implementation
    fun createAudioSource(constraints: MediaConstraints): AudioSource = AudioSource(1L)

    @Implementation
    fun createAudioTrack(id: String, source: AudioSource): AudioTrack = AudioTrack(1L)

    companion object {
        @JvmStatic
        @Implementation
        fun initialize(options: PeerConnectionFactory.InitializationOptions) = Unit

        @JvmStatic
        @Implementation
        fun checkInitializeHasBeenCalled() = Unit
    }
}

@Implements(PeerConnectionFactory.Builder::class)
internal class FakePeerConnectionFactoryBuilder {
    @Implementation
    fun createPeerConnectionFactory(): PeerConnectionFactory =
        ReflectionHelpers.callConstructor(
            PeerConnectionFactory::class.java,
            ReflectionHelpers.ClassParameter.from(Long::class.javaPrimitiveType, 1L),
        )
}

@Implements(PeerConnection::class)
internal class FakeNativePeerConnection {
    @Implementation
    fun addTrack(track: MediaStreamTrack, streamIds: List<String>): RtpSender? = null
}
