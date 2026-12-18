package com.babonline.android.push

import com.babonline.android.BabApplication
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/**
 * Receives FCM token refreshes and foreground messages.
 *
 * When a `newGame` notification arrives while the app is in the foreground, Android invokes
 * [onMessageReceived] instead of showing a system notification — we intentionally ignore it
 * so players already in the app are never interrupted.
 */
class BabFirebaseMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        super.onNewToken(token)
        if (token.isBlank()) return
        (applicationContext as? BabApplication)?.onNewPushToken(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        super.onMessageReceived(message)
        // Intentionally ignore foreground newGame pushes (and any unknown kinds): show nothing.
        if (message.data["kind"] == NewGameTapRouter.KIND_NEW_GAME) {
            return
        }
    }
}
