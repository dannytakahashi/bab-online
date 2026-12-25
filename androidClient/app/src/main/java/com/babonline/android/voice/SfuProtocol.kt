package com.babonline.android.voice

import org.json.JSONArray
import org.json.JSONObject

/**
 * Pure Kotlin port of `iOSClient/BABOnline/Voice/SfuProtocol.swift` (Cloudflare Calls SFU
 * client protocol, steps 1–15). Zero Android/WebRTC dependencies for fast JVM unit testing.
 */
object SfuPolicy {
    const val CAP = "sfuVoice"
    const val TABLES_CAP = "sfuTables"
    const val TRACK_NAME = "mic"
    const val STUN_SERVER = "stun:stun.cloudflare.com:3478"

    const val REPLY_TIMEOUT_MS = 12_000L
    val BACKOFF_MS = listOf(500L, 1_000L, 2_000L, 4_000L)
    const val DISCONNECT_WAIT_MS = 2_000L
    const val ICE_RESTART_WINDOW_MS = 25_000L
    const val ICE_RESTART_CONNECT_WAIT_MS = 6_000L
    const val MAX_ICE_RESTARTS = 2
    const val STALL_WINDOW_MS = 2_000L
    const val STALL_COOLDOWN_MS = 10_000L
    const val RESTART_HOLD_MS = 20_000L
    const val PULL_RETRY_DELAY_MS = 1_000L
    const val PULL_RETRY_SLOW_MS = 5_000L
    const val PC_RETRY_MAX_MS = 60_000L
    const val PULL_RETRIES = 10
    const val MAX_PULL_BATCH = 64
    const val AWAIT_ROSTER_LIMIT_MS = 10_000L

    fun backoffDelayMs(attempt: Int, retryAfterMs: Int?): Long {
        val idx = attempt.coerceIn(0, BACKOFF_MS.lastIndex)
        val base = BACKOFF_MS[idx]
        val server = retryAfterMs?.toLong()?.coerceAtLeast(0L) ?: 0L
        return maxOf(base, server)
    }

    /** Doubling wait between sessions while this device cannot make a PeerConnection: each try opens a Cloudflare session. */
    fun pcRetryDelayMs(failures: Int): Long =
        minOf(PULL_RETRY_SLOW_MS shl (failures - 1).coerceIn(0, 10), PC_RETRY_MAX_MS)

    internal fun nonEmpty(obj: JSONObject, key: String): String? {
        if (!obj.has(key) || obj.isNull(key)) return null
        val raw = obj.opt(key) as? String ?: return null
        return raw.takeIf { it.isNotEmpty() }
    }

    internal fun strictInt(obj: JSONObject, key: String): Int? {
        if (!obj.has(key) || obj.isNull(key)) return null
        val raw = obj.opt(key) ?: return null
        if (raw is Boolean || raw is String) return null
        return when (raw) {
            is Int -> raw
            is Long -> raw.toInt()
            is Double -> if (raw % 1.0 == 0.0) raw.toInt() else null
            else -> null
        }
    }
}

data class SfuTrackKey(
    val sessionId: String,
    val trackName: String,
)

/**
 * Which SFU room: a tournament's lobby room (`gameId == null`) or one of its tables'
 * (`gameId != null`, for the players and the tournament members watching it).
 */
data class SfuRoomKey(
    val tournamentId: String,
    val gameId: String? = null,
)

data class SfuMemberRecord(
    val username: String,
    val sessionId: String?,
    val trackName: String?,
    val state: State,
) {
    enum class State(val wire: String) {
        LIVE("live"),
        RECONNECTING("reconnecting");

        companion object {
            fun fromWire(raw: String?): State = if (raw == "reconnecting") RECONNECTING else LIVE
        }
    }

    val track: SfuTrackKey?
        get() = if (sessionId != null && trackName != null) SfuTrackKey(sessionId, trackName) else null

    companion object {
        fun from(obj: JSONObject?): SfuMemberRecord? {
            if (obj == null) return null
            val username = SfuPolicy.nonEmpty(obj, "username") ?: return null
            return SfuMemberRecord(
                username = username,
                sessionId = SfuPolicy.nonEmpty(obj, "sessionId"),
                trackName = SfuPolicy.nonEmpty(obj, "trackName"),
                state = State.fromWire(obj.optString("state")),
            )
        }
    }
}

data class SfuRoster(
    val tournamentId: String,
    val gameId: String? = null,
    val bootId: String,
    val rev: Int,
    val status: Status,
    val cap: Int?,
    val graceMs: Int?,
    val me: Me?,
    val members: List<SfuMemberRecord>,
) {
    val room: SfuRoomKey get() = SfuRoomKey(tournamentId, gameId)

    enum class Status(val wire: String) {
        ADMITTED("admitted"),
        WAITING("waiting"),
        OUT("out");

        companion object {
            fun fromWire(raw: String?): Status? = entries.firstOrNull { it.wire == raw }
        }
    }

    data class Me(
        val sessionId: String?,
        val trackName: String?,
        val state: SfuMemberRecord.State,
    )

    companion object {
        fun from(obj: JSONObject?): SfuRoster? {
            if (obj == null) return null
            val tournamentId = SfuPolicy.nonEmpty(obj, "tournamentId") ?: return null
            val bootId = obj.opt("bootId") as? String ?: return null
            val status = Status.fromWire(obj.optString("status")) ?: return null
            val selfObj = obj.optJSONObject("self")
            val me = selfObj?.let { s ->
                Me(
                    sessionId = SfuPolicy.nonEmpty(s, "sessionId"),
                    trackName = SfuPolicy.nonEmpty(s, "trackName"),
                    state = SfuMemberRecord.State.fromWire(s.optString("state")),
                )
            }
            val arr: JSONArray? = obj.optJSONArray("members")
            val members = buildList {
                if (arr != null) {
                    for (i in 0 until arr.length()) {
                        SfuMemberRecord.from(arr.optJSONObject(i))?.let { add(it) }
                    }
                }
            }
            return SfuRoster(
                tournamentId = tournamentId,
                gameId = SfuPolicy.nonEmpty(obj, "gameId"),
                bootId = bootId,
                rev = SfuPolicy.strictInt(obj, "rev") ?: 0,
                status = status,
                cap = SfuPolicy.strictInt(obj, "cap"),
                graceMs = SfuPolicy.strictInt(obj, "graceMs"),
                me = me,
                members = members,
            )
        }
    }
}

data class SfuMemberEvent(
    val tournamentId: String,
    val gameId: String? = null,
    val bootId: String,
    val rev: Int,
    val event: String,
    val member: SfuMemberRecord,
) {
    val isLeft: Boolean get() = event == "left"
    val room: SfuRoomKey get() = SfuRoomKey(tournamentId, gameId)

    companion object {
        fun from(obj: JSONObject?): SfuMemberEvent? {
            if (obj == null) return null
            val tournamentId = SfuPolicy.nonEmpty(obj, "tournamentId") ?: return null
            val event = SfuPolicy.nonEmpty(obj, "event") ?: return null
            val member = SfuMemberRecord.from(obj.optJSONObject("member")) ?: return null
            return SfuMemberEvent(
                tournamentId = tournamentId,
                gameId = SfuPolicy.nonEmpty(obj, "gameId"),
                bootId = obj.optString("bootId", ""),
                rev = SfuPolicy.strictInt(obj, "rev") ?: 0,
                event = event,
                member = member,
            )
        }
    }
}

data class SfuError(
    val code: String,
    val retryable: Boolean = false,
    val retryAfterMs: Int? = null,
    val status: Int? = null,
    val cfCode: String? = null,
) {
    companion object {
        val CLIENT_TIMEOUT = SfuError(code = "client_timeout")
        val SUPERSEDED = SfuError(code = "superseded")
        val SOCKET_LOST = SfuError(code = "socket_lost")
        val SOCKET_REPLACED = SfuError(code = "socket_replaced")

        fun from(obj: JSONObject?): SfuError {
            if (obj == null) return SfuError(code = "server_error")
            return SfuError(
                code = SfuPolicy.nonEmpty(obj, "code") ?: "server_error",
                retryable = obj.optBoolean("retryable", false),
                retryAfterMs = SfuPolicy.strictInt(obj, "retryAfterMs"),
                status = SfuPolicy.strictInt(obj, "status"),
                cfCode = SfuPolicy.nonEmpty(obj, "cfCode"),
            )
        }
    }
}

enum class SfuErrorAction {
    RETRY,
    NEW_SESSION,
    RESUME,
    STOP_UNTIL_ROSTER,
    DROP,
    REDO,
    GIVE_UP;

    companion object {
        fun of(error: SfuError): SfuErrorAction = when (error.code) {
            "session_gone", "client_timeout" -> NEW_SESSION
            "superseded" -> DROP
            "socket_lost", "socket_replaced" -> REDO
            "not_your_session" -> RESUME
            "not_in_room" -> STOP_UNTIL_ROSTER
            "rate_limited", "busy", "timeout", "cloudflare_unreachable" -> RETRY
            "cloudflare_error", "server_error" -> if (error.retryable) RETRY else GIVE_UP
            else -> GIVE_UP
        }
    }
}

data class SfuPulledTrack(
    val username: String?,
    val key: SfuTrackKey?,
    val mid: String?,
    val errorCode: String?,
    val errorDescription: String? = null,
) {
    enum class Outcome { PULLED, RETRY_LATER, REFUSED }

    val outcome: Outcome
        get() = when {
            errorCode != null -> if (errorCode == "empty_track_error" || errorCode == "not_found_track_error") {
                Outcome.RETRY_LATER
            } else {
                Outcome.REFUSED
            }
            mid == null -> Outcome.REFUSED
            else -> Outcome.PULLED
        }

    companion object {
        fun duplicateMid(description: String?): String? {
            if (description == null) return null
            val marker = "already pulled as mid "
            val idx = description.indexOf(marker)
            if (idx < 0) return null
            val mid = description.substring(idx + marker.length).trim()
            return mid.takeIf { it.isNotEmpty() }
        }

        fun from(obj: JSONObject?): SfuPulledTrack? {
            if (obj == null) return null
            val s = SfuPolicy.nonEmpty(obj, "sessionId")
            val t = SfuPolicy.nonEmpty(obj, "trackName")
            val key = if (s != null && t != null) SfuTrackKey(s, t) else null
            return SfuPulledTrack(
                username = SfuPolicy.nonEmpty(obj, "username"),
                key = key,
                mid = SfuPolicy.nonEmpty(obj, "mid"),
                errorCode = SfuPolicy.nonEmpty(obj, "errorCode"),
                errorDescription = SfuPolicy.nonEmpty(obj, "errorDescription"),
            )
        }
    }
}

object SfuPlan {
    data class PullTarget(val username: String, val key: SfuTrackKey)

    data class Result(
        val close: List<String> = emptyList(),
        val pull: List<PullTarget> = emptyList(),
    )

    fun reconcile(
        held: Map<String, SfuTrackKey>,
        members: Map<String, SfuMemberRecord>,
        busy: Set<String> = emptySet(),
        refused: Map<String, SfuTrackKey> = emptyMap(),
        holding: Boolean = false,
    ): Result {
        val close = mutableListOf<String>()
        for ((username, key) in held.entries.sortedBy { it.key }) {
            val m = members[username]
            if (m == null) {
                if (!holding) close.add(username)
                continue
            }
            if (m.state == SfuMemberRecord.State.RECONNECTING) continue
            val now = m.track
            if (now == null) {
                if (!(holding && m.sessionId == null)) close.add(username)
                continue
            }
            if (now != key) close.add(username)
        }
        val closing = close.toHashSet()
        val pull = mutableListOf<PullTarget>()
        for ((username, m) in members.entries.sortedBy { it.key }) {
            val key = m.track ?: continue
            if (username in busy) continue
            if (held.containsKey(username) && username !in closing) continue
            if (refused[username] == key) continue
            pull.add(PullTarget(username, key))
        }
        return Result(close = close, pull = pull)
    }

    fun <T> batches(items: List<T>, size: Int = SfuPolicy.MAX_PULL_BATCH): List<List<T>> {
        val step = size.coerceAtLeast(1)
        return items.chunked(step)
    }

    fun bundleTag(sdp: String?): String? {
        if (sdp == null) return null
        for (rawLine in sdp.lineSequence()) {
            val line = rawLine.trim()
            if (line.startsWith("a=group:BUNDLE")) {
                val parts = line.split(' ').filter { it.isNotEmpty() }
                if (parts.size >= 2) return parts[1]
            }
        }
        return null
    }
}

enum class SfuRecovery {
    ICE_RESTART,
    NEW_SESSION;

    companion object {
        fun decide(
            awayMs: Long,
            sessionGone: Boolean,
            published: Boolean,
            restartTries: Int,
            everConnected: Boolean = true,
        ): SfuRecovery {
            if (sessionGone || !published || !everConnected ||
                restartTries >= SfuPolicy.MAX_ICE_RESTARTS ||
                awayMs >= SfuPolicy.ICE_RESTART_WINDOW_MS
            ) {
                return NEW_SESSION
            }
            return ICE_RESTART
        }
    }
}

class SfuStallDetector {
    private val lastPackets = mutableMapOf<String, Long>()
    private val lastRxAtMs = mutableMapOf<String, Long>()
    private var lastFiredAtMs: Long? = null
    var cooldownMs: Long = SfuPolicy.STALL_COOLDOWN_MS
        private set

    fun sample(id: String, packets: Long, nowMs: Long) {
        val prev = lastPackets[id]
        if (prev != null && packets <= prev) {
            if (!lastRxAtMs.containsKey(id)) lastRxAtMs[id] = nowMs
        } else {
            lastRxAtMs[id] = nowMs
        }
        lastPackets[id] = maxOf(prev ?: 0L, packets)
    }

    fun forget(id: String) {
        lastPackets.remove(id)
        lastRxAtMs.remove(id)
    }

    fun reset() {
        lastPackets.clear()
        lastRxAtMs.clear()
        lastFiredAtMs = null
        cooldownMs = SfuPolicy.STALL_COOLDOWN_MS
    }

    fun check(connected: Boolean, pulls: Set<String>, nowMs: Long): Boolean {
        if (!connected) return false
        val counted = pulls.filter { (lastPackets[it] ?: 0L) > 0L }
        if (counted.isEmpty()) return false
        for (id in counted) {
            val at = lastRxAtMs[id] ?: return false
            if (nowMs - at < SfuPolicy.STALL_WINDOW_MS) return false
        }
        val prevFire = lastFiredAtMs
        if (prevFire != null) {
            if (nowMs - prevFire < cooldownMs) return false
            val fruitless = counted.all { (lastRxAtMs[it] ?: Long.MIN_VALUE) <= prevFire }
            cooldownMs = if (fruitless) {
                (cooldownMs * 2L).coerceAtMost(MAX_COOLDOWN_MS)
            } else {
                SfuPolicy.STALL_COOLDOWN_MS
            }
        }
        lastFiredAtMs = nowMs
        return true
    }

    companion object {
        const val MAX_COOLDOWN_MS = 40_000L
    }
}
