package com.babonline.android.voice

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SfuProtocolTest {
    @Test
    fun parsesRosterAndMemberEvents() {
        val rosterJson = JSONObject()
            .put("tournamentId", "t1")
            .put("bootId", "boot-a")
            .put("rev", 3)
            .put("status", "admitted")
            .put("cap", 100)
            .put("self", JSONObject().put("sessionId", "s0").put("trackName", "mic").put("state", "live"))
            .put(
                "members",
                JSONArray(
                    listOf(
                        JSONObject().put("username", "ann").put("sessionId", "s1").put("trackName", "mic").put("state", "live"),
                        JSONObject().put("username", "bo").put("sessionId", JSONObject.NULL).put("state", "reconnecting"),
                    ),
                ),
            )
        val roster = SfuRoster.from(rosterJson)!!
        assertEquals("t1", roster.tournamentId)
        assertEquals("boot-a", roster.bootId)
        assertEquals(SfuRoster.Status.ADMITTED, roster.status)
        assertEquals("s0", roster.me?.sessionId)
        assertEquals(2, roster.members.size)
        assertEquals(SfuTrackKey("s1", "mic"), roster.members[0].track)
        assertNull(roster.members[1].track)
        assertEquals(SfuMemberRecord.State.RECONNECTING, roster.members[1].state)
    }

    @Test
    fun errorActionsAndBackoffMatchSpec() {
        assertEquals(SfuErrorAction.NEW_SESSION, SfuErrorAction.of(SfuError("session_gone")))
        assertEquals(SfuErrorAction.NEW_SESSION, SfuErrorAction.of(SfuError.CLIENT_TIMEOUT))
        assertEquals(SfuErrorAction.RESUME, SfuErrorAction.of(SfuError("not_your_session")))
        assertEquals(SfuErrorAction.STOP_UNTIL_ROSTER, SfuErrorAction.of(SfuError("not_in_room")))
        assertEquals(SfuErrorAction.RETRY, SfuErrorAction.of(SfuError("rate_limited")))
        assertEquals(SfuErrorAction.RETRY, SfuErrorAction.of(SfuError("cloudflare_error", retryable = true)))
        assertEquals(SfuErrorAction.GIVE_UP, SfuErrorAction.of(SfuError("cloudflare_error", retryable = false)))
        assertEquals(SfuErrorAction.REDO, SfuErrorAction.of(SfuError.SOCKET_LOST))
        assertEquals(SfuErrorAction.DROP, SfuErrorAction.of(SfuError.SUPERSEDED))

        assertEquals(500L, SfuPolicy.backoffDelayMs(0, null))
        assertEquals(2500L, SfuPolicy.backoffDelayMs(0, 2500))
        assertEquals(4000L, SfuPolicy.backoffDelayMs(99, 100))
    }

    @Test
    fun duplicateMidAndPullOutcome() {
        assertEquals("3", SfuPulledTrack.duplicateMid("already pulled as mid 3"))
        assertNull(SfuPulledTrack.duplicateMid("something else"))
        assertEquals(
            SfuPulledTrack.Outcome.RETRY_LATER,
            SfuPulledTrack("ann", null, null, "empty_track_error").outcome,
        )
        assertEquals(
            SfuPulledTrack.Outcome.REFUSED,
            SfuPulledTrack("ann", null, null, "blocked").outcome,
        )
        assertEquals(
            SfuPulledTrack.Outcome.PULLED,
            SfuPulledTrack("ann", SfuTrackKey("s1", "mic"), "1", null).outcome,
        )
    }

    @Test
    fun reconcileRespectsReconnectingAndRestartHold() {
        val k1 = SfuTrackKey("s1", "mic")
        val k2 = SfuTrackKey("s2", "mic")
        val k2New = SfuTrackKey("s2b", "mic")
        val k3 = SfuTrackKey("s3", "mic")

        val held = mapOf("ann" to k1, "bo" to k2, "cy" to k3)
        val members = mapOf(
            "ann" to SfuMemberRecord("ann", "s1", "mic", SfuMemberRecord.State.RECONNECTING),
            "bo" to SfuMemberRecord("bo", "s2b", "mic", SfuMemberRecord.State.LIVE),
            // cy is missing
            "dan" to SfuMemberRecord("dan", "s4", "mic", SfuMemberRecord.State.LIVE),
        )

        // Outside hold: close bo (new track) + cy (left), pull bo (new) + dan
        val plan = SfuPlan.reconcile(held, members, holding = false)
        assertEquals(listOf("bo", "cy"), plan.close)
        assertEquals(listOf("bo", "dan"), plan.pull.map { it.username })
        assertEquals(k2New, plan.pull[0].key)

        // Inside 20s restart hold: cy is NOT closed yet!
        val heldPlan = SfuPlan.reconcile(held, members, holding = true)
        assertEquals(listOf("bo"), heldPlan.close)
    }

    @Test
    fun recoveryDecisionRespectsEverConnectedAndWindow() {
        assertEquals(
            SfuRecovery.ICE_RESTART,
            SfuRecovery.decide(awayMs = 5_000L, sessionGone = false, published = true, restartTries = 0, everConnected = true),
        )
        assertEquals(
            SfuRecovery.NEW_SESSION,
            SfuRecovery.decide(awayMs = 5_000L, sessionGone = false, published = true, restartTries = 0, everConnected = false),
        )
        assertEquals(
            SfuRecovery.NEW_SESSION,
            SfuRecovery.decide(awayMs = 26_000L, sessionGone = false, published = true, restartTries = 0, everConnected = true),
        )
        assertEquals(
            SfuRecovery.NEW_SESSION,
            SfuRecovery.decide(awayMs = 5_000L, sessionGone = false, published = false, restartTries = 0, everConnected = true),
        )
        assertEquals(
            SfuRecovery.NEW_SESSION,
            SfuRecovery.decide(awayMs = 5_000L, sessionGone = false, published = true, restartTries = 2, everConnected = true),
        )
    }

    @Test
    fun stallDetectorFiresAndBacksOffFruitlessRestarts() {
        val d = SfuStallDetector()
        d.sample("ann", packets = 10, nowMs = 1_000L)
        assertFalse(d.check(connected = true, pulls = setOf("ann"), nowMs = 2_500L))
        assertTrue(d.check(connected = true, pulls = setOf("ann"), nowMs = 3_100L))
        assertEquals(10_000L, d.cooldownMs)

        // Too soon
        assertFalse(d.check(connected = true, pulls = setOf("ann"), nowMs = 10_000L))
        // After 10s with no new packets -> fires again and doubles cooldown to 20s
        assertTrue(d.check(connected = true, pulls = setOf("ann"), nowMs = 13_200L))
        assertEquals(20_000L, d.cooldownMs)

        // New packets arrive -> next stall resets cooldown back to 10s
        d.sample("ann", packets = 25, nowMs = 20_000L)
        assertTrue(d.check(connected = true, pulls = setOf("ann"), nowMs = 40_000L))
        assertEquals(10_000L, d.cooldownMs)
    }

    @Test
    fun bundleTagExtractsFirstMid() {
        val sdp = "v=0\r\na=group:BUNDLE 0 1 2\r\nm=audio 9\r\n"
        assertEquals("0", SfuPlan.bundleTag(sdp))
        assertNull(SfuPlan.bundleTag("v=0\r\nm=audio 9\r\n"))
    }
}
