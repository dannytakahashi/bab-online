package com.babonline.android.platform

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.SoundPool
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import com.babonline.android.model.BidClockState
import com.babonline.android.store.TableCue
import kotlin.math.abs
import kotlin.math.max

enum class SoundKind {
    DEAL, CARD, DRAW, OVER_TRUMP, TURN, TRICK, TRICK_OURS, MADE, HAND_END, SET, GAME_END, GAME_WON, GAME_LOST
}

/**
 * Off-main-thread table SFX engine (`SoundPool`) + end-aligned Bid Clock tune (`MediaPlayer`).
 * Mirrors `SoundPlayer`, `TableSoundCues`, and `BidClockTune` from the iOS & web clients.
 */
class SoundManager(
    private val context: Context,
    private val isSilenced: () -> Boolean = { false },
) {
    private val audioThread = HandlerThread("bab-sound-queue").apply { start() }
    private val handler = Handler(audioThread.looper)

    @Volatile var enabled: Boolean = true
    @Volatile var volume: Float = 0.35f
    @Volatile var isForeground: Boolean = true
    @Volatile var voiceDucked: Boolean = false

    fun setVoiceDucking(ducked: Boolean) {
        voiceDucked = ducked
    }

    private val soundPool: SoundPool = SoundPool.Builder()
        .setMaxStreams(8)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_GAME)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
        )
        .build()

    private val loadedIds = mutableMapOf<String, Int>()
    private val lastPlayedAt = mutableMapOf<SoundKind, Long>()
    private var cardVariantIdx = 0
    private var drawVariantIdx = 0
    private var nextDrawSlotAtMs = 0L
    private var afterHandEndUntilMs = 0L

    private var pendingTurnRunnable: Runnable? = null
    private val pendingCues = mutableListOf<Runnable>()

    // Bid clock tune (end-aligned, dedicated MediaPlayer)
    private var tunePlayer: MediaPlayer? = null
    private var tuneDurationMs: Long = 30_000L
    private var tuneDeadlineElapsedMs: Long? = null
    private var tuneRinging: Boolean = false
    private var fadeRunnable: Runnable? = null

    init {
        handler.post { preloadSounds() }
    }

    private fun preloadSounds() {
        val files = listOf(
            "deal.m4a", "card-1.m4a", "card-2.m4a", "card-3.m4a",
            "overtrump.m4a", "turn.m4a", "trick.m4a", "trick-ours.m4a",
            "made.m4a", "set.m4a", "gameend.m4a", "gameend-win.m4a", "gameend-lose.m4a",
        )
        for (name in files) {
            runCatching {
                context.assets.openFd("sounds/$name").use { afd ->
                    loadedIds[name] = soundPool.load(afd, 1)
                }
            }
        }
    }

    private fun mayPlay(): Boolean = enabled && volume > 0.001f && isForeground && !isSilenced()

    fun handleCue(cue: TableCue, isStillMyTurn: () -> Boolean = { true }) {
        when (cue) {
            is TableCue.DrawCardSound -> scheduleDrawSound()
            is TableCue.DealSound -> scheduleDealSound()
            is TableCue.CardPlayedSound -> {
                if (!cue.isMine) play(SoundKind.CARD, 1.0f)
                if (cue.overTrump) {
                    scheduleDelayed(90L) { play(SoundKind.OVER_TRUMP, 0.8f) }
                }
            }
            is TableCue.TrickWonSound -> play(if (cue.isOurs) SoundKind.TRICK_OURS else SoundKind.TRICK, 1.0f)
            is TableCue.HandEndedSound -> {
                afterHandEndUntilMs = SystemClock.elapsedRealtime() + 500L
                when {
                    cue.isPureSpectator -> play(SoundKind.HAND_END, 0.6f)
                    cue.made == true -> play(SoundKind.MADE, 1.0f)
                    else -> play(SoundKind.SET, 1.0f)
                }
            }
            is TableCue.GameEndedSound -> {
                cancelTurnReminder()
                val delay = max(0L, afterHandEndUntilMs - SystemClock.elapsedRealtime())
                val kind = when (cue.outcome) {
                    "win" -> SoundKind.GAME_WON
                    "lose" -> SoundKind.GAME_LOST
                    else -> SoundKind.GAME_END
                }
                scheduleDelayed(delay) { play(kind, 1.0f) }
            }
            is TableCue.TurnOpened -> armTurnReminder(
                afterDealDelayMs = if (cue.action == "bid" && cue.trickNo == 0) 500L else 0L,
                isStillMyTurn = isStillMyTurn,
            )
            is TableCue.TurnClosed -> cancelTurnReminder()
            is TableCue.BidClockUpdated -> syncBidClock(cue.clock, cue.reason)
        }
    }

    fun playLocalCardTap() {
        play(SoundKind.CARD, 1.0f)
    }

    fun cancelPendingForSnapshotOrReset(hardStopTune: Boolean = false) {
        handler.post {
            pendingCues.forEach { handler.removeCallbacks(it) }
            pendingCues.clear()
            cancelTurnReminderInternal()
            if (hardStopTune) hardStopTuneInternal()
        }
    }

    fun onForegroundChanged(foreground: Boolean, currentClock: BidClockState?) {
        isForeground = foreground
        handler.post {
            if (!foreground) {
                hardStopTuneInternal()
            } else if (currentClock != null) {
                syncBidClockInternal(currentClock, null)
            }
        }
    }

    fun onPrefsUpdated(soundEnabled: Boolean, newVolume: Float, currentClock: BidClockState?) {
        enabled = soundEnabled
        volume = newVolume.coerceIn(0f, 1f)
        handler.post {
            if (!mayPlay()) {
                fadeOutTuneInternal(120L)
            } else {
                tunePlayer?.setVolume(volume, volume)
                if (currentClock != null && tunePlayer == null) {
                    syncBidClockInternal(currentClock, null)
                }
            }
        }
    }

    private fun scheduleDrawSound() {
        handler.post {
            val now = SystemClock.elapsedRealtime()
            val at = max(now, nextDrawSlotAtMs)
            nextDrawSlotAtMs = at + 300L
            val delay = (at - now).coerceAtLeast(0L)
            scheduleDelayedInternal(delay) { playInternal(SoundKind.DRAW, 0.8f) }
        }
    }

    private fun scheduleDealSound() {
        handler.post {
            val delay = max(0L, afterHandEndUntilMs - SystemClock.elapsedRealtime())
            scheduleDelayedInternal(delay) { playInternal(SoundKind.DEAL, 1.0f) }
        }
    }

    private fun armTurnReminder(afterDealDelayMs: Long, isStillMyTurn: () -> Boolean) {
        handler.post {
            cancelTurnReminderInternal()
            val r = Runnable {
                pendingTurnRunnable = null
                if (isStillMyTurn()) {
                    playInternal(SoundKind.TURN, 1.0f)
                }
            }
            pendingTurnRunnable = r
            handler.postDelayed(r, 5000L + afterDealDelayMs)
        }
    }

    fun cancelTurnReminder() {
        handler.post { cancelTurnReminderInternal() }
    }

    private fun cancelTurnReminderInternal() {
        pendingTurnRunnable?.let { handler.removeCallbacks(it) }
        pendingTurnRunnable = null
    }

    private fun scheduleDelayed(delayMs: Long, block: () -> Unit) {
        handler.post { scheduleDelayedInternal(delayMs, block) }
    }

    private fun scheduleDelayedInternal(delayMs: Long, block: () -> Unit) {
        lateinit var r: Runnable
        r = Runnable {
            pendingCues.remove(r)
            block()
        }
        pendingCues.add(r)
        if (delayMs <= 0L) handler.post(r) else handler.postDelayed(r, delayMs)
    }

    fun play(kind: SoundKind, gain: Float = 1.0f) {
        handler.post { playInternal(kind, gain) }
    }

    private fun playInternal(kind: SoundKind, gain: Float) {
        if (!mayPlay()) return
        val now = SystemClock.elapsedRealtime()
        val prev = lastPlayedAt[kind] ?: 0L
        if (now - prev < 80L) return
        lastPlayedAt[kind] = now

        val file = when (kind) {
            SoundKind.DEAL -> "deal.m4a"
            SoundKind.CARD -> {
                val f = CARD_FILES[cardVariantIdx % CARD_FILES.size]
                cardVariantIdx += 1
                f
            }
            SoundKind.DRAW -> {
                val f = CARD_FILES[drawVariantIdx % CARD_FILES.size]
                drawVariantIdx += 1
                f
            }
            SoundKind.OVER_TRUMP -> "overtrump.m4a"
            SoundKind.TURN -> "turn.m4a"
            SoundKind.TRICK -> "trick.m4a"
            SoundKind.TRICK_OURS -> "trick-ours.m4a"
            SoundKind.MADE, SoundKind.HAND_END -> "made.m4a"
            SoundKind.SET -> "set.m4a"
            SoundKind.GAME_END -> "gameend.m4a"
            SoundKind.GAME_WON -> "gameend-win.m4a"
            SoundKind.GAME_LOST -> "gameend-lose.m4a"
        }
        val soundId = loadedIds[file] ?: return
        val duckFactor = if (voiceDucked) 0.35f else 1.0f
        val vol = (volume * gain * duckFactor).coerceIn(0f, 1f)
        soundPool.play(soundId, vol, vol, 1, 0, 1.0f)
    }

    fun syncBidClock(clock: BidClockState?, reason: String?) {
        handler.post { syncBidClockInternal(clock, reason) }
    }

    private fun syncBidClockInternal(clock: BidClockState?, reason: String?) {
        if (clock == null) {
            if (reason == "gameEnd" || reason == "abort" || reason == "reset" || reason == "disconnect") {
                hardStopTuneInternal()
                return
            }
            if (reason == "timeout") {
                val left = tuneRemainingMs()
                if (left in 1..1500) {
                    // Let the ending chime ring out detached
                    tuneRinging = true
                    return
                }
            }
            if (!tuneRinging) {
                fadeOutTuneInternal(120L)
            }
            return
        }

        if (!mayPlay()) {
            fadeOutTuneInternal(120L)
            return
        }

        val remainingMs = clock.deadlineElapsedMs - SystemClock.elapsedRealtime()
        if (remainingMs < 1000L) return

        val existingPlayer = tunePlayer
        if (existingPlayer != null && !tuneRinging && existingPlayer.isPlaying) {
            val currentLeft = tuneRemainingMs()
            if (abs(currentLeft - remainingMs) <= 750L) {
                tuneDeadlineElapsedMs = clock.deadlineElapsedMs
                return
            }
        }

        hardStopTuneInternal()
        runCatching {
            val mp = MediaPlayer()
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_GAME)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            context.assets.openFd("sounds/bidclock.m4a").use { afd ->
                mp.setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
            }
            mp.prepare()
            val decodedDuration = mp.duration.toLong().coerceAtLeast(1000L)
            tuneDurationMs = decodedDuration
            val offsetMs = max(0L, decodedDuration - remainingMs).toInt()
            mp.seekTo(offsetMs)
            mp.setVolume(volume, volume)
            mp.setOnCompletionListener {
                handler.post { hardStopTuneInternal() }
            }
            mp.start()
            tunePlayer = mp
            tuneDeadlineElapsedMs = clock.deadlineElapsedMs
            tuneRinging = false
        }
    }

    private fun tuneRemainingMs(): Long {
        val mp = tunePlayer ?: return 0L
        return runCatching { (tuneDurationMs - mp.currentPosition.toLong()).coerceAtLeast(0L) }.getOrDefault(0L)
    }

    private fun fadeOutTuneInternal(fadeMs: Long) {
        val mp = tunePlayer ?: return
        fadeRunnable?.let { handler.removeCallbacks(it) }
        if (fadeMs <= 0L) {
            hardStopTuneInternal()
            return
        }
        val startVol = volume
        val steps = 6
        val stepMs = fadeMs / steps
        var step = 0
        lateinit var stepRun: Runnable
        stepRun = Runnable {
            step += 1
            val current = tunePlayer
            if (current == null || current != mp) return@Runnable
            if (step >= steps) {
                hardStopTuneInternal()
            } else {
                val frac = 1f - (step.toFloat() / steps)
                val v = (startVol * frac).coerceIn(0f, 1f)
                runCatching { current.setVolume(v, v) }
                handler.postDelayed(stepRun, stepMs)
            }
        }
        fadeRunnable = stepRun
        handler.postDelayed(stepRun, stepMs)
    }

    private fun hardStopTuneInternal() {
        fadeRunnable?.let { handler.removeCallbacks(it) }
        fadeRunnable = null
        tuneRinging = false
        tuneDeadlineElapsedMs = null
        val mp = tunePlayer ?: return
        tunePlayer = null
        runCatching {
            if (mp.isPlaying) mp.stop()
            mp.release()
        }
    }

    fun release() {
        handler.post {
            hardStopTuneInternal()
            soundPool.release()
            audioThread.quitSafely()
        }
    }

    companion object {
        private val CARD_FILES = listOf("card-1.m4a", "card-2.m4a", "card-3.m4a")
    }
}
