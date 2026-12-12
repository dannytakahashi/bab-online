package com.babonline.android.voice

import com.babonline.android.contract.SocketEvents
import com.babonline.android.store.BabAppStore
import com.babonline.android.store.SameRoomNotice
import com.babonline.android.store.SameRoomNoticeAction
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * Same room on Android (docs/claude/voice.md "Same room"; the web's main.js "Same room" section): the asks
 * (getVoiceSameRoom, the first at once, later ones debounced 500 ms), the answers (voiceSameRoom), the marks
 * (setVoiceSameRoom), the restore after a new bootId, the 5 s no-answer rule, the note with Undo, the hint and
 * the old-client and refused toasts. [SocketService] owns one (it outlives the voice session) and resets it at
 * sign-out; playback and the voice panel follow [state] through [applyToVoice] ([VoiceChatManager.setSameRoom]).
 *
 * Every call runs on the app's main scope (SocketService's handlers), so nothing here is shared across threads.
 */
class SameRoomSync(
    private val scope: CoroutineScope,
    private val store: BabAppStore,
    private val emit: (event: String, payload: JSONObject) -> Boolean,
    private val socketId: () -> String?,
    private val isConnected: () -> Boolean,
    /** Voice runs now (hints show only then). */
    private val voiceRunning: () -> Boolean,
    private val applyToVoice: (SameRoomView?) -> Unit,
    now: () -> Long,
) {
    val state = SameRoomGroups(now)

    private var syncJob: Job? = null
    private var answerJob: Job? = null

    // the socket an unanswered ask went out on (a dropped socket never answers)
    private var askSid: String? = null

    // an answer came since sign-in: later asks are debounced, the first is not
    private var answered = false
    private val timers = mutableSetOf<Job>()

    // hints that came while voice was not running: shown with the next answer once it runs
    private val heldHints = mutableListOf<String>()

    // the signed-in user whose group this is: another account starts over
    private var owner: String? = null

    private fun me(): String? = store.auth.value.username?.takeIf { store.auth.value.isSignedIn && it.isNotEmpty() }

    private fun checkOwner() {
        val username = me() ?: return
        if (owner == username) return
        if (owner != null) reset()
        owner = username
    }

    /** Playback and the panel follow the state. */
    private fun apply() {
        applyToVoice(state)
    }

    /** Apply again once a pending mark or a restored person may have lapsed. */
    private fun applyAfter(ms: Long) {
        var job: Job? = null
        job = scope.launch {
            delay(ms + 50L)
            timers.remove(job)
            apply()
        }
        timers.add(job)
    }

    /** Ask for my group and my room's people; unanswered in 5 s on the same live socket: nothing applies. */
    private fun ask() {
        if (me() == null || !isConnected()) return
        if (!emit(SocketEvents.Client.GET_VOICE_SAME_ROOM, JSONObject())) return
        val sid = socketId()
        if (answerJob?.isActive == true && askSid == sid) return
        answerJob?.cancel()
        askSid = sid
        answerJob = scope.launch {
            delay(SameRoomGroups.ANSWER_MS)
            answerJob = null
            // the socket dropped since: no answer could come (the reconnect asks again)
            if (!isConnected() || socketId() != sid) return@launch
            state.noAnswer()
            apply()
        }
    }

    /**
     * The voice room's people changed (voicePeerList, voicePeerJoined, sfuRoster, a new sfuMember): ask again,
     * debounced 500 ms; the first ask since sign-in goes at once.
     */
    fun sync() {
        checkOwner()
        if (me() == null) return
        syncJob?.cancel()
        syncJob = null
        if (!answered && answerJob?.isActive != true) {
            ask()
            return
        }
        syncJob = scope.launch {
            delay(500L)
            syncJob = null
            ask()
        }
    }

    /**
     * An sfuMember: a member already known needs no ask (its mic, a reconnect), nor one that left; one that
     * joins does (another app may have come).
     */
    fun onSfuMember(payload: JSONObject) {
        val event = payload.optString("event", "")
        if (event == "left") return
        val username = payload.optJSONObject("member")?.opt("username") as? String
        if (event != "joined" && !username.isNullOrEmpty() && state.capableOf(username) != null) return
        sync()
    }

    /** The socket dropped: its ask is never answered, which is no switched-off server. */
    fun onDisconnected() {
        answerJob?.cancel()
        answerJob = null
        syncJob?.cancel()
        syncJob = null
    }

    /** The panel's button: mark or unmark this person. */
    fun toggle(username: String) {
        send(username, !state.isSameRoom(username))
    }

    /** Mark or unmark someone (the panel's button, the hint, the note's Undo with [link]). */
    fun send(username: String, on: Boolean, link: Boolean = false) {
        checkOwner()
        if (!state.available || !isConnected() || username.isEmpty()) return
        val payload = JSONObject().put("username", username).put("on", on)
        if (link) payload.put("link", true)
        if (!emit(SocketEvents.Client.SET_VOICE_SAME_ROOM, payload)) return
        state.mark(username, on, link)
        applyAfter(SameRoomGroups.ACK_MS)
        if (on) {
            warnOldClient(username)
            closeHints(listOf(username))
        }
        apply()
    }

    /** A grouped person whose app cannot turn me down: say so once. */
    private fun warnOldClient(username: String) {
        if (state.capableOf(username) == false && state.takeOldClientWarning(username)) {
            store.showToast(SameRoomText.oldClient(username), isError = false)
        }
    }

    /** The hints (shown, queued or held) for people now in my group: answered already. */
    private fun closeHints(names: List<String>) {
        if (names.isEmpty()) return
        val done = names.map { it.lowercase() }.toSet()
        heldHints.removeAll { it.lowercase() in done }
        store.dropSameRoomNotices { it.key.startsWith(HINT_KEY) && it.key.removePrefix(HINT_KEY).lowercase() in done }
    }

    /** s2c voiceSameRoom. */
    fun onVoiceSameRoom(obj: JSONObject) {
        checkOwner()
        if (me() == null) return
        val payload = SameRoomPayload.from(obj) ?: return
        answerJob?.cancel()
        answerJob = null
        val r = state.apply(payload)
        answered = true
        // an answer names my room's people: held hints for others are stale, the rest show once voice runs
        if (payload.peers != null) {
            heldHints.retainAll { state.inRoom(it) }
            if (voiceRunning()) {
                val held = heldHints.toList()
                heldHints.clear()
                held.forEach { showHint(it) }
            }
        }
        // a server restart: my old group is marked again (no notes, no refusals)
        for (u in r.restore) {
            emit(SocketEvents.Client.SET_VOICE_SAME_ROOM, JSONObject().put("username", u).put("on", true).put("restore", true))
        }
        if (r.restore.isNotEmpty()) applyAfter(SameRoomGroups.RESTORE_MS)
        r.refused?.let { store.showToast(SameRoomText.refused(it), isError = true) }
        // a prompt about someone now in my group is answered (the note may follow)
        closeHints(state.members())
        val note = r.note
        val text = SameRoomText.change(note)
        if (note != null && text != null && note.on && note.with == null) {
            val by = note.by
            store.dropSameRoomNotices { it.key == "$NOTE_KEY$by" }
            store.showSameRoomNotice(
                key = "$NOTE_KEY$by",
                text = text,
                actions = listOf(SameRoomNoticeAction("Undo") { send(by, on = false, link = true) }),
                durationMs = SameRoomNotice.NOTE_MS,
            )
        } else if (text != null) {
            store.showToast(text, isError = false)
        }
        state.members().forEach { warnOldClient(it) }
        apply()
    }

    /** s2c voiceSameRoomHint: shown while voice runs, else held for the next answer once it runs. */
    fun onVoiceSameRoomHint(username: String) {
        checkOwner()
        if (me() == null || username.isEmpty()) return
        if (voiceRunning()) {
            showHint(username)
        } else if (heldHints.none { it.equals(username, true) }) {
            heldHints.add(username)
        }
    }

    private fun showHint(username: String) {
        if (!state.takeHint(username)) return
        store.showSameRoomNotice(
            key = "$HINT_KEY$username",
            text = SameRoomText.hint(username),
            actions = listOf(
                SameRoomNoticeAction(SameRoomText.BUTTON, primary = true) { send(username, on = true) },
                SameRoomNoticeAction("No thanks") { state.declineHint(username) },
            ),
            durationMs = SameRoomNotice.HINT_MS,
            onTimeout = { state.declineHint(username) },
        )
    }

    /**
     * Voice started: the hints that waited show with the next answer, which names this room's people (one held
     * from an earlier room is not shown), so ask for it. Voice stopped: a hint for that room no longer applies.
     */
    fun onVoiceRunningChanged(running: Boolean) {
        if (running) {
            if (heldHints.isNotEmpty()) sync()
        } else {
            heldHints.clear()
            store.dropSameRoomNotices { it.key.startsWith(HINT_KEY) }
        }
    }

    /** Signed out (or another account): no one is in my room any more. */
    fun reset() {
        syncJob?.cancel()
        syncJob = null
        answerJob?.cancel()
        answerJob = null
        askSid = null
        answered = false
        timers.forEach { it.cancel() }
        timers.clear()
        heldHints.clear()
        store.dropSameRoomNotices()
        state.reset()
        owner = null
        applyToVoice(null)
    }

    companion object {
        private const val HINT_KEY = "hint:"
        private const val NOTE_KEY = "note:"
    }
}
