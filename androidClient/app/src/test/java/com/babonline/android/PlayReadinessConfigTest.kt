package com.babonline.android

import com.babonline.android.network.ServerConfig
import com.babonline.android.store.UpdateRequiredNotice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Document
import org.w3c.dom.Element
import org.w3c.dom.NodeList
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/**
 * Parses Google Play Store release readiness XML files directly via DOM and guards
 * permanent install contracts (User-Agent, Keystore alias, SharedPreferences names,
 * Play Store package ID, and the exact merged permission set).
 */
class PlayReadinessConfigTest {

    private companion object {
        const val ANDROID_NS = "http://schemas.android.com/apk/res/android"
        val EXPECTED_SOURCE_PERMISSIONS = setOf(
            "android.permission.INTERNET",
            "android.permission.ACCESS_NETWORK_STATE",
            "android.permission.RECORD_AUDIO",
            "android.permission.MODIFY_AUDIO_SETTINGS",
            "android.permission.VIBRATE",
            "android.permission.POST_NOTIFICATIONS",
        )
        val EXPECTED_MERGED_PERMISSIONS = EXPECTED_SOURCE_PERMISSIONS + setOf(
            "android.permission.WAKE_LOCK",
            "com.google.android.c2dm.permission.RECEIVE",
            "com.babonline.android.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION",
        )
        val EXPECTED_BACKUP_DOMAINS = setOf("sharedpref", "file", "database", "root", "external")
    }

    private fun appDir(): File {
        val cwd = File(System.getProperty("user.dir") ?: ".")
        return when {
            File(cwd, "src/main/AndroidManifest.xml").exists() -> cwd
            File(cwd, "app/src/main/AndroidManifest.xml").exists() -> File(cwd, "app")
            else -> error("Cannot locate androidClient/app from $cwd")
        }
    }

    private fun parseXml(file: File): Document {
        val factory = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
        }
        return factory.newDocumentBuilder().parse(file)
    }

    private fun NodeList.elements(): List<Element> =
        (0 until length).mapNotNull { item(it) as? Element }

    private fun Element.androidAttr(localName: String): String? =
        getAttributeNS(ANDROID_NS, localName).takeIf { it.isNotEmpty() }

    @Test
    fun sourceManifestDeclaresExactPermissionsOptionalMicAndPlayAttributes() {
        val doc = parseXml(File(appDir(), "src/main/AndroidManifest.xml"))

        val permissions = doc.getElementsByTagName("uses-permission").elements()
            .mapNotNull { it.androidAttr("name") }
            .toSet()
        assertEquals(EXPECTED_SOURCE_PERMISSIONS, permissions)

        val features = doc.getElementsByTagName("uses-feature").elements()
            .associate { (it.androidAttr("name") ?: "") to it.androidAttr("required") }
        assertEquals(mapOf("android.hardware.microphone" to "false"), features)

        val app = doc.getElementsByTagName("application").elements().single()
        assertEquals("false", app.androidAttr("allowBackup"))
        assertEquals("@xml/data_extraction_rules", app.androidAttr("dataExtractionRules"))
        assertNull("fullBackupContent has no effect with allowBackup=false", app.androidAttr("fullBackupContent"))
        assertEquals("true", app.androidAttr("enableOnBackInvokedCallback"))
        assertEquals("@xml/network_security_config", app.androidAttr("networkSecurityConfig"))
        assertEquals("@mipmap/ic_launcher", app.androidAttr("icon"))
        assertEquals("@mipmap/ic_launcher_round", app.androidAttr("roundIcon"))

        val activities = doc.getElementsByTagName("activity").elements()
        assertTrue(activities.isNotEmpty())
        for (activity in activities) {
            assertNull("Must not lock screenOrientation for Android 16 large screens", activity.androidAttr("screenOrientation"))
        }

        val metaData = doc.getElementsByTagName("meta-data").elements()
            .associate { (it.androidAttr("name") ?: "") to it.androidAttr("value") }
        assertEquals(
            "Firebase Messaging auto-init must stay disabled until the player enables push",
            "false",
            metaData["firebase_messaging_auto_init_enabled"],
        )
    }

    @Test
    fun mergedManifestContainsNoUnexpectedLibraryPermissions() {
        val debugMerged = File(appDir(), "build/intermediates/merged_manifests/debug/processDebugManifest/AndroidManifest.xml")
        assertTrue("Expected merged debug manifest at $debugMerged", debugMerged.exists())

        val candidates = buildList {
            add(debugMerged)
            val releaseMerged = File(appDir(), "build/intermediates/merged_manifests/release/processReleaseManifest/AndroidManifest.xml")
            if (releaseMerged.exists()) add(releaseMerged)
        }

        for (manifestFile in candidates) {
            val doc = parseXml(manifestFile)
            val permissions = doc.getElementsByTagName("uses-permission").elements()
                .mapNotNull { it.androidAttr("name") }
                .toSet()
            assertEquals("Unexpected permissions in ${manifestFile.path}", EXPECTED_MERGED_PERMISSIONS, permissions)

            val features = doc.getElementsByTagName("uses-feature").elements()
                .associate { (it.androidAttr("name") ?: "") to it.androidAttr("required") }
            assertEquals("false", features["android.hardware.microphone"])

            val providers = doc.getElementsByTagName("provider").elements()
                .mapNotNull { it.androidAttr("name") }
            assertFalse(
                "FirebaseInitProvider must be removed so unconfigured builds initialize safely",
                "com.google.firebase.provider.FirebaseInitProvider" in providers,
            )
        }
    }

    @Test
    fun firebaseSecretsAreGitignored() {
        val gitignore = File(appDir().parentFile, ".gitignore").readText()
        assertTrue(gitignore.contains("google-services.json"))
        assertTrue(gitignore.contains("/firebase.properties"))
    }

    @Test
    fun releaseNetworkSecurityConfigForbidsCleartextWhileDebugAllowsOnlyLocalDevHosts() {
        val releaseDoc = parseXml(File(appDir(), "src/main/res/xml/network_security_config.xml"))
        val releaseBase = releaseDoc.getElementsByTagName("base-config").elements().single()
        assertEquals("false", releaseBase.getAttribute("cleartextTrafficPermitted"))
        assertTrue(
            "Release network_security_config must have no domain-config cleartext overrides",
            releaseDoc.getElementsByTagName("domain-config").elements().isEmpty(),
        )

        val debugDoc = parseXml(File(appDir(), "src/debug/res/xml/network_security_config.xml"))
        val debugBase = debugDoc.getElementsByTagName("base-config").elements().single()
        assertEquals("false", debugBase.getAttribute("cleartextTrafficPermitted"))
        val domainConfigs = debugDoc.getElementsByTagName("domain-config").elements()
        assertEquals(1, domainConfigs.size)
        assertEquals("true", domainConfigs.single().getAttribute("cleartextTrafficPermitted"))
        val domains = domainConfigs.single().getElementsByTagName("domain").elements()
            .map { it.textContent.trim() }
            .toSet()
        assertEquals(setOf("localhost", "127.0.0.1", "10.0.2.2"), domains)
    }

    @Test
    fun dataExtractionRulesExcludeEveryDomainInBothBackupAndDeviceTransfer() {
        val rulesFile = File(appDir(), "src/main/res/xml/data_extraction_rules.xml")
        assertFalse(
            "full_backup_content.xml should be removed when allowBackup=false",
            File(appDir(), "src/main/res/xml/full_backup_content.xml").exists(),
        )

        val doc = parseXml(rulesFile)
        assertTrue("No <include> rules allowed in data_extraction_rules.xml", doc.getElementsByTagName("include").elements().isEmpty())

        for (sectionName in listOf("cloud-backup", "device-transfer")) {
            val section = doc.getElementsByTagName(sectionName).elements().single()
            assertTrue(section.getElementsByTagName("include").elements().isEmpty())
            val excludes = section.getElementsByTagName("exclude").elements()
                .map { it.getAttribute("domain") to it.getAttribute("path") }
                .toSet()
            val expected = EXPECTED_BACKUP_DOMAINS.map { it to "." }.toSet()
            assertEquals("Section <$sectionName> must exclude all whole domains", expected, excludes)
        }
    }

    @Test
    fun themesKeepLaunchBarColorsPreApi35AndOmitThemOnApi35Plus() {
        fun styleItems(file: File): Map<String, String> {
            val doc = parseXml(file)
            val style = doc.getElementsByTagName("style").elements()
                .single { it.getAttribute("name") == "Theme.BABOnline" }
            return style.getElementsByTagName("item").elements()
                .associate { it.getAttribute("name") to it.textContent.trim() }
        }

        val baseItems = styleItems(File(appDir(), "src/main/res/values/themes.xml"))
        assertEquals("#071D15", baseItems["android:windowBackground"])
        assertEquals("#071D15", baseItems["android:statusBarColor"])
        assertEquals("#071D15", baseItems["android:navigationBarColor"])

        // Android 12+ draws its own launch screen first: without this it is white on a light theme
        val v31Items = styleItems(File(appDir(), "src/main/res/values-v31/themes.xml"))
        assertEquals(baseItems + ("android:windowSplashScreenBackground" to "#071D15"), v31Items)

        val v35Items = styleItems(File(appDir(), "src/main/res/values-v35/themes.xml"))
        assertEquals("#071D15", v35Items["android:windowBackground"])
        assertEquals("#071D15", v35Items["android:windowSplashScreenBackground"])
        assertNull("statusBarColor is deprecated on API 35+", v35Items["android:statusBarColor"])
        assertNull("navigationBarColor is deprecated on API 35+", v35Items["android:navigationBarColor"])
    }

    @Test
    fun adaptiveIconsExistWithoutUnusedLegacyLauncherPngs() {
        val res = File(appDir(), "src/main/res")
        for (name in listOf("ic_launcher.xml", "ic_launcher_round.xml")) {
            val doc = parseXml(File(res, "mipmap-anydpi-v26/$name"))
            val root = doc.documentElement
            assertEquals("adaptive-icon", root.tagName)
            assertEquals("@drawable/ic_launcher_background", root.getElementsByTagName("background").elements().single().androidAttr("drawable"))
            assertEquals("@mipmap/ic_launcher_foreground", root.getElementsByTagName("foreground").elements().single().androidAttr("drawable"))
            assertEquals("@mipmap/ic_launcher_monochrome", root.getElementsByTagName("monochrome").elements().single().androidAttr("drawable"))
        }
        assertTrue(File(res, "drawable/ic_launcher_background.xml").exists())
        for (density in listOf("mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi")) {
            assertTrue(File(res, "mipmap-$density/ic_launcher_foreground.png").exists())
            assertTrue(File(res, "mipmap-$density/ic_launcher_monochrome.png").exists())
            assertFalse("Unused legacy mipmap-$density/ic_launcher.png with minSdk 26", File(res, "mipmap-$density/ic_launcher.png").exists())
            assertFalse("Unused legacy mipmap-$density/ic_launcher_round.png with minSdk 26", File(res, "mipmap-$density/ic_launcher_round.png").exists())
        }
    }

    @Test
    fun permanentInstallContractsArePreserved() {
        assertTrue(ServerConfig.userAgent.startsWith("BABOnlineAndroid/"))
        assertEquals("https://play.google.com/store/apps/details?id=com.babonline.android", UpdateRequiredNotice.DEFAULT_URL)
        val creds = File(appDir(), "src/main/java/com/babonline/android/platform/CredentialStore.kt").readText()
        assertNotNull(creds)
        assertTrue(creds.contains("\"bab_online_prefs\""))
        assertTrue(creds.contains("\"bab_online_update_gate_prefs\""))
        assertTrue(creds.contains("\"bab_online_session_key_v1\""))
    }
}
