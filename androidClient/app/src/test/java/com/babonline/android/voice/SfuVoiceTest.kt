package com.babonline.android.voice

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SfuVoiceTest {

    private class Harness(val scope: TestScope) {
        val owner = FakeSfuVoiceOwner()
        val factory = FakeSfuPeerConnectionFactory()
        val server = FakeSfuServer(scope.backgroundScope)
        val unhandledErrors = mutableListOf<Throwable>()
        val sfu = SfuVoice(
            parentScope = scope.backgroundScope,
            owner = owner,
            send = { event, payload -> server.receive(event, payload) },
            nowMs = { scope.testScheduler.currentTime },
            pcFactory = factory,
            onUnhandledException = { unhandledErrors.add(it) },
        )

        init {
            server.deliver = { reply -> sfu.handleReply(reply) }
            owner.holdsSession = { sfu.holdsSession }
        }

        fun member(
            username: String,
            sessionId: String?,
            trackName: String? = "mic",
            state: String = "live",
        ): JSONObject = JSONObject()
            .put("username", username)
            .put("sessionId", sessionId ?: JSONObject.NULL)
            .put("trackName", if (sessionId == null) JSONObject.NULL else (trackName ?: JSONObject.NULL))
            .put("state", state)

        fun publishers(vararg names: String): List<JSONObject> = names.map { name ->
            val sid = "pub-$name"
            server.publishers[sid] = name
            member(name, sid)
        }

        fun roster(
            members: List<JSONObject>,
            status: String = "admitted",
            bootId: String = "boot-1",
            tournamentId: String = "T1",
            rev: Int = 1,
            cap: Int = 100,
            me: JSONObject? = null,
        ): SfuRoster {
            val arr = JSONArray()
            for (m in members) arr.put(m)
            val obj = JSONObject()
                .put("tournamentId", tournamentId)
                .put("bootId", bootId)
                .put("rev", rev)
                .put("status", status)
                .put("cap", cap)
                .put("graceMs", 38000)
                .put(
                    "self",
                    me ?: JSONObject()
                        .put("sessionId", JSONObject.NULL)
                        .put("trackName", JSONObject.NULL)
                        .put("state", "live"),
                )
                .put("members", arr)
            return SfuRoster.from(obj)!!
        }

        fun memberEvent(
            event: String,
            member: JSONObject,
            tournamentId: String = "T1",
            bootId: String = "boot-1",
            rev: Int = 2,
        ): SfuMemberEvent = SfuMemberEvent.from(
            JSONObject()
                .put("tournamentId", tournamentId)
                .put("bootId", bootId)
                .put("rev", rev)
                .put("event", event)
                .put("member", member),
        )!!

        fun settle() {
            scope.runCurrent()
        }

        fun advance(ms: Long) {
            scope.advanceTimeBy(ms)
            scope.runCurrent()
        }
    }

    @Test
    fun lazySessionNotCreatedUntilPublisherOrUnmute() = runTest {
        val h = Harness(this)
        h.sfu.applyRoster(h.roster(listOf(h.member("ann", null))))
        h.settle()
        assertEquals("no session while muted with no publishers", 0, h.server.requests.size)
        assertNull(h.sfu.sessionId)

        h.server.publishers["pub-ann"] = "ann"
        h.sfu.applyMember(h.memberEvent("published", h.member("ann", "pub-ann")))
        h.settle()

        assertEquals(listOf("sfuSession", "sfuPull", "sfuRenegotiate"), h.server.requests.map { it.first })
        assertEquals(0, h.server.count("sfuPush"))
        assertEquals(setOf("ann"), h.sfu.pulledUsernames())
        assertEquals(1, h.server.maxBusy)
        assertEquals(listOf(SfuPolicy.STUN_SERVER), h.factory.lastIceServerUrls)
        assertEquals(1, h.factory.created.size)
        assertEquals(1, h.owner.pcOpenedCount)
    }

    @Test
    fun firstUnmutePushesSendOnlyAndAlreadyPublishedIsNotRetried() = runTest {
        val h = Harness(this)
        h.sfu.applyRoster(h.roster(listOf(h.member("ann", null))))
        h.settle()
        assertEquals(0, h.server.requests.size)

        h.owner.sfuWantsToPublish = true
        h.sfu.publishWanted()
        h.settle()

        assertEquals(listOf("sfuSession", "sfuPush"), h.server.requests.map { it.first })
        assertEquals("mic", h.sfu.publishedTrackName)
        assertEquals("0", h.sfu.localMid)
        assertEquals("mic", h.server.last("sfuPush")?.optString("trackName"))

        // Second harness: already_published is giveUp and never retried
        val h2 = Harness(this)
        h2.server.script("sfuPush", FakeSfuServer.Scripted.Error("already_published"))
        h2.owner.sfuWantsToPublish = true
        h2.sfu.applyRoster(h2.roster(listOf(h2.member("ann", null))))
        h2.advance(10_000)
        assertNull(h2.sfu.publishedTrackName)
        assertEquals(1, h2.server.count("sfuPush"))
    }

    @Test
    fun r5SfuPushRetryRollsBackAndRetriesTransientPushFailure() = runTest {
        val h = Harness(this)
        // 5 busy failures: call() retries 4 times (5 attempts total) then returns Err -> push() rolls back & schedules push retry
        h.server.script(
            "sfuPush",
            FakeSfuServer.Scripted.Error("busy", retryable = true),
            FakeSfuServer.Scripted.Error("busy", retryable = true),
            FakeSfuServer.Scripted.Error("busy", retryable = true),
            FakeSfuServer.Scripted.Error("busy", retryable = true),
            FakeSfuServer.Scripted.Error("busy", retryable = true),
        )
        h.owner.sfuWantsToPublish = true
        h.sfu.applyRoster(h.roster(listOf(h.member("ann", null))))
        h.settle()

        // Advance through call()'s 4 backoff retries (500 + 1000 + 2000 + 4000 = 7500ms)
        h.advance(7_600)
        assertEquals(5, h.server.count("sfuPush"))
        assertNull("still unpublished after first 5 busy responses", h.sfu.publishedTrackName)
        assertTrue("push rolled back failed offer", h.factory.current!!.rollbackCalls >= 1)

        // Advance past schedulePushRetry's backoff (500ms) -> 6th push succeeds!
        h.advance(600)
        assertEquals(6, h.server.count("sfuPush"))
        assertEquals("mic", h.sfu.publishedTrackName)
        assertNotNull(h.sfu.localMid)
    }

    @Test
    fun pullsAreBatchedAndOver64SplitsIntoTwoPullsOnOnePc() = runTest {
        val h = Harness(this)
        val names = (0 until 70).map { "p%02d".format(it) }.toTypedArray()
        h.sfu.applyRoster(h.roster(h.publishers(*names)))
        h.settle()

        assertEquals(70, h.sfu.pulledUsernames().size)
        val pullSizes = h.server.requests
            .filter { it.first == "sfuPull" }
            .map { it.second.getJSONArray("tracks").length() }
        assertEquals(listOf(64, 6), pullSizes)
        assertEquals(1, h.factory.created.size)
        assertEquals(1, h.server.maxBusy)

        val p00Mid = h.sfu.pulledMid("p00")
        assertNotNull(p00Mid)
        assertEquals("p00", h.sfu.midOwner(p00Mid!!))
        assertEquals(p00Mid, h.server.pulledMid(h.sfu.sessionId!!, "pub-p00"))
    }

    @Test
    fun r5SfuPullTimeoutAnd406ImmediatelyRenewSessionWithoutRetryingPull() = runTest {
        // Case 1: pull answered `timeout` (even with retryable=true) -> renew session immediately, no retry on old session
        val h1 = Harness(this)
        h1.server.script("sfuPull", FakeSfuServer.Scripted.Error("timeout", retryable = true))
        h1.sfu.applyRoster(h1.roster(h1.publishers("ann")))
        h1.settle()

        assertEquals("renewed session immediately on pull timeout", 2, h1.server.count("sfuSession"))
        assertEquals("one failed pull on session 1, one succeeded pull on session 2", 2, h1.server.count("sfuPull"))
        val pullSessionIds = h1.server.requests
            .filter { it.first == "sfuPull" }
            .map { it.second.getString("sessionId") }
        assertNotEquals("pull must not be retried on the timed-out session", pullSessionIds[0], pullSessionIds[1])
        assertEquals(setOf("ann"), h1.sfu.pulledUsernames())

        // Case 2: pull answered HTTP status 406 -> renew session immediately
        val h2 = Harness(this)
        h2.server.script("sfuPull", FakeSfuServer.Scripted.Error("cloudflare_error", retryable = false, status = 406))
        h2.sfu.applyRoster(h2.roster(h2.publishers("ann")))
        h2.settle()

        assertEquals("renewed session immediately on HTTP 406", 2, h2.server.count("sfuSession"))
        assertEquals(2, h2.server.count("sfuPull"))
        assertEquals(setOf("ann"), h2.sfu.pulledUsernames())
    }

    @Test
    fun r5SfuNotFoundRetriesFastThenSlowWhileLiveAndResetsOnResume() = runTest {
        val h = Harness(this)
        h.server.publishers["pub-ann"] = "ann"
        // Script 12 not_found_track_error responses (1 initial + 10 fast + 1 slow), then succeed on attempt 13
        h.server.script(
            "sfuPull",
            *Array(12) { FakeSfuServer.Scripted.TrackErrors(mapOf("pub-ann" to "not_found_track_error")) },
        )
        h.sfu.applyRoster(h.roster(listOf(h.member("ann", "pub-ann", state = "live"))))
        h.settle()
        assertEquals(1, h.server.count("sfuPull"))

        // 10 fast retries every 1000ms
        for (n in 2..11) {
            h.advance(999)
            assertEquals("not before 1000ms for retry $n", n - 1, h.server.count("sfuPull"))
            h.advance(1)
            assertEquals("fast retry $n at 1000ms", n, h.server.count("sfuPull"))
        }
        assertNull("ann still not pulled after 10 fast retries", h.sfu.pulledMid("ann"))

        // 11th retry must NOT give up into refused: it waits 5000ms (slow interval) while LIVE
        h.advance(4_999)
        assertEquals("slow retry waits 5000ms", 11, h.server.count("sfuPull"))
        h.advance(1)
        assertEquals("slow retry #12 fired at 5000ms", 12, h.server.count("sfuPull"))

        // 12th retry also failed -> schedules another 5000ms slow retry; now succeeds!
        h.advance(5_000)
        assertEquals(13, h.server.count("sfuPull"))
        assertNotNull("ann eventually pulled on slow retry", h.sfu.pulledMid("ann"))

        // Second test: member goes RECONNECTING -> LIVE (resumed) on the SAME track resets pullRetryCount to 0!
        val h2 = Harness(this)
        h2.server.publishers["pub-bo"] = "bo"
        h2.server.script(
            "sfuPull",
            *Array(11) { FakeSfuServer.Scripted.TrackErrors(mapOf("pub-bo" to "not_found_track_error")) },
        )
        h2.sfu.applyRoster(h2.roster(listOf(h2.member("bo", "pub-bo", state = "live"))))
        h2.settle()
        // Burn through 10 fast retries
        repeat(10) { h2.advance(1_000) }
        assertEquals(11, h2.server.count("sfuPull"))
        assertTrue("retry count past 10", h2.sfu.pullRetryCountFor("bo") > 10)

        // Member transitions to reconnecting then resumed on the SAME sessionId/trackName
        h2.sfu.applyMember(h2.memberEvent("reconnecting", h2.member("bo", "pub-bo", state = "reconnecting"), rev = 3))
        h2.settle()
        h2.sfu.applyMember(h2.memberEvent("resumed", h2.member("bo", "pub-bo", state = "live"), rev = 4))
        h2.settle()

        assertEquals("retry count reset on resume and pulled immediately", 0, h2.sfu.pullRetryCountFor("bo"))
        assertNotNull("bo pulled immediately on resume", h2.sfu.pulledMid("bo"))
    }

    @Test
    fun duplicateMidErrorForceClosesStaleMidAndRepulls() = runTest {
        val h = Harness(this)
        h.server.publishers["pub-ann"] = "ann"
        h.server.script(
            "sfuPull",
            FakeSfuServer.Scripted.TrackErrors(mapOf("pub-ann" to "duplicate:already pulled as mid 7")),
        )
        h.sfu.applyRoster(h.roster(listOf(h.member("ann", "pub-ann"))))
        h.settle()

        assertTrue("stale mid 7 force-closed", h.server.forceClosed.contains("7"))
        assertEquals(2, h.server.count("sfuPull"))
        assertNotNull("ann pulled after stale mid closed", h.sfu.pulledMid("ann"))
    }

    @Test
    fun closePullsNegotiatesNonBundleForcesBundleTagAndFallsBackOnError() = runTest {
        // Published mic holds mid 0 (BUNDLE tag); ann on mid 1, bo on mid 2
        val h = Harness(this)
        h.owner.sfuWantsToPublish = true
        h.sfu.applyRoster(h.roster(h.publishers("ann", "bo")))
        h.settle()
        val annMid = h.sfu.pulledMid("ann")!!
        assertEquals("0", h.sfu.localMid)

        // ann leaves -> negotiated close (offer present, no force)
        h.sfu.applyMember(h.memberEvent("left", h.member("ann", null)))
        h.settle()
        val firstClose = h.server.last("sfuClose")!!
        assertFalse(firstClose.optBoolean("force", false))
        assertNotNull(firstClose.optJSONObject("offer"))
        assertEquals(annMid, firstClose.getJSONArray("mids").getString(0))
        assertNull(h.sfu.pulledMid("ann"))

        // bo leaves, but negotiated close is refused -> rollback + force fallback
        h.server.script("sfuClose", FakeSfuServer.Scripted.Error("cloudflare_error", retryable = false))
        h.sfu.applyMember(h.memberEvent("left", h.member("bo", null), rev = 3))
        h.settle()
        assertEquals(3, h.server.count("sfuClose"))
        assertTrue(h.server.last("sfuClose")!!.optBoolean("force", false))
        assertEquals(SfuSigState.STABLE, h.factory.current!!.signalingState())
        assertTrue(h.factory.current!!.rollbackCalls >= 1)

        // Pull-only session: ann holds mid 0 (BUNDLE tag) -> must close by force with no offer, session stays alive
        val h2 = Harness(this)
        h2.sfu.applyRoster(h2.roster(h2.publishers("ann")))
        h2.settle()
        val sid = h2.sfu.sessionId
        assertEquals("0", h2.sfu.pulledMid("ann"))

        h2.sfu.applyMember(h2.memberEvent("left", h2.member("ann", null)))
        h2.settle()
        assertEquals(1, h2.server.count("sfuClose"))
        assertTrue("BUNDLE-tag mid closed by force", h2.server.last("sfuClose")!!.optBoolean("force", false))
        assertNull("no offer on BUNDLE-tag force close", h2.server.last("sfuClose")!!.optJSONObject("offer"))
        assertEquals("session kept alive after force close", sid, h2.sfu.sessionId)

        // ann returns -> re-pulled cleanly
        h2.sfu.applyMember(h2.memberEvent("published", h2.member("ann", "pub-ann"), rev = 3))
        h2.settle()
        assertNotNull(h2.sfu.pulledMid("ann"))
    }

    @Test
    fun r5SfuLoopHeldSessionEndCancelsBackoffDelayAndUnblocksHungWebRtcCallback() = runTest {
        // Part A: session end during a long backoff delay cancels delay immediately and frees queue
        val h1 = Harness(this)
        h1.server.script("sfuSession", FakeSfuServer.Scripted.Error("busy", retryable = true, retryAfterMs = 10_000))
        h1.sfu.applyRoster(h1.roster(h1.publishers("ann")))
        h1.settle()
        assertEquals(1, h1.server.count("sfuSession"))
        assertTrue("drain loop currently waiting in backoff", h1.sfu.isQueueBusy())

        // Leave & re-admit WITHOUT advancing 10s!
        h1.sfu.applyRoster(h1.roster(emptyList(), status = "out", rev = 2))
        h1.settle()
        assertFalse("backoff delay cancelled immediately on session end", h1.sfu.isQueueBusy())

        h1.sfu.applyRoster(h1.roster(h1.publishers("ann"), status = "admitted", rev = 3))
        h1.settle()
        assertEquals("new session created immediately without waiting 10s", 2, h1.server.count("sfuSession"))
        assertEquals(setOf("ann"), h1.sfu.pulledUsernames())

        // Part B: WebRTC createOffer never invokes callback (simulating native WebRTC on close) ->
        // renewSession() unblocks the suspended coroutine immediately and opens a working new session!
        val h2 = Harness(this)
        h2.factory.nextPcConfigurer = { pc -> pc.hangCreateOffer = true }
        h2.owner.sfuWantsToPublish = true
        h2.sfu.applyRoster(h2.roster(listOf(h2.member("ann", null))))
        h2.settle()

        assertEquals(1, h2.server.count("sfuSession"))
        assertEquals(0, h2.server.count("sfuPush"))
        assertTrue("queue suspended in hung createOffer", h2.sfu.isQueueBusy())

        // Renew session: must unblock the hung createOffer immediately, close old PC, and publish on session 2!
        h2.sfu.renewSession("recover from hung WebRTC callback")
        h2.settle()

        assertTrue("old PC disposed", h2.factory.created[0].closed)
        assertEquals("session 2 opened immediately", 2, h2.server.count("sfuSession"))
        assertEquals("push succeeded on session 2", 1, h2.server.count("sfuPush"))
        assertEquals("mic", h2.sfu.publishedTrackName)
        assertFalse("queue idle after session 2 completes", h2.sfu.isQueueBusy())
    }

    @Test
    fun r5SfuResumeOrderRunsResumeAheadOfParkedRequestsAndHandlesBootIdHold() = runTest {
        val h = Harness(this)
        h.sfu.applyRoster(h.roster(h.publishers("ann")))
        h.settle()
        val sid = h.sfu.sessionId!!
        h.factory.current!!.setConnectionState(SfuConnState.CONNECTED)
        h.settle()

        // Drop socket -> needsRoster = true; a pull triggered while down is parked
        h.sfu.socketChanged(false)
        h.server.publishers["pub-bo"] = "bo"
        h.sfu.applyMember(h.memberEvent("published", h.member("bo", "pub-bo"), rev = 2))
        h.settle()
        val countBeforeReconnect = h.server.requests.size

        // Socket reconnects -> still waiting for roster, nothing sent yet
        h.sfu.socketChanged(true)
        h.settle()
        assertEquals("parked until roster arrives", countBeforeReconnect, h.server.requests.size)

        // Roster arrives with me.state = reconnecting and slight reply delay to observe resuming ordering
        h.server.replyDelayMs = 50L
        val meReconnecting = JSONObject()
            .put("sessionId", sid)
            .put("trackName", JSONObject.NULL)
            .put("state", "reconnecting")
        h.sfu.applyRoster(
            h.roster(
                members = listOf(h.member("ann", "pub-ann"), h.member("bo", "pub-bo")),
                rev = 3,
                me = meReconnecting,
            ),
        )
        h.settle()

        assertTrue("resuming flag set while sfuResume in flight", h.sfu.isResuming())
        val afterRosterEvents = h.server.requests.drop(countBeforeReconnect).map { it.first }
        assertEquals("sfuResume sent FIRST ahead of parked sfuPull", listOf("sfuResume"), afterRosterEvents)

        // Complete sfuResume -> resuming clears, parked pull flushes & bo is pulled!
        h.advance(300)
        assertFalse(h.sfu.isResuming())
        val finalEvents = h.server.requests.drop(countBeforeReconnect).map { it.first }
        assertEquals("sfuResume", finalEvents.first())
        assertTrue("sfuPull follows sfuResume", finalEvents.contains("sfuPull"))
        assertEquals(setOf("ann", "bo"), h.sfu.pulledUsernames())

        // Server restart (new bootId): missing member `ann` is held for 20s, then closed after 20s
        h.server.replyDelayMs = 0L
        h.sfu.applyRoster(
            h.roster(
                members = listOf(h.member("bo", "pub-bo")),
                bootId = "boot-2",
                rev = 4,
            ),
        )
        h.settle()
        assertTrue("ann kept during 20s restart hold", h.sfu.pulledUsernames().contains("ann"))

        h.advance(19_999)
        assertTrue("ann still kept just before 20s", h.sfu.pulledUsernames().contains("ann"))
        h.advance(1)
        assertFalse("ann closed once 20s restart hold expires", h.sfu.pulledUsernames().contains("ann"))
    }

    @Test
    fun recoveryUsesIceRestartUnder25sAndNewSessionWhenNeverConnectedOrOver25sOrNoLocalTrack() = runTest {
        // Case 1: connected + published + failed (< 25s) -> ICE restart, succeeds when CONNECTED
        val h1 = Harness(this)
        h1.owner.sfuWantsToPublish = true
        h1.sfu.applyRoster(h1.roster(h1.publishers("ann")))
        h1.settle()
        val pc1 = h1.factory.current!!
        val sid1 = h1.sfu.sessionId
        pc1.setConnectionState(SfuConnState.CONNECTED)
        h1.settle()

        h1.advance(5_000)
        pc1.setConnectionState(SfuConnState.FAILED)
        h1.settle()
        assertEquals("ICE restart triggered", 1, h1.server.count("sfuIceRestart"))
        assertEquals("same session preserved", sid1, h1.sfu.sessionId)
        pc1.setConnectionState(SfuConnState.CONNECTED)
        h1.settle()
        assertEquals(1, h1.server.count("sfuSession"))

        // Case 2: session never connected -> replaced with new session, never ICE-restarted
        val h2 = Harness(this)
        h2.owner.sfuWantsToPublish = true
        h2.sfu.applyRoster(h2.roster(h2.publishers("ann")))
        h2.settle()
        val oldSid2 = h2.sfu.sessionId
        h2.sfu.setEverConnectedForTest(false)
        h2.factory.current!!.setConnectionState(SfuConnState.FAILED)
        h2.settle()
        assertEquals(0, h2.server.count("sfuIceRestart"))
        assertEquals(2, h2.server.count("sfuSession"))
        assertNotEquals(oldSid2, h2.sfu.sessionId)

        // Case 3: sfuIceRestart returns no_local_track -> immediately renews session
        val h3 = Harness(this)
        h3.owner.sfuWantsToPublish = true
        h3.sfu.applyRoster(h3.roster(h3.publishers("ann")))
        h3.settle()
        h3.factory.current!!.setConnectionState(SfuConnState.CONNECTED)
        h3.settle()
        h3.server.script("sfuIceRestart", FakeSfuServer.Scripted.Error("no_local_track"))
        h3.factory.current!!.setConnectionState(SfuConnState.FAILED)
        h3.settle()
        assertEquals(1, h3.server.count("sfuIceRestart"))
        assertEquals("renewed session on no_local_track", 2, h3.server.count("sfuSession"))
    }

    @Test
    fun downlinkStallDetectedViaPollStatsTriggersRecovery() = runTest {
        val h = Harness(this)
        h.owner.sfuWantsToPublish = true
        h.sfu.applyRoster(h.roster(h.publishers("ann")))
        h.settle()
        val pc = h.factory.current!!
        pc.setConnectionState(SfuConnState.CONNECTED)
        h.settle()
        val annMid = h.sfu.pulledMid("ann")!!

        // Initial packet sample
        pc.simulatedStats = listOf(
            SfuTrackStats(mid = annMid, kind = "audio", type = "inbound-rtp", packetsReceived = 42L, audioLevel = 0.2),
        )
        var lastLevel = 0.0
        h.sfu.pollStats(
            onPeerAudioLevel = { _, lvl -> lastLevel = lvl },
            onSelfAudioLevel = {},
        )
        h.settle()
        assertEquals(0.2, lastLevel, 0.001)
        assertEquals(0, h.server.count("sfuIceRestart"))

        // Advance > 3s with packets unchanged -> downlink stall triggers ICE restart!
        h.advance(3_500)
        h.sfu.pollStats(onPeerAudioLevel = { _, _ -> }, onSelfAudioLevel = {})
        h.settle()
        assertEquals("downlink stall triggered recovery ICE restart", 1, h.server.count("sfuIceRestart"))
    }

    @Test
    fun waitingAndOutRostersEndSessionAndSupervisorCatchesUnexpectedFactoryThrow() = runTest {
        val h = Harness(this)
        h.sfu.applyRoster(h.roster(h.publishers("ann")))
        h.settle()
        assertTrue(h.sfu.holdsSession)

        h.sfu.applyRoster(h.roster(emptyList(), status = "waiting", cap = 50, rev = 2))
        h.settle()
        assertFalse(h.sfu.holdsSession)
        assertTrue(h.sfu.isWaiting)
        assertEquals(50, h.sfu.waitingCap)

        h.sfu.applyRoster(h.roster(emptyList(), status = "out", rev = 3))
        h.settle()
        assertEquals(SfuVoice.Status.Out, h.sfu.status)

        // r5-sfu-crash: an unexpected RuntimeException is reported and never leaves a session held without a PC
        h.factory.throwOnNextCreate = IllegalStateException("simulated native WebRTC boom")
        h.sfu.applyRoster(h.roster(h.publishers("ann"), status = "admitted", rev = 4))
        h.settle()
        assertEquals("the throw is reported", 1, h.unhandledErrors.size)
        assertTrue(h.unhandledErrors[0] is IllegalStateException)
        assertFalse("no session held without a PeerConnection", h.sfu.holdsSession)
        assertEquals("the opened session was left", 1, h.server.count("sfuLeave"))
        assertFalse("focus is not kept without a session", h.owner.focusHeld)
        h.advance(5_000)
        assertEquals("the retry works", setOf("ann"), h.sfu.pulledUsernames())
        assertTrue(h.owner.focusHeld)
    }

    @Test
    fun noReplyHits12sClientTimeoutAndRenewsSession() = runTest {
        val h = Harness(this)
        h.server.script("sfuPull", FakeSfuServer.Scripted.NoReply)
        h.sfu.applyRoster(h.roster(h.publishers("ann")))
        h.settle()
        assertEquals(1, h.server.count("sfuSession"))
        assertEquals(1, h.server.count("sfuPull"))

        // Still waiting just before 12s
        h.advance(11_999)
        assertEquals(1, h.server.count("sfuSession"))

        // At 12s -> client_timeout -> renews session and pulls successfully on session 2
        h.advance(1)
        assertEquals(2, h.server.count("sfuSession"))
        assertEquals(2, h.server.count("sfuPull"))
        assertEquals(setOf("ann"), h.sfu.pulledUsernames())
    }

    @Test
    fun r6SfuSessionGiveupRetriesSlowlyAndDeadSessionCleansUpAndRecovers() = runTest {
        // 1. r6-sfu-session-giveup: 5 busy sfuSession responses exhaust call() backoff -> slow retry after 5s succeeds!
        val h1 = Harness(this)
        h1.server.script(
            "sfuSession",
            FakeSfuServer.Scripted.Error("busy", retryable = true),
            FakeSfuServer.Scripted.Error("busy", retryable = true),
            FakeSfuServer.Scripted.Error("busy", retryable = true),
            FakeSfuServer.Scripted.Error("busy", retryable = true),
            FakeSfuServer.Scripted.Error("busy", retryable = true),
        )
        h1.sfu.applyRoster(h1.roster(h1.publishers("ann")))
        h1.advance(7_600)
        assertEquals(5, h1.server.count("sfuSession"))
        assertNull(h1.sfu.sessionId)
        h1.advance(5_000)
        assertEquals("slow session retry fired after 5s", 6, h1.server.count("sfuSession"))
        assertEquals(setOf("ann"), h1.sfu.pulledUsernames())

        // Only PeerConnection failures hold back a room event: after a busy server the next one tries at once
        val busy = Harness(this)
        busy.server.script("sfuSession", *Array(5) { FakeSfuServer.Scripted.Error("busy", retryable = true) })
        busy.sfu.applyRoster(busy.roster(busy.publishers("ann")))
        busy.advance(7_600)
        assertEquals(5, busy.server.count("sfuSession"))
        busy.server.publishers["pub-bo"] = "bo"
        busy.sfu.applyMember(busy.memberEvent("published", busy.member("bo", "pub-bo"), rev = 2))
        busy.settle()
        assertEquals(6, busy.server.count("sfuSession"))

        // 2. r6-sfu-dead-session: null PeerConnection drops held sessionId and retries cleanly after 5s
        val h2 = Harness(this)
        h2.factory.returnNullOnNextCreate = true
        h2.sfu.applyRoster(h2.roster(h2.publishers("ann")))
        h2.settle()
        assertNull("dead session must NOT remain held when PeerConnection creation returns null", h2.sfu.sessionId)
        assertFalse("queue must not wedge", h2.sfu.isQueueBusy())
        h2.advance(5_000)
        assertNotNull("session recovered on retry", h2.sfu.sessionId)
        assertEquals(setOf("ann"), h2.sfu.pulledUsernames())

        // 3. deadSessions (session_gone), hangSetRemote, and failSetRemote all renew session cleanly
        val h3 = Harness(this)
        h3.server.replyDelayMs = 20L
        h3.sfu.applyRoster(h3.roster(h3.publishers("ann")))
        h3.advance(200)
        assertEquals("serialized queue holds maxBusy == 1 even with async server delay", 1, h3.server.maxBusy)
        val firstSid = h3.sfu.sessionId!!

        // Two jobs at once: bo's pull is still unanswered when ann's leaving queues a close behind it.
        h3.server.publishers["pub-bo"] = "bo"
        h3.sfu.applyMember(h3.memberEvent("published", h3.member("bo", "pub-bo"), rev = 2))
        h3.advance(5)
        assertEquals("bo's pull is in flight", 1, h3.server.busy)
        h3.sfu.applyMember(h3.memberEvent("left", h3.member("ann", null), rev = 3))
        h3.advance(200)
        assertEquals("the close waited for the pull", 1, h3.server.maxBusy)
        assertEquals(1, h3.server.count("sfuClose"))
        assertEquals(setOf("bo"), h3.sfu.pulledUsernames())

        // Mark session dead on server -> next pull answers session_gone -> renews session!
        h3.server.deadSessions.add(firstSid)
        h3.server.publishers["pub-cy"] = "cy"
        h3.sfu.applyMember(h3.memberEvent("published", h3.member("cy", "pub-cy"), rev = 4))
        h3.advance(300)
        assertNotEquals("session_gone triggered new session", firstSid, h3.sfu.sessionId)
        assertEquals(setOf("bo", "cy"), h3.sfu.pulledUsernames())

        // failSetRemote triggers renewSession cleanly
        val h4 = Harness(this)
        h4.factory.nextPcConfigurer = { it.failSetRemote = true }
        h4.sfu.applyRoster(h4.roster(h4.publishers("ann")))
        h4.settle()
        assertEquals("failSetRemote renewed to session 2", 2, h4.server.count("sfuSession"))
        assertEquals(setOf("ann"), h4.sfu.pulledUsernames())

        // hangSetRemote unblocked immediately on renewSession()
        val h5 = Harness(this)
        h5.factory.nextPcConfigurer = { it.hangSetRemote = true }
        h5.sfu.applyRoster(h5.roster(h5.publishers("ann")))
        h5.settle()
        assertTrue(h5.sfu.isQueueBusy())
        h5.sfu.renewSession("unblock hung setRemoteDescription")
        h5.settle()
        assertEquals(2, h5.server.count("sfuSession"))
        assertEquals(setOf("ann"), h5.sfu.pulledUsernames())
    }

    @Test
    fun nullPeerConnectionBacksOffReportsOnceAndReleasesFocus() = runTest {
        val h = Harness(this)
        h.factory.returnNull = true
        h.sfu.applyRoster(h.roster(h.publishers("ann")))
        h.settle()
        assertFalse(h.sfu.holdsSession)
        assertFalse("focus is not kept without a session", h.owner.focusHeld)
        assertEquals(1, h.unhandledErrors.size)

        // 5, 10, 20, 40, then 60 s apart: tries at 0, 5, 15, 35, 75, 135, 195, 255 s
        h.advance(5_000)
        assertEquals(2, h.server.count("sfuSession"))
        h.advance(9_999)
        assertEquals("the second wait is longer", 2, h.server.count("sfuSession"))
        // A room event does not get ahead of the wait
        h.server.publishers["pub-bo"] = "bo"
        h.sfu.applyMember(h.memberEvent("published", h.member("bo", "pub-bo"), rev = 2))
        h.settle()
        assertEquals(2, h.server.count("sfuSession"))
        h.advance(1)
        assertEquals(3, h.server.count("sfuSession"))
        h.advance(285_000)
        assertEquals(8, h.server.count("sfuSession"))
        assertEquals("every opened session is left", 8, h.server.count("sfuLeave"))
        assertEquals("reported once", 1, h.unhandledErrors.size)
        assertFalse(h.owner.focusHeld)

        // Once one can be made everything works, and a later failure starts over
        h.factory.returnNull = false
        h.advance(60_000)
        assertEquals(setOf("ann", "bo"), h.sfu.pulledUsernames())
        assertTrue(h.owner.focusHeld)
        h.factory.returnNull = true
        h.sfu.renewSession("test")
        h.settle()
        assertFalse("focus held over for the new session is given back", h.owner.focusHeld)
        assertEquals(2, h.unhandledErrors.size)
        h.factory.returnNull = false
        h.advance(5_000)
        assertEquals(setOf("ann", "bo"), h.sfu.pulledUsernames())
        assertTrue(h.owner.focusHeld)
    }

    @Test
    fun aThrowInOneJobIsReportedAndTheQueueGoesOn() = runTest {
        val h = Harness(this)
        h.factory.nextPcConfigurer = { it.throwOnNextCreateAnswer = IllegalStateException("simulated native boom") }
        h.server.replyDelayMs = 20L
        h.sfu.applyRoster(h.roster(h.publishers("ann")))
        h.advance(25)
        assertEquals("ann's pull is in flight", 1, h.server.count("sfuPull"))
        h.server.publishers["pub-bo"] = "bo"
        h.sfu.applyMember(h.memberEvent("published", h.member("bo", "pub-bo")))
        h.advance(500)
        assertEquals(1, h.unhandledErrors.size)
        assertFalse(h.sfu.isQueueBusy())
        assertEquals("the queued sync ran", setOf("ann", "bo"), h.sfu.pulledUsernames())

        // A cancellation is not an error to report
        val h2 = Harness(this)
        h2.factory.nextPcConfigurer = { it.throwOnNextCreateAnswer = CancellationException("cancelled") }
        h2.sfu.applyRoster(h2.roster(h2.publishers("ann")))
        h2.settle()
        assertEquals(0, h2.unhandledErrors.size)
        assertFalse(h2.sfu.isQueueBusy())
    }

    @Test
    fun aStatsCallLostWithItsSessionDoesNotStopPolling() = runTest {
        val h = Harness(this)
        h.sfu.applyRoster(h.roster(h.publishers("ann")))
        h.settle()
        val first = h.factory.current!!
        first.hangGetStats = true
        repeat(2) { h.sfu.pollStats(onPeerAudioLevel = { _, _ -> }, onSelfAudioLevel = {}) }
        assertEquals("one request at a time", 1, first.getStatsCalls)

        h.sfu.renewSession("test")
        h.settle()
        val second = h.factory.current!!
        assertNotEquals(first, second)
        h.sfu.pollStats(onPeerAudioLevel = { _, _ -> }, onSelfAudioLevel = {})
        assertEquals("polled on the new session", 1, second.getStatsCalls)
    }

    @Test
    fun sessionEndCancelsEveryBackoffNotOnlyTheNewest() = runTest {
        val h = Harness(this)
        h.sfu.applyRoster(h.roster(h.publishers("ann")))
        h.settle()
        val sid = h.sfu.sessionId!!
        h.factory.current!!.setConnectionState(SfuConnState.CONNECTED)
        h.settle()

        // bo's pull waits in the queue, then the resume (which runs beside the queue) waits too
        h.server.script("sfuPull", FakeSfuServer.Scripted.Error("busy", retryable = true, retryAfterMs = 10_000))
        h.server.script("sfuResume", FakeSfuServer.Scripted.Error("busy", retryable = true, retryAfterMs = 10_000))
        h.server.publishers["pub-bo"] = "bo"
        h.sfu.applyMember(h.memberEvent("published", h.member("bo", "pub-bo")))
        h.settle()
        h.sfu.applyRoster(
            h.roster(
                h.publishers("ann", "bo"),
                rev = 3,
                me = JSONObject().put("sessionId", sid).put("trackName", JSONObject.NULL).put("state", "reconnecting"),
            ),
        )
        h.settle()
        assertEquals(1, h.server.count("sfuResume"))
        assertTrue(h.sfu.isQueueBusy())
        assertTrue(h.sfu.isResuming())

        h.sfu.applyRoster(h.roster(emptyList(), status = "out", rev = 4))
        h.settle()
        assertFalse("the pull's wait ended at once", h.sfu.isQueueBusy())
        assertFalse(h.sfu.isResuming())
    }
}
