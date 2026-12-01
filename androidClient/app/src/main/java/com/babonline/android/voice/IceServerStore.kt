package com.babonline.android.voice

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import org.webrtc.PeerConnection
import java.util.concurrent.atomic.AtomicInteger

data class IceConfigResult(
    val servers: List<PeerConnection.IceServer>,
    val isTurn: Boolean,
    val expiresAtMs: Long?,
)

/**
 * Manages TURN/STUN ICE server credentials via `getVoiceIceServers` / `voiceIceServers`.
 * - 4 s fetch timeout with Google STUN fallback
 * - Reuses `turn: true` credentials while `expiresAt - now > 30 min`
 * - Never reuses STUN-only (`turn: false`) responses
 * - Never logs TURN username/credential
 */
class IceServerStore(
    private val scope: CoroutineScope,
    private val emitRequest: (requestId: String) -> Unit,
    private val onServersRefreshed: (List<PeerConnection.IceServer>) -> Unit,
    private val clockMs: () -> Long = { System.currentTimeMillis() },
) {
    private val reqCounter = AtomicInteger(0)
    private var cached: IceConfigResult? = null
    private var cachedForUser: String? = null
    private var inFlightId: String? = null
    private var inFlightDeferred: CompletableDeferred<IceConfigResult>? = null
    private var refreshJob: Job? = null

    val fallbackServers: List<PeerConnection.IceServer> = listOf(
        PeerConnection.IceServer.builder("stun:stun.l.google.com:19302").createIceServer(),
        PeerConnection.IceServer.builder("stun:stun1.l.google.com:19302").createIceServer(),
    )

    suspend fun ensure(username: String?): List<PeerConnection.IceServer> {
        val now = clockMs()
        val existing = cached
        if (existing != null &&
            existing.isTurn &&
            cachedForUser == username &&
            existing.expiresAtMs != null &&
            (existing.expiresAtMs - now) > REFRESH_BEFORE_MS
        ) {
            return existing.servers
        }

        inFlightDeferred?.let { pending ->
            val awaited = withTimeoutOrNull(FETCH_TIMEOUT_MS + 500L) { pending.await() }
            return awaited?.servers ?: fallbackServers
        }

        val reqId = "ice-${reqCounter.incrementAndGet()}"
        val deferred = CompletableDeferred<IceConfigResult>()
        inFlightId = reqId
        inFlightDeferred = deferred
        emitRequest(reqId)

        val fallback = IceConfigResult(fallbackServers, isTurn = false, expiresAtMs = null)
        val result = withTimeoutOrNull(FETCH_TIMEOUT_MS) {
            deferred.await()
        } ?: fallback

        if (inFlightId == reqId) {
            inFlightId = null
            inFlightDeferred = null
        }
        // Complete deferred so any concurrent waiters never hang if the server reply was lost.
        if (!deferred.isCompleted) {
            deferred.complete(result)
        }

        if (result.isTurn && result.expiresAtMs != null) {
            cached = result
            cachedForUser = username
            scheduleRefresh(username, result.expiresAtMs)
        } else {
            cached = null
        }
        return result.servers
    }

    fun handleServerReply(payload: JSONObject) {
        val reqId = payload.optString("requestId", "")
        val expectedId = inFlightId
        if (expectedId == null || (reqId.isNotEmpty() && reqId != expectedId)) return

        val servers = parseIceServers(payload)
        val isTurn = payload.optBoolean("turn", false) && servers.isNotEmpty()
        val expiresInSec = if (payload.isNull("expiresInSec")) null else payload.optLong("expiresInSec", -1L).takeIf { it > 0 }
        val expiresAt = expiresInSec?.let { clockMs() + it * 1000L }

        val effective = if (servers.isEmpty()) fallbackServers else servers
        inFlightDeferred?.complete(IceConfigResult(effective, isTurn, expiresAt))
    }

    private fun parseIceServers(payload: JSONObject): List<PeerConnection.IceServer> {
        val arr = payload.optJSONArray("iceServers") ?: return emptyList()
        val out = mutableListOf<PeerConnection.IceServer>()
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val urls = mutableListOf<String>()
            val urlsArr = obj.optJSONArray("urls")
            if (urlsArr != null) {
                for (j in 0 until urlsArr.length()) {
                    val u = urlsArr.optString(j, "")
                    if (isAllowedUrl(u)) urls.add(u)
                }
            } else {
                val single = obj.optString("urls", "")
                if (isAllowedUrl(single)) urls.add(single)
            }
            if (urls.isEmpty()) continue
            val builder = PeerConnection.IceServer.builder(urls)
            val user = obj.optString("username", "")
            val cred = obj.optString("credential", "")
            if (user.isNotEmpty()) builder.setUsername(user)
            if (cred.isNotEmpty()) builder.setPassword(cred)
            out.add(builder.createIceServer())
        }
        return out
    }

    private fun isAllowedUrl(url: String): Boolean =
        url.startsWith("stun:") || url.startsWith("turn:") || url.startsWith("turns:")

    private fun scheduleRefresh(username: String?, expiresAtMs: Long) {
        refreshJob?.cancel()
        val delayMs = maxOf(60_000L, expiresAtMs - clockMs() - REFRESH_BEFORE_MS)
        refreshJob = scope.launch {
            delay(delayMs)
            cached = null
            val fresh = ensure(username)
            onServersRefreshed(fresh)
        }
    }

    fun clear() {
        refreshJob?.cancel()
        refreshJob = null
        inFlightDeferred?.cancel()
        inFlightDeferred = null
        inFlightId = null
        cached = null
        cachedForUser = null
    }

    companion object {
        const val FETCH_TIMEOUT_MS = 4_000L
        const val REFRESH_BEFORE_MS = 30 * 60 * 1000L
    }
}
