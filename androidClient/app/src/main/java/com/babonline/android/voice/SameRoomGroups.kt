package com.babonline.android.voice

import org.json.JSONObject

/**
 * What playback and the voice panel read from Same room (docs/claude/voice.md "Same room"): whether the
 * server answered for this room (the button shows), who is applied now, and whether that person's app turns
 * me down too.
 */
interface SameRoomView {
    /** A voiceSameRoom came for this room: the panel shows the Same room button. */
    val available: Boolean

    /** Is this person in my physical room now (playback follows this)? Usernames match ignoring case. */
    fun isSameRoom(username: String): Boolean

    /** false: that person's app cannot turn me down; null: not known. */
    fun capableOf(username: String): Boolean?

    /** Was this person in my voice room at the last answer (a real username the server knows)? */
    fun inRoom(username: String): Boolean
}

/** A lenient parse of s2c `voiceSameRoom` (contract/src/s2c.js); null when bootId or group is missing. */
data class SameRoomPayload(
    val bootId: String,
    val group: List<String>,
    val peers: List<Peer>?,
    val change: Change?,
    val ack: Ack?,
    val refused: Boolean,
) {
    data class Peer(val username: String, val capable: Boolean?)
    data class Change(val by: String, val on: Boolean, val with: List<String>?)
    data class Ack(val username: String, val on: Boolean)

    companion object {
        fun from(obj: JSONObject?): SameRoomPayload? {
            if (obj == null) return null
            val bootId = obj.opt("bootId") as? String
            if (bootId.isNullOrEmpty()) return null
            val groupArr = obj.optJSONArray("group") ?: return null
            val group = (0 until groupArr.length()).mapNotNull { groupArr.opt(it) as? String }.filter { it.isNotEmpty() }
            val peers = obj.optJSONArray("peers")?.let { arr ->
                (0 until arr.length()).mapNotNull { i ->
                    val p = arr.optJSONObject(i) ?: return@mapNotNull null
                    val name = p.opt("username") as? String
                    if (name.isNullOrEmpty()) null else Peer(name, p.opt("capable") as? Boolean)
                }
            }
            val change = obj.optJSONObject("change")?.let { c ->
                val by = c.opt("by") as? String
                val on = c.opt("on") as? Boolean
                if (by.isNullOrEmpty() || on == null) {
                    null
                } else {
                    val with = c.optJSONArray("with")?.let { w ->
                        (0 until w.length()).mapNotNull { w.opt(it) as? String }.filter { it.isNotEmpty() }
                    }
                    Change(by, on, with)
                }
            }
            val ack = obj.optJSONObject("ack")?.let { a ->
                val name = a.opt("username") as? String
                val on = a.opt("on") as? Boolean
                if (name.isNullOrEmpty() || on == null) null else Ack(name, on)
            }
            return SameRoomPayload(bootId, group, peers, change, ack, obj.opt("refused") == true)
        }
    }
}

/**
 * Same room's state on this device, pure (a port of the web's `client/src/voice/sameRoom.js`). SocketService's
 * [SameRoomSync] owns one instance outside the voice session (a stop, a suspend, play again or a new table keep
 * it) and resets it at sign-out; [VoiceChatManager] reads it through [SameRoomView].
 *
 *   group      the server's last word (voiceSameRoom.group)
 *   pending    my own marks until their ack (or [ACK_MS]); a note's Undo (link) waits for its answer instead
 *              (the person may stay in my group through someone else)
 *   restoring  the old group after a server restart (a new bootId), kept applied until an answer names the
 *              person or [RESTORE_MS]
 *   dormant    the group as it was when an ask went unanswered (nothing applies then); a later answer from a
 *              new process restores it
 *   capable    peers[].capable: does that person's app turn me down too
 *   roomPeers  the people of my voice room in the last answer
 *   available  a voiceSameRoom came for this room (the button shows)
 *   declined / shown hints, old-client warnings: once per person per sign-in
 *
 * Usernames are kept exactly as the server sends them (setVoiceSameRoom must carry the exact case) and matched
 * ignoring case (the server's usernames are unique ignoring case, and the voice manager keys by lowercase).
 */
class SameRoomGroups(private val now: () -> Long) : SameRoomView {
    private data class Pending(val on: Boolean, val at: Long)

    /** What a voiceSameRoom asks of the app: the old group to mark again, a note, a refusal. */
    data class Applied(
        val restore: List<String>,
        val note: SameRoomPayload.Change?,
        val refused: String?,
    )

    var bootId: String? = null
        private set
    private var group: List<String> = emptyList()
    private val pending = linkedMapOf<String, Pending>()
    private val restoring = linkedMapOf<String, Long>()
    private var dormant: List<String> = emptyList()
    private val capable = mutableMapOf<String, Boolean>()
    private var roomPeers: Set<String> = emptySet()
    override var available: Boolean = false
        private set
    private val declinedHints = mutableSetOf<String>()
    private val shownHints = mutableSetOf<String>()
    private val oldClientWarned = mutableSetOf<String>()

    private fun key(username: String) = username.lowercase()

    private fun prune() {
        val t = now()
        pending.entries.removeAll { t - it.value.at >= ACK_MS }
        restoring.entries.removeAll { t - it.value >= RESTORE_MS }
    }

    private fun pendingOf(username: String): Pending? = pending.entries.firstOrNull { it.key.equals(username, true) }?.value

    override fun isSameRoom(username: String): Boolean {
        if (username.isEmpty()) return false
        prune()
        pendingOf(username)?.let { return it.on }
        return group.any { it.equals(username, true) } || restoring.keys.any { it.equals(username, true) }
    }

    /** Everyone applied now (the group, restoring and pending marks), exact names. */
    fun members(): List<String> {
        prune()
        val out = linkedMapOf<String, String>()
        for (u in group) out[key(u)] = u
        for (u in restoring.keys) out[key(u)] = u
        for ((u, p) in pending) {
            if (p.on) out[key(u)] = u else out.remove(key(u))
        }
        return out.values.toList()
    }

    /** My button: apply at once (an Undo of one link waits for the answer). */
    fun mark(username: String, on: Boolean, link: Boolean = false) {
        if (link) return
        pending.keys.filter { it.equals(username, true) }.forEach { pending.remove(it) }
        pending[username] = Pending(on, now())
    }

    /** A voiceSameRoom for this socket. */
    fun apply(payload: SameRoomPayload): Applied {
        prune()
        val restore = mutableListOf<String>()
        val prevBoot = bootId
        if (prevBoot != null && payload.bootId != prevBoot) {
            val old = linkedMapOf<String, String>()
            for (u in group + restoring.keys + dormant) old[key(u)] = u
            for (u in old.values) {
                if (restoring.keys.none { it.equals(u, true) }) restoring[u] = now()
                restore.add(u)
            }
        }
        dormant = emptyList()
        bootId = payload.bootId
        group = payload.group.distinctBy { key(it) }
        for (u in group) restoring.keys.filter { it.equals(u, true) }.forEach { restoring.remove(it) }
        payload.peers?.let { peers ->
            roomPeers = peers.map { key(it.username) }.toSet()
            for (p in peers) {
                val c = p.capable ?: continue
                capable[key(p.username)] = c
            }
        }
        var refused: String? = null
        payload.ack?.let { ack ->
            val pk = pending.keys.firstOrNull { it.equals(ack.username, true) }
            if (pk != null && pending[pk]?.on == ack.on) pending.remove(pk)
            // a restore the server let go (blocked, full): not named, not kept
            if (group.none { it.equals(ack.username, true) }) {
                restoring.keys.filter { it.equals(ack.username, true) }.forEach { restoring.remove(it) }
            }
            if (payload.refused) {
                pending.keys.filter { it.equals(ack.username, true) }.forEach { pending.remove(it) }
                refused = ack.username
            }
        }
        available = true
        return Applied(restore = restore, note = payload.change, refused = refused)
    }

    /**
     * getVoiceSameRoom went unanswered (SAME_ROOM=off): nothing applies, no button. The bootId and the group are
     * kept aside, so a later answer from a new process still restores the group.
     */
    fun noAnswer() {
        val aside = linkedMapOf<String, String>()
        for (u in dormant + group + restoring.keys) aside[key(u)] = u
        dormant = aside.values.toList()
        group = emptyList()
        pending.clear()
        restoring.clear()
        roomPeers = emptySet()
        available = false
    }

    override fun inRoom(username: String): Boolean = key(username) in roomPeers

    /** A hint for this person: show it (true, remembered) or not. */
    fun takeHint(username: String): Boolean {
        if (username.isEmpty() || isSameRoom(username)) return false
        val k = key(username)
        if (k in declinedHints || k in shownHints) return false
        shownHints.add(k)
        return true
    }

    fun declineHint(username: String) {
        if (username.isNotEmpty()) declinedHints.add(key(username))
    }

    /** The old-client toast for this person: once (true) per sign-in. */
    fun takeOldClientWarning(username: String): Boolean = username.isNotEmpty() && oldClientWarned.add(key(username))

    override fun capableOf(username: String): Boolean? = capable[key(username)]

    /** Signed out (or another account): forget everything. */
    fun reset() {
        noAnswer()
        dormant = emptyList()
        bootId = null
        capable.clear()
        declinedHints.clear()
        shownHints.clear()
        oldClientWarned.clear()
    }

    companion object {
        /** A mark's own effect without an ack lasts this long. */
        const val ACK_MS = 3_000L

        /** getVoiceSameRoom unanswered this long (SAME_ROOM=off, an old server): nothing applies. */
        const val ANSWER_MS = 5_000L

        /** The server's apart-grace floor: a restored person not named again by then is let go. */
        const val RESTORE_MS = 90_000L
    }
}

/** Same room's words (names only, never a pronoun for a player; no "tap", like the web and iOS). */
object SameRoomText {
    const val BUTTON = "Same room"

    fun label(name: String) = "Same room as $name"
    fun hint(name: String) = "You and $name look like you're on the same Wi-Fi. Sitting together?"
    fun oldClient(name: String) = "Ask $name to mute you. $name's app can't do this yet."
    fun refused(name: String) = "Same room isn't available for $name right now."

    /**
     * The note's or toast's words for a change. No `with`: I was the one marked or let go. With `with`: who
     * joined or left my group through someone else's mark (`by` among them: their own).
     */
    fun change(note: SameRoomPayload.Change?): String? {
        if (note == null) return null
        val names = note.with ?: return if (note.on) {
            "${note.by} marked you as in the same room."
        } else {
            "${note.by} turned off Same room with you."
        }
        if (names.isEmpty()) return null
        val isAre = if (names.size > 1) "are" else "is"
        if (names.contains(note.by)) {
            if (!note.on && names.size == 1) return "${note.by} turned off Same room."
            return if (note.on) {
                "${listNames(names)} $isAre now in the same room as you."
            } else {
                "${listNames(names)} $isAre no longer in the same room as you."
            }
        }
        return if (note.on) {
            "${note.by} marked ${listNames(names)} as in the same room as you."
        } else {
            "${note.by} turned off Same room for ${listNames(names)}."
        }
    }

    fun listNames(names: List<String>): String = when (names.size) {
        0, 1 -> names.joinToString("")
        2 -> "${names[0]} and ${names[1]}"
        else -> "${names.dropLast(1).joinToString(", ")} and ${names.last()}"
    }
}
