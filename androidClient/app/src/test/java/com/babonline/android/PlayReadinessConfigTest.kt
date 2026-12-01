package com.babonline.android

import com.babonline.android.network.ServerConfig
import com.babonline.android.store.UpdateRequiredNotice
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Verifies Google Play Store release readiness config in `app/src/main` and `app/src/debug`,
 * and guards against accidental edits to permanent install contracts (User-Agent, Keystore alias,
 * SharedPreferences names, Play Store package ID).
 */
class PlayReadinessConfigTest {

    private fun appDir(): File {
        val cwd = File(System.getProperty("user.dir") ?: ".")
        return when {
            File(cwd, "src/main/AndroidManifest.xml").exists() -> cwd
            File(cwd, "app/src/main/AndroidManifest.xml").exists() -> File(cwd, "app")
            else -> error("Cannot locate androidClient/app from $cwd")
        }
    }

    @Test
    fun manifestDeclaresOptionalHardwareFeaturesAndBackupRules() {
        val manifest = File(appDir(), "src/main/AndroidManifest.xml").readText()
        assertTrue(manifest.contains("""android:name="android.hardware.microphone""""))
        assertTrue(manifest.contains("""android:name="android.hardware.bluetooth""""))
        assertTrue(manifest.contains("""android:required="false""""))
        assertTrue(manifest.contains("""android:name="android.permission.BLUETOOTH""""))
        assertTrue(manifest.contains("""android:maxSdkVersion="30""""))
        assertTrue(manifest.contains("""android:allowBackup="false""""))
        assertTrue(manifest.contains("""android:dataExtractionRules="@xml/data_extraction_rules""""))
        assertTrue(manifest.contains("""android:fullBackupContent="@xml/full_backup_content""""))
        assertTrue(manifest.contains("""android:enableOnBackInvokedCallback="true""""))
        assertTrue(manifest.contains("""android:roundIcon="@mipmap/ic_launcher_round""""))
        assertFalse("Must not lock screenOrientation for Android 16 large screens", manifest.contains("screenOrientation"))
    }

    @Test
    fun releaseNetworkSecurityConfigForbidsCleartextWhileDebugAllowsLocalhost() {
        val releaseNet = File(appDir(), "src/main/res/xml/network_security_config.xml").readText()
        assertTrue(releaseNet.contains("""cleartextTrafficPermitted="false""""))
        assertFalse("Release build must never allow cleartext domains", releaseNet.contains("""cleartextTrafficPermitted="true""""))

        val debugNet = File(appDir(), "src/debug/res/xml/network_security_config.xml").readText()
        assertTrue(debugNet.contains("""cleartextTrafficPermitted="true""""))
        assertTrue(debugNet.contains("10.0.2.2"))
        assertTrue(debugNet.contains("localhost"))
        assertTrue(debugNet.contains("127.0.0.1"))
    }

    @Test
    fun backupAndDeviceTransferRulesExcludeSessionAndGatePrefs() {
        val d2d = File(appDir(), "src/main/res/xml/data_extraction_rules.xml").readText()
        assertTrue(d2d.contains("<cloud-backup>"))
        assertTrue(d2d.contains("<device-transfer>"))
        assertTrue(d2d.contains("bab_online_prefs.xml"))
        assertTrue(d2d.contains("bab_online_update_gate_prefs.xml"))

        val legacy = File(appDir(), "src/main/res/xml/full_backup_content.xml").readText()
        assertTrue(legacy.contains("bab_online_prefs.xml"))
        assertTrue(legacy.contains("bab_online_update_gate_prefs.xml"))
    }

    @Test
    fun themeOmitsDeprecatedEdgeToEdgeBarColorAttributes() {
        val theme = File(appDir(), "src/main/res/values/themes.xml").readText()
        assertFalse("statusBarColor is deprecated on API 35+", theme.contains("statusBarColor"))
        assertFalse("navigationBarColor is deprecated on API 35+", theme.contains("navigationBarColor"))
    }

    @Test
    fun adaptiveIconsExistForAllRequiredLayers() {
        val res = File(appDir(), "src/main/res")
        for (name in listOf("ic_launcher.xml", "ic_launcher_round.xml")) {
            val xml = File(res, "mipmap-anydpi-v26/$name").readText()
            assertTrue(xml.contains("<adaptive-icon"))
            assertTrue(xml.contains("@drawable/ic_launcher_background"))
            assertTrue(xml.contains("@mipmap/ic_launcher_foreground"))
            assertTrue(xml.contains("@mipmap/ic_launcher_monochrome"))
        }
        assertTrue(File(res, "drawable/ic_launcher_background.xml").exists())
        for (density in listOf("mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi")) {
            assertTrue(File(res, "mipmap-$density/ic_launcher.png").exists())
            assertTrue(File(res, "mipmap-$density/ic_launcher_round.png").exists())
            assertTrue(File(res, "mipmap-$density/ic_launcher_foreground.png").exists())
            assertTrue(File(res, "mipmap-$density/ic_launcher_monochrome.png").exists())
        }
    }

    @Test
    fun permanentInstallContractsArePreserved() {
        assertTrue(ServerConfig.userAgent.startsWith("BABOnlineAndroid/"))
        assertTrue(UpdateRequiredNotice.DEFAULT_URL == "https://play.google.com/store/apps/details?id=com.babonline.android")
        val creds = File(appDir(), "src/main/java/com/babonline/android/platform/CredentialStore.kt").readText()
        assertTrue(creds.contains("\"bab_online_prefs\""))
        assertTrue(creds.contains("\"bab_online_session_key_v1\""))
    }
}
