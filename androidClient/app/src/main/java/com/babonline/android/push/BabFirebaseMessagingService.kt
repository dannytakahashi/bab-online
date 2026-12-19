package com.babonline.android.push

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.babonline.android.BabApplication
import com.babonline.android.MainActivity
import com.babonline.android.R
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/**
 * Receives FCM token refreshes and foreground messages.
 *
 * - `kind == "newGame"`: intentionally ignored while the app is in front so players already in the
 *   app are never interrupted.
 * - `kind == "test"`: posted on the `"new_games"` channel (tag `"test-push"`) because the player
 *   pressed "Send a test notification" while the app is in front; tapping it only opens the app.
 */
class BabFirebaseMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        super.onNewToken(token)
        if (token.isBlank()) return
        (applicationContext as? BabApplication)?.onNewPushToken(token)
    }

    @SuppressLint("MissingPermission")
    override fun onMessageReceived(message: RemoteMessage) {
        super.onMessageReceived(message)
        val kind = message.data[NewGameTapRouter.EXTRA_KIND]
        if (kind == NewGameTapRouter.KIND_TEST) {
            postForegroundTestNotification(message)
            return
        }
        // Intentionally ignore foreground newGame pushes (and any unknown kinds): show nothing.
    }

    @SuppressLint("MissingPermission")
    private fun postForegroundTestNotification(message: RemoteMessage) {
        if (!PushConfig.hasNotificationPermission(applicationContext)) return
        PushConfig.createNotificationChannel(applicationContext)

        val title = message.notification?.title?.takeIf { it.isNotBlank() } ?: DEFAULT_TEST_TITLE
        val body = message.notification?.body?.takeIf { it.isNotBlank() } ?: DEFAULT_TEST_BODY

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            putExtra(NewGameTapRouter.EXTRA_KIND, NewGameTapRouter.KIND_TEST)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            TEST_NOTIFICATION_REQUEST_CODE,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(this, PushConfig.CHANNEL_ID_NEW_GAMES)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        runCatching {
            NotificationManagerCompat.from(this).notify(TEST_NOTIFICATION_TAG, TEST_NOTIFICATION_ID, notification)
        }
    }

    companion object {
        const val TEST_NOTIFICATION_TAG = "test-push"
        const val TEST_NOTIFICATION_ID = 1002
        private const val TEST_NOTIFICATION_REQUEST_CODE = 1002
        const val DEFAULT_TEST_TITLE = "BAB Online"
        const val DEFAULT_TEST_BODY = "Test notification: game notifications work on this device."
    }
}
