package com.babonline.android.platform

import android.content.Context
import android.util.Base64
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.InputStream
import java.io.OutputStream
import java.security.Key
import java.security.KeyStore
import java.security.KeyStoreSpi
import java.security.Provider
import java.security.Security
import java.security.cert.Certificate
import java.util.Collections
import java.util.Date
import java.util.Enumeration
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Tests the REAL [CredentialStore] under Robolectric (where AndroidKeyStore is unavailable,
 * exercising the exact broken-Keystore path from `r3-tests-2` / #26 / `network-4`).
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CredentialStoreTest {

    @Test
    fun whenKeystoreUnavailableNeverWritesPlaintextTokenToPrefsButKeepsInMemoryForReconnects() {
        val context = RuntimeEnvironment.getApplication()
        val prefs = context.getSharedPreferences("bab_online_prefs", Context.MODE_PRIVATE)
        prefs.edit().clear().commit()

        val store = CredentialStore(context)
        store.saveCredentials("ann", "secret-session-token-999")

        // 1. Plaintext token MUST NEVER be written to SharedPreferences when Keystore is unavailable
        assertEquals("ann", prefs.getString("username", null))
        assertNull(
            "session_token_enc must not be stored in plaintext when Keystore fails",
            prefs.getString("session_token_enc", null),
        )
        for ((key, value) in prefs.all) {
            if (value is String && value.contains("secret-session-token-999")) {
                throw AssertionError("Plaintext token leaked into SharedPreferences key '$key'")
            }
        }

        // 2. Same-process reconnects MUST still recover credentials from inMemoryCredentials
        val loaded = store.loadCredentials()
        assertEquals(StoredCredentials("ann", "secret-session-token-999"), loaded)
        assertEquals("ann", store.loadSavedUsername())

        // 3. clearSessionToken(keepUsername = true) clears token & in-memory creds while keeping username
        store.clearSessionToken(keepUsername = true)
        assertNull(store.loadCredentials())
        assertEquals("ann", store.loadSavedUsername())

        // 4. clearSessionToken(keepUsername = false) clears username too
        store.saveCredentials("ann", "tok-2")
        store.clearSessionToken(keepUsername = false)
        assertNull(store.loadCredentials())
        assertNull(store.loadSavedUsername())
    }

    @Test
    fun updateGateNoticePersistsOutsideTokenStoreAndNeverTouchesCredentials() {
        val context = RuntimeEnvironment.getApplication()
        val tokenPrefs = context.getSharedPreferences("bab_online_prefs", Context.MODE_PRIVATE)
        val gatePrefs = context.getSharedPreferences("bab_online_update_gate_prefs", Context.MODE_PRIVATE)
        tokenPrefs.edit().clear().commit()
        gatePrefs.edit().clear().commit()

        val store = CredentialStore(context)
        store.saveCredentials("ann", "tok-keep")
        val notice = StoredUpdateRequired(
            message = "Update required.",
            url = "https://play.google.com/store/apps/details?id=com.babonline.android",
            versionCode = 7,
        )
        store.saveUpdateRequired(notice)

        assertEquals(notice, store.loadUpdateRequired())
        assertEquals(7, gatePrefs.getInt("update_gate_version_code", -1))
        assertEquals("Update gate must NOT write into bab_online_prefs", -1, tokenPrefs.getInt("update_gate_version_code", -1))

        store.saveUpdateRequired(null)
        assertNull(store.loadUpdateRequired())
        assertEquals("Clearing update gate must preserve credentials", StoredCredentials("ann", "tok-keep"), store.loadCredentials())
    }

    /**
     * A session written by an installed build must open in every later one. The names and the format
     * are written out here on purpose: renaming any of them in [CredentialStore] signs everyone out.
     */
    @Test
    fun sessionSavedByAnInstalledBuildStillOpensAndIsStillWrittenTheSameWay() {
        val key = SecretKeySpec(ByteArray(32) { it.toByte() }, "AES")
        FakeAndroidKeyStore.keys = mapOf("bab_online_session_key_v1" to key)
        Security.addProvider(FakeAndroidKeyStore.provider)
        val context = RuntimeEnvironment.getApplication()
        val prefs = context.getSharedPreferences("bab_online_prefs", Context.MODE_PRIVATE)

        val iv = ByteArray(12) { 7 }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(128, iv)) }
        val blob = byteArrayOf(12) + iv + cipher.doFinal("old-build-token".toByteArray())
        prefs.edit().clear()
            .putString("username", "ann")
            .putString("session_token_enc", "gcm:" + Base64.encodeToString(blob, Base64.NO_WRAP))
            .commit()
        assertEquals(StoredCredentials("ann", "old-build-token"), CredentialStore(context).loadCredentials())

        CredentialStore(context).saveCredentials("bob", "new-token")
        assertEquals("bob", prefs.getString("username", null))
        val saved = Base64.decode(prefs.getString("session_token_enc", null)!!.removePrefix("gcm:"), Base64.NO_WRAP)
        val ivLength = saved[0].toInt()
        val opened = Cipher.getInstance("AES/GCM/NoPadding").run {
            init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, saved, 1, ivLength))
            String(doFinal(saved, 1 + ivLength, saved.size - 1 - ivLength))
        }
        assertEquals("new-token", opened)
    }

    @Test
    fun updateNoticeNamesArePinnedAndSignOutKeepsTheNotice() {
        val context = RuntimeEnvironment.getApplication()
        val gatePrefs = context.getSharedPreferences("bab_online_update_gate_prefs", Context.MODE_PRIVATE)
        gatePrefs.edit().clear()
            .putString("update_gate_message", "Update required.")
            .putString("update_gate_url", "https://play.google.com/store/apps/details?id=com.babonline.android")
            .putInt("update_gate_version_code", 3)
            .commit()
        val store = CredentialStore(context)
        val expected = StoredUpdateRequired(
            "Update required.",
            "https://play.google.com/store/apps/details?id=com.babonline.android",
            3,
        )
        assertEquals(expected, store.loadUpdateRequired())
        store.clearSessionToken(keepUsername = true)
        store.clearSessionToken(keepUsername = false)
        assertEquals(expected, store.loadUpdateRequired())
    }

    @After
    fun removeFakeKeyStore() {
        Security.removeProvider("AndroidKeyStore")
    }
}

/** Holds plain keys by alias where the device has the hardware one. */
class FakeAndroidKeyStore : KeyStoreSpi() {
    override fun engineGetKey(alias: String?, password: CharArray?): Key? = keys[alias]
    override fun engineLoad(stream: InputStream?, password: CharArray?) {}
    override fun engineLoad(param: KeyStore.LoadStoreParameter?) {}
    override fun engineContainsAlias(alias: String?): Boolean = alias in keys
    override fun engineIsKeyEntry(alias: String?): Boolean = alias in keys
    override fun engineAliases(): Enumeration<String> = Collections.enumeration(keys.keys)
    override fun engineSize(): Int = keys.size
    override fun engineGetCertificateChain(alias: String?): Array<Certificate>? = null
    override fun engineGetCertificate(alias: String?): Certificate? = null
    override fun engineGetCreationDate(alias: String?): Date? = null
    override fun engineIsCertificateEntry(alias: String?): Boolean = false
    override fun engineGetCertificateAlias(cert: Certificate?): String? = null
    override fun engineSetKeyEntry(alias: String?, key: Key?, password: CharArray?, chain: Array<out Certificate>?) = Unit
    override fun engineSetKeyEntry(alias: String?, key: ByteArray?, chain: Array<out Certificate>?) = Unit
    override fun engineSetCertificateEntry(alias: String?, cert: Certificate?) = Unit
    override fun engineDeleteEntry(alias: String?) = Unit
    override fun engineStore(stream: OutputStream?, password: CharArray?) = Unit

    companion object {
        var keys: Map<String, Key> = emptyMap()
        val provider = object : Provider("AndroidKeyStore", 1.0, "test") {}.apply {
            put("KeyStore.AndroidKeyStore", FakeAndroidKeyStore::class.java.name)
        }
    }
}
