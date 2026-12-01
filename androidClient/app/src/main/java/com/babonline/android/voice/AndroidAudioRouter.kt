package com.babonline.android.voice

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/**
 * Manages Android communication audio focus & live output routing:
 * - Claimed only while at least one PeerConnection (mesh or SFU) is open
 * - Uses AUDIOFOCUS_GAIN_TRANSIENT so user music resumes when voice ends or backgrounds
 * - Dynamically re-routes via AudioDeviceCallback when Bluetooth / wired headsets connect or disconnect mid-call
 * - Supports Bluetooth SCO on API 26-30 and setCommunicationDevice on API 31+
 * - Handles transient audio focus loss (e.g. incoming phone calls) via [onFocusChanged]
 */
class AndroidAudioRouter(
    context: Context,
    private val onFocusChanged: (hasFocus: Boolean, permanentLoss: Boolean) -> Unit = { _, _ -> },
    private val onRouteError: (String) -> Unit = {},
) {
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private var focusRequest: AudioFocusRequest? = null
    private var active: Boolean = false
    private var hasFocus: Boolean = false
    private var deviceCallbackRegistered: Boolean = false
    private var scoStarted: Boolean = false

    private var releasedAtMs: Long = 0L

    /** True when another app's music was playing at the moment focus was granted, so our claim paused it. */
    var pausedMusic: Boolean = false
        private set

    private val deviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
            if (active && hasFocus) routeToBestOutput()
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
            if (active && hasFocus) routeToBestOutput()
        }
    }

    private val focusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        when (focusChange) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                // Permanent loss (e.g. user started music): release router so a future claim() re-requests focus.
                release()
                onFocusChanged(false, true)
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                hasFocus = false
                // Balance startBluetoothSco/stopBluetoothSco cleanly on API 26-30 when Telecom takes focus (r4-voice-2).
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                    runCatching { stopScoIfNeeded() }
                }
                onFocusChanged(false, false)
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                // Brief ducking sound (e.g. notification chime): do NOT tear down Bluetooth SCO (r5-voice-duck-sco).
                hasFocus = false
                onFocusChanged(false, false)
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                hasFocus = true
                if (active) {
                    runCatching {
                        audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
                        if (!deviceCallbackRegistered) {
                            audioManager.registerAudioDeviceCallback(deviceCallback, mainHandler)
                            deviceCallbackRegistered = true
                        }
                    }
                    routeToBestOutput()
                }
                onFocusChanged(true, false)
            }
        }
    }

    /** Returns true when another app (e.g. Spotify/YouTube) is actively playing music audio. */
    fun isOtherMusicActive(): Boolean = runCatching {
        if (!audioManager.isMusicActive) return@runCatching false
        // isMusicActive also counts our own table sounds and bid-clock tune, which play as game audio: while such a
        // sound plays, only a media player next to it is music.
        val usages = audioManager.activePlaybackConfigurations.map { it.audioAttributes.usage }
        AudioAttributes.USAGE_GAME !in usages ||
            usages.any { it == AudioAttributes.USAGE_MEDIA || it == AudioAttributes.USAGE_UNKNOWN }
    }.getOrDefault(false)

    /**
     * Requests transient communication audio focus and routes output to the best device.
     * Returns `true` if focus is currently granted (or already held with focus), `false` otherwise.
     */
    fun claim(): Boolean {
        if (active && hasFocus) return true
        val musicActive = isOtherMusicActive()
        return runCatching {
            val req = focusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setAcceptsDelayedFocusGain(true)
                .setOnAudioFocusChangeListener(focusListener, mainHandler)
                .build()
                .also { focusRequest = it }

            when (audioManager.requestAudioFocus(req)) {
                AudioManager.AUDIOFOCUS_REQUEST_GRANTED -> {
                    // Asking again for a request still held says nothing: our own claim keeps the music quiet.
                    // Just after a release the music may not have resumed yet, so its silence says nothing either.
                    if (!active) {
                        val justReleased = SystemClock.elapsedRealtime() - releasedAtMs < MUSIC_RESUME_MS
                        pausedMusic = musicActive || (pausedMusic && justReleased)
                    }
                    active = true
                    hasFocus = true
                    audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
                    if (!deviceCallbackRegistered) {
                        audioManager.registerAudioDeviceCallback(deviceCallback, mainHandler)
                        deviceCallbackRegistered = true
                    }
                    routeToBestOutput()
                    true
                }
                AudioManager.AUDIOFOCUS_REQUEST_DELAYED -> {
                    active = true
                    hasFocus = false
                    false
                }
                else -> {
                    focusRequest = null
                    active = false
                    hasFocus = false
                    false
                }
            }
        }.onFailure { err ->
            onRouteError("claim failed: ${err.message}")
        }.getOrDefault(false)
    }

    fun forgetPausedMusic() {
        pausedMusic = false
    }

    fun release() {
        if (!active && focusRequest == null) return
        releasedAtMs = SystemClock.elapsedRealtime()
        active = false
        hasFocus = false
        runCatching {
            if (deviceCallbackRegistered) {
                audioManager.unregisterAudioDeviceCallback(deviceCallback)
                deviceCallbackRegistered = false
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                audioManager.clearCommunicationDevice()
            } else {
                @Suppress("DEPRECATION")
                audioManager.isSpeakerphoneOn = false
                stopScoIfNeeded()
            }
            audioManager.mode = AudioManager.MODE_NORMAL
            focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
            focusRequest = null
        }
    }

    private fun startScoIfNeeded() {
        if (scoStarted) return
        @Suppress("DEPRECATION")
        audioManager.startBluetoothSco()
        @Suppress("DEPRECATION")
        audioManager.isBluetoothScoOn = true
        scoStarted = true
    }

    private fun stopScoIfNeeded() {
        if (!scoStarted) return
        @Suppress("DEPRECATION")
        audioManager.stopBluetoothSco()
        @Suppress("DEPRECATION")
        audioManager.isBluetoothScoOn = false
        scoStarted = false
    }

    private fun routeToBestOutput() {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val devices = audioManager.availableCommunicationDevices
                val preferred = devices.firstOrNull {
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                        it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
                } ?: devices.firstOrNull {
                    it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                        it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                        it.type == AudioDeviceInfo.TYPE_USB_HEADSET
                } ?: devices.firstOrNull {
                    it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                }
                if (preferred != null) {
                    audioManager.setCommunicationDevice(preferred)
                }
            } else {
                val outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                val hasBtSco = outputs.any { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO }
                val hasWired = outputs.any {
                    it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                        it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                        it.type == AudioDeviceInfo.TYPE_USB_HEADSET
                }
                when {
                    hasBtSco -> {
                        @Suppress("DEPRECATION")
                        audioManager.isSpeakerphoneOn = false
                        startScoIfNeeded()
                    }
                    hasWired -> {
                        stopScoIfNeeded()
                        @Suppress("DEPRECATION")
                        audioManager.isSpeakerphoneOn = false
                    }
                    else -> {
                        stopScoIfNeeded()
                        @Suppress("DEPRECATION")
                        audioManager.isSpeakerphoneOn = true
                    }
                }
            }
        }.onFailure { err ->
            onRouteError("route failed: ${err.message}")
        }
    }

    private companion object {
        /** How long a player may take to resume once focus is given back. */
        const val MUSIC_RESUME_MS = 3_000L
    }
}
