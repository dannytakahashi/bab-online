import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

val keystorePropsFile = rootProject.file("keystore.properties")
val keystoreProps = Properties().apply {
    if (keystorePropsFile.exists()) {
        keystorePropsFile.inputStream().use { load(it) }
    }
}

fun signingProp(propKey: String, envKey: String): String? =
    keystoreProps.getProperty(propKey)?.takeIf { it.isNotBlank() }
        ?: System.getenv(envKey)?.takeIf { it.isNotBlank() }

val explicitVersionCodeProp = (findProperty("versionCode") as? String)?.trim()
val resolvedVersionName = (findProperty("versionName") as? String)?.takeIf { it.isNotBlank() } ?: "1.0.0"
val versionNameRegex = Regex("^[A-Za-z0-9_.+-]{1,32}$")
require(versionNameRegex.matches(resolvedVersionName)) {
    "versionName '$resolvedVersionName' must match ${versionNameRegex.pattern} (Upgrade Gate rule 13)"
}

android {
    namespace = "com.babonline.android"
    compileSdk = 36

    defaultConfig {
        applicationId = (findProperty("appId") as? String)?.takeIf { it.isNotBlank() } ?: "com.babonline.android"
        minSdk = 26
        targetSdk = 36
        versionCode = explicitVersionCodeProp?.toIntOrNull() ?: 1
        versionName = resolvedVersionName

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    val releaseStorePath = signingProp("storeFile", "BAB_UPLOAD_KEYSTORE")
    val releaseStorePassword = signingProp("storePassword", "BAB_UPLOAD_STORE_PASSWORD")
    val releaseKeyAlias = signingProp("keyAlias", "BAB_UPLOAD_KEY_ALIAS")
    val releaseKeyPassword = signingProp("keyPassword", "BAB_UPLOAD_KEY_PASSWORD")

    signingConfigs {
        if (releaseStorePath != null && releaseStorePassword != null && releaseKeyAlias != null && releaseKeyPassword != null) {
            create("release") {
                storeFile = file(releaseStorePath)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfigs.findByName("release")?.let { signingConfig = it }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
        debug {
            isMinifyEnabled = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            isReturnDefaultValues = true
        }
    }

    packaging {
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.process)
    implementation(libs.androidx.window)
    implementation(libs.androidx.datastore.preferences)

    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material3.window.size)
    implementation(libs.androidx.compose.material.icons.extended)

    implementation(libs.kotlinx.coroutines.core)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.serialization.json)

    implementation(libs.socketio.client) {
        exclude(group = "org.json", module = "json")
    }
    implementation(libs.okhttp)
    implementation(libs.coil.compose)
    implementation(libs.stream.webrtc)

    testImplementation(libs.junit)
    testImplementation(libs.org.json)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.robolectric)

    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.androidx.test.espresso.core)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.rules)
    androidTestImplementation(platform(libs.androidx.compose.bom))
    androidTestImplementation(libs.androidx.compose.ui.test.junit4)

    debugImplementation(libs.androidx.compose.ui.tooling)
    debugImplementation(libs.androidx.compose.ui.test.manifest)
}

// Upgrade Gate rule 12: Play Store uploads (`bundleRelease` or signed release builds) must pass an explicit
// incrementing positive `-PversionCode=<N>` so an upload can never silently ship as versionCode 1.
// Unsigned CI `assembleRelease` continues to run with default versionCode 1.
val hasReleaseSigning = signingProp("storeFile", "BAB_UPLOAD_KEYSTORE") != null &&
    signingProp("storePassword", "BAB_UPLOAD_STORE_PASSWORD") != null &&
    signingProp("keyAlias", "BAB_UPLOAD_KEY_ALIAS") != null &&
    signingProp("keyPassword", "BAB_UPLOAD_KEY_PASSWORD") != null
val uploadTasks = setOf("bundleRelease", "signReleaseBundle", "packageReleaseBundle") +
    if (hasReleaseSigning) setOf("assembleRelease", "packageRelease") else emptySet()

// Checked once the tasks to run are known and before the first one runs, so a refused build leaves no bundle behind.
gradle.taskGraph.whenReady {
    val uploads = allTasks.any { it.project == project && it.name in uploadTasks }
    val versionCode = explicitVersionCodeProp?.toIntOrNull()
    if (uploads && (versionCode == null || versionCode < 1)) {
        throw GradleException(
            "Release upload builds must specify an explicit incrementing integer -PversionCode=<N> (e.g. -PversionCode=2). " +
                "Never ship a Play upload with the default versionCode 1.",
        )
    }
}
