package net.potafree.shinphony.platform.push

import com.google.firebase.messaging.RemoteMessage
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ShinphonyFirebaseMessagingServiceTest {

    @After
    fun tearDown() {
        PushServiceHooks.onNewToken = null
        PushServiceHooks.onDataMessage = null
        PushServiceHooks.processor = null
    }

    @Test
    fun messagingServiceDelegatesOnMessageReceivedAndOnNewTokenToHooks() {
        var receivedToken: String? = null
        var receivedData: Map<String, String>? = null
        PushServiceHooks.onNewToken = { receivedToken = it }
        PushServiceHooks.onDataMessage = { _, data -> receivedData = data }

        val service = Robolectric.buildService(ShinphonyFirebaseMessagingService::class.java).create().get()
        service.onNewToken("fcm_token_placeholder_0123456789abcdef")
        val msg = RemoteMessage.Builder("sender-123456789")
            .addData("v", "1")
            .addData("server_id", "srv-mac-1")
            .build()
        service.onMessageReceived(msg)

        assertEquals("fcm_token_placeholder_0123456789abcdef", receivedToken)
        assertEquals(mapOf("v" to "1", "server_id" to "srv-mac-1"), receivedData)
    }
}
