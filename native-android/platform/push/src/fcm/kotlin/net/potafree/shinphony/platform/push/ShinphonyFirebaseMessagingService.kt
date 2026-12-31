package net.potafree.shinphony.platform.push

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/**
 * FCM data-only messaging service delegating incoming messages and token rotation to [PushServiceHooks].
 */
class ShinphonyFirebaseMessagingService : FirebaseMessagingService() {

    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        val customHandler = PushServiceHooks.onDataMessage
        if (customHandler != null) {
            customHandler(applicationContext, data)
            return
        }
        PushServiceHooks.processor?.process(applicationContext, data)
    }

    override fun onNewToken(token: String) {
        PushServiceHooks.onNewToken?.invoke(token)
    }
}
