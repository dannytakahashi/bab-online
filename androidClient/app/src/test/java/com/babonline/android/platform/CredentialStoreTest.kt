package com.babonline.android.platform

import android.content.Context
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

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
}
