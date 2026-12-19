package com.babonline.android.push

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.babonline.android.BuildConfig
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions

data class FirebaseConfig(
    val appId: String,
    val apiKey: String,
    val projectId: String,
    val senderId: String,
) {
    val isComplete: Boolean
        get() = appId.isNotBlank() && apiKey.isNotBlank() && projectId.isNotBlank() && senderId.isNotBlank()
}

object PushConfig {
    const val CHANNEL_ID_NEW_GAMES = "new_games"
    const val CHANNEL_NAME_NEW_GAMES = "New games"
    const val CHANNEL_DESCRIPTION_NEW_GAMES = "Alerts when someone starts a new game lobby."

    fun fromBuildConfig(): FirebaseConfig = FirebaseConfig(
        appId = BuildConfig.FIREBASE_APP_ID.trim(),
        apiKey = BuildConfig.FIREBASE_API_KEY.trim(),
        projectId = BuildConfig.FIREBASE_PROJECT_ID.trim(),
        senderId = BuildConfig.FIREBASE_SENDER_ID.trim(),
    )

    /**
     * Initializes the default [FirebaseApp] explicitly when gitignored Firebase config
     * was supplied at build time. Returns false on CI / unconfigured builds so push stays
     * gracefully unavailable without throwing.
     */
    fun ensureFirebaseInitialized(
        context: Context,
        config: FirebaseConfig = fromBuildConfig(),
    ): Boolean {
        if (!config.isComplete) return false
        if (FirebaseApp.getApps(context).isNotEmpty()) return true
        return runCatching {
            val options = FirebaseOptions.Builder()
                .setApplicationId(config.appId)
                .setApiKey(config.apiKey)
                .setProjectId(config.projectId)
                .setGcmSenderId(config.senderId)
                .build()
            FirebaseApp.initializeApp(context, options)
            true
        }.getOrDefault(false)
    }

    /** Creates the `"new_games"` notification channel (`minSdk` is 26, so always supported). */
    fun createNotificationChannel(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID_NEW_GAMES,
            CHANNEL_NAME_NEW_GAMES,
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = CHANNEL_DESCRIPTION_NEW_GAMES
        }
        nm.createNotificationChannel(channel)
    }

    fun hasNotificationPermission(context: Context): Boolean {
        val osEnabled = NotificationManagerCompat.from(context).areNotificationsEnabled()
        if (!osEnabled) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return ContextCompat.checkSelfPermission(
                context,
                android.Manifest.permission.POST_NOTIFICATIONS,
            ) == android.content.pm.PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    /**
     * Checks both app-level notification enablement (including POST_NOTIFICATIONS on API 33+)
     * and that the `"new_games"` notification channel itself has not been silenced to IMPORTANCE_NONE.
     */
    fun areNewGameNotificationsEnabled(context: Context): Boolean {
        if (!hasNotificationPermission(context)) return false
        val nm = context.getSystemService(NotificationManager::class.java) ?: return true
        val channel = nm.getNotificationChannel(CHANNEL_ID_NEW_GAMES)
        return channel == null || channel.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun buildNotificationSettingsIntent(packageName: String): Intent =
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
            putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

    fun buildAppDetailsFallbackIntent(packageName: String): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
}
