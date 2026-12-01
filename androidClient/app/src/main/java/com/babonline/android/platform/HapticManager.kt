package com.babonline.android.platform

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

data class TurnCueKey(
    val gameId: String,
    val dealSeq: Int,
    val action: String,
    val trickNo: Int,
)

/**
 * Tactile feedback matching iOS `HapticManager` + `TurnHaptic` (0.45s delay, once per TurnCueKey).
 */
class HapticManager(
    context: Context,
    private val isSilenced: () -> Boolean = { false },
) {
    private val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        val vm = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
        vm?.defaultVibrator
    } else {
        @Suppress("DEPRECATION")
        context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile var vibrateOnTurn: Boolean = true
    @Volatile var isForeground: Boolean = true

    private var lastFiredCue: TurnCueKey? = null
    private var pendingTurnHaptic: Runnable? = null

    fun lightImpact() = vibrate(durationMs = 12L, amplitude = 70)
    fun mediumImpact() = vibrate(durationMs = 24L, amplitude = 140)
    fun success() = vibratePattern(longArrayOf(0, 16, 40, 24), intArrayOf(0, 110, 0, 180))
    fun warning() = vibratePattern(longArrayOf(0, 25, 45, 25), intArrayOf(0, 160, 0, 160))
    fun error() = vibratePattern(longArrayOf(0, 35, 40, 35, 40, 45), intArrayOf(0, 180, 0, 180, 0, 220))

    fun scheduleTurnHaptic(key: TurnCueKey, isStillMyTurn: () -> Boolean) {
        cancelPendingTurnHaptic()
        if (!vibrateOnTurn || !isForeground) return
        if (lastFiredCue == key) return
        val r = Runnable {
            pendingTurnHaptic = null
            if (vibrateOnTurn && isForeground && isStillMyTurn() && lastFiredCue != key) {
                lastFiredCue = key
                mediumImpact()
            }
        }
        pendingTurnHaptic = r
        mainHandler.postDelayed(r, 450L)
    }

    fun cancelPendingTurnHaptic() {
        pendingTurnHaptic?.let { mainHandler.removeCallbacks(it) }
        pendingTurnHaptic = null
    }

    fun resetTurnCueHistory() {
        cancelPendingTurnHaptic()
        lastFiredCue = null
    }

    private fun vibrate(durationMs: Long, amplitude: Int) {
        val v = vibrator ?: return
        if (!v.hasVibrator() || isSilenced()) return
        runCatching {
            v.vibrate(VibrationEffect.createOneShot(durationMs, amplitude.coerceIn(1, 255)))
        }
    }

    private fun vibratePattern(timings: LongArray, amplitudes: IntArray) {
        val v = vibrator ?: return
        if (!v.hasVibrator() || isSilenced()) return
        runCatching {
            v.vibrate(VibrationEffect.createWaveform(timings, amplitudes, -1))
        }
    }
}
