package com.babonline.android.voice

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Same room's state on Android ([SameRoomGroups], a port of the web's voice/sameRoom.js): the server's group, my
 * own marks until their ack (or 3 s), the old group kept and marked again after a server restart (a new bootId),
 * no answer, the hints, case, and the words of each note (names only).
 */
class SameRoomGroupsTest {
    private var t = 1_000L
    private fun state() = SameRoomGroups { t }

    private fun payload(
        bootId: String,
        group: List<String>,
        peers: List<Pair<String, Boolean>>? = null,
        change: JSONObject? = null,
        ack: Pair<String, Boolean>? = null,
        refused: Boolean = false,
    ): SameRoomPayload {
        val o = JSONObject().put("bootId", bootId).put("group", JSONArray(group))
        if (peers != null) {
            o.put("peers", JSONArray(peers.map { JSONObject().put("username", it.first).put("capable", it.second) }))
        }
        if (change != null) o.put("change", change)
        if (ack != null) o.put("ack", JSONObject().put("username", ack.first).put("on", ack.second))
        if (refused) o.put("refused", true)
        return SameRoomPayload.from(o)!!
    }

    @Test
    fun nothingAppliesUntilTheFirstAnswer() {
        val st = state()
        assertFalse(st.available)
        assertFalse(st.isSameRoom("Dad"))
        val r = st.apply(payload("b1", listOf("Dad"), peers = listOf("Dad" to true, "Gma" to false)))
        assertEquals(SameRoomGroups.Applied(emptyList(), null, null), r)
        assertTrue(st.available)
        assertTrue(st.isSameRoom("Dad"))
        assertEquals(false, st.capableOf("Gma"))
        assertNull(st.capableOf("nobody"))
        assertEquals(listOf("Dad"), st.members())
        assertTrue(st.inRoom("Gma"))
        assertFalse(st.inRoom("nobody"))
    }

    @Test
    fun malformedPayloadsParseToNull() {
        val bad = listOf(
            JSONObject(),
            JSONObject().put("bootId", "b"),
            JSONObject().put("bootId", "").put("group", JSONArray()),
            JSONObject().put("bootId", "b").put("group", "dad"),
            JSONObject().put("bootId", 7).put("group", JSONArray()),
        )
        for (b in bad) assertNull(b.toString(), SameRoomPayload.from(b))
        assertNull(SameRoomPayload.from(null))
        // lenient inside: a bad change, ack or peer entry is left out, the rest kept
        val p = SameRoomPayload.from(
            JSONObject().put("bootId", "b").put("group", JSONArray(listOf("Dad", 3, "")))
                .put("change", JSONObject().put("by", "Mom"))
                .put("ack", JSONObject().put("username", "Dad").put("on", "yes"))
                .put("peers", JSONArray().put(JSONObject().put("capable", true)).put(JSONObject().put("username", "Dad"))),
        )!!
        assertEquals(listOf("Dad"), p.group)
        assertNull(p.change)
        assertNull(p.ack)
        assertEquals(listOf(SameRoomPayload.Peer("Dad", null)), p.peers)
        assertFalse(p.refused)
    }

    @Test
    fun markAppliesAtOnceUntilItsAckOrThreeSeconds() {
        val st = state()
        st.apply(payload("b1", emptyList()))
        st.mark("Dad", true)
        assertTrue(st.isSameRoom("Dad"))
        // another answer (a sync) before the ack keeps it
        st.apply(payload("b1", emptyList()))
        assertTrue(st.isSameRoom("Dad"))
        st.apply(payload("b1", listOf("Dad"), ack = "Dad" to true))
        assertTrue(st.isSameRoom("Dad"))
        // the off mark, never acked: lapses back to the group after 3 s
        st.mark("Dad", false)
        assertFalse(st.isSameRoom("Dad"))
        t += SameRoomGroups.ACK_MS
        assertTrue(st.isSameRoom("Dad"))
        // a note's Undo (one link): Dad may stay grouped through someone else, so nothing changes until the answer
        st.mark("Dad", false, link = true)
        assertTrue(st.isSameRoom("Dad"))
        st.apply(payload("b1", emptyList(), ack = "Dad" to false))
        assertFalse(st.isSameRoom("Dad"))
    }

    @Test
    fun refusedMarkDropsPendingAndNamesThePerson() {
        val st = state()
        st.apply(payload("b1", emptyList()))
        st.mark("Gma", true)
        val r = st.apply(payload("b1", emptyList(), ack = "Gma" to true, refused = true))
        assertEquals("Gma", r.refused)
        assertFalse(st.isSameRoom("Gma"))
    }

    @Test
    fun changeNoteComesBackWithItsWithList() {
        val st = state()
        assertEquals(
            SameRoomPayload.Change("Mom", true, null),
            st.apply(payload("b1", listOf("Mom"), change = JSONObject().put("by", "Mom").put("on", true))).note,
        )
        assertEquals(
            SameRoomPayload.Change("Dad", true, listOf("Dad")),
            st.apply(
                payload("b1", listOf("Mom", "Dad"), change = JSONObject().put("by", "Dad").put("on", true).put("with", JSONArray(listOf("Dad")))),
            ).note,
        )
    }

    @Test
    fun serverRestartKeepsTheOldGroupAndRestoresIt() {
        val st = state()
        st.apply(payload("b1", listOf("Dad", "Gpa")))
        val r = st.apply(payload("b2", emptyList()))
        assertEquals(listOf("Dad", "Gpa"), r.restore.sorted())
        assertTrue(st.isSameRoom("Dad"))
        assertTrue(st.isSameRoom("Gpa"))
        // the server re-made Dad's pair (named); Gpa's restore was let go (blocked or full)
        st.apply(payload("b2", listOf("Dad"), ack = "Dad" to true))
        st.apply(payload("b2", listOf("Dad"), ack = "Gpa" to true))
        assertFalse(st.isSameRoom("Gpa"))
        assertTrue(st.isSameRoom("Dad"))
        // a restore still waiting for the other end (no ack): kept applied until the grace runs out
        st.apply(payload("b3", emptyList()))
        st.apply(payload("b3", emptyList()))
        assertTrue(st.isSameRoom("Dad"))
        t += SameRoomGroups.RESTORE_MS
        assertFalse(st.isSameRoom("Dad"))
    }

    @Test
    fun firstAnswerOrAnEmptyGroupRestoresNothing() {
        val st = state()
        assertEquals(emptyList<String>(), st.apply(payload("b1", listOf("Dad"))).restore)
        st.apply(payload("b1", emptyList()))
        assertEquals(emptyList<String>(), st.apply(payload("b2", emptyList())).restore)
    }

    @Test
    fun noAnswerAppliesNothingButKeepsTheGroupAside() {
        val st = state()
        st.apply(payload("b1", listOf("Dad")))
        st.mark("Gma", true)
        st.declineHint("Cat")
        st.noAnswer()
        assertFalse(st.available)
        assertFalse(st.isSameRoom("Dad"))
        assertFalse(st.isSameRoom("Gma"))
        assertFalse(st.takeHint("Cat"))
        assertEquals("b1", st.bootId)
        // the same process answers: its group is the truth
        assertEquals(emptyList<String>(), st.apply(payload("b1", emptyList())).restore)
        assertFalse(st.isSameRoom("Dad"))
        // a new process after a switched-off stretch: the group set aside is restored
        st.apply(payload("b1", listOf("Dad")))
        st.noAnswer()
        val r = st.apply(payload("b2", emptyList()))
        assertEquals(listOf("Dad"), r.restore)
        assertTrue(st.isSameRoom("Dad"))
        st.reset()
        assertNull(st.bootId)
        assertTrue(st.takeHint("Cat"))
    }

    @Test
    fun hintsOncePerPersonAndNeverForSomeoneGrouped() {
        val st = state()
        st.apply(payload("b1", listOf("Dad")))
        assertFalse(st.takeHint("Dad"))
        assertTrue(st.takeHint("Gma"))
        assertFalse(st.takeHint("gma"))
        st.declineHint("Cat")
        assertFalse(st.takeHint("Cat"))
        assertTrue(st.takeOldClientWarning("Gma"))
        assertFalse(st.takeOldClientWarning("GMA"))
    }

    @Test
    fun namesKeepTheServersCaseAndMatchIgnoringIt() {
        val st = state()
        st.apply(payload("b1", listOf("DadOfFive"), peers = listOf("DadOfFive" to true)))
        assertTrue(st.isSameRoom("dadoffive"))
        assertTrue(st.isSameRoom("DADOFFIVE"))
        assertEquals(true, st.capableOf("dadoffive"))
        assertEquals(listOf("DadOfFive"), st.members())
        val r = st.apply(payload("b2", emptyList()))
        assertEquals(listOf("DadOfFive"), r.restore)
        // a mark by another case replaces the pending one, it never adds a second
        st.mark("MomX", true)
        st.mark("momx", false)
        assertFalse(st.isSameRoom("MomX"))
        assertEquals(listOf("DadOfFive"), st.members())
    }

    @Test
    fun changeWordsNameThePeopleNeverAPronoun() {
        assertEquals("Mom marked you as in the same room.", SameRoomText.change(SameRoomPayload.Change("Mom", true, null)))
        assertEquals("Mom turned off Same room with you.", SameRoomText.change(SameRoomPayload.Change("Mom", false, null)))
        assertEquals("Dad turned off Same room.", SameRoomText.change(SameRoomPayload.Change("Dad", false, listOf("Dad"))))
        assertEquals("Dad is now in the same room as you.", SameRoomText.change(SameRoomPayload.Change("Dad", true, listOf("Dad"))))
        assertEquals(
            "Dad and Gpa are now in the same room as you.",
            SameRoomText.change(SameRoomPayload.Change("Dad", true, listOf("Dad", "Gpa"))),
        )
        assertEquals(
            "Mom marked Dad, Gpa and Gma as in the same room as you.",
            SameRoomText.change(SameRoomPayload.Change("Mom", true, listOf("Dad", "Gpa", "Gma"))),
        )
        assertEquals("Mom turned off Same room for Dad.", SameRoomText.change(SameRoomPayload.Change("Mom", false, listOf("Dad"))))
        assertNull(SameRoomText.change(SameRoomPayload.Change("Mom", true, emptyList())))
        assertEquals("You and Dad look like you're on the same Wi-Fi. Sitting together?", SameRoomText.hint("Dad"))
        assertEquals("Ask Dad to mute you. Dad's app can't do this yet.", SameRoomText.oldClient("Dad"))
        assertEquals("Same room isn't available for Dad right now.", SameRoomText.refused("Dad"))
        assertEquals("Same room as Dad", SameRoomText.label("Dad"))
    }
}
