package com.babonline.android.store

/**
 * Exact Kotlin port of `SeqGate` (Contract R1-R5):
 * - Unsequenced events (seq == null) apply immediately.
 * - First sequenced event or seq == lastSeq + 1 applies immediately and advances lastSeq.
 * - seq <= lastSeq is dropped (duplicate/stale).
 * - seq > lastSeq + 1 buffers the event and requests a single debounced snapshot resync.
 * - On snapshot apply, sets lastSeq = snapshot.seq and returns buffered events with seq > snapshot.seq sorted ascending.
 * - On snapshot failure flush, returns buffered events with seq > lastSeq WITHOUT pre-advancing lastSeq;
 *   each event is applied in order via [acceptFlushed], advancing lastSeq one event at a time.
 */
data class SequencedEnvelope<T>(
    val eventName: String,
    val seq: Int?,
    val payload: T,
)

sealed interface SeqDecision {
    data object Apply : SeqDecision
    data object Drop : SeqDecision
    data class Gap(val requestResync: Boolean, val requestId: String?) : SeqDecision
}

class SeqGate<T> {
    var lastSeq: Int? = null
        private set
    var inFlightResyncId: String? = null
        private set
    private var resyncCounter: Int = 0
    private val buffered = mutableListOf<SequencedEnvelope<T>>()

    val bufferedCount: Int get() = buffered.size

    fun reset() {
        lastSeq = null
        inFlightResyncId = null
        buffered.clear()
    }

    fun classifyAndRecord(envelope: SequencedEnvelope<T>): SeqDecision {
        val seq = envelope.seq ?: return SeqDecision.Apply
        val current = lastSeq
        if (current == null || seq == current + 1) {
            lastSeq = seq
            return SeqDecision.Apply
        }
        if (seq <= current) {
            return SeqDecision.Drop
        }
        // Gap detected: seq > current + 1
        buffered.add(envelope)
        if (inFlightResyncId == null) {
            resyncCounter += 1
            val reqId = "gap-$resyncCounter"
            inFlightResyncId = reqId
            return SeqDecision.Gap(requestResync = true, requestId = reqId)
        }
        return SeqDecision.Gap(requestResync = false, requestId = null)
    }

    /**
     * Called when a snapshot with [snapshotSeq] is applied.
     * Returns all buffered envelopes with `seq > snapshotSeq` sorted ascending, to be replayed in catch-up mode.
     */
    fun onSnapshotApplied(snapshotSeq: Int): List<SequencedEnvelope<T>> {
        lastSeq = snapshotSeq
        inFlightResyncId = null
        if (buffered.isEmpty()) return emptyList()

        val replayable = buffered
            .filter { (it.seq ?: Int.MAX_VALUE) > snapshotSeq }
            .sortedBy { it.seq ?: Int.MAX_VALUE }
        buffered.clear()
        return replayable
    }

    /**
     * Fallback flush if `requestSnapshot` returns `not_in_game` or errors/times out.
     * Returns buffered envelopes sorted ascending without pre-bumping [lastSeq];
     * callers advance [lastSeq] one event at a time via [acceptFlushed].
     */
    fun flushBufferedOnFailure(): List<SequencedEnvelope<T>> {
        inFlightResyncId = null
        if (buffered.isEmpty()) return emptyList()
        val floor = lastSeq ?: Int.MIN_VALUE
        val replayable = buffered
            .filter { (it.seq ?: Int.MAX_VALUE) > floor }
            .sortedBy { it.seq ?: Int.MAX_VALUE }
        buffered.clear()
        return replayable
    }

    /**
     * Accepts one event from [flushBufferedOnFailure], skipping duplicates (`seq <= lastSeq`)
     * and advancing [lastSeq] one event at a time as each is applied.
     */
    fun acceptFlushed(envelope: SequencedEnvelope<T>): Boolean {
        val seq = envelope.seq ?: return true
        val current = lastSeq
        if (current != null && seq <= current) return false
        lastSeq = seq
        return true
    }
}
