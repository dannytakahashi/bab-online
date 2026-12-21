package com.babonline.android.platform

import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.babonline.android.model.StatsScope
import com.babonline.android.push.GamePushAskStorage
import com.babonline.android.push.PushStorage
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class StoredCredentials(
    val username: String,
    val sessionToken: String,
)

data class StoredUpdateRequired(
    val message: String,
    val url: String,
    val versionCode: Int,
)

interface CredentialStorage : PushStorage, GamePushAskStorage {
    fun loadCredentials(): StoredCredentials?
    fun loadSavedUsername(): String?
    fun saveCredentials(username: String, sessionToken: String)
    fun clearSessionToken(keepUsername: Boolean = true)
    fun loadStatsScope(): StatsScope
    fun saveStatsScope(scope: StatsScope)
    fun savePendingCrashReport(report: String?)
    fun loadPendingCrashReport(): String?
    fun saveUpdateRequired(notice: StoredUpdateRequired?) {}
    fun loadUpdateRequired(): StoredUpdateRequired? = null
    override fun loadNewGamePushEnabled(): Boolean = false
    override fun saveNewGamePushEnabled(enabled: Boolean) {}
    override fun loadPushToken(): String? = null
    override fun savePushToken(token: String?) {}
}

/**
 * Stores BAB Online session credentials encrypted with Android Keystore AES-256-GCM,
 * plus device-local UI/audio preferences.
 * Never persists unencrypted session tokens to disk if Keystore encryption is unavailable;
 * keeps an in-memory copy for the current process lifetime so mid-session reconnects still restore.
 */
class CredentialStore(context: Context) : CredentialStorage {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("bab_online_prefs", Context.MODE_PRIVATE)
    // Stored outside the token store (`bab_online_prefs`) so clearing or migrating gate state never touches credentials (Rule 7).
    private val updateGatePrefs: SharedPreferences =
        context.getSharedPreferences("bab_online_update_gate_prefs", Context.MODE_PRIVATE)
    @Volatile
    private var inMemoryCredentials: StoredCredentials? = null

    override fun loadCredentials(): StoredCredentials? {
        val username = prefs.getString(KEY_USERNAME, null)?.takeIf { it.isNotBlank() }
        val encToken = prefs.getString(KEY_TOKEN_ENC, null)
        if (username != null && encToken != null) {
            val token = decrypt(encToken)
            if (token != null) {
                val creds = StoredCredentials(username = username, sessionToken = token)
                inMemoryCredentials = creds
                return creds
            }
        }
        return inMemoryCredentials
    }

    override fun loadSavedUsername(): String? =
        prefs.getString(KEY_USERNAME, null) ?: inMemoryCredentials?.username

    override fun saveCredentials(username: String, sessionToken: String) {
        inMemoryCredentials = StoredCredentials(username = username, sessionToken = sessionToken)
        val enc = encrypt(sessionToken)
        val editor = prefs.edit().putString(KEY_USERNAME, username)
        if (enc != null) {
            editor.putString(KEY_TOKEN_ENC, enc)
        } else {
            editor.remove(KEY_TOKEN_ENC)
        }
        editor.apply()
    }

    override fun clearSessionToken(keepUsername: Boolean) {
        inMemoryCredentials = null
        val editor = prefs.edit().remove(KEY_TOKEN_ENC)
        if (!keepUsername) editor.remove(KEY_USERNAME)
        editor.apply()
    }

    fun loadSoundEnabled(): Boolean = prefs.getBoolean(KEY_SOUND_ENABLED, true)
    fun saveSoundEnabled(enabled: Boolean) = prefs.edit().putBoolean(KEY_SOUND_ENABLED, enabled).apply()

    fun loadSoundVolume(): Float = prefs.getFloat(KEY_SOUND_VOLUME, 0.35f).coerceIn(0f, 1f)
    fun saveSoundVolume(volume: Float) = prefs.edit().putFloat(KEY_SOUND_VOLUME, volume.coerceIn(0f, 1f)).apply()

    fun loadVibrateOnTurn(): Boolean = prefs.getBoolean(KEY_VIBRATE_TURN, true)
    fun saveVibrateOnTurn(enabled: Boolean) = prefs.edit().putBoolean(KEY_VIBRATE_TURN, enabled).apply()

    override fun loadNewGamePushEnabled(): Boolean = prefs.getBoolean(KEY_NEW_GAME_PUSH_ENABLED, false)
    override fun saveNewGamePushEnabled(enabled: Boolean) = prefs.edit().putBoolean(KEY_NEW_GAME_PUSH_ENABLED, enabled).apply()

    override fun loadPushToken(): String? = prefs.getString(KEY_NEW_GAME_PUSH_TOKEN, null)?.takeIf { it.isNotBlank() }
    override fun savePushToken(token: String?) {
        val editor = prefs.edit()
        if (token.isNullOrBlank()) editor.remove(KEY_NEW_GAME_PUSH_TOKEN) else editor.putString(KEY_NEW_GAME_PUSH_TOKEN, token)
        editor.apply()
    }

    override fun loadPendingOffPushToken(): String? =
        prefs.getString(KEY_NEW_GAME_PUSH_PENDING_OFF_TOKEN, null)?.takeIf { it.isNotBlank() }

    override fun savePendingOffPushToken(token: String?) {
        val editor = prefs.edit()
        if (token.isNullOrBlank()) {
            editor.remove(KEY_NEW_GAME_PUSH_PENDING_OFF_TOKEN)
        } else {
            editor.putString(KEY_NEW_GAME_PUSH_PENDING_OFF_TOKEN, token)
        }
        editor.apply()
    }

    override fun loadNewGamePushAskDue(): Boolean = prefs.getBoolean(KEY_NEW_GAME_PUSH_ASK_DUE, false)
    override fun saveNewGamePushAskDue(due: Boolean) = prefs.edit().putBoolean(KEY_NEW_GAME_PUSH_ASK_DUE, due).apply()

    override fun loadNewGamePushAskAnswered(): Boolean = prefs.getBoolean(KEY_NEW_GAME_PUSH_ASK_ANSWERED, false)
    override fun saveNewGamePushAskAnswered(answered: Boolean) =
        prefs.edit().putBoolean(KEY_NEW_GAME_PUSH_ASK_ANSWERED, answered).apply()

    override fun loadStatsScope(): StatsScope = StatsScope.fromWire(prefs.getString(KEY_STATS_SCOPE, null))
    override fun saveStatsScope(scope: StatsScope) = prefs.edit().putString(KEY_STATS_SCOPE, scope.wire).apply()

    /**
     * Uses synchronous `commit()` when saving a crash report because the process is about
     * to terminate immediately after the uncaught-exception handler returns.
     */
    @SuppressLint("ApplySharedPref")
    override fun savePendingCrashReport(report: String?) {
        val editor = if (report == null) {
            prefs.edit().remove(KEY_PENDING_CRASH)
        } else {
            prefs.edit().putString(KEY_PENDING_CRASH, report)
        }
        if (report != null) editor.commit() else editor.apply()
    }

    override fun loadPendingCrashReport(): String? = prefs.getString(KEY_PENDING_CRASH, null)

    override fun saveUpdateRequired(notice: StoredUpdateRequired?) {
        val editor = updateGatePrefs.edit()
        if (notice == null) {
            editor.remove(KEY_GATE_MSG).remove(KEY_GATE_URL).remove(KEY_GATE_VERSION_CODE)
        } else {
            editor
                .putString(KEY_GATE_MSG, notice.message)
                .putString(KEY_GATE_URL, notice.url)
                .putInt(KEY_GATE_VERSION_CODE, notice.versionCode)
        }
        editor.apply()
    }

    override fun loadUpdateRequired(): StoredUpdateRequired? {
        val vc = updateGatePrefs.getInt(KEY_GATE_VERSION_CODE, -1)
        if (vc <= 0) return null
        val msg = updateGatePrefs.getString(KEY_GATE_MSG, null) ?: return null
        val url = updateGatePrefs.getString(KEY_GATE_URL, null) ?: return null
        return StoredUpdateRequired(message = msg, url = url, versionCode = vc)
    }

    private fun getOrCreateKey(): SecretKey? = runCatching {
        val ks = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey) ?: run {
            val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
            kg.init(
                KeyGenParameterSpec.Builder(
                    KEY_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
            kg.generateKey()
        }
    }.getOrNull()

    private fun encrypt(plain: String): String? {
        val key = getOrCreateKey() ?: return null
        return runCatching {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key)
            val iv = cipher.iv
            val ct = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
            val combined = ByteArray(1 + iv.size + ct.size)
            combined[0] = iv.size.toByte()
            System.arraycopy(iv, 0, combined, 1, iv.size)
            System.arraycopy(ct, 0, combined, 1 + iv.size, ct.size)
            "gcm:" + Base64.encodeToString(combined, Base64.NO_WRAP)
        }.getOrNull()
    }

    private fun decrypt(encoded: String): String? {
        if (!encoded.startsWith("gcm:")) return null
        val key = getOrCreateKey() ?: return null
        return runCatching {
            val combined = Base64.decode(encoded.removePrefix("gcm:"), Base64.NO_WRAP)
            val ivLen = combined[0].toInt() and 0xFF
            val iv = combined.copyOfRange(1, 1 + ivLen)
            val ct = combined.copyOfRange(1 + ivLen, combined.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            String(cipher.doFinal(ct), Charsets.UTF_8)
        }.getOrNull()
    }

    companion object {
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "bab_online_session_key_v1"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val KEY_USERNAME = "username"
        private const val KEY_TOKEN_ENC = "session_token_enc"
        private const val KEY_SOUND_ENABLED = "sound_enabled"
        private const val KEY_SOUND_VOLUME = "sound_volume"
        private const val KEY_VIBRATE_TURN = "vibrate_on_turn"
        private const val KEY_NEW_GAME_PUSH_ENABLED = "new_game_push_enabled"
        private const val KEY_NEW_GAME_PUSH_TOKEN = "new_game_push_token"
        private const val KEY_NEW_GAME_PUSH_PENDING_OFF_TOKEN = "new_game_push_pending_off_token"
        private const val KEY_NEW_GAME_PUSH_ASK_DUE = "newGamePushAskDue"
        private const val KEY_NEW_GAME_PUSH_ASK_ANSWERED = "newGamePushAskAnswered"
        private const val KEY_STATS_SCOPE = "stats_scope"
        private const val KEY_PENDING_CRASH = "pending_crash_report"
        private const val KEY_GATE_MSG = "update_gate_message"
        private const val KEY_GATE_URL = "update_gate_url"
        private const val KEY_GATE_VERSION_CODE = "update_gate_version_code"
    }
}
